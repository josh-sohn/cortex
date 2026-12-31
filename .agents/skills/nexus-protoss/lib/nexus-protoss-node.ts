// What the reading of the home needs done, for a tool whose layer runs under Node.
import { execFile } from "node:child_process";
import { access, readFile, stat } from "node:fs/promises";
import { promisify } from "node:util";
import { SCRIPT_TIMEOUT_MS, type Host } from "./nexus-protoss-home.ts";

const runFile = promisify(execFile);

/** Reads this home through Node. */
export function nodeHost(home: string): Host {
  const variable = (name: string) => async () => process.env[name];
  return {
    home,
    env: {
      FM_TASK_ID: variable("FM_TASK_ID"),
      HOME: variable("HOME"),
      XDG_CONFIG_HOME: variable("XDG_CONFIG_HOME"),
      HERDR_CONFIG_PATH: variable("HERDR_CONFIG_PATH"),
    },
    exists: (path) => access(path).then(() => true, () => false),
    read: (path) => readFile(path, "utf8").catch(() => undefined),
    changedAt: (path) => stat(path).then(({ mtimeMs }) => mtimeMs, () => undefined),
    run: async (path, ...given) =>
      (await runFile(path, given, { cwd: home, env: { ...process.env, FM_HOME: home }, timeout: SCRIPT_TIMEOUT_MS })).stdout,
    now: async () => Date.now(),
  };
}
