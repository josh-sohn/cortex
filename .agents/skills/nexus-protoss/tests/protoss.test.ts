// The Protoss screen under `claude plugin test`: the hooks module in the engine's own host,
// over a mocked environment, clock, file system, process and drawing surface.
import type { On } from "claude-code";
import { describe, expect, mock, test, type Engine, type MockClock } from "claude-code/testing";
import {
  closesTurn,
  durationText,
  modelName,
  paletteFor,
  parseCounts,
  parseWaiting,
  statusRuns,
  waitingRuns,
  widthOf,
  workingWord,
  type Run,
} from "../lib/nexus-protoss-screen";

const STOCK = "STOCK-DRAWING";
const SWITCH = "/config/nexus-theme";
const LIST = "/state/nexus-waiting";
const VIEWPORT = { columns: 120, rows: 34 } as const;
const START = { cwd: "/work", surface: "terminal" as const, isInteractive: true };
const FULL_ROW = "◈ NEXUS  Opus 5.6   energy ▰▰▰▰▰▰▰▱▱▱ 72%   archons 6   probes 4   observers 1";

type World = {
  clock: MockClock;
  /** The home's files, by the path below it. */
  files: Map<string, string>;
  /** Every read, look, process, listing and redraw that reached the engine. */
  calls: string[];
  /** Each word the engine was handed to draw. */
  words: string[];
  working: { exitCode: number; stdout: string };
};

function world(on: On, files: Record<string, string>, env: Record<string, string> = {}, theme = "dark"): World {
  const made: World = {
    clock: mock.clock(on),
    files: new Map(Object.entries(files)),
    calls: [],
    words: [],
    working: { exitCode: 0, stdout: "archons 6\nprobes 4\nobservers 1\n" },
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
  on("process.run", async (_$, e) => {
    made.calls.push(`run ${e.argv[0]?.split("/").pop()}`);
    return { value: { ...made.working, stderr: "", isStdoutTruncated: false, isStderrTruncated: false } };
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
  on("session.model", async () => ({ value: "claude-opus-5-6" }));
  on("session.usage", async () => ({
    value: { startedAt: 0, context: { window: 1_000_000, tokens: 280_000, percent: 28 }, rateLimits: [] },
  }));
  on("ui.render", async (_$, e) => {
    if (e.component === "Spinner" || e.component === "TurnDuration") made.words.push(e.props.word);
    return { type: "Text", props: {}, children: [STOCK] };
  });
  return made;
}

const statusLine = (columns = 116) => ({
  surface: "terminal" as const,
  component: "StatusLine" as const,
  requestId: "site:status-line",
  viewport: VIEWPORT,
  props: { text: "Opus 5.6 | ctx: 28% used", isManaged: false, isWorking: false, maxRows: 5, columns },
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
  ];
  return trees.map(textOf);
}

describe("the switch", () => {
  const ON = { [SWITCH]: "protoss\n", [LIST]: "a\tDrive sync tonight\n" };
  const OFF: [string, Record<string, string>, Record<string, string>][] = [
    ["without the file", { [LIST]: ON[LIST] ?? "" }, {}],
    ["with another word in it", { ...ON, [SWITCH]: "zerg\n" }, {}],
    ["in a second mate's home", { ...ON, "/.fm-secondmate-home": "bugs\n" }, {}],
    ["in a worker's session", ON, { FM_TASK_ID: "job", FM_HOME: "/home" }],
  ];
  for (const [name, files, env] of OFF) {
    test(`is a complete no-op ${name}`, async ($, on) => {
      const { clock, calls, words } = world(on, files, env);
      await $.session.start(START);
      expect(await drawAll($)).toEqual([STOCK, STOCK, STOCK, STOCK]);
      expect(words).toEqual(["Whisking", "Baked"]);
      const atStart = calls.length;
      await $.turn.start({ text: "hi", turnId: "t" });
      await clock.advance(120_000);
      expect(await drawAll($)).toEqual([STOCK, STOCK, STOCK, STOCK]);
      expect(calls.slice(atStart)).toEqual([]);
      expect(calls.filter((call) => call !== "exists" && call !== "read")).toEqual([]);
    });
  }

  test("is read again at /reload-plugins, and only the timers of a screen that is on run", async ($, on) => {
    const { clock, files, calls } = world(on, { [LIST]: "a\tDrive sync tonight\n" });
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
    expect(await drawAll($)).toEqual([STOCK, STOCK, STOCK, STOCK]);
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
  test("shows the name, the model, the energy left and who is working", async ($, on) => {
    world(on, { [SWITCH]: "protoss\n" });
    await $.session.start(START);
    expect(textOf(await $.ui.render(statusLine()))).toBe(FULL_ROW);
  });

  test("counts at the start and every 30 seconds, and leaves out what cannot be read", async ($, on) => {
    const { clock, calls, working } = world(on, { [SWITCH]: "protoss\n" });
    const counted = () => calls.filter((call) => call === "run nexus-working.sh").length;
    await $.session.start(START);
    await clock.advance(29_000);
    expect(counted()).toBe(1);
    working.stdout = "archons 6\nprobes -\nobservers 0\n";
    await clock.advance(1_000);
    expect(counted()).toBe(2);
    expect(textOf(await $.ui.render(statusLine()))).toBe("◈ NEXUS  Opus 5.6   energy ▰▰▰▰▰▰▰▱▱▱ 72%   archons 6   observers 0");
    working.exitCode = 1;
    await clock.advance(30_000);
    expect(textOf(await $.ui.render(statusLine()))).toBe("◈ NEXUS  Opus 5.6   energy ▰▰▰▰▰▰▰▱▱▱ 72%");
  });

  test("takes the colors of the ground", async ($, on) => {
    world(on, { [SWITCH]: "protoss\n" }, {}, "light");
    expect(JSON.stringify(await $.ui.render(statusLine()))).toContain(paletteFor("light", undefined).gold);
  });
});

describe("the working words", () => {
  test("replace the sampled word and nothing else on the line", async ($, on) => {
    const { words } = world(on, { [SWITCH]: "protoss\n" });
    await $.ui.render(spinner());
    await $.ui.render(spinner());
    await $.ui.render(spinner("Whisking", "Compacting conversation"));
    expect(words).toEqual([workingWord("Whisking"), workingWord("Whisking"), "Whisking"]);
  });

  test("close the turn with its length and the time it ended", async ($, on) => {
    const { clock } = world(on, { [SWITCH]: "protoss\n" });
    await $.turn.start({ text: "hi", turnId: "t" });
    await clock.advance(4_700);
    expect(textOf(await $.ui.render(closingLine()))).toMatch(/^✻ Warped in 4s · done \d+:\d\d [AP]M$/);
    expect(textOf(await $.ui.render(closingLine({ durationMs: 64_000 }, "restored")))).toBe("✻ Warped in 1m 4s");
  });

  test("leave a line that waits, and the full transcript's, to the engine", async ($, on) => {
    const { words } = world(on, { [SWITCH]: "protoss\n" });
    expect(textOf(await $.ui.render(closingLine({ waitingFor: { agents: [], workflows: 1 } })))).toBe(STOCK);
    expect(textOf(await $.ui.render(closingLine({ isExpanded: true })))).toBe(STOCK);
    expect(words).toEqual(["Baked", "Warped"]);
  });
});

describe("the row above the prompt", () => {
  test("follows the list within seconds, and is gone with its last item", async ($, on) => {
    const { clock, files } = world(on, { [SWITCH]: "protoss\n" });
    await $.session.start(START);
    expect(textOf(await $.ui.render(abovePrompt()))).toBe(STOCK);
    files.set(LIST, "a\tDrive sync tonight\nb\t3 PRs to review\n");
    await clock.advance(3_000);
    // The band stacks each plugin's row; the engine's stands after this one here.
    expect(textOf(await $.ui.render(abovePrompt()))).toBe(`waiting on you 2   Drive sync tonight · 3 PRs to review${STOCK}`);
    files.set(LIST, "");
    await clock.advance(3_000);
    expect(textOf(await $.ui.render(abovePrompt()))).toBe(STOCK);
  });

  test("gives the place to a survey", async ($, on) => {
    const { clock } = world(on, { [SWITCH]: "protoss\n", [LIST]: "a\tDrive sync tonight\n" });
    await $.session.start(START);
    await clock.advance(3_000);
    expect(textOf(await $.ui.render(abovePrompt({ hasSurvey: true })))).toBe(STOCK);
  });
});

describe("the texts", () => {
  const text = (runs: readonly Run[]) => runs.map((run) => run.text).join("");
  const session = { model: "Opus 5.6", percentUsed: 28, counts: { archons: 6, probes: 4, observers: 1 } };

  test("a narrow status line loses the counts from the right, then the bar, then the energy, and never its width", () => {
    const seen: string[] = [];
    for (let columns = 90; columns >= 18; columns -= 1) {
      const line = text(statusRuns(session, columns));
      expect(widthOf(line) <= columns).toBe(true);
      if (seen[seen.length - 1] !== line) seen.push(line);
    }
    expect(seen).toEqual([
      FULL_ROW,
      "◈ NEXUS  Opus 5.6   energy ▰▰▰▰▰▰▰▱▱▱ 72%   archons 6   probes 4",
      "◈ NEXUS  Opus 5.6   energy ▰▰▰▰▰▰▰▱▱▱ 72%   archons 6",
      "◈ NEXUS  Opus 5.6   energy ▰▰▰▰▰▰▰▱▱▱ 72%",
      "◈ NEXUS  Opus 5.6   energy 72%",
      "◈ NEXUS  Opus 5.6",
    ]);
  });

  test("energy warns under 20 percent, and is absent before it is known", () => {
    const paints = (percentUsed: number) =>
      statusRuns({ ...session, percentUsed, counts: {} }, 90).filter((run) => /[▰%]/.test(run.text)).map((run) => run.paint);
    expect(paints(80)).toEqual(["blue", "gold"]);
    expect(paints(81)).toEqual(["low", "low"]);
    expect(text(statusRuns({ ...session, percentUsed: undefined, counts: {} }, 90))).toBe("◈ NEXUS  Opus 5.6");
  });

  test("the row shows whole items, then how many more there are, in the width", () => {
    const items = ["Drive sync tonight", "3 PRs to review", "a third thing"];
    expect(text(waitingRuns(items, 80))).toBe("waiting on you 3   Drive sync tonight · 3 PRs to review · a third thing");
    expect(text(waitingRuns(items, 66))).toBe("waiting on you 3   Drive sync tonight · 3 PRs to review · +1 more");
    expect(text(waitingRuns(items, 50))).toBe("waiting on you 3   Drive sync tonight · +2 more");
    expect(text(waitingRuns(items, 40))).toBe("waiting on you 3   Drive sync⋯ · +2 more");
    expect(text(waitingRuns(items, 25))).toBe("waiting on you 3");
    expect(waitingRuns([], 80)).toEqual([]);
    for (let columns = 17; columns < 90; columns += 1) {
      expect(widthOf(text(waitingRuns(["日本語の項目をここに", ...items], columns))) <= columns).toBe(true);
    }
  });

  test("nothing drawn is cut to an ellipsis that reads as a running turn", () => {
    for (let columns = 17; columns < 40; columns += 1) expect(text(waitingRuns(["Working group invite"], columns))).not.toContain("…");
  });

  test("what the scripts print is read, and what is not theirs is left out", () => {
    expect(parseCounts("archons 6\nprobes -\nobservers x\n")).toEqual({ archons: 6 });
    expect(parseWaiting("a\tone\n\nbroken\nb\ttwo\tand a tab\nc\t \n")).toEqual(["one", "two\tand a tab"]);
    expect(parseWaiting(undefined)).toEqual([]);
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
