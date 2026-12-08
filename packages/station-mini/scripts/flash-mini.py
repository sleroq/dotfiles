#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Amlogic Optimus USB TPL protocol follows pyamlboot (Neil Armstrong / BayLibre, 2018).
"""Flash or dump the 80 MiB `system` partition on Yandex Station Mini 1 (YNDX-0004).

Only `system` is ever written. Bootloader, TPL, boot, nv, bkupgrade, and recovery
are never touched. Every write is followed by a full 80 MiB read-back SHA-256 check.
"""

from __future__ import annotations

import argparse
import hashlib
import struct
import sys
import tempfile
import time
from pathlib import Path

import usb.backend.libusb1
import usb.core
import usb.util

USB_VID = 0x1B8E
USB_PID = 0xC003
SYSTEM_SIZE = 80 * 1024 * 1024


class WorldCupBackend:
    """Work around stock WorldCup TPL not answering GET_CONFIGURATION."""

    def __init__(self, backend):
        self.backend = backend

    def get_configuration(self, handle):
        return 1

    def __getattr__(self, name):
        return getattr(self.backend, name)


class TplTransport:
    def __init__(self, device):
        self.device = device
        self._epin = None
        self._epout = None

    @classmethod
    def wait_and_capture(cls, timeout_s: int = 120) -> TplTransport:
        raw_backend = usb.backend.libusb1.get_backend()
        if raw_backend is None:
            raise RuntimeError("libusb-1.0 backend not available")
        backend = WorldCupBackend(usb.backend.libusb1._LibUSB(raw_backend.lib))

        print("Waiting for 1B8E:C003 (unplug/replug Mini USB-C, no buttons needed)...", flush=True)
        deadline = time.monotonic() + timeout_s
        while time.monotonic() < deadline:
            devices = list(usb.core.find(find_all=True, idVendor=USB_VID, idProduct=USB_PID, backend=backend))
            if len(devices) > 1:
                raise RuntimeError("Multiple WorldCup devices connected; connect only one.")
            if devices:
                dev = devices[0]
                t = cls(dev)
                try:
                    ident = t.identify()
                    if len(ident) < 5 or ident[3] != 0x10 or ident[4] != 0:
                        raise RuntimeError(f"Unsupported/locked TPL IDENTIFY: {ident.hex()}")
                    t.command("    low_power")
                    print(f"Captured TPL: {ident.hex(' ')}", flush=True)
                    return t
                except usb.core.USBError:
                    usb.util.dispose_resources(dev)
            time.sleep(0.05)
        raise TimeoutError(f"Timed out after {timeout_s}s waiting for 1B8E:C003")

    def identify(self) -> bytes:
        return bytes(self.device.ctrl_transfer(0xC0, 0x20, 0, 0, 8, timeout=1000))

    def endpoints(self):
        if self._epin is None:
            iface = self.device.get_active_configuration()[(0, 0)]
            self._epin = usb.util.find_descriptor(
                iface, custom_match=lambda ep: usb.util.endpoint_direction(ep.bEndpointAddress) == usb.util.ENDPOINT_IN
            )
            self._epout = usb.util.find_descriptor(
                iface, custom_match=lambda ep: usb.util.endpoint_direction(ep.bEndpointAddress) == usb.util.ENDPOINT_OUT
            )
            if self._epin is None or self._epout is None:
                raise RuntimeError("Could not locate USB bulk endpoints")
        return self._epin, self._epout

    def command(self, cmd: str, timeout_ms: int = 15000) -> None:
        payload = cmd.encode("ascii") + b"\0"
        self.device.ctrl_transfer(0x40, 0x34, 0, 2, payload, timeout=1000)
        deadline = time.monotonic() + timeout_ms / 1000.0
        while True:
            resp = bytes(self.device.read(0x81, 512, timeout=timeout_ms)).rstrip(b"\0")
            if resp.startswith(b"Continue:34"):
                if time.monotonic() > deadline:
                    raise TimeoutError(cmd)
                time.sleep(0.1)
                continue
            if resp != b"success":
                raise RuntimeError(f"TPL rejected {cmd!r}: {resp!r}")
            return

    def read_system(self, dest: Path) -> str:
        digest = hashlib.sha256()
        received = 0
        epin, _ = self.endpoints()
        with dest.open("wb") as out:
            self.command(f"upload store system normal 0x{SYSTEM_SIZE:x}")
            while received < SYSTEM_SIZE:
                hdr = bytes(self.device.ctrl_transfer(0xC0, 0x33, 0, 0, 16, timeout=5000))
                if len(hdr) != 16:
                    raise RuntimeError("Corrupt read header")
                magic, length, _seq, _csum = struct.unpack("<IIII", hdr)
                if magic != 0xEFE8 or not 0 < length <= 0x10000 or received + length > SYSTEM_SIZE:
                    raise RuntimeError(f"Invalid read block header: magic={magic:#x} len={length}")
                block = bytearray()
                while len(block) < length:
                    part = bytes(epin.read(min(0x1000, length - len(block)), timeout=5000))
                    if not part:
                        raise RuntimeError("Short USB read")
                    block.extend(part)
                out.write(block)
                digest.update(block)
                received += length
                if received % (8 * 1024 * 1024) == 0:
                    print(f"  read  {received // (1024 * 1024):2d} / 80 MiB", flush=True)
        return digest.hexdigest()

    def write_system(self, image: Path) -> str:
        if image.stat().st_size != SYSTEM_SIZE:
            raise ValueError(f"Image must be exactly {SYSTEM_SIZE} bytes (80 MiB), got {image.stat().st_size}")
        _, epout = self.endpoints()
        self.command("disk_initial 0", timeout_ms=60000)
        payload = f"download store system normal 0x{SYSTEM_SIZE:x}\0".encode("ascii")
        self.device.ctrl_transfer(0x40, 0x30, 0, 1, payload, timeout=1000)
        status = bytes(self.device.ctrl_transfer(0xC0, 0x31, 0, 0, 64, timeout=60000)).rstrip(b"\0")
        if status != b"success":
            raise RuntimeError(f"TPL rejected download: {status!r}")

        digest = hashlib.sha256()
        sent = 0
        with image.open("rb") as inp:
            for seq in range(SYSTEM_SIZE // 0x10000):
                data = inp.read(0x10000)
                if len(data) != 0x10000:
                    raise RuntimeError("Image truncated during write")
                digest.update(data)
                csum = sum(struct.unpack("<16384I", data)) & 0xFFFFFFFF
                ctrl = struct.pack("<IIIIHH", 0, len(data), seq, csum, 0xEF, 0x200).ljust(32, b"\0")
                self.device.ctrl_transfer(0x40, 0x32, 1, 0xFFFF, ctrl, timeout=5000)
                if epout.write(data, timeout=15000) != len(data):
                    raise RuntimeError("Incomplete USB write; do not unplug!")
                deadline = time.monotonic() + 60.0
                while True:
                    ack = bytes(self.device.read(0x81, 512, timeout=60000))
                    if ack.startswith(b"Continue:32") and time.monotonic() < deadline:
                        continue
                    if not ack.startswith(b"OK!!"):
                        raise RuntimeError(f"Block {seq} failed: {ack[:80]!r}")
                    break
                sent += len(data)
                if sent % (8 * 1024 * 1024) == 0:
                    print(f"  wrote {sent // (1024 * 1024):2d} / 80 MiB", flush=True)
        self.command("download get_status", timeout_ms=60000)
        return digest.hexdigest()

    def reboot(self) -> None:
        try:
            self.device.ctrl_transfer(0x40, 0x34, 0, 2, b"reset\0", timeout=1000)
        except usb.core.USBError as exc:
            if exc.errno != 19 and getattr(exc, "backend_error_code", None) != -4:
                raise

    def close(self) -> None:
        usb.util.dispose_resources(self.device)


def main() -> int:
    parser = argparse.ArgumentParser(description="YNDX-0004 system partition USB TPL flasher")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_flash = sub.add_parser("flash", help="Write an 80 MiB system.ubi image and verify read-back SHA-256")
    p_flash.add_argument("image", type=Path)
    p_flash.add_argument("--timeout", type=int, default=120)
    p_flash.add_argument("--no-reboot", action="store_true")

    p_dump = sub.add_parser("dump", help="Read the 80 MiB system partition to a file")
    p_dump.add_argument("output", type=Path)
    p_dump.add_argument("--timeout", type=int, default=120)

    args = parser.parse_args()
    tpl = TplTransport.wait_and_capture(timeout_s=args.timeout)
    try:
        if args.cmd == "dump":
            sha = tpl.read_system(args.output)
            print(f"Dumped {args.output} (sha256={sha})", flush=True)
            return 0

        expected = tpl.write_system(args.image)
        print(f"Write complete (sha256={expected}). Verifying full 80 MiB read-back...", flush=True)
        with tempfile.NamedTemporaryFile(prefix="station-mini-verify-", suffix=".bin", delete=True) as tmp:
            actual = tpl.read_system(Path(tmp.name))
        if actual != expected:
            raise RuntimeError(f"SHA-256 MISMATCH! expected={expected} actual={actual}")
        print(f"Read-back verified OK (sha256={actual}).", flush=True)
        if not args.no_reboot:
            print("Rebooting Station Mini...", flush=True)
            tpl.reboot()
        return 0
    finally:
        tpl.close()


if __name__ == "__main__":
    sys.exit(main())
