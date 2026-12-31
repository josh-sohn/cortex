// The Protoss screen: the hooks module of the nexus-protoss mod for Claude Code.
//
// It draws in the primary's window: the Nexus a chat starts with, the status line, the working
// word with the line that closes a turn, and above the prompt a psi orb beside the open cards. A
// card that opens is also said once in the corner above that, but never while the prompt holds typed text.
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
// The cards. `nexus waiting watched` names the paths that change when a card or a home does.
// A look at their times every few seconds starts nothing; only a change has `nexus waiting
// list` read the titles again.
//
// This file is the only place the engine interface `$` is touched; every text and width is
// decided in ../lib/nexus-protoss-screen.ts, whose header says what keeps the tools that read
// this window unaffected, and the pictures are in ../lib/nexus-protoss-pictures.ts. A drawing
// that fails is Claude Code's own.
import type { EngineInterface, Register, RenderElement, RenderInput } from "claude-code";
import { NEXUS_PICTURES, ORB_COLUMNS, ORB_ROWS, orbPicture, type Picture } from "../lib/nexus-protoss-pictures";
import {
  alertRuns,
  boardKeys,
  clockText,
  closesTurn,
  compactionPoint,
  durationText,
  effortOf,
  energyOf,
  modelName,
  needsLines,
  needsRow,
  paletteFor,
  parseCards,
  parseCounts,
  parseLimits,
  RUNNING,
  startLines,
  statusRuns,
  THEME_WORD,
  widthOf,
  workingWord,
  type Card,
  type Counts,
  type Palette,
  type Run,
} from "../lib/nexus-protoss-screen";

/** How often the cards are looked at, and how long after a read that failed they are read again. */
const CARDS_EVERY_MS = 3_000;
const CARDS_RETRY_MS = 30_000;
const SCRIPT_TIMEOUT_MS = 5_000;
const ALERT_MS = 8_000;
/** The columns of an alert where there is no corner and it stands on the line by the prompt. */
const ALERT_BAR_COLUMNS = 60;
/** The empty columns between a picture and its words, and the fewest the words beside the orb get. */
const PICTURE_GAP = 3;
const ORB_WORDS = 30;
/** The columns the footer needs to say that a turn runs, behind the longest name of a permission mode. */
const FOOTER_COLUMNS = 50;
/** The rows of the window that are not left to the picture a chat starts with. */
const ROWS_BESIDE_START = 16;

let activation: Promise<boolean> | undefined;
let palette: Palette = paletteFor(undefined, undefined);
let counts: Counts = {};
let cards: Card[] = [];
/** The paths to look at for a change of the cards, and what they looked like when the cards were read. */
let watched: string[] = [];
let readAt: string | undefined;
let retryAt = 0;
let isReading = false;
/** The cards that opened since the last turn began, and those of them the corner has not said yet. */
let newIds = new Set<string>();
let unsaid = new Set<string>();
/** The cards the corner says now. */
let inCorner: Card[] = [];
/** Whether this window has a corner to draw over: Claude Code's fullscreen layout. */
let hasCorner = false;
/** Whether the prompt holds typed text. */
let hasDraft = false;
/** Whether the footer says of a running turn that it runs. */
let isShownRunning = true;
/** The keys that open the board, while it is switched on. */
let board: string | undefined;
/** Where the chat compacts, for the model and window it was asked for since the last answer. */
let compaction: { of: string; at: Promise<number | undefined> } | undefined;
/**
 * What the header says of the model. It is drawn anew when the effort changes, but names only one
 * that somebody set. For the model's own there is the one the last turn ran at.
 */
let header = "";
let turnEffort: string | undefined;
/** Whether this session has a terminal of its own to draw in. */
let hasScreen = false;
let timer: { cancel(): void } | undefined;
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

/** What a script of this home prints; one that fails throws. */
async function runScript($: EngineInterface, name: string, ...given: string[]): Promise<string> {
  const home = homeOf($);
  const run = await $.process.run([`${home}/nexus/bin/${name}`, ...given], {
    cwd: home,
    env: { FM_HOME: home },
    timeoutMs: SCRIPT_TIMEOUT_MS,
  });
  if (run.exitCode !== 0) throw new Error(`${name} ended with ${run.exitCode}`);
  return run.stdout;
}

/** Counts who is working, for the start of a chat. A count that fails leaves the numbers out rather than the last ones in. */
async function refreshCounts($: EngineInterface): Promise<void> {
  counts = await runScript($, "nexus-working.sh").then(parseCounts, () => ({}));
  $.ui.invalidate("ui.render");
}

async function looksOf($: EngineInterface, paths: readonly string[]): Promise<string> {
  const times = paths.map((path) => $.fs.stat(path).then((stat) => stat.mtimeMs, () => "none"));
  return (await Promise.all(times)).join(" ");
}

/** Reads the cards again when one of their folders changed. The ones there at the first read are not new. */
async function readCards($: EngineInterface): Promise<void> {
  if ((await $.clock.now()) < retryAt) return;
  if (readAt !== undefined && (await looksOf($, watched)) === readAt) return;
  try {
    const paths = (await runScript($, "nexus-waiting.sh", "watched")).split("\n").filter((path) => path !== "");
    // Looked at before the read, so a change during it is found the next time.
    const looks = await looksOf($, paths);
    const read = parseCards(await runScript($, "nexus-waiting.sh", "list"));
    const before = readAt === undefined ? read : cards;
    const opened = read.filter((card) => !before.some(({ id }) => id === card.id));
    const isSame = JSON.stringify(read) === JSON.stringify(cards);
    for (const { id } of opened) {
      newIds.add(id);
      unsaid.add(id);
    }
    cards = read;
    watched = paths;
    readAt = looks;
    if (!isSame) $.ui.invalidate("ui.render");
  } catch {
    // The last cards stay: one that cannot be read has not been answered.
    retryAt = (await $.clock.now()) + CARDS_RETRY_MS;
  }
}

/**
 * Says which cards opened, once, and waits with it while something is typed. The corner is drawn
 * here and not a toast, whose border the tools that read this window take for a second prompt.
 */
async function sayNewCards($: EngineInterface): Promise<void> {
  if (unsaid.size === 0 || (await $.prompt.read()).text !== "") return;
  const opened = cards.filter((card) => unsaid.has(card.id));
  unsaid = new Set();
  if (opened.length === 0) return;
  if (!hasCorner) {
    $.ui.toast(alertRuns(opened, ALERT_BAR_COLUMNS).map((run) => run.text).join(""), { place: "bar", timeoutMs: ALERT_MS });
    return;
  }
  inCorner = opened;
  $.ui.invalidate("ui.render");
  $.clock.after(ALERT_MS, () => {
    if (inCorner !== opened) return;
    inCorner = [];
    $.ui.invalidate("ui.render");
  });
}

async function refreshCards($: EngineInterface): Promise<void> {
  if (isReading) return;
  isReading = true;
  try {
    await readCards($);
    await sayNewCards($);
  } finally {
    isReading = false;
  }
}

/** Where the chat compacts, in tokens, or nothing if it never does by itself. */
async function readCompaction($: EngineInterface): Promise<number | undefined> {
  const { breakdown } = (await $.session.usage({ breakdown: "summary" })).context;
  if (breakdown?.autoCompactThreshold === undefined) return undefined;
  const override = await $.env.get("CLAUDE_AUTOCOMPACT_PCT_OVERRIDE");
  return compactionPoint(breakdown.autoCompactThreshold, breakdown.rawMaxTokens, override);
}

/** The energy left. Where the chat compacts is asked once for each answer, model and window. */
async function energyNow($: EngineInterface): Promise<number> {
  const { context } = await $.session.usage();
  const of = `${await $.session.model()} ${context.window}`;
  if (compaction?.of !== of) compaction = { of, at: readCompaction($).catch(() => undefined) };
  return energyOf({ tokens: context.tokens, window: context.window, compactsAt: await compaction.at });
}

/** Reads the board's keys from herdr's settings, where its own switch is on. */
async function readBoard($: EngineInterface): Promise<string | undefined> {
  if (!(await $.fs.exists(`${homeOf($)}/config/nexus-board`))) return undefined;
  const folder = (await $.env.get("XDG_CONFIG_HOME")) || `${await $.env.get("HOME")}/.config`;
  const path = (await $.env.get("HERDR_CONFIG_PATH")) || `${folder}/herdr/config.toml`;
  return boardKeys((await readText($, path)) ?? "", (await $.session.info()).platform === "macos");
}

/** Looks at the cards while the screen is on in a session that has one, and at nothing otherwise. */
async function watch($: EngineInterface): Promise<void> {
  timer?.cancel();
  timer = undefined;
  if (!hasScreen || !(await isOn($))) return;
  board = await readBoard($).catch(() => undefined);
  timer = $.clock.every(CARDS_EVERY_MS, () => void refreshCards($));
  void refreshCounts($);
  void refreshCards($);
}

/** One row of colored runs, never more than one row. */
function row($: EngineInterface, e: RenderInput, runs: readonly Run[]): RenderElement {
  const { Text } = $.ui.resolve(e);
  return Text({
    wrap: "truncate-end",
    children: runs.map((run) =>
      Text({
        ...(run.paint !== "plain" && { color: palette[run.paint] }),
        bold: run.isBold === true,
        dimColor: run.isDim === true,
        children: run.text,
      }),
    ),
  });
}

/** A picture with rows of words beside it, or the words alone. */
function beside(
  $: EngineInterface,
  e: RenderInput,
  picture: Picture | undefined,
  lines: readonly (readonly Run[])[],
): RenderElement {
  const { Box, Text } = $.ui.resolve(e);
  const words = Box({ flexDirection: "column", children: lines.map((line) => row($, e, line)) });
  if (picture === undefined) return words;
  const drawn = picture.rows.map((cells) =>
    Text({ wrap: "truncate-end", children: cells.map(({ text, ...colors }) => Text({ ...colors, children: text })) }),
  );
  return Box({
    flexDirection: "row",
    alignItems: "center",
    gap: PICTURE_GAP,
    children: [Box({ flexDirection: "column", width: picture.columns, flexShrink: 0, children: drawn }), words],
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
    if ((await isOn($)) || wasOn) {
      await watch($);
      $.ui.invalidate("ui.render");
    }
    return result;
  });

  on("command.run", { command: "clear" }, async ($, e, next) => {
    if (await isOn($)) void refreshCounts($);
    return next(e);
  });

  on("session.measure", async ($, e, next) => {
    if ((await isOn($)) && (e.changed.includes("context") || e.changed.includes("rateLimits"))) {
      // What Claude Code says before the first answer may still be the point of another window.
      if (e.changed.includes("context")) compaction = undefined;
      $.ui.invalidate("ui.render");
    }
    return next(e);
  });

  on("config.set", async ($, e, next) => {
    const result = await next(e);
    if ((await isOn($)) && result.deny === undefined) {
      compaction = undefined;
      palette = await readPalette($);
      $.ui.invalidate("ui.render");
    }
    return result;
  });

  on("turn.start", async ($, e, next) => {
    if (e.agentId === undefined && (await isOn($))) {
      turnStartedAt = await $.clock.now();
      newIds = new Set();
    }
    return next(e);
  });

  on("classic.Stop", async ($, e, next) => {
    if ((await isOn($)) && e.agent_id === undefined && e.effort?.level !== turnEffort) {
      turnEffort = e.effort?.level;
      $.ui.invalidate("ui.render");
    }
    return next(e);
  });

  on("ui.render", { component: "StatusLine" }, async ($, e, next) => {
    if (!(await isOn($))) return next(e);
    const model = modelName(await $.session.model());
    const now = await $.clock.now();
    const limits = parseLimits((await $.session.usage()).rateLimits, now);
    const status = { model, effort: effortOf(header, model) ?? turnEffort, energy: await energyNow($), limits, board, isMarked: e.props.isWorking && !isShownRunning };
    return row($, e, statusRuns(status, e.props.columns, now));
  });

  on("ui.render", { component: "Welcome" }, async ($, e, next) => {
    // A copy of the header belongs to another session, or to a text without pictures.
    if (!(await isOn($)) || e.surface !== "terminal" || !e.props.isLive) return next(e);
    if (e.props.model !== header) {
      header = e.props.model;
      turnEffort = undefined;
      $.ui.invalidate("ui.render");
    }
    const lines = startLines(counts, cards.length);
    const words = Math.max(...lines.map((line) => line.reduce((width, run) => width + widthOf(run.text), 0)));
    const { columns, rows } = e.viewport ?? { columns: 0, rows: 0 };
    const picture = NEXUS_PICTURES.find(
      (each) => each.columns + PICTURE_GAP + words <= columns && each.rows.length + ROWS_BESIDE_START <= rows,
    );
    return beside($, e, picture, lines);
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
    const done = ended === undefined ? "" : ` · done ${clockText(new Date(ended))}`;
    const { Text } = $.ui.resolve(e);
    return Text({ dimColor: true, wrap: "truncate-end", children: `✻ Warped in ${durationText(e.props.durationMs)}${done}` });
  });

  // The footer is drawn anew when a turn or a draft begins or ends, and at no other key.
  on("ui.render", { component: "PromptHint" }, async ($, e, next) => {
    if (!(await isOn($))) return next(e);
    const isShown = e.props.hint.includes(RUNNING) && (e.viewport?.columns ?? 0) >= FOOTER_COLUMNS;
    if (e.props.isDraft !== hasDraft || isShown !== isShownRunning) {
      hasDraft = e.props.isDraft;
      isShownRunning = isShown;
      $.ui.invalidate("ui.render");
    }
    return next(e);
  });

  on("ui.render", { component: "BesidePrompt" }, async ($, e, next) => {
    if (!(await isOn($)) || e.surface !== "terminal" || inCorner.length === 0 || hasDraft) return next(e);
    const { Box, Text } = $.ui.resolve(e);
    const line = row($, e, [{ text: " ", paint: "plain" }, ...alertRuns(inCorner, e.props.floatColumns - 2), { text: " ", paint: "plain" }]);
    const text = Text({ backgroundColor: "userMessageBackground", children: line });
    // It floats over the last row of the chat and moves nothing.
    return Box({ position: "absolute", anchor: "above", right: 0, bottom: 0, children: text });
  });

  on("ui.render", { component: "AbovePrompt" }, async ($, e, next) => {
    if (!(await isOn($)) || e.surface !== "terminal" || e.props.hasSurvey) return next(e);
    hasCorner = e.viewport?.isFullscreen === true;
    const room = e.props.bodyColumns - ORB_COLUMNS - PICTURE_GAP;
    const isRead = readAt !== undefined;
    if (room < ORB_WORDS || e.props.maxRows < ORB_ROWS) return isRead ? row($, e, needsRow(cards, e.props.bodyColumns)) : next(e);
    const lines = isRead ? needsLines(cards, newIds, room, e.props.maxRows) : [];
    return beside($, e, orbPicture(await energyNow($), palette.isLight), lines);
  });
};
