// The sidebar's clock under `claude plugin test`: the hooks module in the engine's own host,
// over a mocked environment, clock, file system and process.
import type { On } from "claude-code";
import { describe, expect, mock, test } from "claude-code/testing";

const SWITCH = "/config/nexus-sidebar";
const START = { cwd: "/work", surface: "terminal" as const, isInteractive: true };

function world(on: On, present: string[], env: Record<string, string> = {}) {
  const made = { clock: mock.clock(on), files: new Set(present), runs: [] as string[], isHerdrDown: false };
  mock.env(on, env);
  on("fs.exists", async (_$, e) => ({ value: [...made.files].some((name) => e.path.endsWith(name)) }));
  on("process.run", async (_$, e) => {
    made.runs.push(e.argv.map((word) => word.split("/").pop()).join(" "));
    return { value: { exitCode: made.isHerdrDown ? 1 : 0, stdout: "", stderr: "", isStdoutTruncated: false, isStderrTruncated: false } };
  });
  on("session.start", async (_$, e) => ({ cwd: e.cwd }));
  return made;
}

describe("the sidebar's clock", () => {
  test("syncs at the start and every 30 seconds, also after a sync that failed", async ($, on) => {
    const made = world(on, [SWITCH]);
    made.isHerdrDown = true;
    await $.session.start(START);
    await made.clock.advance(60_000);
    expect(made.runs).toEqual(Array(3).fill("nexus-sidebar.sh sync"));
  });

  test("follows the switch without a restart, and starts nothing while it is off", async ($, on) => {
    const made = world(on, []);
    await $.session.start(START);
    await made.clock.advance(60_000);
    expect(made.runs).toEqual([]);
    made.files.add(SWITCH);
    await made.clock.advance(30_000);
    expect(made.runs.length).toBe(1);
    made.files.delete(SWITCH);
    await made.clock.advance(60_000);
    expect(made.runs.length).toBe(1);
  });

  for (const [name, files, env, start] of [
    ["a worker's session", [SWITCH], { FM_TASK_ID: "job" }, START],
    ["a second mate's home", [SWITCH, "/.fm-secondmate-home"], {}, START],
    ["a session without a window", [SWITCH], {}, { ...START, isInteractive: false }],
  ] as const) {
    test(`stays out of ${name}`, async ($, on) => {
      const made = world(on, [...files], { ...env });
      await $.session.start(start);
      await made.clock.advance(60_000);
      expect(made.runs).toEqual([]);
    });
  }
});
