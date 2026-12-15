import { expect, test } from "bun:test";
import { $ } from "bun";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const root = resolve(import.meta.dir, "..");

interface Event {
  phase: string;
  args: string[];
  files?: string[];
  proxy?: string;
}

async function deployFixture(failPhase = "", extra: string[] = ["--skip-packages"]) {
  const directory = mkdtempSync(join(tmpdir(), "deploy-work-"));
  const bin = join(directory, "bin");
  const home = join(directory, "home");
  const log = join(directory, "events.jsonl");
  mkdirSync(bin);
  mkdirSync(home);

  writeFileSync(join(bin, "ssh"), `#!${process.execPath}
import {appendFileSync} from "node:fs";
const args=process.argv.slice(2);
const command=args.at(-1);
const phase=command.includes("/etc/arch-release")?"preflight":command.includes("install-profile.ts")?"pi":"secret";
const input=args.includes("-n")?Buffer.alloc(0):Buffer.from(await Bun.stdin.arrayBuffer());
const event={phase,args};
async function tar(...args) {
 const child=Bun.spawn(["tar",...args],{stdin:"pipe",stdout:"pipe",stderr:"pipe"});
 child.stdin.write(input);
 child.stdin.end();
 const text=await new Response(child.stdout).text();
 if(await child.exited) throw new Error(await new Response(child.stderr).text());
 return text;
}
if(phase==="pi") event.files=(await tar("-tf","-")).trim().split("\\n");
if(phase==="pi") event.proxy=JSON.parse(await tar("-xOf","-","./pi/settings.json")).httpProxy;
appendFileSync(process.env.TEST_LOG,JSON.stringify(event)+"\\n");
if(phase===process.env.FAIL_PHASE) process.exit(23);
`, { mode: 0o700 });
  for (const command of ["sudo", "systemctl", "paru", "age"]) {
    writeFileSync(join(bin, command), `#!/bin/sh\nprintf 'Unexpected service/package operation: ${command}\\n' >&2\nexit 99\n`, { mode: 0o700 });
  }

  async function sync() {
    return await $`${process.execPath} ${join(root, "scripts/deploy-work.ts")} ${extra} oleg@arch-example`
      .env({ ...process.env, HOME: home, PATH: `${bin}:${process.env.PATH}`, TEST_LOG: log, FAIL_PHASE: failPhase })
      .quiet().nothrow();
  }
  const result = await sync();
  const events: Event[] = existsSync(log) ? readFileSync(log, "utf8").trim().split("\n").map(line => JSON.parse(line)) : [];
  return { directory, result, events };
}

test("syncs Pi to an arbitrary SSH host without a checkout or service operations", async () => {
  const { directory, result, events } = await deployFixture();
  try {
    expect(result.exitCode, result.stderr.toString()).toBe(0);
    expect(events.map(event => event.phase)).toEqual(["preflight", "pi"]);
    for (const event of events) {
      expect(event.args.at(-2)).toBe("oleg@arch-example");
    }
    const pi = events.find(event => event.phase === "pi")!;
    const remote = pi.args.at(-1)!;
    expect(events[0]!.args.at(-1)).toContain("test -x /usr/bin/pi");
    const home = join(directory, "home");
    const localPi = join(home, ".local/bin/pi");
    mkdirSync(join(home, ".local/bin"), { recursive: true });
    writeFileSync(localPi, "existing runtime", { mode: 0o700 });
    const missingPi = remote.replaceAll("/usr/bin/pi", '"$HOME/missing-pi"');
    const failed = await $`sh -c ${missingPi} < /dev/null`.env({ ...process.env, HOME: home }).quiet().nothrow();
    expect(failed.exitCode).not.toBe(0);
    expect(failed.stderr.toString()).toContain("Missing executable");
    expect(readFileSync(localPi, "utf8")).toBe("existing runtime");
    expect(pi.proxy).toBeUndefined();
    expect(pi.args.at(-1)).toEndWith("'apply' 'true'");
    expect(pi.files).toContain("./modules/pi-profile/install-profile.ts");
    expect(pi.files?.some(file => file.includes("paseo"))).toBe(false);
    expect(result.stdout.toString()).toContain("oleg@arch-example: sync complete");
    expect(result.stdout.toString()).not.toContain("systemctl");
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

test.each([
  ["preflight", ["preflight"]],
  ["pi", ["preflight", "pi"]],
])("stops after %s fails and returns a failure exit code", async (phase, expected) => {
  const { directory, result, events } = await deployFixture(phase);
  try {
    expect(result.exitCode).not.toBe(0);
    expect(events.map(event => event.phase)).toEqual(expected);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

test("syncs Pi packages by default without installing system packages", async () => {
  const { directory, result, events } = await deployFixture("", []);
  try {
    expect(result.exitCode, result.stderr.toString()).toBe(0);
    expect(events.find(event => event.phase === "pi")!.args.at(-1)).toEndWith("'apply' 'false'");
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});
