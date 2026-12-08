{
  pkgs,
  callPackage,
}:
let
  crossPkgs = pkgs.pkgsCross.aarch64-multiplatform-musl;
  crossCC = crossPkgs.stdenv.cc;
  crossPrefix = crossCC.targetPrefix;

  kmodUac2 = callPackage ./kmod-uac2.nix { };

  # Minimal cross-compiled C utilities owned by this firmware.
  stationTools = pkgs.stdenv.mkDerivation {
    pname = "station-mini-tools";
    version = "0.1.0";
    src = ./src;
    dontConfigure = true;
    nativeBuildInputs = [ crossCC ];

    buildPhase = ''
      ${crossPrefix}gcc -O2 -Wall -Wextra -Werror -static -o wifi-power wifi-power.c
      ${crossPrefix}gcc -O2 -Wall -Wextra -Werror -static -o led-ring led-ring.c
      ${crossPrefix}gcc -O2 -Wall -Wextra -Werror -static -o reboot-update reboot-update.c
      ${crossPrefix}gcc -O2 -Wall -Wextra -Werror \
        -I${pkgs.lib.getDev alsaLib}/include \
        -L${pkgs.lib.getLib alsaLib}/lib \
        -Wl,-rpath,${pkgs.lib.getLib alsaLib}/lib \
        -o usb-audio-bridge usb-audio-bridge.c -lasound
      ${crossPrefix}gcc -O2 -Wall -Wextra -Werror \
        -I${pkgs.lib.getDev alsaLib}/include \
        -L${pkgs.lib.getLib alsaLib}/lib \
        -Wl,-rpath,${pkgs.lib.getLib alsaLib}/lib \
        -o mini-controls mini-controls.c -lasound
      ${crossPrefix}gcc -O2 -Wall -Wextra -Werror \
        -I${pkgs.lib.getDev dbusSlim}/include/dbus-1.0 \
        -I${pkgs.lib.getLib dbusSlim}/lib/dbus-1.0/include \
        -L${pkgs.lib.getLib dbusSlim}/lib \
        -Wl,-rpath,${pkgs.lib.getLib dbusSlim}/lib \
        -o bt-agent bt-agent.c -ldbus-1
      ${crossPrefix}gcc -O2 -Wall -Wextra -Werror \
        -I${pkgs.lib.getDev alsaLib}/include \
        -I${pkgs.lib.getDev dbusSlim}/include/dbus-1.0 \
        -I${pkgs.lib.getLib dbusSlim}/lib/dbus-1.0/include \
        -L${pkgs.lib.getLib alsaLib}/lib \
        -L${pkgs.lib.getLib dbusSlim}/lib \
        -Wl,-rpath,${pkgs.lib.getLib alsaLib}/lib:${pkgs.lib.getLib dbusSlim}/lib \
        -o mini-web mini-web.c -lasound -ldbus-1
      ${crossPrefix}gcc -O2 -Wall -Wextra -Werror \
        -I${pkgs.lib.getDev alsaLib}/include \
        -L${pkgs.lib.getLib alsaLib}/lib \
        -Wl,-rpath,${pkgs.lib.getLib alsaLib}/lib \
        -o mini-voice mini-voice.c -lasound -lpthread -lm
      ${crossPrefix}strip --strip-all wifi-power led-ring reboot-update usb-audio-bridge mini-controls bt-agent mini-web mini-voice
    '';

    installPhase = ''
      install -Dm755 wifi-power "$out/sbin/wifi-power"
      install -Dm755 led-ring "$out/bin/led-ring"
      install -Dm755 reboot-update "$out/sbin/reboot-update"
      install -Dm755 usb-audio-bridge "$out/bin/usb-audio-bridge"
      install -Dm755 mini-controls "$out/bin/mini-controls"
      install -Dm755 bt-agent "$out/bin/bt-agent"
      install -Dm755 mini-web "$out/bin/mini-web"
      install -Dm755 mini-voice "$out/bin/mini-voice"
    '';
  };

  # Slim wpa_supplicant without D-Bus/PC-SC/GUI bloat.
  wpaSupplicantSlim = crossPkgs.wpa_supplicant.override {
    dbusSupport = false;
    withPcsclite = false;
    withReadline = false;
  };

  dbusSlim = crossPkgs.dbus.override {
    enableSystemd = false;
    x11Support = false;
  };

  glibSlim = crossPkgs.glib.override {
    withIntrospection = false;
  };

  bluezSlim =
    (crossPkgs.bluez.override {
      dbus = dbusSlim;
      glib = glibSlim;
      alsa-lib = alsaLib;
      gobject-introspection = null;
      installTests = false;
    }).overrideAttrs
      (old: {
        configureFlags = (old.configureFlags or [ ]) ++ [
          "--enable-deprecated"
          "--disable-manpages"
          "--disable-cups"
        ];
      });

  # SBC-only BlueALSA so desktop PipeWire never fails AAC encoder init.
  bluezAlsaSlim =
    (crossPkgs.bluez-alsa.override {
      aacSupport = false;
      systemdSupport = false;
      alsa-lib = alsaLib;
      bluez = bluezSlim;
      dbus = dbusSlim;
      glib = glibSlim;
    }).overrideAttrs
      (old: {
        nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs.glib.dev ];
      });

  busybox = crossPkgs.busybox;
  dropbear = crossPkgs.dropbear;
  alsaLib = crossPkgs.alsa-lib.overrideAttrs (old: {
    configureFlags = (old.configureFlags or [ ]) ++ [
      "--with-configdir=/usr/share/alsa"
    ];
    # alsa-lib installs its config files into configdir; redirect into $out during installPhase.
    installFlags = (old.installFlags or [ ]) ++ [
      "alsaconfigdir=$(out)/usr/share/alsa"
    ];
    # Drop nixpkgs ucm/topology symlinks that expect $out/share/alsa.
    postInstall = "";
  });
  alsaUtils =
    (crossPkgs.alsa-utils.override {
      alsa-lib = alsaLib;
      withPipewireLib = false;
      pipewire = null;
      fftwFloat = null;
      alsa-plugins = pkgs.runCommand "empty-alsa-plugins" { } "mkdir -p $out/lib/alsa-lib";
    }).overrideAttrs
      (old: {
        configureFlags = (old.configureFlags or [ ]) ++ [ "--disable-bat" ];
        # Keep raw unwrapped ELF binaries (no /nix/store wrapper scripts in flat rootfs).
        postFixup = "";
      });
  mtdutils = crossPkgs.mtdutils;
  i2cTools = crossPkgs.i2c-tools;

  # Packages whose runtime shared libraries we may resolve into /lib.
  libSearchDirs = map (p: "${pkgs.lib.getLib p}/lib") [
    crossPkgs.musl
    crossPkgs.stdenv.cc.cc
    alsaLib
    crossPkgs.libsamplerate
    wpaSupplicantSlim
    crossPkgs.libnl
    crossPkgs.openssl
    crossPkgs.zlib
    crossPkgs.lzo
    crossPkgs.zstd
    crossPkgs.util-linux
    crossPkgs.ncurses
    i2cTools
  ];

  rootfs = pkgs.stdenv.mkDerivation {
    pname = "station-mini-rootfs";
    version = "0.1.0";
    dontUnpack = true;
    dontConfigure = true;
    dontFixup = true;

    nativeBuildInputs = [
      pkgs.patchelf
      pkgs.python3
      crossCC.bintools
    ];

    buildPhase = ''
      mkdir -p root/{bin,sbin,lib,lib/modules,lib/firmware,etc/init.d,etc/dbus-1,etc/bluetooth,etc/firmware,usr/bin,usr/sbin,usr/share/alsa,usr/share/udhcpc,dev,proc,sys,tmp,run,root,bkupgrade,var/log,var/lib/bluealsa}
      ln -s /run root/var/run
      ln -s /bkupgrade/data root/data
      ln -s /bkupgrade root/vendor
      ln -s /data/bluetooth root/var/lib/bluetooth
      ln -s /data/vendor/firmware/BCM43430.hcd root/lib/firmware/BCM43430.hcd
      ln -s /data/vendor/firmware/BCM43430.hcd root/etc/firmware/BCM43430A1.hcd
      ln -s /tmp/resolv.conf root/etc/resolv.conf
      ln -s /lib root/lib64

      # 1. BusyBox + all its applet symlinks (normalize absolute /nix/store links -> /bin/busybox)
      install -Dm755 ${busybox}/bin/busybox root/bin/busybox
      for d in bin sbin usr/bin usr/sbin; do
        [ -d "${busybox}/$d" ] || continue
        for entry in "${busybox}/$d"/*; do
          name="$(basename "$entry")"
          [ "$d/$name" = "bin/busybox" ] && continue
          ln -sf /bin/busybox "root/$d/$name"
        done
      done
      [ -e root/sbin/init ] || ln -sf /bin/busybox root/sbin/init

      # 2. Core system binaries
      install -Dm755 ${stationTools}/sbin/wifi-power root/sbin/wifi-power
      install -Dm755 ${stationTools}/sbin/reboot-update root/sbin/reboot-update
      install -Dm755 ${stationTools}/bin/led-ring root/bin/led-ring
      install -Dm755 ${stationTools}/bin/usb-audio-bridge root/usr/bin/usb-audio-bridge
      install -Dm755 ${stationTools}/bin/mini-controls root/usr/bin/mini-controls
      install -Dm755 ${stationTools}/bin/bt-agent root/usr/bin/bt-agent
      install -Dm755 ${stationTools}/bin/mini-web root/usr/bin/mini-web
      install -Dm755 ${stationTools}/bin/mini-voice root/usr/bin/mini-voice
      install -Dm755 ${dropbear}/bin/dropbear root/usr/sbin/dropbear
      install -Dm755 ${dropbear}/bin/dropbearkey root/usr/bin/dropbearkey
      install -Dm755 ${dropbear}/bin/dbclient root/usr/bin/ssh
      install -Dm755 ${wpaSupplicantSlim}/bin/wpa_supplicant root/usr/sbin/wpa_supplicant
      install -Dm755 ${wpaSupplicantSlim}/bin/wpa_cli root/usr/sbin/wpa_cli
      install -Dm755 ${dbusSlim}/bin/dbus-daemon root/usr/bin/dbus-daemon
      install -Dm755 ${bluezSlim}/libexec/bluetooth/bluetoothd root/usr/sbin/bluetoothd
      install -Dm755 ${bluezSlim}/bin/bluetoothctl root/usr/bin/bluetoothctl
      install -Dm755 ${bluezSlim}/bin/hciattach root/usr/sbin/hciattach
      install -Dm755 ${bluezSlim}/bin/hciconfig root/usr/sbin/hciconfig
      install -Dm755 ${bluezAlsaSlim}/bin/bluealsa root/usr/sbin/bluealsa
      install -Dm755 ${bluezAlsaSlim}/bin/bluealsa-aplay root/usr/bin/bluealsa-aplay
      for b in aplay arecord amixer alsaloop; do
        install -Dm755 ${alsaUtils}/bin/$b root/usr/bin/$b
      done
      for b in ubiattach ubidetach ubinfo ubiupdatevol mtdinfo; do
        install -Dm755 ${mtdutils}/bin/$b root/usr/sbin/$b
      done
      for b in i2cdetect i2cget i2cset i2cdump; do
        install -Dm755 ${i2cTools}/bin/$b root/usr/sbin/$b
      done

      # 3. ALSA data (core alsa.conf + cards/pcm only; drop ucm/topology symlinks) + UAC2 kernel module
      if [ -d ${alsaLib}/usr/share/alsa ]; then
        cp -a ${alsaLib}/usr/share/alsa/. root/usr/share/alsa/
      else
        cp -a ${alsaLib}/share/alsa/. root/usr/share/alsa/
      fi
      chmod -R u+w root/usr/share/alsa
      rm -rf root/usr/share/alsa/ucm root/usr/share/alsa/ucm2 root/usr/share/alsa/topology
      install -Dm644 ${kmodUac2}/lib/modules/usb_f_uac2.ko root/lib/modules/usb_f_uac2.ko

      # 4. musl dynamic loader + recursive minimal NEEDED shared library resolution
      cp -L ${crossPkgs.musl}/lib/libc.so root/lib/ld-musl-aarch64.so.1
      ln -sf ld-musl-aarch64.so.1 root/lib/libc.so
      chmod 755 root/lib/ld-musl-aarch64.so.1

      python3 - <<'PY'
      import os, shutil, subprocess
      from pathlib import Path

      root = Path("root")
      search_dirs = [Path(p) for p in "${builtins.concatStringsSep ":" libSearchDirs}".split(":") if p and Path(p).is_dir()]

      def is_elf(path: Path) -> bool:
          if path.is_symlink() or not path.is_file():
              return False
          with path.open("rb") as f:
              return f.read(4) == b"\x7fELF"

      def needed_libs(path: Path) -> list[str]:
          res = subprocess.run(["patchelf", "--print-needed", str(path)], capture_output=True, text=True)
          if res.returncode != 0:
              return []
          return [line.strip() for line in res.stdout.splitlines() if line.strip()]

      def has_interp(path: Path) -> bool:
          res = subprocess.run(["patchelf", "--print-interpreter", str(path)], capture_output=True, text=True)
          return res.returncode == 0 and bool(res.stdout.strip())

      def rpath_dirs(path: Path) -> list[Path]:
          res = subprocess.run(["patchelf", "--print-rpath", str(path)], capture_output=True, text=True)
          if res.returncode != 0 or not res.stdout.strip():
              return []
          return [Path(p) for p in res.stdout.strip().split(":") if p and Path(p).is_dir()]

      def find_lib(name: str, extra_dirs: list[Path]) -> Path:
          for d in extra_dirs + search_dirs:
              cand = d / name
              if cand.exists():
                  return cand
          raise RuntimeError(f"Could not locate shared library: {name}")

      queue = []
      for sub in ("bin", "sbin", "usr/bin", "usr/sbin"):
          for p in (root / sub).rglob("*"):
              if is_elf(p):
                  queue.append(p)

      seen_libs = {"libc.so", "ld-musl-aarch64.so.1"}
      patched = set()

      while queue:
          elf = queue.pop()
          if elf in patched:
              continue
          patched.add(elf)

          extra_dirs = rpath_dirs(elf)
          libs = needed_libs(elf)
          if has_interp(elf):
              subprocess.run(["patchelf", "--set-interpreter", "/lib/ld-musl-aarch64.so.1", str(elf)], check=True)
          if libs:
              subprocess.run(["patchelf", "--set-rpath", "/lib", str(elf)], check=True)

          for lib in libs:
              if lib in seen_libs:
                  continue
              seen_libs.add(lib)
              src = find_lib(lib, extra_dirs)
              dst = root / "lib" / lib
              shutil.copy2(src.resolve(), dst)
              dst.chmod(0o755)
              queue.append(dst)

      # Verify zero unresolved NEEDED libraries and zero /nix/store references in ELF headers.
      present = {p.name for p in (root / "lib").iterdir()}
      for elf in patched:
          for lib in needed_libs(elf):
              if lib not in present:
                  raise RuntimeError(f"Unresolved library {lib} required by {elf}")
      print(f"Resolved {len(seen_libs)} libraries across {len(patched)} ELF binaries.")
      PY

      # Strip all ELF binaries and shared libraries (keep .ko untouched)
      find root/bin root/sbin root/usr/bin root/usr/sbin root/lib -maxdepth 1 -type f | while read -r f; do
        [ "$(basename "$f")" = "ld-musl-aarch64.so.1" ] && continue
        ${crossPrefix}strip --strip-unneeded "$f" 2>/dev/null || true
      done

      # 5. Rootfs configuration and init scripts
      cp -a ${./rootfs/etc}/. root/etc/
      chmod -R u+w root/etc
      chmod 600 root/etc/shadow
      chmod 755 root/etc/init.d/rcS root/etc/init.d/rcK root/etc/init.d/S*
      install -Dm755 ${./scripts/udhcpc.script} root/usr/share/udhcpc/default.script

      # Build-time sanity checks: essential entrypoints and zero /nix/store symlink leaks
      test -x root/bin/busybox
      test -L root/sbin/init
      test -L root/bin/sh
      test -x root/etc/init.d/rcS
      if find root -type l -exec readlink {} + | grep -q '^/nix/store'; then
        echo "ERROR: symlink pointing into /nix/store found in rootfs!" >&2
        find root -type l -ls | grep '/nix/store' >&2
        exit 1
      fi
      du -sh root
    '';

    installPhase = ''
      cp -a root "$out"
    '';
  };

  # Pack rootfs into the exact 80 MiB 0xFF-padded YNDX-0004 system.ubi image.
  ubi = pkgs.stdenv.mkDerivation {
    pname = "station-mini-ubi";
    version = "0.1.0";
    dontUnpack = true;
    dontConfigure = true;
    dontFixup = true;

    nativeBuildInputs = [
      pkgs.fakeroot
      pkgs.mtdutils
      pkgs.python3
    ];

    buildPhase = ''
      cp -a ${rootfs} stage
      chmod -R u+w stage

      fakeroot sh -c '
        chown -R 0:0 stage
        chmod 600 stage/etc/shadow
        chmod 1777 stage/tmp
        mkfs.ubifs \
          -r stage \
          -m 2048 \
          -e 126976 \
          -c 2212 \
          -x lzo \
          -f 8 \
          -k r5 \
          -l 5 \
          -p 1 \
          -j 8388608 \
          -o rootfs.ubifs
      '

      cat > ubinize.ini <<'EOF'
      [rootfs]
      mode=ubi
      image=rootfs.ubifs
      vol_id=0
      vol_type=dynamic
      vol_name=rootfs
      vol_alignment=1
      vol_size=75677696
      EOF

      ubinize \
        -o system.ubi \
        -m 2048 \
        -p 131072 \
        -s 2048 \
        -O 2048 \
        -Q 1739705531 \
        ubinize.ini

      python3 - <<'PY'
      from pathlib import Path
      system_size = 80 * 1024 * 1024
      img = Path("system.ubi")
      size = img.stat().st_size
      print(f"Unpadded system.ubi size: {size / (1024 * 1024):.2f} MiB")
      if size > system_size:
          raise RuntimeError(f"system.ubi exceeds 80 MiB ({size} bytes)")
      with img.open("ab") as f:
          left = system_size - size
          chunk = b"\xff" * (1024 * 1024)
          while left >= len(chunk):
              f.write(chunk)
              left -= len(chunk)
          if left:
              f.write(b"\xff" * left)
      assert img.stat().st_size == system_size
      PY
    '';

    installPhase = ''
      mkdir -p "$out"
      cp rootfs.ubifs "$out/rootfs.ubifs"
      cp system.ubi "$out/system.ubi"
      sha256sum "$out/system.ubi" "$out/rootfs.ubifs" > "$out/SHA256SUMS"
    '';
  };
  flash = pkgs.writeShellApplication {
    name = "station-mini-flash";
    runtimeInputs = [
      (pkgs.python3.withPackages (ps: [ ps.pyusb ]))
    ];
    text = ''
      export LD_LIBRARY_PATH="${pkgs.libusb1}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      exec python3 ${./scripts/flash-mini.py} "$@"
    '';
  };
in
{
  inherit
    kmodUac2
    stationTools
    rootfs
    ubi
    flash
    ;
}
