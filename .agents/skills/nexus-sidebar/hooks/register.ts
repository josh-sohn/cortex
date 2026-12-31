// The clock of herdr's sidebar: the hooks module of the nexus-sidebar mod for Claude Code.
//
// Every 30 seconds it runs `nexus sidebar sync` for the primary's home. It draws nothing itself;
// nexus/bin/nexus-sidebar.sh owns what a sync does. The switch is the home's config/nexus-sidebar.
// It is looked for at every tick, so the sidebar follows it without a restart, and without the
// file no process is started.
//
// It runs in the primary's window alone: a worker's session carries FM_TASK_ID, and every second
// mate's home holds .fm-secondmate-home. It starts with the session, so it is there again after a
// restart of the primary. A herdr that restarted has forgotten what it was told, and the next tick
// reports it again.
//
// It is a mod of its own because Claude Code takes one hooks module per mod and one hook per
// event in it, and the Protoss screen, which has a switch of its own, runs no timer while off.
import type { EngineInterface, Register } from "claude-code";

const SYNC_EVERY_MS = 30_000;
const SYNC_TIMEOUT_MS = 20_000;

let timer: { cancel(): void } | undefined;
let isSyncing = false;

async function sync($: EngineInterface, home: string): Promise<void> {
  if (isSyncing) return;
  isSyncing = true;
  try {
    if (!(await $.fs.exists(`${home}/config/nexus-sidebar`))) return;
    await $.process.run([`${home}/nexus/bin/nexus-sidebar.sh`, "sync"], {
      cwd: home,
      env: { FM_HOME: home },
      timeoutMs: SYNC_TIMEOUT_MS,
    });
  } catch {
    // The next tick tries again; the same command run by hand says what is wrong.
  } finally {
    isSyncing = false;
  }
}

export const register: Register = (on) => {
  on("session.start", async ($, e, next) => {
    timer?.cancel();
    timer = undefined;
    // The checkout this mod is in, from <home>/.claude/skills/nexus-sidebar.
    const home = $.plugin.root.split("/").slice(0, -3).join("/");
    const isWindow = e.surface === "terminal" && e.isInteractive;
    if (isWindow && !(await $.env.get("FM_TASK_ID")) && !(await $.fs.exists(`${home}/.fm-secondmate-home`))) {
      timer = $.clock.every(SYNC_EVERY_MS, () => void sync($, home));
      void sync($, home);
    }
    return next(e);
  });
};
