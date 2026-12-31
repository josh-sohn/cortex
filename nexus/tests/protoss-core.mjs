// protoss-core.mjs - the cases of protoss-core.test.sh.
import assert from "node:assert/strict";
import { check } from "./check.mjs";

const lib = (name) => import(`../../.agents/skills/nexus-protoss/lib/nexus-protoss-${name}.ts`);
const { NEXUS_PICTURES, ORB_COLUMNS, ORB_ROWS, orbPicture } = await lib("pictures");
const { needsDrawing, startDrawing } = await lib("drawings");
const { drawingRows, rowText } = await lib("terminal");
const { CardWatch, isScreenOn, LimitsWatch, readBoardKeys, readCounts, readWaiting } = await lib("home");
const {
  alertRuns, AT_PEACE, boardKeys, DARK, energyOf, LIGHT, limitsOf, needsLines, needsRow, parseCards, parseCounts, resetDay, startLines, statusRuns,
  widthOf, workingWord,
} = await lib("screen");

/** Noon in London on a Tuesday, and so many hours after it. */
const NOW = Date.UTC(2026, 0, 6, 12);
const HOUR_MS = 3_600_000;
const at = (hours) => new Date(NOW + hours * HOUR_MS).toISOString();
const clock = (hours) => new Date(NOW + hours * HOUR_MS).toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
const text = (runs) => runs.map((run) => run.text).join("");
const plain = (row) => row.replaceAll(/\x1b\[[0-9;]*m/g, "");
const cardsOf = (...titles) => titles.map((title, index) => ({ id: `card ${index}`, title }));

const SIGN = "a turn runs";
const NAME = "◈ NEXUS  Opus 5.6";
const ENERGY = "   energy ▰▰▰▰▰▱▱▱▱▱ 50%";
const session = {
  model: "Opus 5.6",
  effort: "xhigh",
  energy: 50,
  limits: { weekly: { left: 62, resetsAt: NOW + 72 * HOUR_MS }, fiveHour: { left: 80 } },
  board: "ctrl+b a",
};

await check("a narrow status line loses the five hour limit, the time of the reset, the effort, the day, the weekly limit, the bar, the energy, the board, and never its width", () => {
  const BOARD_NAME = "   ◉ OBSERVATORY  ctrl+b a ◉";
  const seen = [];
  for (let columns = 180; columns >= 18; columns -= 1) {
    const line = text(statusRuns(session, columns, NOW));
    assert.ok(widthOf(line) <= columns);
    if (seen.at(-1) !== line) seen.push(line);
  }
  assert.deepEqual(seen, [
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
    NAME,
  ]);
});

await check("the open cards in the line lose the title between the weekly limit and the bar and the number last, a title takes the columns that are free, and the whole sentence stands only in columns that are left", () => {
  const seen = (waiting) => {
    const lines = [];
    for (let columns = 180; columns >= 18; columns -= 1) {
      const line = text(statusRuns({ ...session, effort: undefined, limits: { weekly: { left: 62 } }, waiting }, columns, NOW));
      assert.ok(widthOf(line) <= columns, `${columns}: ${line}`);
      if (lines.at(-1) !== line) lines.push(line);
    }
    return lines;
  };
  const BOARD = "   ◉ OBSERVATORY  ctrl+b a ◉";
  const WEEKLY = "   weekly limit 62% left";
  const short = { count: 2, title: "Which drive?" };
  assert.deepEqual(seen({ ...short, isNew: false }), [
    `${BOARD}   2 tasks need your attention  Which drive?${ENERGY}${WEEKLY}`,
    `${BOARD}   2 tasks  Which drive?${ENERGY}${WEEKLY}`,
    `${BOARD}   2 tasks need your attention  Which drive?${ENERGY}`,
    `${BOARD}   2 tasks  Which drive?${ENERGY}`,
    `${BOARD}   2 tasks${ENERGY}`,
    `${BOARD}   2 tasks   energy 50%`,
    `${BOARD}   2 tasks`,
    "   2 tasks need your attention",
    "   2 tasks",
    "",
  ].map((rest) => `${NAME}${rest}`));
  assert.deepEqual(seen({ ...short, isNew: true }), [
    `${BOARD}   2 tasks need your attention  new Which drive?${ENERGY}${WEEKLY}`,
    `${BOARD}   2 tasks  new Which drive?${ENERGY}${WEEKLY}`,
    `${BOARD}   2 tasks need your attention  new Which drive?${ENERGY}`,
    `${BOARD}   2 tasks  new Which drive?${ENERGY}`,
    `${BOARD}   2 tasks  new Which drive?   energy 50%`,
    `${BOARD}   2 tasks  new Which drive?`,
    "   2 tasks need your attention  new Which drive?",
    "   2 tasks  new Which drive?",
    "   2 tasks",
    "",
  ].map((rest) => `${NAME}${rest}`));
  const long = seen({ count: 1, title: "Leave the second chat out of the demo next week?", isNew: false });
  assert.ok(long.includes(`${NAME}${BOARD}   1 task  Leave the second cha⋯${ENERGY}`));
  assert.ok(long.every((line) => !/1 task  .{1,16}⋯/.test(line)));
  assert.equal(seen({ count: 0, isNew: false })[0], `${NAME}${BOARD}   ${AT_PEACE}${ENERGY}${WEEKLY}`);
});

await check("a line without a model or an energy leaves them out", () => {
  assert.equal(text(statusRuns({ limits: {}, board: "f8" }, 80, NOW)), "◈ NEXUS   ◉ OBSERVATORY  f8 ◉");
});

await check("the sign of a running turn outlasts every other part of a narrow line", () => {
  for (let columns = 200; columns >= SIGN.length; columns -= 1) {
    const line = text(statusRuns({ ...session, running: SIGN }, columns, NOW));
    assert.ok(line.includes(SIGN) && widthOf(line) <= columns, `${columns}: ${line}`);
  }
  assert.equal(text(statusRuns({ ...session, running: SIGN }, 40, NOW)), `${NAME}   ${SIGN}`);
});

await check("energy and limits warn under 20 percent", () => {
  const paints = (left) =>
    statusRuns({ ...session, energy: left, limits: { weekly: { left }, fiveHour: { left } } }, 180, NOW)
      .filter((run) => /[▰%]/.test(run.text))
      .map((run) => run.paint);
  assert.deepEqual(paints(20), ["blue", "gold", "gold", "gold"]);
  assert.deepEqual(paints(19), ["red", "red", "red", "red"]);
});

await check("a limit is what is left of it, and its reset a time, with the weekday when that is more than a day away", () => {
  const weekly = (percentUsed, resetsAt) => limitsOf({ percentUsed, resetsAt }, undefined, NOW);
  assert.deepEqual(weekly(37.6), { weekly: { left: 62 } });
  assert.deepEqual(weekly(120, at(1)), { weekly: { left: 0, resetsAt: NOW + HOUR_MS } });
  assert.deepEqual(weekly(50, "soon"), { weekly: { left: 50 } });
  assert.deepEqual(weekly(50, at(0)), {});
  assert.deepEqual(limitsOf(undefined, { percentUsed: 20 }, NOW), { fiveHour: { left: 80 } });
  assert.deepEqual([resetDay(NOW + 72 * HOUR_MS, NOW), resetDay(NOW + 24 * HOUR_MS, NOW)], ["Fri", undefined]);
  const soon = { ...session, limits: { weekly: { left: 62, resetsAt: NOW + 4 * HOUR_MS } }, board: undefined, effort: undefined };
  assert.equal(text(statusRuns(soon, 110, NOW)), `${NAME}${ENERGY}   weekly limit 62% left, resets ${clock(4)}`);
});

await check("energy is full in an empty chat and gone where the chat compacts, or where the window ends", () => {
  assert.equal(energyOf({ window: 200_000 }), 100);
  assert.equal(energyOf({ tokens: 150_000, window: 200_000 }), 25);
  assert.equal(energyOf({ tokens: 120_000, window: 200_000, compactsAt: 108_000 }), 0);
});

await check("the board is bold gold between two eyes, and its keys in the ordinary color", () => {
  assert.deepEqual(statusRuns(session, 180, NOW).slice(4, 7), [
    { text: "◉ OBSERVATORY", paint: "gold", isBold: true },
    { text: "  ctrl+b a ", paint: "plain" },
    { text: "◉", paint: "gold", isBold: true },
  ]);
  assert.ok(!text(statusRuns({ ...session, board: undefined }, 180, NOW)).includes("◉"));
});

const HERDR = ["[keys]", 'prefix = "ctrl+s"', "# >>> nexus board: added by nexus board settings --apply", "[[keys.command]]", 'key = "prefix+a"', "# <<< nexus board", ""].join("\n");

await check("the keys of the board are the ones of its block: one pressed alone, or the one after the prefix herdr has", () => {
  const withKeyAlone = HERDR.replace("# <<<", '[[keys.command]]\nkey = "alt+a"\n# <<<');
  assert.equal(boardKeys(HERDR, true), "ctrl+s a");
  assert.equal(boardKeys(HERDR.replace(/^prefix/m, "# prefix"), true), "ctrl+b a");
  assert.deepEqual([true, false].map((isMac) => boardKeys(withKeyAlone, isMac)), ["opt + a", "alt + a"]);
  assert.equal(boardKeys(withKeyAlone.replace("alt+a", "f8"), true), "f8");
  assert.equal(boardKeys(HERDR.replace("# >>> nexus board", "# >>> nexus sidebar"), true), undefined);
  assert.equal(boardKeys("", true), undefined);
});

await check("the one row shows whole titles, then how many more there are, in the width, and shortens its sentence before a title", () => {
  const cards = cardsOf("Drive sync tonight", "3 PRs to review", "a third thing");
  assert.equal(text(needsRow(cards, 82)), "3 tasks need your attention   Drive sync tonight · 3 PRs to review · a third thing");
  assert.equal(text(needsRow(cards, 81)), "3 tasks   Drive sync tonight · 3 PRs to review · a third thing");
  assert.equal(text(needsRow(cards, 61)), "3 tasks   Drive sync tonight · 3 PRs to review · +1 more");
  assert.equal(text(needsRow(cards, 45)), "3 tasks   Drive sync tonight · +2 more");
  assert.equal(text(needsRow(cards, 31)), "3 tasks   Drive sync⋯ · +2 more");
  assert.equal(text(needsRow(cards, 20)), "3 tasks");
});

await check("the list takes five rows at most and says how many more there are", () => {
  const lines = (count, columns, rows = 9) =>
    needsLines(cardsOf(...Array.from({ length: count }, (_, index) => `a question ${index + 1}`)), new Set(), columns, rows).map(text);
  assert.deepEqual(lines(0, 30), [AT_PEACE]);
  assert.deepEqual(lines(3, 30), ["3 tasks need your attention", "a question 1 · a question 2", "a question 3"]);
  assert.deepEqual(lines(4, 14), ["4 tasks", "a question 1", "a question 2", "a question 3", "a question 4"]);
  assert.deepEqual(lines(6, 14), ["6 tasks", "a question 1", "a question 2", "a question 3", "+3 more"]);
  assert.equal(lines(9, 30).at(-1), "a question 7 · +2 more");
  assert.deepEqual(lines(6, 14, 4), ["6 tasks", "a question 1", "a question 2", "+4 more"]);
});

await check("the alert names the card that opened and how many more, and shortens its words before the title", () => {
  const cards = cardsOf("Drive sync tonight", "3 PRs to review");
  assert.equal(text(alertRuns(cards.slice(0, 1), 40)), "needs your attention  Drive sync tonight");
  assert.equal(text(alertRuns(cards.slice(0, 1), 39)), "1 task  Drive sync tonight");
  assert.equal(text(alertRuns(cards, 37)), "2 tasks  Drive sync tonight · +1 more");
});

await check("no row is wider than its room, whatever the titles, and none is cut to the ellipsis of a running turn", () => {
  const cards = cardsOf("日本語の項目をここに書いてみるとどうなるか", "Working group invite", "3 PRs to review", "a third thing");
  for (let columns = 17; columns < 90; columns += 1) {
    const rows = [needsRow(cards, columns), ...(columns < 24 ? [] : [alertRuns(cards, columns)]), ...needsLines(cards, new Set(["card 0"]), columns, 9)].map(text);
    for (const row of rows) assert.ok(widthOf(row) <= columns && !row.includes("…"), `${columns}: ${row}`);
  }
});

await check("the start names who is there and leaves out who is not", () => {
  const lines = (counts, cards) => startLines(counts, cards).slice(2).map(text);
  assert.deepEqual(lines({}, 0), []);
  assert.deepEqual(lines({ archons: 0, probes: 2 }, 1), ["2 probes on duty", "1 task needs your attention"]);
});

await check("a working word is the same for the same seed, and not for all of them", () => {
  assert.equal(workingWord("Whisking"), workingWord("Whisking"));
  assert.ok(new Set(["a", "b", "c", "d", "e"].map(workingWord)).size > 1);
});

await check("what the scripts print is read, and what is not theirs is left out", () => {
  assert.deepEqual(parseCounts("archons 6\nprobes -\nobservers x\n"), { archons: 6 });
  assert.deepEqual(parseCards("a\tone\n\nbroken\nb\ttwo\tand a tab\nc\t \na\tthree\n"), [
    { id: "a 2", title: "three" },
    { id: "b 1", title: "two\tand a tab" },
    { id: "a 1", title: "one" },
  ]);
});

await check("the pictures are as wide in every row as they say", () => {
  for (const picture of [...NEXUS_PICTURES, orbPicture(50, false)]) {
    for (const row of picture.rows) assert.equal(row.map((cells) => cells.text).join("").length, picture.columns);
  }
});

await check("the orb fills from below, keeps its figure faint where it is empty, and is red while the energy is low", () => {
  const [RIM, CURRENT, CORE, EMPTY, LOW] = ["#5fafff", "#89c5ff", "#d2ecff", "#2f3f5c", ["#c84a35", "#ff8a6b"]];
  /** How many cells of the orb have one of these colors, at each energy. */
  const counts = (...wanted) =>
    [100, 90, 50, 20, 19, 0].map((energy) =>
      orbPicture(energy, false).rows.flat().reduce((sum, { text: cells, color }) => sum + (wanted.includes(color) ? cells.length : 0), 0),
    );
  assert.deepEqual(counts(RIM, CURRENT, CORE, EMPTY, ...LOW), [32, 32, 32, 32, 32, 32]);
  assert.deepEqual(counts(EMPTY), [0, 4, 16, 24, 24, 24]);
  assert.deepEqual(counts(CORE), [4, 4, 2, 0, 0, 0]);
  assert.deepEqual(counts(...LOW), [0, 0, 0, 0, 8, 8]);
  assert.ok(orbPicture(50, true).rows.flat().every(({ color }) => color !== EMPTY));
});

await check("a drawing is terminal text: the words are centered beside the picture, in its colors and in no more columns than there are", () => {
  const needs = { cards: cardsOf("Which drive?"), newIds: new Set(), energy: 50, isLight: false };
  const rows = drawingRows(needsDrawing(needs, 60, 9), DARK);
  assert.deepEqual(rows.map(plain), ["⢀⣴⠞⠛⠛⠳⣦⡀", "⣾⠁⣴⢋⡉⢀⠈⣷   1 task needs your attention", "⢿⡀⠁⣈⣡⠟⢀⡿   Which drive?", "⠈⠻⢦⣤⣤⡴⠟⠁"]);
  assert.ok(rows[1].includes("\x1b[1;38;2;255;107;107m1 task needs your attention\x1b[0m"));
  const many = { ...needs, cards: cardsOf(...Array.from({ length: 9 }, (_, index) => `a long question ${index}, is it fine to go on?`)) };
  assert.equal(plain(drawingRows(needsDrawing(many, 60, 9), LIGHT)[0]), `${" ".repeat(ORB_COLUMNS + 3)}9 tasks need your attention`);
  assert.deepEqual(drawingRows(needsDrawing(needs, 40, 9), DARK).map(plain), ["1 task   Which drive?"]);
  assert.deepEqual(drawingRows(needsDrawing(needs, 60, ORB_ROWS - 1), DARK).map(plain), ["1 task needs your attention   Which drive?"]);
  assert.equal(needsDrawing({ ...needs, cards: undefined }, 40, 9), undefined);
  for (const [columns, height] of [[176, 19], [45, 8], [20, 2]]) {
    const start = drawingRows(startDrawing({}, 0, columns, 60), DARK).map(plain);
    assert.equal(start.length, height);
    for (const row of start) assert.ok(widthOf(row) <= Math.max(columns, 23));
  }
});

await check("a row in the ordinary color holds no color code, and a dim one says only that", () => {
  assert.equal(rowText([{ text: "a", paint: "plain" }, { text: "b", paint: "plain", isDim: true }], DARK), "a\x1b[2mb\x1b[0m");
});

/** A tool that has these files, by the path below the home, and these variables. */
function hostWith(files, env = {}, run = async () => "") {
  const reader = (name) => async () => env[name];
  const fileOf = async (path) => files[path.replace("/home/nexus/", "")];
  return {
    home: "/home/nexus",
    env: { FM_TASK_ID: reader("FM_TASK_ID"), HOME: reader("HOME"), XDG_CONFIG_HOME: reader("XDG_CONFIG_HOME"), HERDR_CONFIG_PATH: reader("HERDR_CONFIG_PATH") },
    exists: async (path) => (await fileOf(path)) !== undefined,
    read: fileOf,
    changedAt: async () => 1,
    run,
    now: async () => NOW,
  };
}

await check("the screen is on for the one word, in no worker's session and in no second mate's home", async () => {
  const on = { "config/nexus-theme": "protoss\n" };
  assert.equal(await isScreenOn(hostWith(on)), true);
  assert.equal(await isScreenOn(hostWith({})), false);
  assert.equal(await isScreenOn(hostWith({ "config/nexus-theme": "zerg\n" })), false);
  assert.equal(await isScreenOn(hostWith(on, { FM_TASK_ID: "job" })), false);
  assert.equal(await isScreenOn(hostWith({ ...on, ".fm-secondmate-home": "bugs\n" })), false);
});

await check("the board's keys are looked for where herdr reads its settings, and only with the board's own switch", async () => {
  const keys = (files, env) => readBoardKeys(hostWith({ "config/nexus-board": "", ...files }, env), true);
  assert.equal(await keys({ "/x/herdr/config.toml": HERDR }, { XDG_CONFIG_HOME: "/x" }), "ctrl+s a");
  assert.equal(await keys({ "/me/.config/herdr/config.toml": HERDR }, { HOME: "/me" }), "ctrl+s a");
  assert.equal(await keys({ "/own.toml": HERDR }, { HERDR_CONFIG_PATH: "/own.toml", XDG_CONFIG_HOME: "/x" }), "ctrl+s a");
  assert.equal(await keys({ "/x/herdr/config.toml": HERDR, "config/nexus-board": undefined }, { XDG_CONFIG_HOME: "/x" }), undefined);
});

await check("the limits are the plan's own in the home's file, for half an hour, and none for a plan or a file that is not there or not right", async () => {
  const weekly = { percentUsed: 38, resetsAt: at(72) };
  const left = async (text, plan) => {
    const limits = new LimitsWatch();
    await limits.refresh(hostWith({ "state/nexus-limits.json": text }));
    return limits.leftOf(plan, NOW);
  };
  const file = (codex) => JSON.stringify({ schema: 1, providers: { codex } });
  assert.deepEqual(await left(file({ at: at(-0.4), weekly, fiveHour: { percentUsed: 20 } }), "codex"), { weekly: { left: 62, resetsAt: NOW + 72 * HOUR_MS }, fiveHour: { left: 80 } });
  assert.deepEqual(await left(file({ at: at(-0.4), weekly: { percentUsed: "38" } }), "codex"), {});
  assert.deepEqual(await left(file({ at: at(-0.5), weekly }), "codex"), {});
  assert.deepEqual(await left(file({ weekly }), "codex"), {});
  assert.deepEqual(await left(file({ at: at(0), weekly }), "grok"), {});
  assert.deepEqual(await left(file({ at: at(0), weekly }), undefined), {});
  for (const wrong of [undefined, "", "not json", "null", "[]", '{"providers":null}', '{"providers":{"codex":7}}']) assert.deepEqual(await left(wrong, "codex"), {}, wrong);
});

await check("a row by itself names the card written last while that is new, or else the newest one, and nothing where the cards cannot be read", async () => {
  const waiting = (list) => readWaiting(hostWith({}, {}, async (path, ...given) => (assert.deepEqual([path, ...given], ["/home/nexus/nexus/bin/nexus-waiting.sh", "list", "--written"]), list)));
  const ago = (seconds) => NOW / 1000 - seconds;
  assert.deepEqual(await waiting(`a\t${ago(59)}\tone\nb\t${ago(600)}\ttwo\n`), { count: 2, title: "one", isNew: true });
  assert.deepEqual(await waiting(`a\t${ago(60)}\tone\nb\t${ago(600)}\ttwo\tand a tab\n`), { count: 2, title: "two\tand a tab", isNew: false });
  assert.deepEqual(await waiting("a\tone\n"), { count: 0, title: undefined, isNew: false });
  assert.equal(await readWaiting(hostWith({}, {}, async () => Promise.reject(new Error("no")))), undefined);
});

await check("a script that fails leaves out the counts, and the cards unread", async () => {
  const failing = hostWith({}, {}, async () => {
    throw new Error("no");
  });
  assert.deepEqual(await readCounts(failing), {});
  const watch = new CardWatch();
  assert.equal(await watch.refresh(failing), false);
  assert.equal(watch.cards, undefined);
});
