// The Protoss screen: the hooks module of the nexus-protoss mod for Claude Code.
//
// It draws in the primary's window: the Nexus a chat starts with, the status line, the working
// word with the line that closes a turn, and above the prompt a psi orb beside the open cards. A
// card that opens is also said once in the corner above that, but never while the prompt holds typed text.
// nexus/docs/launcher.md owns what a person sees and how it is switched.
//
// The switch is the one of every tool: ../lib/nexus-protoss-home.ts says when the screen is
// on, and how the open cards are looked at. It is read once, when the module loads, and again
// only at /reload-plugins, which by itself keeps an unchanged module as it is. While the screen is
// off every hook hands on what it was given, no timer runs and no file is read again.
//
// This file is the only place the engine interface `$` is touched. What Claude Code says is read
// in nexus-protoss-claude.ts beside it, and every text, width and picture is decided in ../lib/,
// whose nexus-protoss-screen.ts says what keeps the tools that read this window unaffected. A
// drawing that fails is Claude Code's own.
import type { EngineInterface, Register, RenderElement, RenderInput } from "claude-code";
import { needsDrawing, PICTURE_GAP, startDrawing, type Drawing } from "../lib/nexus-protoss-drawings.ts";
import {
  ALERT_MS,
  CARDS_EVERY_MS,
  CardWatch,
  isScreenOn,
  LimitsWatch,
  readBoardKeys,
  readCounts,
  SCRIPT_TIMEOUT_MS,
  type Host,
} from "../lib/nexus-protoss-home.ts";
import { alertRuns, clockText, DARK, energyOf, statusRuns, type Card, type Counts, type Palette, type Run } from "../lib/nexus-protoss-screen.ts";
import { closesTurn, compactionPoint, durationText, effortOf, modelName, paletteFor, parseLimits, RUNNING, wordFor } from "./nexus-protoss-claude.ts";

/** The columns of an alert where there is no corner and it stands on the line by the prompt. */
const ALERT_BAR_COLUMNS = 60;
/** The columns the footer needs to say that a turn runs, behind the longest name of a permission mode. */
const FOOTER_COLUMNS = 50;

let activation: Promise<boolean> | undefined;
let palette: Palette = DARK;
let counts: Counts = {};
const watch = new CardWatch();
const limitsFile = new LimitsWatch();
let isReading = false;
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

/** What Claude Code does for the screen. The home is the checkout this mod is in, from <home>/.claude/skills/nexus-protoss. */
function hostOf($: EngineInterface): Host {
  const home = $.plugin.root.split("/").slice(0, -3).join("/");
  return {
    home,
    env: {
      FM_TASK_ID: () => $.env.get("FM_TASK_ID"),
      HOME: () => $.env.get("HOME"),
      XDG_CONFIG_HOME: () => $.env.get("XDG_CONFIG_HOME"),
      HERDR_CONFIG_PATH: () => $.env.get("HERDR_CONFIG_PATH"),
    },
    exists: (path) => $.fs.exists(path),
    read: async (path) => {
      try {
        return (await $.fs.exists(path)) ? await $.fs.read(path) : undefined;
      } catch {
        return undefined;
      }
    },
    changedAt: (path) => $.fs.stat(path).then((stat) => stat.mtimeMs, () => undefined),
    run: async (path, ...given) => {
      const run = await $.process.run([path, ...given], { cwd: home, env: { FM_HOME: home }, timeoutMs: SCRIPT_TIMEOUT_MS });
      if (run.exitCode !== 0) throw new Error(`${path} ended with ${run.exitCode}`);
      return run.stdout;
    },
    now: () => $.clock.now(),
  };
}

async function readPalette($: EngineInterface): Promise<Palette> {
  const theme = (await $.config.list()).find((row) => row.key === "theme")?.value;
  return paletteFor(theme, await $.env.get("COLORFGBG"));
}

async function readSwitch($: EngineInterface): Promise<boolean> {
  if (!(await isScreenOn(hostOf($)))) return false;
  palette = await readPalette($);
  return true;
}

function isOn($: EngineInterface): Promise<boolean> {
  activation ??= readSwitch($).catch(() => false);
  return activation;
}

/** Counts who is working, for the start of a chat. */
async function refreshCounts($: EngineInterface): Promise<void> {
  counts = await readCounts(hostOf($));
  $.ui.invalidate("ui.render");
}

/**
 * Says which cards opened, once, and waits with it while something is typed. The corner is drawn
 * here and not a toast, whose border the tools that read this window take for a second prompt.
 */
async function sayNewCards($: EngineInterface): Promise<void> {
  if (!watch.hasUnsaid || (await $.prompt.read()).text !== "") return;
  const opened = watch.takeUnsaid();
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
    const host = hostOf($);
    const isNew = await Promise.all([watch.refresh(host), limitsFile.refresh(host)]);
    if (isNew.includes(true)) $.ui.invalidate("ui.render");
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

/** Looks at the cards while the screen is on in a session that has one, and at nothing otherwise. */
async function start($: EngineInterface): Promise<void> {
  timer?.cancel();
  timer = undefined;
  if (!hasScreen || !(await isOn($))) return;
  board = await readBoardKeys(hostOf($), (await $.session.info()).platform === "macos").catch(() => undefined);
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

/** Rows of words, beside their picture if they have one. */
function drawingOf($: EngineInterface, e: RenderInput, { picture, lines }: Drawing): RenderElement {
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
    await start($);
    return next(e);
  });

  on("command.run", { command: "reload-plugins" }, async ($, e, next) => {
    const result = await next(e);
    const wasOn = await isOn($);
    activation = undefined;
    if ((await isOn($)) || wasOn) {
      await start($);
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
      watch.turnBegan();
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
    // Claude Code's own readings count, and the home's file stands in for one it does not have.
    const limits = { ...limitsFile.leftOf("claude", now), ...parseLimits((await $.session.usage()).rateLimits, now) };
    const status = { model, effort: effortOf(header, model) ?? turnEffort, energy: await energyNow($), limits, board, running: e.props.isWorking && !isShownRunning ? RUNNING : undefined };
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
    const { columns, rows } = e.viewport ?? { columns: 0, rows: 0 };
    return drawingOf($, e, startDrawing(counts, watch.cards?.length ?? 0, columns, rows));
  });

  on("ui.render", { component: "Spinner" }, async ($, e, next) => {
    // A message is a state that stands in for the word, such as compacting or retrying.
    if (!(await isOn($)) || e.surface !== "terminal" || e.props.message !== null) return next(e);
    return next({ ...e, props: { ...e.props, word: wordFor(e.props.word) } });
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
    const needs = { cards: watch.cards, newIds: watch.newIds, energy: await energyNow($), isLight: palette.isLight };
    const drawing = needsDrawing(needs, e.props.bodyColumns, e.props.maxRows);
    return drawing === undefined ? next(e) : drawingOf($, e, drawing);
  });
};
