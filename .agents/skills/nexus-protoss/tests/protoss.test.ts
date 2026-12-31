// The Protoss screen under `claude plugin test`: the hooks module in the engine's own host,
// over a mocked environment, clock, file system, process and drawing surface.
import type { On } from "claude-code";
import { describe, expect, mock, test, type Engine, type MockClock } from "claude-code/testing";
import { NEXUS_PICTURES, orbPicture, type Picture } from "../lib/nexus-protoss-pictures";
import {
  alertRuns,
  AT_PEACE,
  boardKeys,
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
  resetDay,
  RUNNING,
  startLines,
  statusRuns,
  widthOf,
  workingWord,
  type Run,
} from "../lib/nexus-protoss-screen";

const STOCK = "STOCK-DRAWING";
const SWITCH = "/config/nexus-theme";
const REGISTRY = "/data/secondmates.md";
const FOLDERS = ["/main/state/nexus-cards", "/mate/state/nexus-cards"];
const CARDS = "drive\tWhich shared drive?\nchat\tLeave the chat app out?\n";
const VIEWPORT = { columns: 120, rows: 34 } as const;
const START = { cwd: "/work", surface: "terminal" as const, isInteractive: true };
/** Noon in London on a Tuesday, and so many hours after it. */
const NOW = Date.UTC(2026, 0, 6, 12);
const HOUR_MS = 3_600_000;
const at = (hours: number) => new Date(NOW + hours * HOUR_MS).toISOString();
const clock = (hours: number) => new Date(NOW + hours * HOUR_MS).toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
const NAME = "◈ NEXUS  Opus 5.6";
const ENERGY = "   energy ▰▰▰▰▰▱▱▱▱▱ 50%";
const UP_TO_ENERGY = `${NAME}${ENERGY}`;
const WEEKLY = `${UP_TO_ENERGY}   weekly limit 62% left, resets Fri ${clock(72)}`;
const FULL_ROW = `${WEEKLY}   5 hour limit 80% left`;
const BOARD = "/config/nexus-board";
const HERDR = "/.config/herdr/config.toml";
const HERDR_SETTINGS = [
  "[keys]",
  'prefix = "ctrl+s"',
  "# >>> nexus board: added by nexus board settings --apply",
  "[[keys.command]]",
  'key = "prefix+a"',
  'command = "nexus-board.sh"',
  "# <<< nexus board",
  "",
].join("\n");
/** The same with a second key that needs no prefix. */
const WITH_KEY_ALONE = HERDR_SETTINGS.replace("# <<<", '[[keys.command]]\nkey = "alt+a"\n# <<<');

type World = {
  clock: MockClock;
  /** The home's files, by the path below it. */
  files: Map<string, string>;
  /** Every read, look, process, listing and redraw that reached the engine. */
  calls: string[];
  /** Each word the engine was handed to draw. */
  words: string[];
  working: { exitCode: number; stdout: string };
  /** What `nexus waiting list` prints, and when each watched path last changed. */
  waiting: { exitCode: number; stdout: string };
  times: Map<string, number>;
  /** What the prompt holds, what the corner said, and how full the chat is. */
  draft: string;
  toasts: string[];
  context: { tokens?: number; window: number };
  rateLimits: { kind: string; percentUsed: number; resetsAt?: string }[];
};

function world(on: On, files: Record<string, string>, env: Record<string, string> = { CLAUDE_AUTOCOMPACT_PCT_OVERRIDE: "60" }, theme = "dark"): World {
  const made: World = {
    clock: mock.clock(on, { now: NOW }),
    files: new Map(Object.entries(files)),
    calls: [],
    words: [],
    working: { exitCode: 0, stdout: "archons 6\nprobes 4\nobservers 1\n" },
    waiting: { exitCode: 0, stdout: "" },
    times: new Map(FOLDERS.map((path) => [path, 1])),
    draft: "",
    toasts: [],
    context: { tokens: 294_000, window: 1_000_000 },
    rateLimits: [
      { kind: "five_hour", percentUsed: 20.4, resetsAt: at(4) },
      { kind: "seven_day", percentUsed: 38, resetsAt: at(72) },
      { kind: "spend_limit", percentUsed: 90 },
    ],
  };
  mock.env(on, env);
  // The home is the checkout the mod is in, wherever the tests run.
  const below = (path: string) => [...made.files.keys()].find((name) => path.endsWith(name));
  on("fs.exists", async (_$, e) => {
    made.calls.push("exists");
    return { value: below(e.path) !== undefined };
  });
  on("fs.read", async (_$, e) => {
    made.calls.push("read");
    const name = below(e.path);
    return name === undefined ? { deny: `ENOENT: ${e.path}` } : { value: made.files.get(name) ?? "" };
  });
  on("fs.stat", async (_$, e) => {
    made.calls.push("stat");
    const mtimeMs = made.times.get(e.path);
    return mtimeMs === undefined ? { deny: `ENOENT: ${e.path}` } : { value: { kind: "dir" as const, size: 0, mtimeMs, isLink: false } };
  });
  on("process.run", async (_$, e) => {
    const [script = "", command = ""] = e.argv;
    made.calls.push(`run ${script.split("/").pop()} ${command}`.trimEnd());
    let answer = made.working;
    if (command === "watched") answer = { exitCode: 0, stdout: [REGISTRY, ...FOLDERS, ""].join("\n") };
    if (command === "list") answer = made.waiting;
    return { value: { ...answer, stderr: "", isStdoutTruncated: false, isStderrTruncated: false } };
  });
  on("prompt.read", async () => ({ value: { text: made.draft, cursor: made.draft.length } }));
  on("ui.toast", async (_$, e) => {
    made.toasts.push(String(e.text));
    return { value: undefined };
  });
  on("config.list", async () => {
    made.calls.push("list");
    return {
      value: [
        {
          key: "theme",
          label: "Theme",
          kind: "choice" as const,
          value: theme as never,
          options: ["auto", "dark", "light"],
          provider: { plugin: "engine", tier: "core" as const },
          isLocked: false,
        },
      ],
    };
  });
  on("ui.invalidate", async () => {
    made.calls.push("redraw");
    return { value: undefined };
  });
  on("session.start", async (_$, e) => ({ cwd: e.cwd }));
  on("command.run", async () => ({ text: "Reloaded" }));
  on("turn.start", async (_$, e) => ({ turnId: e.turnId }));
  on("classic.Stop", async () => ({}));
  on("session.measure", async (_$, e) => ({ changed: e.changed }));
  on("session.info", async () => ({ value: { platform: "macos" } as never }));
  on("session.model", async () => ({ value: "claude-opus-5-6" }));
  on("session.usage", async (_$, e) => {
    if (e.breakdown !== undefined) made.calls.push("breakdown");
    const breakdown = { autoCompactThreshold: made.context.window - 33_000, rawMaxTokens: made.context.window };
    return { value: { startedAt: 0, context: { ...made.context, breakdown: breakdown as never }, rateLimits: made.rateLimits } };
  });
  on("ui.render", async (_$, e) => {
    if (e.component === "Spinner" || e.component === "TurnDuration") made.words.push(e.props.word);
    return { type: "Text", props: {}, children: [STOCK] };
  });
  return made;
}

const statusLine = (columns = 116, isWorking = false) => ({
  surface: "terminal" as const,
  component: "StatusLine" as const,
  requestId: "site:status-line",
  viewport: VIEWPORT,
  props: { text: "Opus 5.6 | ctx: 28% used", isManaged: false, isWorking, maxRows: 5, columns },
});
const spinner = (word = "Whisking", message: string | null = null) => ({
  surface: "terminal" as const,
  component: "Spinner" as const,
  requestId: "spinner",
  viewport: VIEWPORT,
  props: { word, message, suffix: "…", mode: "thinking" as const },
});
const closingLine = (more: Record<string, unknown> = {}, requestId = "line") => ({
  surface: "terminal" as const,
  component: "TurnDuration" as const,
  requestId,
  viewport: VIEWPORT,
  props: { word: "Baked", durationMs: 4676, isExpanded: false, ...more },
});
const abovePrompt = (more: Record<string, unknown> = {}) => ({
  surface: "terminal" as const,
  component: "AbovePrompt" as const,
  requestId: "above-prompt",
  viewport: VIEWPORT,
  props: {
    hasSurvey: false,
    isCollapsed: false,
    isWorking: false,
    maxRows: 9,
    bodyColumns: 115,
    scroll: { offset: 0, bodyRows: 8 },
    view: { isScrolledBack: false },
    ...more,
  },
});

const welcome = (columns = 120, rows = 60, more: Record<string, unknown> = {}) => ({
  surface: "terminal" as const,
  component: "Welcome" as const,
  requestId: "site:welcome",
  viewport: { columns, rows },
  props: { version: "2.1.358", model: "Opus 5.6", plan: "", cwd: "/work", agent: null, isLive: true, ...more },
});
const besidePrompt = {
  surface: "terminal" as const,
  component: "BesidePrompt" as const,
  requestId: "site:beside-prompt",
  viewport: VIEWPORT,
  props: { maxColumns: 40, floatRows: 8, floatColumns: 40, isWorking: false, view: { isScrolledBack: false } },
};
const promptHint = (isDraft: boolean, columns = 120) => ({
  surface: "terminal" as const,
  component: "PromptHint" as const,
  requestId: "prompt-hint",
  viewport: { ...VIEWPORT, columns },
  props: { isDraft, isWorking: true, hint: isDraft ? "(shift+tab to cycle)" : `(shift+tab to cycle) · ${RUNNING}` },
});

/** The words of a drawing, in order. */
function textOf(tree: unknown): string {
  if (typeof tree === "string") return tree;
  if (Array.isArray(tree)) return tree.map(textOf).join("");
  if (tree === null || typeof tree !== "object") return "";
  const node = tree as { children?: unknown; props?: { children?: unknown } };
  return textOf(node.children ?? node.props?.children);
}

async function drawAll($: Engine): Promise<string[]> {
  const trees = [
    await $.ui.render(statusLine()),
    await $.ui.render(spinner()),
    await $.ui.render(closingLine()),
    await $.ui.render(abovePrompt()),
    await $.ui.render(welcome()),
    await $.ui.render(promptHint(true)),
    await $.ui.render(besidePrompt),
  ];
  return trees.map(textOf);
}

const ON = { [SWITCH]: "protoss\n" };
const ALL_STOCK = Array.from({ length: 7 }, () => STOCK);
/** The top of the psi orb. */
const ORB = /⢀⣴⠞⠛⠛⠳⣦⡀/;

describe("the switch", () => {
  const OFF: [string, Record<string, string>, Record<string, string>][] = [
    ["without the file", {}, {}],
    ["with another word in it", { [SWITCH]: "zerg\n" }, {}],
    ["in a second mate's home", { ...ON, "/.fm-secondmate-home": "bugs\n" }, {}],
    ["in a worker's session", ON, { FM_TASK_ID: "job", FM_HOME: "/home" }],
  ];
  for (const [name, files, env] of OFF) {
    test(`is a complete no-op ${name}`, async ($, on) => {
      const { clock, calls, words } = world(on, files, env);
      await $.session.start(START);
      expect(await drawAll($)).toEqual(ALL_STOCK);
      expect(words).toEqual(["Whisking", "Baked"]);
      const atStart = calls.length;
      await $.turn.start({ text: "hi", turnId: "t" });
      await clock.advance(120_000);
      expect(await drawAll($)).toEqual(ALL_STOCK);
      expect(calls.slice(atStart)).toEqual([]);
      expect(calls.filter((call) => call !== "exists" && call !== "read")).toEqual([]);
    });
  }

  test("is read again at /reload-plugins, and only the timers of a screen that is on run", async ($, on) => {
    const { clock, files, calls } = world(on, {});
    const reload = () =>
      $.command.run({
        command: "reload-plugins",
        args: "",
        origin: { kind: "composer" as const },
        presentation: { isFullscreen: false, columns: 80 },
      });
    await $.session.start(START);
    files.set(SWITCH, "protoss\n");
    expect(textOf(await $.ui.render(statusLine()))).toBe(STOCK);
    expect((await reload()).text).toBe("Reloaded");
    expect(textOf(await $.ui.render(statusLine()))).toBe(FULL_ROW);
    files.delete(SWITCH);
    await reload();
    expect(await drawAll($)).toEqual(ALL_STOCK);
    const whenOff = calls.length;
    await clock.advance(120_000);
    expect(calls.slice(whenOff)).toEqual([]);
  });

  test("starts no timer in a session without a screen of its own", async ($, on) => {
    const { clock, calls } = world(on, ON);
    await $.session.start({ ...START, isInteractive: false });
    await clock.advance(120_000);
    expect(calls).toEqual([]);
  });
});

describe("the status line", () => {
  test("shows the name, the model, the energy and what is left of the limits", async ($, on) => {
    world(on, ON);
    await $.session.start(START);
    expect(textOf(await $.ui.render(statusLine()))).toBe(FULL_ROW);
  });

  test("has no limit without a reading, and none whose reset has passed", async ($, on) => {
    const made = world(on, ON);
    const line = async () => textOf(await $.ui.render(statusLine()));
    await made.clock.advance(5 * HOUR_MS);
    expect(await line()).toBe(WEEKLY);
    made.rateLimits = [];
    expect(await line()).toBe(UP_TO_ENERGY);
  });

  test("measures the energy to the point the chat compacts at, asked once for an answer, a model and a window", async ($, on) => {
    const made = world(on, ON);
    const energy = async () => /(\d+)%/.exec(textOf(await $.ui.render(statusLine())))?.[1];
    delete made.context.tokens;
    expect(await energy()).toBe("100");
    made.context.tokens = 588_000;
    expect(await energy()).toBe("0");
    expect(made.calls.filter((call) => call === "breakdown").length).toBe(1);
    made.context.window = 200_000;
    made.context.tokens = 54_000;
    expect(await energy()).toBe("50");
    expect(made.calls.filter((call) => call === "breakdown").length).toBe(2);
    await $.session.measure({ changed: ["context"] } as never);
    expect(await energy()).toBe("50");
    expect(await energy()).toBe("50");
    expect(made.calls.filter((call) => call === "breakdown").length).toBe(3);
  });

  test("names the board between two eyes, with its keys, while it is switched on and herdr has them", async ($, on) => {
    const { files } = world(on, { ...ON, [HERDR]: HERDR_SETTINGS }, { HOME: "/home/nexus", CLAUDE_AUTOCOMPACT_PCT_OVERRIDE: "60" });
    const reload = { command: "reload-plugins", args: "", origin: { kind: "composer" as const }, presentation: { isFullscreen: false, columns: 80 } };
    const line = async () => textOf(await $.ui.render(statusLine(180)));
    await $.session.start(START);
    expect(await line()).toBe(FULL_ROW);
    files.set(BOARD, "");
    await $.command.run(reload);
    expect(await line()).toBe(FULL_ROW.replace(NAME, `${NAME}   ◉ OBSERVATORY  ctrl+s a ◉`));
    files.set(HERDR, WITH_KEY_ALONE);
    await $.command.run(reload);
    expect(await line()).toContain("   ◉ OBSERVATORY  opt + a ◉   ");
    files.delete(HERDR);
    await $.command.run(reload);
    expect(await line()).toBe(FULL_ROW);
  });

  test("says the effort after the model as the header has it, dim, and follows it", async ($, on) => {
    const { calls } = world(on, ON);
    await $.session.start(START);
    const line = async () => textOf(await $.ui.render(statusLine(180)));
    const redraws = () => calls.filter((call) => call === "redraw").length;
    expect(await line()).toBe(FULL_ROW);
    const before = redraws();
    await $.ui.render(welcome(120, 60, { model: "Opus 5.6 with xhigh effort" }));
    await $.ui.render(welcome(120, 60, { model: "Opus 5.6 with xhigh effort" }));
    expect(redraws()).toBe(before + 1);
    expect(await line()).toBe(FULL_ROW.replace(NAME, `${NAME} xhigh`));
    await $.ui.render(welcome(120, 60, { model: "Opus 5.6 with low effort" }));
    await $.ui.render(welcome(120, 60, { model: "Opus 5.6 with max effort", isLive: false }));
    expect(await line()).toBe(FULL_ROW.replace(NAME, `${NAME} low`));
    // The header names no effort that nobody set. The turns run at the model's own.
    await $.ui.render(welcome());
    expect(await line()).toBe(FULL_ROW);
    await $.classic.Stop({ stop_hook_active: false, effort: { level: "medium" } });
    expect(await line()).toBe(FULL_ROW.replace(NAME, `${NAME} medium`));
  });

  test("says that a turn runs where the footer does not: behind a draft, and in a narrow window", async ($, on) => {
    world(on, ON);
    await $.session.start(START);
    const line = async (isWorking: boolean) => textOf(await $.ui.render(statusLine(180, isWorking)));
    await $.ui.render(promptHint(false));
    expect(await line(true)).toBe(FULL_ROW);
    await $.ui.render(promptHint(true));
    expect(await line(true)).toBe(`${FULL_ROW}   ${RUNNING}`);
    expect(await line(false)).toBe(FULL_ROW);
    await $.ui.render(promptHint(false, 40));
    expect(await line(true)).toBe(`${FULL_ROW}   ${RUNNING}`);
  });

  test("takes the colors of the ground", async ($, on) => {
    world(on, ON, undefined, "light");
    expect(JSON.stringify(await $.ui.render(statusLine()))).toContain(paletteFor("light", undefined).gold);
  });
});

describe("the working words", () => {
  test("replace the sampled word and nothing else on the line", async ($, on) => {
    const { words } = world(on, ON);
    await $.ui.render(spinner());
    await $.ui.render(spinner());
    await $.ui.render(spinner("Whisking", "Compacting conversation"));
    expect(words).toEqual([workingWord("Whisking"), workingWord("Whisking"), "Whisking"]);
  });

  test("close the turn with its length and the time it ended", async ($, on) => {
    const { clock } = world(on, ON);
    await $.turn.start({ text: "hi", turnId: "t" });
    await clock.advance(4_700);
    expect(textOf(await $.ui.render(closingLine()))).toMatch(/^✻ Warped in 4s · done \d+:\d\d [AP]M$/);
    expect(textOf(await $.ui.render(closingLine({ durationMs: 64_000 }, "restored")))).toBe("✻ Warped in 1m 4s");
  });

  test("leave a line that waits, and the full transcript's, to the engine", async ($, on) => {
    const { words } = world(on, ON);
    expect(textOf(await $.ui.render(closingLine({ waitingFor: { agents: [], workflows: 1 } })))).toBe(STOCK);
    expect(textOf(await $.ui.render(closingLine({ isExpanded: true })))).toBe(STOCK);
    expect(words).toEqual(["Baked", "Warped"]);
  });
});

describe("the open cards", () => {
  test("stand beside the psi orb, newest first, and one line says when nothing is open", async ($, on) => {
    const made = world(on, ON);
    const drawn = async (more: Record<string, unknown> = {}) => textOf(await $.ui.render(abovePrompt(more)));
    await $.session.start(START);
    await made.clock.advance(3_000);
    expect(await drawn()).toMatch(ORB);
    expect(await drawn()).toContain(`⠟⠁${AT_PEACE}${STOCK}`);
    expect(needsLines([], new Set(), 80, 9)).toEqual([[{ text: AT_PEACE, paint: "blue" }]]);
    expect(await drawn({ bodyColumns: 39 })).toBe(`${AT_PEACE}${STOCK}`);
    made.waiting.stdout = CARDS;
    made.times.set(FOLDERS[1] ?? "", 2);
    await made.clock.advance(3_000);
    expect(await drawn()).toMatch(ORB);
    expect(await drawn()).toContain("needs you 2new Leave the chat app out? · new Which shared drive?");
    made.waiting.stdout = "";
    made.times.set(FOLDERS[0] ?? "", 2);
    await made.clock.advance(3_000);
    expect(await drawn()).toContain(`⠟⠁${AT_PEACE}${STOCK}`);
  });

  test("are not said to be none before they could be read", async ($, on) => {
    const made = world(on, ON);
    made.waiting = { exitCode: 1, stdout: "" };
    await $.session.start(START);
    await made.clock.advance(3_000);
    expect(textOf(await $.ui.render(abovePrompt()))).toContain(`⡴⠟⠁${STOCK}`);
    expect(textOf(await $.ui.render(abovePrompt({ bodyColumns: 39 })))).toBe(STOCK);
  });

  test("are read again only when a folder or the registry changed", async ($, on) => {
    const { clock, calls, times } = world(on, ON);
    const reads = () => calls.filter((call) => call.startsWith("run nexus-waiting.sh")).length;
    await $.session.start(START);
    await clock.advance(24_000);
    expect(reads()).toBe(2);
    times.set(REGISTRY, 1);
    await clock.advance(6_000);
    expect(reads()).toBe(4);
  });

  test("stay when they cannot be read, and are asked for again half a minute later", async ($, on) => {
    const made = world(on, ON);
    made.waiting.stdout = CARDS;
    await $.session.start(START);
    await made.clock.advance(3_000);
    made.waiting = { exitCode: 1, stdout: "" };
    made.times.set(FOLDERS[0] ?? "", 2);
    await made.clock.advance(3_000);
    const failed = made.calls.filter((call) => call === "run nexus-waiting.sh list").length;
    await made.clock.advance(27_000);
    expect(made.calls.filter((call) => call === "run nexus-waiting.sh list").length).toBe(failed);
    expect(textOf(await $.ui.render(abovePrompt()))).toContain("needs you 2");
    made.waiting = { exitCode: 0, stdout: "drive\tWhich shared drive?\n" };
    await made.clock.advance(6_000);
    expect(textOf(await $.ui.render(abovePrompt()))).toContain("needs you 1");
  });

  /** A session with one card, how its cards change, and what the corner says. */
  async function withOneCard($: Engine, on: On) {
    const made = world(on, ON);
    const wait = (ms: number) => made.clock.advance(ms);
    const change = async (list: string) => {
      made.waiting.stdout = list;
      made.times.set(FOLDERS[0] ?? "", (made.times.get(FOLDERS[0] ?? "") ?? 0) + 1);
      await wait(3_000);
    };
    const corner = async () => textOf(await $.ui.render(besidePrompt)).replace(STOCK, "").trim();
    const draw = (isFullscreen: boolean) => $.ui.render({ ...abovePrompt(), viewport: { ...VIEWPORT, isFullscreen } });
    made.waiting.stdout = "drive\tWhich shared drive?\n";
    await $.session.start(START);
    await draw(true);
    await wait(6_000);
    return { made, wait, change, corner, draw };
  }

  test("are said in the corner once each as they open, for some seconds", async ($, on) => {
    const { made, wait, change, corner } = await withOneCard($, on);
    expect(await corner()).toBe("");
    await change(CARDS);
    expect(await corner()).toBe("needs you  Leave the chat app out?");
    await wait(9_000);
    expect(await corner()).toBe("");
    // A new title is no new card, and one key in two homes is two cards.
    await change("drive\tWhich drive, then?\n");
    expect(await corner()).toBe("");
    await change("drive\tWhich drive, then?\ndrive\tWhich drive letter?\nlogin\tWhich login?\n");
    expect(await corner()).toBe("needs you  Which login? · +1 more");
    expect(made.toasts).toEqual([]);
  });

  test("are never said over typed text, and no more once they are closed", async ($, on) => {
    const { made, wait, change, corner } = await withOneCard($, on);
    made.draft = "half a sentence";
    await change(CARDS);
    await wait(30_000);
    expect(await corner()).toBe("");
    made.draft = "";
    await wait(3_000);
    expect(await corner()).toBe("needs you  Leave the chat app out?");
    await $.ui.render(promptHint(true));
    expect(await corner()).toBe("");
    await $.ui.render(promptHint(false));
    await wait(9_000);
    made.draft = "typing";
    await change(`${CARDS}pdf\tAs a PDF?\n`);
    await change(CARDS);
    made.draft = "";
    await wait(6_000);
    expect(await corner()).toBe("");
  });

  test("are said on the line by the prompt in a window without a corner", async ($, on) => {
    const { made, change, corner, draw } = await withOneCard($, on);
    await draw(false);
    await change(CARDS);
    expect(made.toasts).toEqual(["needs you  Leave the chat app out?"]);
    expect(await corner()).toBe("");
  });

  test("lose the mark of a new one when the next turn begins", async ($, on) => {
    const made = world(on, ON);
    await $.session.start(START);
    await made.clock.advance(3_000);
    made.waiting.stdout = CARDS;
    made.times.set(FOLDERS[0] ?? "", 2);
    await made.clock.advance(3_000);
    expect(textOf(await $.ui.render(abovePrompt()))).toContain("new Leave");
    await $.turn.start({ text: "hi", turnId: "t" });
    expect(textOf(await $.ui.render(abovePrompt()))).toContain("needs you 2Leave the chat app out? · Which shared drive?");
  });

  test("fold to one row where the orb has no room, and stay while a turn runs, behind a draft too", async ($, on) => {
    const { clock, waiting } = world(on, ON);
    waiting.stdout = CARDS;
    await $.session.start(START);
    await clock.advance(3_000);
    const ROW = `needs you 2   Leave the chat app out? · Which shared drive?${STOCK}`;
    const drawn = async (more: Record<string, unknown>) => textOf(await $.ui.render(abovePrompt(more)));
    expect(await drawn({ maxRows: 3 })).toBe(ROW);
    expect(await drawn({ bodyColumns: 39 })).toBe(`needs you 2   Leave the chat⋯ · +1 more${STOCK}`);
    expect(await drawn({ isWorking: true })).toMatch(ORB);
    await $.ui.render(promptHint(true));
    expect(await drawn({ isWorking: true })).toMatch(ORB);
  });

  test("give the place to a survey", async ($, on) => {
    const { clock, waiting } = world(on, ON);
    waiting.stdout = CARDS;
    await $.session.start(START);
    await clock.advance(3_000);
    expect(textOf(await $.ui.render(abovePrompt({ hasSurvey: true })))).toBe(STOCK);
  });
});

describe("the start of a chat", () => {
  test("shows the largest Nexus the window has room for, and the words alone in a narrow one", async ($, on) => {
    const { clock, waiting } = world(on, ON);
    waiting.stdout = CARDS;
    await $.session.start(START);
    await clock.advance(3_000);
    const WORDS = ["N E X U S", "En taro Adun, Hierarch.", "6 archons, 4 probes and 1 observer on duty", "2 things need you"].join("");
    const cellsOf = (picture: Picture) => picture.rows.flat().map((cells) => cells.text).join("");
    const [large, middle, small] = NEXUS_PICTURES.map(cellsOf);
    const drawn = async (columns: number, rows: number) => textOf(await $.ui.render(welcome(columns, rows)));
    expect(await drawn(176, 59)).toBe(`${large}${WORDS}`);
    expect(await drawn(176, 30)).toBe(`${middle}${WORDS}`);
    expect(await drawn(64, 59)).toBe(`${small}${WORDS}`);
    expect(await drawn(56, 59)).toBe(WORDS);
    expect(await drawn(176, 20)).toBe(WORDS);
  });

  test("counts who is on duty at the start and at /clear, and leaves out what cannot be read", async ($, on) => {
    const { clock, calls, working } = world(on, ON);
    const duty = async () => /\d.* on duty/.exec(textOf(await $.ui.render(welcome(56))))?.[0];
    const clear = { command: "clear", args: "", origin: { kind: "composer" as const }, presentation: { isFullscreen: false, columns: 80 } };
    await $.session.start(START);
    await clock.advance(120_000);
    expect(calls.filter((call) => call === "run nexus-working.sh").length).toBe(1);
    working.stdout = "archons 1\nprobes -\nobservers 0\n";
    await $.command.run(clear);
    await clock.advance(1);
    expect(await duty()).toBe("1 archon on duty");
    working.exitCode = 1;
    await $.command.run(clear);
    await clock.advance(1);
    expect(await duty()).toBe(undefined);
  });

  test("leaves a copy of the header to the engine", async ($, on) => {
    world(on, ON);
    expect(textOf(await $.ui.render(welcome(120, 60, { isLive: false })))).toBe(STOCK);
  });

  test("leaves out who is not there", () => {
    const text = (counts: Parameters<typeof startLines>[0], cards: number) =>
      startLines(counts, cards).slice(2).map((line) => line.map((run) => run.text).join(""));
    expect(text({}, 0)).toEqual([]);
    expect(text({ archons: 0, probes: 2 }, 1)).toEqual(["2 probes on duty", "1 thing needs you"]);
  });
});

describe("the pictures", () => {
  const allColors = (picture: Picture) => new Set(picture.rows.flat().flatMap((cells) => [cells.color, cells.backgroundColor]));

  test("are as wide in every row as they say", () => {
    for (const picture of [...NEXUS_PICTURES, orbPicture(50, false)]) {
      for (const row of picture.rows) expect(row.map((cells) => cells.text).join("").length).toBe(picture.columns);
    }
  });

  test("the orb fills from below, keeps its figure faint where it is empty, and is red while the energy is low", () => {
    const RIM = "#5fafff";
    const [CURRENT, CORE, EMPTY, LOW] = ["#89c5ff", "#d2ecff", "#2f3f5c", ["#c84a35", "#ff8a6b"]] as const;
    /** How many cells of the orb have one of these colors. */
    const cellsOf = (energy: number, ...wanted: readonly string[]) =>
      orbPicture(energy, false).rows.flat().reduce((sum, { text, color }) => sum + (color !== undefined && wanted.includes(color) ? text.length : 0), 0);
    const energies = [100, 90, 50, 20, 19, 0];
    const counts = (...wanted: readonly string[]) => energies.map((energy) => cellsOf(energy, ...wanted));
    expect(counts(RIM, CURRENT, CORE, EMPTY, ...LOW)).toEqual([32, 32, 32, 32, 32, 32]);
    expect(counts(EMPTY)).toEqual([0, 4, 16, 24, 24, 24]);
    expect(counts(CORE)).toEqual([4, 4, 2, 0, 0, 0]);
    expect(counts(...LOW)).toEqual([0, 0, 0, 0, 8, 8]);
    expect(allColors(orbPicture(50, true)).has(EMPTY)).toBe(false);
  });
});

describe("the texts", () => {
  const text = (runs: readonly Run[]) => runs.map((run) => run.text).join("");
  const limits = { weekly: { left: 62, resetsAt: NOW + 72 * HOUR_MS }, fiveHour: { left: 80 } };
  const session = { model: "Opus 5.6", effort: "xhigh", energy: 50, limits, board: "ctrl+b a" };

  test("a narrow status line loses the five hour limit, the time of the reset, the effort, the day, the weekly limit, the bar, the energy, the board, and never its width", () => {
    const BOARD_NAME = "   ◉ OBSERVATORY  ctrl+b a ◉";
    const seen: string[] = [];
    for (let columns = 180; columns >= 18; columns -= 1) {
      const line = text(statusRuns(session, columns, NOW));
      expect(widthOf(line) <= columns).toBe(true);
      if (seen[seen.length - 1] !== line) seen.push(line);
    }
    expect(seen).toEqual([
      ...[
        ` xhigh${BOARD_NAME}${ENERGY}   weekly limit 62% left, resets Fri ${clock(72)}   5 hour limit 80% left`,
        ` xhigh${BOARD_NAME}${ENERGY}   weekly limit 62% left, resets Fri ${clock(72)}`,
        ` xhigh${BOARD_NAME}${ENERGY}   weekly limit 62% left, resets Fri`,
        `${BOARD_NAME}${ENERGY}   weekly limit 62% left, resets Fri`,
        `${BOARD_NAME}${ENERGY}   weekly limit 62% left`,
        `${BOARD_NAME}${ENERGY}`,
        `${BOARD_NAME}   energy 50%`,
      ].map((rest) => `${NAME}${rest}`),
      `${NAME}${BOARD_NAME}`,
      "◈ NEXUS  Opus 5.6",
    ]);
  });

  test("the sign of a running turn outlasts every other part of a narrow line", () => {
    for (let columns = 200; columns >= RUNNING.length; columns -= 1) {
      const line = text(statusRuns({ ...session, isMarked: true }, columns, NOW));
      expect(line).toContain(RUNNING);
      expect(widthOf(line) <= columns).toBe(true);
    }
    expect(text(statusRuns({ ...session, isMarked: true }, 40, NOW))).toBe(`${NAME}   ${RUNNING}`);
  });

  test("energy and limits warn under 20 percent", () => {
    const paints = (left: number) =>
      statusRuns({ ...session, energy: left, limits: { weekly: { left }, fiveHour: { left } } }, 180, NOW)
        .filter((run) => /[▰%]/.test(run.text))
        .map((run) => run.paint);
    expect(paints(20)).toEqual(["blue", "gold", "gold", "gold"]);
    expect(paints(19)).toEqual(["red", "red", "red", "red"]);
  });

  test("a limit is what is left of it, and its reset a time, with the weekday when that is more than a day away", () => {
    const reading = (percentUsed: number, resetsAt?: string) => parseLimits([{ kind: "seven_day", percentUsed, ...(resetsAt && { resetsAt }) }], NOW);
    expect(reading(37.6)).toEqual({ weekly: { left: 62 } });
    expect(reading(120, at(1))).toEqual({ weekly: { left: 0, resetsAt: NOW + HOUR_MS } });
    expect(reading(50, "soon")).toEqual({ weekly: { left: 50 } });
    expect(reading(50, at(0))).toEqual({});
    expect([resetDay(NOW + 72 * HOUR_MS, NOW), resetDay(NOW + 24 * HOUR_MS, NOW)]).toEqual(["Fri", undefined]);
    const soon = { ...session, limits: { weekly: { left: 62, resetsAt: NOW + 4 * HOUR_MS } }, board: undefined, effort: undefined };
    expect(text(statusRuns(soon, 110, NOW))).toBe(`${UP_TO_ENERGY}   weekly limit 62% left, resets ${clock(4)}`);
  });

  test("energy ends where the chat compacts: the override's share of the window less its reserve, or the engine's own point", () => {
    expect(compactionPoint(967_000, 1_000_000, "60")).toBe(588_000);
    expect(compactionPoint(167_000, 200_000, "60")).toBe(108_000);
    expect(compactionPoint(967_000, 1_000_000, "100")).toBe(967_000);
    for (const other of [undefined, "", "0", "-5", "120", "half"]) expect(compactionPoint(967_000, 1_000_000, other)).toBe(967_000);
    expect(energyOf({ window: 200_000 })).toBe(100);
    expect(energyOf({ tokens: 150_000, window: 200_000 })).toBe(25);
    expect(energyOf({ tokens: 120_000, window: 200_000, compactsAt: 108_000 })).toBe(0);
  });

  const cardsOf = (...titles: string[]) => titles.map((title, index) => ({ id: `card ${index}`, title }));

  test("the one row shows whole titles, then how many more there are, in the width", () => {
    const cards = cardsOf("Drive sync tonight", "3 PRs to review", "a third thing");
    expect(text(needsRow(cards, 80))).toBe("needs you 3   Drive sync tonight · 3 PRs to review · a third thing");
    expect(text(needsRow(cards, 61))).toBe("needs you 3   Drive sync tonight · 3 PRs to review · +1 more");
    expect(text(needsRow(cards, 45))).toBe("needs you 3   Drive sync tonight · +2 more");
    expect(text(needsRow(cards, 35))).toBe("needs you 3   Drive sync⋯ · +2 more");
    expect(text(needsRow(cards, 20))).toBe("needs you 3");
  });

  test("the list takes five rows at most and says how many more there are", () => {
    const lines = (count: number, columns: number, rows = 9) =>
      needsLines(cardsOf(...Array.from({ length: count }, (_, index) => `a question ${index + 1}`)), new Set(), columns, rows).map(text);
    expect(lines(3, 30)).toEqual(["needs you 3", "a question 1 · a question 2", "a question 3"]);
    expect(lines(4, 14)).toEqual(["needs you 4", "a question 1", "a question 2", "a question 3", "a question 4"]);
    expect(lines(6, 14)).toEqual(["needs you 6", "a question 1", "a question 2", "a question 3", "+3 more"]);
    expect(lines(9, 30).at(-1)).toBe("a question 7 · +2 more");
    expect(lines(6, 14, 4)).toEqual(["needs you 6", "a question 1", "a question 2", "+4 more"]);
  });

  test("no row is wider than its room, whatever the titles", () => {
    const cards = cardsOf("日本語の項目をここに書いてみるとどうなるか", "Drive sync tonight", "3 PRs to review", "a third thing");
    for (let columns = 17; columns < 90; columns += 1) {
      const rows = [needsRow(cards, columns), ...(columns < 24 ? [] : [alertRuns(cards, columns)]), ...needsLines(cards, new Set(["card 0"]), columns, 9)];
      for (const each of rows) expect(widthOf(text(each)) <= columns).toBe(true);
    }
  });

  test("nothing drawn is cut to an ellipsis that reads as a running turn", () => {
    for (let columns = 17; columns < 40; columns += 1) {
      const cards = cardsOf("Working group invite");
      expect([needsRow(cards, columns), ...needsLines(cards, new Set(), columns, 9)].map(text).join("")).not.toContain("…");
    }
  });

  test("what the scripts print is read, and what is not theirs is left out", () => {
    expect(parseCounts("archons 6\nprobes -\nobservers x\n")).toEqual({ archons: 6 });
    expect(parseCards("a\tone\n\nbroken\nb\ttwo\tand a tab\nc\t \na\tthree\n")).toEqual([
      { id: "a 2", title: "three" },
      { id: "b 1", title: "two\tand a tab" },
      { id: "a 1", title: "one" },
    ]);
  });

  test("the board is bold gold between two eyes, and its keys in the ordinary color", () => {
    expect(statusRuns(session, 180, NOW).slice(4, 7)).toEqual([
      { text: "◉ OBSERVATORY", paint: "gold", isBold: true },
      { text: "  ctrl+b a ", paint: "plain" },
      { text: "◉", paint: "gold", isBold: true },
    ]);
    expect(text(statusRuns({ ...session, board: undefined }, 180, NOW))).not.toContain("◉");
  });

  test("the keys of the board are the ones of its block: one pressed alone, or the one after the prefix herdr has", () => {
    expect(boardKeys(HERDR_SETTINGS, true)).toBe("ctrl+s a");
    expect(boardKeys(HERDR_SETTINGS.replace(/^prefix/m, "# prefix"), true)).toBe("ctrl+b a");
    expect([true, false].map((isMac) => boardKeys(WITH_KEY_ALONE, isMac))).toEqual(["opt + a", "alt + a"]);
    expect(boardKeys(WITH_KEY_ALONE.replace("alt+a", "f8"), true)).toBe("f8");
    expect(boardKeys(HERDR_SETTINGS.replace("# >>> nexus board", "# >>> nexus sidebar"), true)).toBe(undefined);
    expect(boardKeys("", true)).toBe(undefined);
  });

  test("the effort is the one the header has for the same model", () => {
    const header = (text: string) => effortOf(text, "Opus 5.6");
    expect(["Opus 5.6 with high effort", "Opus 5.6 (1M context) with xhigh effort", "Opus 5.6", "Haiku 5.5 with low effort", ""].map(header)).toEqual(["high", "xhigh", undefined, undefined, undefined]);
  });

  test("models, words, colors and lengths", () => {
    expect(["claude-opus-5-6", "claude-haiku-5-5[1m]", "claude-sonnet-6", "claude-sonnet-4-20250514", "other/model"].map(modelName)).toEqual([
      "Opus 5.6",
      "Haiku 5.5",
      "Sonnet 6",
      "Sonnet 4",
      "other/model",
    ]);
    expect(workingWord("Checking the notes")).toBe("Checking the notes");
    expect(paletteFor("auto", undefined)).toEqual(paletteFor("dark-ansi", "0;15"));
    expect(paletteFor("auto", "0;15")).toEqual(paletteFor("light", undefined));
    expect([400, 3999, 59_999, 64_000, 7_205_000].map(durationText)).toEqual(["0s", "3s", "59s", "1m 4s", "2h 0m 5s"]);
    expect([closesTurn(undefined, 0, 0), closesTurn(1000, 4000, 5200), closesTurn(1000, 4000, 90_000)]).toEqual([false, true, false]);
  });
});
