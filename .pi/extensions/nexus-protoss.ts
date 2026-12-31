// The Protoss screen on Pi: the same pieces the nexus-protoss mod draws on Claude Code.
//
// In the primary's window it replaces the header a chat starts with, the footer and the working
// word, and puts a psi orb beside the open cards above the input. A card that opens is also said
// for some seconds at the right of the orb's first row, but never while the input holds typed text.
// nexus/docs/launcher.md owns what a person sees and how it is switched.
//
// This file only reads the session and hands rows to Pi. Every text, width, color and picture is
// decided in .agents/skills/nexus-protoss/lib/, whose nexus-protoss-home.ts says when the screen is
// on. The switch is read when a session starts and at /reload. While it is off nothing is drawn, no
// timer runs and no file is read again.
//
// Written against Pi 1.12.0. That version ends on a row wider than the window, so every row is cut
// by Pi's own measure too. The tools that type into this window know a running turn by RUNNING,
// which its own working row no longer says; the status line says it for as long as a run lasts.
import { execFile } from "node:child_process";
import { access, readFile, stat } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import type { ExtensionAPI, ExtensionContext, ExtensionUIContext, Theme } from "@earendil-works/pi-coding-agent";
import { parseColor, truncateToWidth, visibleWidth, type Component, type TUI } from "@earendil-works/pi-tui";
import { needsDrawing, PICTURE_GAP, startDrawing } from "../../.agents/skills/nexus-protoss/lib/nexus-protoss-drawings.ts";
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
} from "../../.agents/skills/nexus-protoss/lib/nexus-protoss-home.ts";
import {
  alertRuns,
  DARK,
  energyOf,
  LIGHT,
  statusRuns,
  workingWord,
  type Card,
  type Counts,
  type Palette,
} from "../../.agents/skills/nexus-protoss/lib/nexus-protoss-screen.ts";
import { drawingRows, rowText, type Styler } from "../../.agents/skills/nexus-protoss/lib/nexus-protoss-terminal.ts";

const WIDGET = "nexus-protoss";
/** The sign of a running turn on Pi, as bin/fm-composer-lib.sh looks for it in the last twelve rows. */
const RUNNING = "Working...";
/** The free context below which Pi compacts, where its settings name no other. */
const RESERVE_TOKENS = 16_384;
/** The plan behind a provider of Pi's, as the file of the limits names it. A provider paid by use has none. */
const PLANS: Readonly<Record<string, string>> = { "openai-codex": "codex", xai: "grok" };
/** The part of the window's rows the place above the input may take. */
const ROWS_SHARE = 4;
/** The columns of an alert, and the fewest it is put beside the orb with. */
const ALERT_COLUMNS = 60;
const LEAST_ALERT_COLUMNS = 24;

const runFile = promisify(execFile);

/** What Pi does for the screen. The home is the checkout this file is in. */
function hostOf(): Host {
  const home = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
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

const paletteOf = (theme: Theme): Palette => (theme.appearance === "light" ? LIGHT : DARK);

/** Pi's own coloring, which knows how many colors the terminal shows. */
const stylerOf = (theme: Theme): Styler => (text, { color, backgroundColor, isBold, isDim }) =>
  theme.style(text, {
    ...(color !== undefined && { fg: parseColor(color) }),
    ...(backgroundColor !== undefined && { bg: parseColor(backgroundColor) }),
    ...(isBold && { bold: true }),
    ...(isDim && { dim: true }),
  });

/** A component that draws these rows, none wider than the window. Pi skips the array it already has. */
function componentOf(rowsAt: (width: number) => readonly string[]): Component {
  let drawn: readonly string[] = [];
  return {
    render(width) {
      const rows = rowsAt(width).map((row) => truncateToWidth(row, width, ""));
      if (rows.length !== drawn.length || rows.some((row, y) => row !== drawn[y])) drawn = rows;
      return drawn;
    },
    invalidate() {},
  };
}

/** The energy left: how far the context is from the point where Pi compacts, or from the window's end if it never does. */
function energyNow(pi: ExtensionAPI, ctx: ExtensionContext): number {
  const usage = ctx.getContextUsage();
  if (usage === undefined) return 100;
  const { enabled = true, reserveTokens = RESERVE_TOKENS, modelOverrides = {} } = pi.getSettings().compaction ?? {};
  const own = ctx.model && modelOverrides[`${ctx.model.provider}/${ctx.model.id}`];
  const compactsAt = enabled ? Math.max(1, usage.contextWindow - (own?.reserveTokens ?? reserveTokens)) : usage.contextWindow;
  return energyOf({ tokens: usage.tokens ?? undefined, window: usage.contextWindow, compactsAt });
}

/** The screen of one session, from its start to its end. */
class Screen {
  private readonly watch = new CardWatch();
  private readonly limits = new LimitsWatch();
  private model = "";
  private plan: string | undefined;
  private effort: string | undefined;
  private energy = 100;
  private board: string | undefined;
  private isRunning = false;
  /** What the start of the chat says, read once: a change above the window would have Pi draw all of it again. */
  private start: { counts: Counts; cards: number } = { counts: {}, cards: 0 };
  /** The cards said now. */
  private alert: readonly Card[] = [];
  private alertTimer: NodeJS.Timeout | undefined;
  private timer: NodeJS.Timeout | undefined;
  private isReading = false;
  private isClosed = false;
  private tui: TUI | undefined;
  private readonly pi: ExtensionAPI;
  private readonly ui: ExtensionUIContext;
  private readonly host: Host;

  constructor(pi: ExtensionAPI, ui: ExtensionUIContext, host: Host) {
    this.pi = pi;
    this.ui = ui;
    this.host = host;
  }

  open(ctx: ExtensionContext): void {
    this.measure(ctx);
    this.ui.setHeader((tui, theme) =>
      componentOf((width) => drawingRows(startDrawing(this.start.counts, this.start.cards, width, tui.terminal.rows), paletteOf(theme), stylerOf(theme))),
    );
    this.ui.setWidget(WIDGET, (tui, theme) => {
      this.tui = tui;
      return componentOf((width) => this.needsRows(width, Math.floor(tui.terminal.rows / ROWS_SHARE), theme));
    });
    this.ui.setFooter((_tui, theme, data) => componentOf((width) => [this.statusRow(width, theme), ...statusesOf(data.getExtensionStatuses())]));
    this.timer = setInterval(() => void this.refresh(), CARDS_EVERY_MS);
    void this.readStart();
  }

  private async readStart(): Promise<void> {
    const [counts, board] = await Promise.all([readCounts(this.host), readBoardKeys(this.host, process.platform === "darwin"), this.refresh()]);
    this.board = board;
    this.start = { counts, cards: this.watch.cards?.length ?? 0 };
    this.redraw();
  }

  close(): void {
    this.isClosed = true;
    clearInterval(this.timer);
    clearTimeout(this.alertTimer);
  }

  /** Reads what the status line says of the session. */
  measure(ctx: ExtensionContext): void {
    this.model = ctx.model?.name || ctx.model?.id || "no model";
    this.plan = PLANS[ctx.model?.provider ?? ""];
    this.effort = ctx.model?.reasoning && ctx.thinkingLevel !== "off" ? ctx.thinkingLevel : undefined;
    this.energy = energyNow(this.pi, ctx);
    this.redraw();
  }

  /** A run lasts until Pi settles, over its retries, compactions and queued messages, and keeps one word. */
  runBegan(): void {
    if (this.isRunning) return;
    this.isRunning = true;
    this.watch.turnBegan();
    this.ui.setWorkingMessage(workingWord(String(Date.now())));
    this.redraw();
  }

  runEnded(): void {
    this.isRunning = false;
    this.redraw();
  }

  private redraw(): void {
    if (!this.isClosed) this.tui?.requestRender();
  }

  private async refresh(): Promise<void> {
    if (this.isReading) return;
    this.isReading = true;
    try {
      const isNew = await Promise.all([this.watch.refresh(this.host), this.limits.refresh(this.host)]);
      if (isNew.includes(true)) this.redraw();
      this.sayNewCards();
    } finally {
      this.isReading = false;
    }
  }

  /** Says which cards opened, once, and waits with it while something is typed. */
  private sayNewCards(): void {
    if (this.isClosed || !this.watch.hasUnsaid || this.ui.getEditorText() !== "") return;
    const opened = this.watch.takeUnsaid();
    if (opened.length === 0) return;
    this.alert = opened;
    clearTimeout(this.alertTimer);
    this.alertTimer = setTimeout(() => {
      this.alert = [];
      this.redraw();
    }, ALERT_MS);
    this.redraw();
  }

  private statusRow(width: number, theme: Theme): string {
    const { model, effort, energy, board } = this;
    const now = Date.now();
    const status = { model, effort, energy, limits: this.limits.leftOf(this.plan, now), board, running: this.isRunning ? RUNNING : undefined };
    return rowText(statusRuns(status, width, now), paletteOf(theme), stylerOf(theme));
  }

  private needsRows(width: number, rows: number, theme: Theme): readonly string[] {
    const [palette, style] = [paletteOf(theme), stylerOf(theme)];
    const { cards, newIds } = this.watch;
    const drawing = needsDrawing({ cards, newIds, energy: this.energy, isLight: palette.isLight }, width, rows);
    if (drawing === undefined) return [];
    const [first = "", ...rest] = drawingRows(drawing, palette, style);
    if (this.alert.length === 0 || this.ui.getEditorText() !== "") return [first, ...rest];
    // It stands in the free end of a row that is there anyway, and moves nothing.
    const free = Math.min(ALERT_COLUMNS, width - visibleWidth(first) - PICTURE_GAP);
    if (free < LEAST_ALERT_COLUMNS) return [rowText(alertRuns(this.alert, width), palette, style), ...rest];
    const said = rowText(alertRuns(this.alert, free), palette, style);
    const between = Math.max(PICTURE_GAP, width - visibleWidth(first) - visibleWidth(said));
    return [`${first}${" ".repeat(between)}${said}`, ...rest];
  }
}

/** What other extensions say in Pi's own footer, which this one stands in for: one row, as there. */
function statusesOf(statuses: ReadonlyMap<string, string>): string[] {
  const texts = [...statuses].sort(([one], [other]) => one.localeCompare(other)).map(([, text]) => text.replaceAll(/\s+/g, " ").trim());
  return texts.length === 0 ? [] : [texts.join(" ")];
}

export default function (pi: ExtensionAPI): void {
  let screen: Screen | undefined;
  /** Counts the sessions, so that a start that was overtaken while it read the switch draws nothing. */
  let session = 0;

  const end = (): void => {
    session += 1;
    screen?.close();
    screen = undefined;
  };

  pi.on("session_start", async (_event, ctx) => {
    end();
    if (ctx.mode !== "tui") return;
    const [own, ui, host] = [session, ctx.ui, hostOf()];
    if (!(await isScreenOn(host)) || own !== session) return;
    screen = new Screen(pi, ui, host);
    screen.open(ctx);
  });
  pi.on("session_shutdown", end);

  pi.on("agent_start", () => screen?.runBegan());
  pi.on("agent_settled", (_event, ctx) => {
    screen?.measure(ctx);
    screen?.runEnded();
  });
  const measure = (_event: unknown, ctx: ExtensionContext): void => screen?.measure(ctx);
  pi.on("turn_end", measure);
  pi.on("session_compact", measure);
  pi.on("session_tree", measure);
  pi.on("model_select", measure);
  pi.on("thinking_level_select", measure);
}
