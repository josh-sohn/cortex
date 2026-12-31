// What the Protoss screen says and how it fits a width, whichever tool draws it.
//
// Nothing in this folder knows the tool. Each tool has a thin layer that reads its session and
// draws what these files return: ../hooks/ for Claude Code, .pi/extensions/nexus-protoss.ts for
// Pi, ../grok/ for Grok. The files stand here because Claude Code loads none from outside a mod's
// own folder. nexus-protoss-home.ts reads the home, nexus-protoss-node.ts does for it what a tool
// does not do itself, nexus-protoss-drawings.ts puts words beside the pictures, and
// nexus-protoss-terminal.ts makes terminal text of both.
//
// The primary's window is also read by the tools that type into it, through
// bin/fm-composer-lib.sh. Two rules keep every text here out of their way:
//   - a row never starts with one of the prompt glyphs they look for;
//   - no text ends in U+2026: `Working` cut to `Working…` is one of their signs of a
//     running turn. CUT stands for it instead.

/** The word config/nexus-theme holds to switch the screen on. */
export const THEME_WORD = "protoss";

/** Stands where words were cut. */
export const CUT = "⋯";

/** Which color a run of text takes; `plain` is the terminal's own. */
export type Paint = "gold" | "blue" | "red" | "plain";
export type Run = { text: string; paint: Paint; isBold?: true; isDim?: true };
export type Palette = Record<Exclude<Paint, "plain">, string> & { isLight: boolean };

/** For a dark ground, and darker ones that can be read on a light ground. Red is what needs the owner. */
export const DARK: Palette = { gold: "#ffd75f", blue: "#5fafff", red: "#ff6b6b", isLight: false };
export const LIGHT: Palette = { gold: "#875f00", blue: "#005faf", red: "#af0000", isLight: true };

const COUNT_NAMES = ["archons", "probes", "observers"] as const;
/** How many are working; one that could not be read is absent. */
export type Counts = Partial<Record<(typeof COUNT_NAMES)[number], number>>;

/** The counts in what `nexus working` prints. */
export function parseCounts(output: string): Counts {
  const counts: Counts = {};
  for (const name of COUNT_NAMES) {
    const count = new RegExp(`^${name} (\\d+)$`, "m").exec(output)?.[1];
    if (count !== undefined) counts[name] = Number(count);
  }
  return counts;
}

const WIDE = /[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe6f\uff00-\uff60\uffe0-\uffe6]|\p{Emoji_Presentation}/u;

/** The columns a text takes. */
export function widthOf(text: string): number {
  let width = 0;
  for (const char of text) width += WIDE.test(char) ? 2 : 1;
  return width;
}

export function runsWidth(runs: readonly Run[]): number {
  return runs.reduce((width, run) => width + widthOf(run.text), 0);
}

/** How full a chat is; `tokens` is absent until its first answer, and again after it compacts. */
export type Context = { tokens?: number | undefined; window: number; compactsAt?: number | undefined };

/** The energy left, in percent: 100 for an empty chat, 0 where it compacts, or where the window ends if it never does. */
export function energyOf({ tokens = 0, window, compactsAt = window }: Context): number {
  return Math.min(100, Math.max(0, Math.round(100 * (1 - tokens / compactsAt))));
}

/** Whether so little of something is left, in percent, that it is shown in red. */
export function isLow(left: number): boolean {
  return left < 20;
}

/** What is left of a usage limit, in percent, and when it is whole again. */
export type Limit = { left: number; resetsAt?: number };
export type Limits = { weekly?: Limit; fiveHour?: Limit };

/** How much of a limit is used, in percent, and when it is whole again, as a tool or a file gives it. */
export type Reading = { percentUsed: number; resetsAt?: string | undefined };

/** What a reading leaves of a limit. One whose reset has passed was read of the window before. */
export function limitOf(reading: Reading | undefined, now: number): Limit | undefined {
  if (reading === undefined) return undefined;
  const left = Math.min(100, Math.max(0, Math.round(100 - reading.percentUsed)));
  const resetsAt = Date.parse(reading.resetsAt ?? "");
  if (Number.isNaN(resetsAt)) return { left };
  return resetsAt > now ? { left, resetsAt } : undefined;
}

/** The two limits the status line shows, without one that has no reading. */
export function limitsOf(weekly: Reading | undefined, fiveHour: Reading | undefined, now: number): Limits {
  const [week, hours] = [limitOf(weekly, now), limitOf(fiveHour, now)];
  return { ...(week && { weekly: week }), ...(hours && { fiveHour: hours }) };
}

const DAY_MS = 86_400_000;

/** The weekday of a time more than a day away, or nothing for one before that. */
export function resetDay(resetsAt: number, now: number): string | undefined {
  if (resetsAt - now <= DAY_MS) return undefined;
  return new Date(resetsAt).toLocaleDateString("en-US", { weekday: "short" });
}

/** A time of the day as `4:30 PM`. */
export function clockText(moment: Date): string {
  return moment.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
}

const BAR_STEPS = 10;
const GAP: Run = { text: "   ", paint: "plain" };

function limitRuns(name: string, { left }: Limit): Run[] {
  return [
    { text: `${name} `, paint: "blue" },
    { text: `${left}%`, paint: isLow(left) ? "red" : "gold" },
    { text: " left", paint: "plain" },
  ];
}

/** The open cards, for a line that is all the screen there is: how many, and the one it names. `title` is absent without a card. */
export type Waiting = { count: number; title?: string | undefined; isNew: boolean };

/**
 * What the status line can say; a part that is not known is absent. `board` holds the keys that
 * open the board. `waiting` is for a tool that shows the open cards nowhere else. `running` is the
 * sign by which the tools that read this window know a running turn, while the line has to carry it.
 */
export type Status = {
  model?: string | undefined;
  effort?: string | undefined;
  energy?: number | undefined;
  limits: Limits;
  board?: string | undefined;
  waiting?: Waiting | undefined;
  running?: string | undefined;
};

const signRuns = (sign: string): Run[] => [{ text: sign, paint: "plain", isDim: true }];

/** The parts of the status line, in the order they go when it does not fit. */
const PARTS = ["fiveHour", "time", "effort", "day", "weekly", "title", "bar", "energy", "board", "count"] as const;
type Part = (typeof PARTS)[number];
/** The same while a card is new: its title is the alert, and outlasts all but the number. */
const PARTS_WHILE_NEW: readonly Part[] = [...PARTS.filter((part) => part !== "title" && part !== "count"), "title", "count"];

/** The fewest columns the title of a card is cut to in the status line; with less room another part goes. */
const LEAST_TITLE = 20;

/** The name of the board between two eyes, and the keys that open it. */
function boardRuns(keys: string): Run[] {
  return [
    { text: "◉ OBSERVATORY", paint: "gold", isBold: true },
    { text: `  ${keys} `, paint: "plain" },
    { text: "◉", paint: "gold", isBold: true },
  ];
}

/** How many cards are open, as `head` says it, and the title of one, or that there is none. */
function waitingRuns({ count, title, isNew }: Waiting, head: readonly Run[], hasTitle: boolean): Run[] {
  if (count === 0) return hasTitle ? NOTHING : [];
  if (!hasTitle || title === undefined) return [...head];
  return [...head, { text: "  ", paint: "plain" }, ...(isNew ? NEW_MARK : []), { text: title, paint: "plain" }];
}

function statusWith(parts: ReadonlySet<Part>, status: Status, head: readonly Run[], now: number): Run[] {
  const { model, energy, limits: { weekly, fiveHour }, board, waiting } = status;
  const runs: Run[] = [{ text: "◈ NEXUS", paint: "gold" }];
  if (model !== undefined) runs.push({ text: `  ${model}`, paint: "plain" });
  if (status.effort !== undefined && parts.has("effort")) runs.push({ text: ` ${status.effort}`, paint: "plain", isDim: true });
  if (board !== undefined && parts.has("board")) runs.push(GAP, ...boardRuns(board));
  if (waiting !== undefined && parts.has("count")) {
    const said = waitingRuns(waiting, head, parts.has("title"));
    if (said.length > 0) runs.push(GAP, ...said);
  }
  if (energy !== undefined && parts.has("energy")) {
    const steps = Math.floor(energy / BAR_STEPS);
    runs.push(GAP, { text: "energy ", paint: "blue" });
    if (parts.has("bar")) {
      runs.push({ text: `${"▰".repeat(steps)}${"▱".repeat(BAR_STEPS - steps)} `, paint: isLow(energy) ? "red" : "blue" });
    }
    runs.push({ text: `${energy}%`, paint: isLow(energy) ? "red" : "gold" });
  }
  if (weekly !== undefined && parts.has("weekly")) {
    runs.push(GAP, ...limitRuns("weekly limit", weekly));
    if (weekly.resetsAt !== undefined) {
      const day = parts.has("day") ? resetDay(weekly.resetsAt, now) : undefined;
      const time = parts.has("time") ? clockText(new Date(weekly.resetsAt)) : undefined;
      const reset = [day, time].filter((each) => each !== undefined).join(" ");
      if (reset !== "") runs.push({ text: `, resets ${reset}`, paint: "plain" });
    }
  }
  if (fiveHour !== undefined && parts.has("fiveHour")) runs.push(GAP, ...limitRuns("5 hour limit", fiveHour));
  if (status.running !== undefined) runs.push(GAP, ...signRuns(status.running));
  return runs;
}

/** The status line's one row, with as many of its parts as fit. */
export function statusRuns(status: Status, columns: number, now: number): Run[] {
  const { waiting } = status;
  const heads = needsHeads(waiting?.count ?? 0);
  const order = waiting?.isNew ? PARTS_WHILE_NEW : PARTS;
  for (let gone = 0; gone < order.length; gone += 1) {
    const parts = new Set(order.slice(gone));
    const title = parts.has("title") ? waiting?.title : undefined;
    const withTitle = (words: string, head: readonly Run[]) =>
      statusWith(parts, waiting && title !== undefined ? { ...status, waiting: { ...waiting, title: words } } : status, head, now);
    // A title takes the columns the other parts leave.
    const room = columns - runsWidth(withTitle("", heads.short));
    if (room >= Math.min(widthOf(title ?? ""), LEAST_TITLE)) return headed(heads, columns, (head) => withTitle(fitted(title ?? "", room), head));
  }
  const least = statusWith(new Set(), status, heads.short, now);
  if (status.running === undefined || runsWidth(least) <= columns) return least;
  // The sign is never what goes.
  return signRuns(status.running);
}

/**
 * The keys that open the board, from the block it adds to herdr's settings file: a key pressed
 * alone, as `opt + a`, or else the one after the prefix set there or herdr's own, as `ctrl+b a`.
 * Nothing without the block.
 */
export function boardKeys(settings: string, isMac: boolean): string | undefined {
  const block = /^# >>> nexus board\b[^]*?^# <<< nexus board$/m.exec(settings)?.[0] ?? "";
  const keys = [...block.matchAll(/^key\s*=\s*"([^"]+)"/gm)].map(([, key = ""]) => key);
  const alone = keys.find((key) => !key.startsWith("prefix+"));
  if (alone !== undefined) return (isMac ? alone.replace(/\balt\+/, "opt+") : alone).split("+").join(" + ");
  const prefix = /^prefix\s*=\s*"([^"]+)"/m.exec(settings)?.[1] ?? "ctrl+b";
  return keys[0]?.replace("prefix+", `${prefix} `);
}

/** A card that waits for the owner. */
export type Card = { id: string; title: string };

/**
 * The cards `nexus waiting list` prints, the newest first. A key is one home's own, so a second
 * card with the same one gets an id of its own.
 */
export function parseCards(list: string): Card[] {
  const cards: Card[] = [];
  const seen = new Map<string, number>();
  for (const line of list.split("\n")) {
    const [, key = "", title = ""] = /^([^\t]+)\t(.*)$/.exec(line) ?? [];
    if (title.trim() === "") continue;
    const count = (seen.get(key) ?? 0) + 1;
    seen.set(key, count);
    cards.push({ id: `${key} ${count}`, title: title.trim() });
  }
  return cards.reverse();
}

function cutTo(text: string, columns: number): string {
  let kept = "";
  for (const char of text) {
    if (widthOf(kept + char) > columns - widthOf(CUT)) break;
    kept += char;
  }
  return `${kept.trimEnd()}${CUT}`;
}

/** The text whole where it fits, or else cut. */
function fitted(text: string, columns: number): string {
  return widthOf(text) <= columns ? text : cutTo(text, columns);
}

/** What the screen says in place of the cards while none is open. */
export const AT_PEACE = "The Khala is at peace";
const NOTHING: Run[] = [{ text: AT_PEACE, paint: "blue" }];

const tasksText = (count: number): string => (count === 1 ? "1 task" : `${count} tasks`);

/** The sentence that says how many cards are open. */
function needsText(count: number): string {
  return `${tasksText(count)} ${count === 1 ? "needs" : "need"} your attention`;
}

/** What stands before the titles of cards: all of it, and the few words for a row without room for that. */
type Heads = { whole: readonly Run[]; short: readonly Run[] };

function headsOf(whole: string, count: number): Heads {
  const inRed = (text: string): Run[] => [{ text, paint: "red", isBold: true }];
  return { whole: inRed(whole), short: inRed(tasksText(count)) };
}

const needsHeads = (count: number): Heads => headsOf(needsText(count), count);

/** A row under its whole head where that fits, or else under the short one, for which the rest of the row was fitted. */
function headed({ whole, short }: Heads, columns: number, rowWith: (head: readonly Run[]) => Run[]): Run[] {
  const row = rowWith(whole);
  return runsWidth(row) <= columns ? row : rowWith(short);
}

/** Stands before the title of a card that just opened. */
const NEW_MARK: Run[] = [{ text: "new ", paint: "red", isBold: true }];

/** The rows the open cards take at most, the number above them included. */
const MOST_LINES = 5;
const BETWEEN = " · ";

/**
 * The open cards beside the orb: how many there are, then their titles, whole ones side by
 * side as far as they fit, and how many more there are where the rows end. `newIds` are marked.
 */
export function needsLines(cards: readonly Card[], newIds: ReadonlySet<string>, columns: number, rows: number): Run[][] {
  if (cards.length === 0) return [NOTHING];
  const head = [headed(needsHeads(cards.length), columns, (runs) => [...runs])];
  const pieces = cards.map(({ id, title }): Run[] => {
    const mark: Run[] = newIds.has(id) ? NEW_MARK : [];
    const room = columns - runsWidth(mark);
    return [...mark, { text: fitted(title, room), paint: "plain" }];
  });
  for (let shown = pieces.length; shown > 0; shown -= 1) {
    const more: Run[][] = shown < pieces.length ? [[{ text: `+${pieces.length - shown} more`, paint: "plain" }]] : [];
    const lines: Run[][] = [];
    for (const piece of [...pieces.slice(0, shown), ...more]) {
      const last = lines[lines.length - 1];
      if (last === undefined || runsWidth(last) + widthOf(BETWEEN) + runsWidth(piece) > columns) lines.push([...piece]);
      else last.push({ text: BETWEEN, paint: "plain" }, ...piece);
    }
    if (lines.length < Math.min(MOST_LINES, rows)) return [...head, ...lines];
  }
  return head;
}

/** The one line that says which cards just opened. */
export function alertRuns(cards: readonly Card[], columns: number): Run[] {
  const heads = headsOf("needs your attention", cards.length);
  const more = cards.length > 1 ? `${BETWEEN}+${cards.length - 1} more` : "";
  const title = cards[0]?.title ?? "";
  const room = columns - runsWidth(heads.short) - widthOf(`  ${more}`);
  return headed(heads, columns, (head) => [...head, { text: `  ${fitted(title, room)}${more}`, paint: "plain" }]);
}

/** "6 archons, 4 probes and 1 observer on duty", without those that nobody is. */
export function dutyText(counts: Counts): string {
  const known = COUNT_NAMES.flatMap((name) => {
    const count = counts[name] ?? 0;
    return count === 0 ? [] : [`${count} ${count === 1 ? name.slice(0, -1) : name}`];
  });
  if (known.length === 0) return "";
  const last = known[known.length - 1];
  return known.length === 1 ? `${last} on duty` : `${known.slice(0, -1).join(", ")} and ${last} on duty`;
}

/** The words a chat starts with, beside the Nexus or, in a narrow window, alone. */
export function startLines(counts: Counts, cards: number): Run[][] {
  const duty = dutyText(counts);
  const lines: Run[][] = [
    [{ text: "N E X U S", paint: "gold", isBold: true }],
    [{ text: "En taro Adun, Hierarch.", paint: "plain" }],
  ];
  if (duty !== "") lines.push([{ text: duty, paint: "blue" }]);
  if (cards > 0) lines.push([{ text: needsText(cards), paint: "red" }]);
  return lines;
}

/** The fewest columns an item is cut to; with less room the row keeps the number alone. */
const SHORTEST_ITEM = 8;

/** The open cards in one row, where there is no room for the orb: whole titles while they fit, then how many more there are. */
export function needsRow(cards: readonly Card[], columns: number): Run[] {
  if (cards.length === 0) return NOTHING;
  const items = cards.map((card) => card.title);
  const heads = needsHeads(items.length);
  const room = columns - runsWidth(heads.short) - widthOf(GAP.text);
  const rowOf = (words: string) => headed(heads, columns, (head) => [...head, GAP, { text: words, paint: "plain" }]);
  const more = (shown: number) => (shown < items.length ? ` · +${items.length - shown} more` : "");
  for (let shown = items.length; shown > 0; shown -= 1) {
    const words = `${items.slice(0, shown).join(" · ")}${more(shown)}`;
    if (widthOf(words) <= room) return rowOf(words);
  }
  const roomForFirst = room - widthOf(more(1));
  if (roomForFirst < SHORTEST_ITEM) return headed(heads, columns, (head) => [...head]);
  return rowOf(`${cutTo(items[0] ?? "", roomForFirst)}${more(1)}`);
}

const WORKING_WORDS = [
  "Warping in",
  "Consulting the Khala",
  "Charging shields",
  "Aligning pylons",
  "Tuning the crystals",
  "Opening the gateway",
  "Folding space",
  "Gathering psi",
  "Lighting the beacon",
  "Weaving photons",
  "Waking the archives",
  "Tracing warp paths",
] as const;

/** The working word of a turn, always the same one for the same seed. */
export function workingWord(seed: string): string {
  let sum = 0;
  for (const char of seed) sum = (sum * 31 + (char.codePointAt(0) ?? 0)) % 65521;
  return WORKING_WORDS[sum % WORKING_WORDS.length] ?? WORKING_WORDS[0];
}
