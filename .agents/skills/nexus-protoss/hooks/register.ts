// The Protoss screen: the hooks module of the nexus-protoss mod for Claude Code.
//
// It draws three things in the primary's window: the status line, the working word with the
// line that closes a turn, and a row above the prompt with what waits for the owner.
// nexus/docs/launcher.md owns what a person sees and how it is switched.
//
// The switch. The home is the checkout this file is in, and the screen is on only when that
// home's config/nexus-theme holds the word `protoss`. The file is read once, when the module
// loads, and again only at /reload-plugins, which by itself keeps an unchanged module as it is.
// FM_HOME is not asked, because a worker started from the primary inherits it: a worker runs
// this file from its own checkout, whose config/ folder is its own. Two more marks keep the
// screen out of any window but the primary's, whatever the file says: FM_TASK_ID, which every
// worker's session carries, and .fm-secondmate-home, which every second mate's home holds.
// While the screen is off every hook hands on what it was given, no timer runs and no file is
// read again.
//
// This file is the only place the engine interface `$` is touched; every text and width is
// decided in ../lib/nexus-protoss-screen.ts, whose header says what keeps the tools that read
// this window unaffected. A drawing that fails is Claude Code's own.
import type { EngineInterface, Register, RenderElement, RenderInput } from "claude-code";
import {
  closesTurn,
  durationText,
  modelName,
  paletteFor,
  parseCounts,
  parseWaiting,
  statusRuns,
  THEME_WORD,
  waitingRuns,
  workingWord,
  type Counts,
  type Palette,
  type Run,
} from "../lib/nexus-protoss-screen";

/** How often the working ones are counted, and how long one count may take. */
const COUNTS_EVERY_MS = 30_000;
const COUNTS_TIMEOUT_MS = 5_000;
/** How often the list of what waits is looked at. */
const WAITING_EVERY_MS = 3_000;

let activation: Promise<boolean> | undefined;
let palette: Palette = paletteFor(undefined, undefined);
let counts: Counts = {};
let isCounting = false;
let waitingList: string | undefined;
/** Whether this session has a terminal of its own to draw in. */
let hasScreen = false;
let timers: { cancel(): void }[] = [];
let turnStartedAt: number | undefined;
/** When each turn that ended in front of this module did, by its closing line's id. */
const endedAt = new Map<string, number>();

/** The checkout this mod is in, from <home>/.claude/skills/nexus-protoss. */
function homeOf($: EngineInterface): string {
  return $.plugin.root.split("/").slice(0, -3).join("/");
}

async function readText($: EngineInterface, path: string): Promise<string | undefined> {
  try {
    return (await $.fs.exists(path)) ? await $.fs.read(path) : undefined;
  } catch {
    return undefined;
  }
}

async function readPalette($: EngineInterface): Promise<Palette> {
  const theme = (await $.config.list()).find((row) => row.key === "theme")?.value;
  return paletteFor(theme, await $.env.get("COLORFGBG"));
}

async function readSwitch($: EngineInterface): Promise<boolean> {
  const home = homeOf($);
  if ((await $.env.get("FM_TASK_ID")) || (await $.fs.exists(`${home}/.fm-secondmate-home`))) return false;
  if ((await readText($, `${home}/config/nexus-theme`))?.trim() !== THEME_WORD) return false;
  palette = await readPalette($);
  return true;
}

function isOn($: EngineInterface): Promise<boolean> {
  activation ??= readSwitch($).catch(() => false);
  return activation;
}

/** Counts who is working. A count that fails leaves the numbers out rather than the last ones in. */
async function refreshCounts($: EngineInterface): Promise<void> {
  if (isCounting) return;
  isCounting = true;
  let read: Counts = {};
  try {
    const home = homeOf($);
    const run = await $.process.run([`${home}/nexus/bin/nexus-working.sh`], {
      cwd: home,
      env: { FM_HOME: home },
      timeoutMs: COUNTS_TIMEOUT_MS,
    });
    if (run.exitCode === 0) read = parseCounts(run.stdout);
  } catch {
    // Left out, as the function says.
  } finally {
    isCounting = false;
  }
  if (JSON.stringify(read) === JSON.stringify(counts)) return;
  counts = read;
  $.ui.invalidate("ui.render");
}

async function refreshWaiting($: EngineInterface): Promise<void> {
  const list = await readText($, `${homeOf($)}/state/nexus-waiting`);
  if (list === waitingList) return;
  waitingList = list;
  $.ui.invalidate("ui.render");
}

/** Runs the timers while the screen is on in a session that has one, and none otherwise. */
async function watch($: EngineInterface): Promise<void> {
  for (const timer of timers) timer.cancel();
  timers = [];
  if (!hasScreen || !(await isOn($))) return;
  timers = [
    $.clock.every(COUNTS_EVERY_MS, () => void refreshCounts($)),
    $.clock.every(WAITING_EVERY_MS, () => void refreshWaiting($)),
  ];
  void refreshCounts($);
  void refreshWaiting($);
}

/** One row of colored runs, never more than one row. */
function row($: EngineInterface, e: RenderInput, runs: readonly Run[]): RenderElement {
  const { Text } = $.ui.resolve(e);
  return Text({
    wrap: "truncate-end",
    children: runs.map((run) => (run.paint === "plain" ? run.text : Text({ color: palette[run.paint], children: run.text }))),
  });
}

export const register: Register = (on) => {
  on("session.start", async ($, e, next) => {
    hasScreen = e.surface === "terminal" && e.isInteractive;
    await watch($);
    return next(e);
  });

  on("command.run", { command: "reload-plugins" }, async ($, e, next) => {
    const result = await next(e);
    const wasOn = await isOn($);
    activation = undefined;
    if ((await isOn($)) !== wasOn) {
      await watch($);
      $.ui.invalidate("ui.render");
    }
    return result;
  });

  on("session.measure", async ($, e, next) => {
    if ((await isOn($)) && e.changed.includes("context")) $.ui.invalidate("ui.render");
    return next(e);
  });

  on("config.set", { key: "theme" }, async ($, e, next) => {
    const result = await next(e);
    if ((await isOn($)) && result.deny === undefined) {
      palette = await readPalette($);
      $.ui.invalidate("ui.render");
    }
    return result;
  });

  on("turn.start", async ($, e, next) => {
    if (e.agentId === undefined && (await isOn($))) turnStartedAt = await $.clock.now();
    return next(e);
  });

  on("ui.render", { component: "StatusLine" }, async ($, e, next) => {
    if (!(await isOn($))) return next(e);
    const { context } = await $.session.usage();
    const model = modelName(await $.session.model());
    return row($, e, statusRuns({ model, percentUsed: context.percent, counts }, e.props.columns));
  });

  on("ui.render", { component: "Spinner" }, async ($, e, next) => {
    // A message is a state that stands in for the word, such as compacting or retrying.
    if (!(await isOn($)) || e.surface !== "terminal" || e.props.message !== null) return next(e);
    return next({ ...e, props: { ...e.props, word: workingWord(e.props.word) } });
  });

  on("ui.render", { component: "TurnDuration" }, async ($, e, next) => {
    if (!(await isOn($)) || e.props.waitingFor !== undefined) return next(e);
    // The full transcript keeps all that Claude Code says on this line.
    if (e.props.isExpanded) return next({ ...e, props: { ...e.props, word: "Warped" } });
    const now = await $.clock.now();
    if (!endedAt.has(e.requestId) && closesTurn(turnStartedAt, e.props.durationMs, now)) endedAt.set(e.requestId, now);
    const ended = endedAt.get(e.requestId);
    const done = ended === undefined ? "" : ` · done ${new Date(ended).toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" })}`;
    const { Text } = $.ui.resolve(e);
    return Text({ dimColor: true, wrap: "truncate-end", children: `✻ Warped in ${durationText(e.props.durationMs)}${done}` });
  });

  on("ui.render", { component: "AbovePrompt" }, async ($, e, next) => {
    if (!(await isOn($)) || e.surface !== "terminal" || e.props.hasSurvey) return next(e);
    const runs = waitingRuns(parseWaiting(waitingList), e.props.bodyColumns);
    return runs.length === 0 ? next(e) : row($, e, runs);
  });
};
