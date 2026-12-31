// The Protoss screen under `claude plugin test`: the hooks module in the engine's own host,
// over a mocked environment, clock, file system, process and drawing surface. What the shared
// files in ../lib/ decide by themselves is held by nexus/tests/protoss-core.test.sh.
import type { On } from "claude-code";
import { describe, expect, mock, test, type Engine, type MockClock } from "claude-code/testing";
import { NEXUS_PICTURES, type Picture } from "../lib/nexus-protoss-pictures.ts";
import { AT_PEACE } from "../lib/nexus-protoss-screen.ts";
import { closesTurn, compactionPoint, durationText, effortOf, modelName, paletteFor, parseLimits, RUNNING, wordFor } from "../hooks/nexus-protoss-claude.ts";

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
  /** When any other path last changed. */
  changedAt: (path: string) => number | undefined;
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
    changedAt: () => undefined,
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
    const mtimeMs = made.times.get(e.path) ?? made.changedAt(e.path);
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

  test("takes a limit Claude Code has no reading of from the home's file, and only that one", async ($, on) => {
    const LIMITS = "/state/nexus-limits.json";
    const plan = { at: at(0), weekly: { percentUsed: 70, resetsAt: at(72) }, fiveHour: { percentUsed: 5 } };
    const made = world(on, { ...ON, [LIMITS]: JSON.stringify({ schema: 1, providers: { claude: plan, codex: { ...plan, weekly: { percentUsed: 99 } } } }) });
    made.changedAt = (path) => (path.endsWith(LIMITS) ? 1 : undefined);
    const line = async () => textOf(await $.ui.render(statusLine()));
    await $.session.start(START);
    await made.clock.advance(3_000);
    expect(await line()).toBe(FULL_ROW);
    made.rateLimits = made.rateLimits.filter(({ kind }) => kind === "seven_day");
    expect(await line()).toBe(`${WEEKLY}   5 hour limit 95% left`);
    made.rateLimits = [];
    expect(await line()).toBe(`${UP_TO_ENERGY}   weekly limit 30% left, resets Fri ${clock(72)}   5 hour limit 95% left`);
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
    expect(words).toEqual([wordFor("Whisking"), wordFor("Whisking"), "Whisking"]);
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
    expect(await drawn({ bodyColumns: 39 })).toBe(`${AT_PEACE}${STOCK}`);
    made.waiting.stdout = CARDS;
    made.times.set(FOLDERS[1] ?? "", 2);
    await made.clock.advance(3_000);
    expect(await drawn()).toMatch(ORB);
    expect(await drawn()).toContain("2 tasks need your attentionnew Leave the chat app out? · new Which shared drive?");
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
    expect(textOf(await $.ui.render(abovePrompt()))).toContain("2 tasks need your attention");
    made.waiting = { exitCode: 0, stdout: "drive\tWhich shared drive?\n" };
    await made.clock.advance(6_000);
    expect(textOf(await $.ui.render(abovePrompt()))).toContain("1 task needs your attention");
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
    expect(await corner()).toBe("1 task  Leave the chat app out?");
    await wait(9_000);
    expect(await corner()).toBe("");
    // A new title is no new card, and one key in two homes is two cards.
    await change("drive\tWhich drive, then?\n");
    expect(await corner()).toBe("");
    await change("drive\tWhich drive, then?\ndrive\tWhich drive letter?\nlogin\tWhich login?\n");
    expect(await corner()).toBe("2 tasks  Which login? · +1 more");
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
    expect(await corner()).toBe("1 task  Leave the chat app out?");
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
    expect(made.toasts).toEqual(["needs your attention  Leave the chat app out?"]);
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
    expect(textOf(await $.ui.render(abovePrompt()))).toContain("2 tasks need your attentionLeave the chat app out? · Which shared drive?");
  });

  test("fold to one row where the orb has no room, and stay while a turn runs, behind a draft too", async ($, on) => {
    const { clock, waiting } = world(on, ON);
    waiting.stdout = CARDS;
    await $.session.start(START);
    await clock.advance(3_000);
    const ROW = `2 tasks need your attention   Leave the chat app out? · Which shared drive?${STOCK}`;
    const drawn = async (more: Record<string, unknown>) => textOf(await $.ui.render(abovePrompt(more)));
    expect(await drawn({ maxRows: 3 })).toBe(ROW);
    expect(await drawn({ bodyColumns: 39 })).toBe(`2 tasks   Leave the chat app⋯ · +1 more${STOCK}`);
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
    const WORDS = ["N E X U S", "En taro Adun, Hierarch.", "6 archons, 4 probes and 1 observer on duty", "2 tasks need your attention"].join("");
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
});

describe("what Claude Code says", () => {
  test("its limits are the weekly and the five hour one", () => {
    const readings = [{ kind: "five_hour", percentUsed: 20 }, { kind: "seven_day", percentUsed: 38, resetsAt: at(72) }, { kind: "spend_limit", percentUsed: 90 }];
    expect(parseLimits(readings, NOW)).toEqual({ weekly: { left: 62, resetsAt: NOW + 72 * HOUR_MS }, fiveHour: { left: 80 } });
    expect(parseLimits([], NOW)).toEqual({});
  });

  test("a chat compacts at the override's share of the window less its reserve, or at the engine's own point", () => {
    expect(compactionPoint(967_000, 1_000_000, "60")).toBe(588_000);
    expect(compactionPoint(167_000, 200_000, "60")).toBe(108_000);
    expect(compactionPoint(967_000, 1_000_000, "100")).toBe(967_000);
    for (const other of [undefined, "", "0", "-5", "120", "half"]) expect(compactionPoint(967_000, 1_000_000, other)).toBe(967_000);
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
    expect(wordFor("Checking the notes")).toBe("Checking the notes");
    expect(paletteFor("auto", undefined)).toEqual(paletteFor("dark-ansi", "0;15"));
    expect(paletteFor("auto", "0;15")).toEqual(paletteFor("light", undefined));
    expect([400, 3999, 59_999, 64_000, 7_205_000].map(durationText)).toEqual(["0s", "3s", "59s", "1m 4s", "2h 0m 5s"]);
    expect([closesTurn(undefined, 0, 0), closesTurn(1000, 4000, 5200), closesTurn(1000, 4000, 90_000)]).toEqual([false, true, false]);
  });
});
