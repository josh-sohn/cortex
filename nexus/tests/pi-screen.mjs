// pi-screen.mjs - the cases of pi-screen.test.sh that need Node.
//
// Usage: node nexus/tests/pi-screen.mjs <folder of the stored windows> [1 to store them anew]
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { mock } from "node:test";
import { check } from "./check.mjs";
import { homeWith, startPi } from "./pi-stand-in.mjs";
import { visibleWidth } from "./pi-tui-stand-in.mjs";

const [, , WINDOWS, STORE] = process.argv;
const NOW = Date.UTC(2026, 0, 6, 12);
const ON = { "config/nexus-theme": "protoss\n" };
const CARDS = "drive\tDrive sync tonight\nprs\t3 PRs to review\n";
const HERDR = { "config/nexus-board": "", "herdr.toml": '# >>> nexus board\nkey = "prefix+a"\n# <<< nexus board\n' };
const at = new Date(NOW).toISOString();
const LIMITS = JSON.stringify({
  schema: 1,
  providers: {
    codex: { at, weekly: { percentUsed: 41, resetsAt: "2026-01-09T12:00:00Z" }, fiveHour: { percentUsed: 12 } },
    grok: { at, weekly: { percentUsed: 93 } },
  },
});
const plain = (rows) => rows.map((row) => row.replaceAll(/\x1b\[[0-9;]*m/g, "").trimEnd());

const startClock = () => mock.timers.enable({ apis: ["setInterval", "setTimeout", "Date"], now: NOW });
startClock();
const homes = [];
const pass = (ms) => mock.timers.tick(ms);

/** Waits for the real reads of files and scripts, which no made-up clock moves on. */
async function until(what, isSo) {
  const end = process.hrtime.bigint() + 10_000_000_000n;
  while (!isSo()) {
    if (process.hrtime.bigint() > end) throw new Error(`waited in vain until ${what}`);
    await new Promise((done) => setImmediate(done));
  }
}

/** A session on Pi in a new home, once it has read what it starts with. */
async function session(files = {}, options = {}) {
  const { home, put } = homeWith({ ...ON, ...files });
  homes.push(home);
  process.env.HERDR_CONFIG_PATH = join(home, "herdr.toml");
  const pi = await startPi(home, options);
  await pi.emit("session_start", { reason: "startup" });
  const ran = () => readFileSync(join(home, "ran"), "utf8").trim().split("\n").filter(Boolean);
  const see = (width = 120) => plain(pi.window(width)).join("\n");
  if (pi.drawn.header !== undefined) await until("the start is read", () => see(180).includes(" on duty"));
  /** Another list of cards, and a look at it, which ends in this text on the window. */
  const change = async (cards, shown) => {
    put("cards", cards);
    pass(3_000);
    await until(`the window says ${shown}`, () => see().includes(shown));
  };
  return { ...pi, home, put, ran, see, change };
}

await check("it is a complete no-op without the word, in a worker's session, in a second mate's home and without a window of its own", async () => {
  const offs = [
    [{ "config/nexus-theme": "zerg\n" }, {}, {}],
    [{ ".fm-secondmate-home": "bugs\n" }, {}, {}],
    [{}, { FM_TASK_ID: "job" }, {}],
    [{}, {}, { mode: "rpc" }],
    [{}, {}, { mode: "print" }],
  ];
  for (const [files, env, options] of offs) {
    Object.assign(process.env, env);
    const { drawn, emit, ran } = await session(files, options);
    await emit("agent_start");
    pass(60_000);
    await emit("turn_end");
    await emit("agent_settled");
    await emit("session_shutdown", { reason: "quit" });
    assert.deepEqual({ ...drawn, widgets: drawn.widgets.size }, { header: undefined, footer: undefined, widgets: 0, workingMessage: undefined, draws: 0 });
    assert.deepEqual(ran(), []);
    for (const name of Object.keys(env)) delete process.env[name];
  }
});

await check("a chat starts with the Nexus, who is on duty and how much needs the owner, and keeps that text", async () => {
  const { see, change } = await session({ cards: CARDS });
  const words = ["N E X U S", "En taro Adun, Hierarch.", "2 archons and 4 probes on duty", "2 tasks need your attention"];
  for (const word of words) assert.ok(see().includes(word), word);
  assert.match(see(), /▀▄▄▄▄▄▀▄▄▄▄▄▀/);
  await change("", "The Khala is at peace");
  assert.ok(see().includes("2 tasks need your attention"));
});

await check("the status line has the model by its name, the effort, the Observatory with its keys and the energy to where Pi compacts", async () => {
  const { see, state, emit } = await session(HERDR);
  const line = () => see(150).split("\n").at(-1);
  assert.equal(line(), "◈ NEXUS  GPT-6.2 Sol high   ◉ OBSERVATORY  ctrl+b a ◉   energy ▰▰▰▰▰▰▰▰▰▰ 100%");
  state.usage = { tokens: 127_808, contextWindow: 272_000 };
  await emit("turn_end");
  assert.match(line(), /energy ▰▰▰▰▰▱▱▱▱▱ 50%$/);
  state.usage = { tokens: 255_616, contextWindow: 272_000 };
  await emit("turn_end");
  assert.match(line(), /energy ▱▱▱▱▱▱▱▱▱▱ 0%$/);
  state.usage = { tokens: null, contextWindow: 272_000 };
  await emit("session_compact");
  assert.match(line(), /energy ▰▰▰▰▰▰▰▰▰▰ 100%$/);
  state.model = { provider: "local", id: "some-open-model", name: "", reasoning: false };
  await emit("model_select");
  assert.match(line(), /^◈ NEXUS {2}some-open-model {3}◉/);
});

await check("the weekly and the five hour limit are those of the plan behind the model, from the home's file, none of an old one, and follow the file", async () => {
  const { see, state, emit, put } = await session({ "state/nexus-limits.json": LIMITS });
  const line = () => see(180).split("\n").at(-1);
  assert.match(line(), /energy ▰+ 100% {3}weekly limit 59% left, resets Fri 12:00 PM {3}5 hour limit 88% left$/);
  state.model = { ...state.model, provider: "openrouter" };
  await emit("model_select");
  assert.match(line(), /energy ▰+ 100%$/);
  state.model = { ...state.model, provider: "xai" };
  await emit("model_select");
  assert.match(line(), /weekly limit 7% left$/);
  put("state/nexus-limits.json", LIMITS.replace("93", "95"));
  pass(3_000);
  await until("the new reading is shown", () => line().includes("weekly limit 5% left"));
  const old = await session({ "state/nexus-limits.json": LIMITS.replaceAll(at, new Date(NOW - 31 * 60_000).toISOString()) });
  assert.match(old.see(180), /energy ▰+ 100%$/);
});

await check("the energy follows Pi's settings: another reserve, one for this model alone, or no compaction at all", async () => {
  const energy = async (compaction, tokens = 100_000) => {
    const { see } = await session({}, { settings: { compaction }, session: { usage: { tokens, contextWindow: 200_000 } } });
    return /(\d+)%$/.exec(see().split("\n").at(-1))[1];
  };
  assert.equal(await energy({ reserveTokens: 75_000 }), "20");
  assert.equal(await energy({ reserveTokens: 75_000, modelOverrides: { "openai-codex/gpt-6.2-sol": { reserveTokens: 0 }, "openai-codex/other": { reserveTokens: 9 } } }), "50");
  assert.equal(await energy({ enabled: false, reserveTokens: 75_000 }), "50");
  assert.equal(await energy({ reserveTokens: 300_000 }), "0");
});

await check("a run has one working word and its sign from its start until Pi settles, and the orb stays", async () => {
  const { drawn, emit, see } = await session();
  assert.ok(!see().includes("Working..."));
  await emit("agent_start");
  const word = drawn.workingMessage;
  assert.match(word, /^[A-Z][a-z]+ [A-Za-z ]+$/);
  pass(5_000);
  await emit("turn_end");
  await emit("agent_start");
  assert.equal(drawn.workingMessage, word);
  assert.match(see(), new RegExp(`── ⠋ ${word} ─+\n`));
  assert.match(see(), /⢀⣴⠞⠛⠛⠳⣦⡀/);
  assert.match(see().split("\n").at(-1), / {3}Working\.\.\.$/);
  await emit("agent_settled", { aborted: true });
  assert.ok(!see().includes("Working..."));
});

await check("a card that opens is said once at the right of the orb, for some seconds, and is new until the next run", async () => {
  const { see, change, emit } = await session({ cards: "drive\tDrive sync tonight\n" });
  assert.ok(!see().includes("needs your attention  ") && !see().includes("new "));
  const rows = see().split("\n").length;
  await change(CARDS, "2 tasks need your attention");
  assert.match(see(), /⢀⣴⠞⠛⠛⠳⣦⡀ +needs your attention {2}3 PRs to review\n/);
  assert.match(see(), /⢿⡀⠁⣈⣡⠟⢀⡿ {3}new 3 PRs to review · Drive sync tonight\n/);
  assert.equal(see().split("\n").length, rows);
  pass(8_000);
  assert.ok(!see().includes("needs your attention  "));
  await emit("agent_start");
  assert.ok(!see().includes("new 3 PRs"));
});

await check("an alert waits while something is typed, goes while typing begins, and is not said of a card that closed", async () => {
  const { see, change, input } = await session();
  input.text = "half a sentence";
  await change("drive\tDrive sync tonight\n", "1 task needs your attention");
  pass(30_000);
  assert.ok(!see().includes("needs your attention  "));
  input.text = "";
  pass(3_000);
  await until("the alert is said", () => see().includes("needs your attention  Drive sync tonight"));
  input.text = "h";
  assert.ok(!see().includes("needs your attention  "));
  await change(CARDS, "2 tasks need your attention");
  await change("drive\tDrive sync tonight\n", "1 task needs your attention");
  input.text = "";
  pass(9_000);
  assert.ok(!see().includes("needs your attention  "));
});

await check("cards that cannot be read are not said to be none, and nothing is read again while nothing changes", async () => {
  const { see, ran } = await session({ "nexus/bin/nexus-waiting.sh": "exit 1\n" });
  assert.ok(!see().includes("Khala"));
  assert.match(see(), /⢀⣴⠞⠛⠛⠳⣦⡀/);
  const calm = await session({ cards: CARDS });
  const count = calm.ran().length;
  pass(60_000);
  await new Promise((done) => setImmediate(done));
  assert.equal(calm.ran().length, count);
  assert.deepEqual(ran(), ["nexus-working.sh"]);
});

await check("a session that ended reads and draws nothing more, and the next one starts anew", async () => {
  const { drawn, emit, ran, put, see, input } = await session();
  await emit("session_shutdown", { reason: "new" });
  const [draws, count] = [drawn.draws, ran().length];
  put("cards", CARDS);
  pass(60_000);
  await emit("agent_start");
  assert.deepEqual([drawn.draws, ran().length], [draws, count]);
  input.text = "";
  await emit("session_start", { reason: "new" });
  await until("the cards are read", () => see().includes("2 tasks need your attention"));
});

await check("what other extensions say in Pi's own footer keeps a row below the status line", async () => {
  const { statuses, see } = await session();
  statuses.set("b", "two\nrows").set("a", "one");
  assert.match(see(), /◈ NEXUS[^\n]*\none two rows$/);
});

await check("no row is wider than the window by Pi's own measure, whatever its width, a tab in a title included", async () => {
  const { window, change, emit } = await session({ ...HERDR, cards: "x\t日本語の項目をここに書いてみるとどうなるか\n" });
  await change("x\t日本語の項目をここに書いてみるとどうなるか\ntab\tone\ttwo\tthree\tfour\tand some more words\n", "2 tasks need your attention");
  await emit("agent_start");
  for (let width = 24; width <= 180; width += 1) {
    for (const row of window(width)) assert.ok(visibleWidth(row) <= width, `${width}: ${JSON.stringify(row)}`);
  }
});

/** The stored windows: what is in the session, and its width and height. */
const SCENES = {
  start: { cards: CARDS, isFresh: true },
  idle: { width: 170 },
  "idle-cards": { cards: CARDS },
  light: { cards: CARDS, appearance: "light" },
  low: { cards: CARDS, usage: { tokens: 230_000, contextWindow: 272_000 } },
  alert: { cards: CARDS, opens: `${CARDS}pdf\tSend it as a PDF?\n` },
  working: {},
  "working-cards": { cards: CARDS },
  "working-crowded": { cards: Array.from({ length: 12 }, (_, index) => `q${index}\tMade-up question ${index + 1}, is it fine to go ahead?\n`).join("") },
  "working-draft": { cards: CARDS, draft: "half a sentence" },
  "working-typed": { cards: CARDS, draft: "line 1\nline 2\nline 3\nline 4\nline 5" },
  "working-cards-narrow": { cards: CARDS, width: 56 },
  "typed-cards": { cards: CARDS, draft: "half a sentence" },
  "typed-wrapped-narrow": { cards: CARDS, width: 56, draft: "half a sentence that goes on for longer than the window is wide, so it wraps" },
  "ended-cards-tiny": { cards: CARDS, width: 34 },
};
const CHAT = ["\x1b[48;2;52;53;65m hello \x1b[0m", "", " Done, all is well.", ""];

async function windowOf(name, isOn) {
  const { cards = "", opens, isFresh = false, width = 120, appearance, draft = "", usage = { tokens: 40_000, contextWindow: 272_000 } } = SCENES[name];
  const files = { ...HERDR, cards, "state/nexus-limits.json": LIMITS, ...(isOn ? {} : { "config/nexus-theme": "" }) };
  const pi = await session(files, { appearance, session: { usage: isFresh ? { ...usage, tokens: null } : usage, chat: isFresh ? [] : CHAT } });
  if (opens !== undefined && isOn) await pi.change(opens, "3 tasks need your attention");
  if (name.startsWith("working")) await pi.emit("agent_start");
  pi.input.text = draft;
  const rows = pi.window(width);
  await pi.emit("session_shutdown", { reason: "quit" });
  return `${rows.join("\n")}\n`;
}

await check("the stored windows are what the extension draws", async () => {
  mock.timers.reset();
  startClock();
  for (const name of Object.keys(SCENES)) {
    for (const side of ["with", "without"]) {
      const [path, drawn] = [join(WINDOWS, side, `${name}.ansi`), await windowOf(name, side === "with")];
      if (STORE === "1") {
        mkdirSync(join(WINDOWS, side), { recursive: true });
        writeFileSync(path, drawn);
      }
      assert.equal(drawn, readFileSync(path, "utf8"), `${side}/${name} is not what is stored`);
    }
  }
});

for (const home of homes) rmSync(home, { recursive: true, force: true });
process.exit();
