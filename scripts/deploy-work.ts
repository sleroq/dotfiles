#!/usr/bin/env bun
import { $ } from "bun";
import { resolve } from "node:path";
import { parseArgs } from "node:util";
import { deployHost, exportProfile, remoteEnvironment, resolveHost } from "./deploy-pi-profile";

const root = resolve(import.meta.dir, "..");
async function requireArchHost(target: string) {
  const command = remoteEnvironment
    + 'test -f /etc/arch-release || { echo "deploy-work requires an Arch host; use Nix to configure NixOS hosts." >&2; exit 1; }; '
    + 'command -v bun >/dev/null && command -v pi >/dev/null && command -v tar >/dev/null';
  await $`ssh -n ${target} ${command}`;
}

export async function deployWork(host: string, options: { "skip-packages"?: boolean } = {}) {
  const target = resolveHost(host);
  const profile = await exportProfile(undefined, root, "work");
  await requireArchHost(target);
  if (!await deployHost(target, profile, options, "work")) {
    throw new Error("Pi sync failed.");
  }
  console.log(`${host}: sync complete`);
}

async function main() {
  const { values, positionals } = parseArgs({ allowPositionals: true, options: {
    "skip-packages": { type: "boolean" }, help: { type: "boolean" },
  } });
  if (values.help) {
    console.log("Usage: bun scripts/deploy-work.ts [--skip-packages] [SSH_HOST] (default: work)");
    console.log("Sync the local work Pi profile without a remote checkout or service restart.");
    return;
  }
  if (positionals.length > 1) throw new Error("Expected one SSH host.");
  await deployWork(positionals[0] ?? "work", values);
}

if (import.meta.main) {
  try {
    await main();
  } catch (error) {
    console.error(error);
    process.exitCode = 1;
  }
}
