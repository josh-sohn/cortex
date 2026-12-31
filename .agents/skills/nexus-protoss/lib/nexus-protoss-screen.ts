// What the Protoss screen says and how it fits a width. Nothing here touches the engine:
// ../hooks/register.ts reads the session and the home, and draws what these return.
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
const DARK: Palette = { gold: "#ffd75f", blue: "#5fafff", red: "#ff6b6b", isLight: false };
const LIGHT: Palette = { gold: "#875f00", blue: "#005faf", red: "#af0000", isLight: true };

/**
 * The colors for Claude Code's `theme` setting. `auto` does not say which ground Claude Code
 * found, so there the terminal's own COLORFGBG decides (`<text>;<ground>`, where 7 and 15 are
 * the light grounds), and without it the ground is taken for dark, as Claude Code does.
 */
export function paletteFor(theme: unknown, colorFgBg: string | undefined): Palette {
  const name = typeof theme === "string" ? theme : "";
  if (name.startsWith("light")) return LIGHT;
  if (name.startsWith("dark")) return DARK;
  return /;(7|15)$/.test(colorFgBg ?? "") ? LIGHT : DARK;
}

/** `claude-opus-5-6` as a person writes it, `Opus 5.6`; any other id as it is. */
export function modelName(id: string): string {
  const parts = /claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?![\d])/.exec(id);
  if (parts === null) return id;
  const [, family = "", major = "", minor] = parts;
  return `${family.charAt(0).toUpperCase()}${family.slice(1)} ${major}${minor === undefined ? "" : `.${minor}`}`;
}

/**
 * The effort in what Claude Code's header says of the session's model, `Opus 5.6 with xhigh effort`.
 * Nothing for a model without one, or where the header speaks of another model.
 */
export function effortOf(header: string, model: string): string | undefined {
  return header.startsWith(model) ? / with (\S+) effort$/.exec(header)?.[1] : undefined;
}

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

function runsWidth(runs: readonly Run[]): number {
  return runs.reduce((width, run) => width + widthOf(run.text), 0);
}

/** What Claude Code keeps free of a window for the summary when it applies the override. */
const SUMMARY_RESERVE = 20_000;

/**
 * The tokens a chat compacts at. `threshold` is what Claude Code answers, which leaves out the
 * percentage of CLAUDE_AUTOCOMPACT_PCT_OVERRIDE although it compacts there; the earlier one counts.
 */
export function compactionPoint(threshold: number, window: number, override: string | undefined): number {
  const percent = Number(override);
  if (!(percent > 0 && percent <= 100)) return threshold;
  return Math.min(threshold, Math.floor(((window - SUMMARY_RESERVE) * percent) / 100));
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

/** The limits in Claude Code's own readings. One whose reset has passed was read of the window before. */
export function parseLimits(readings: readonly { kind: string; percentUsed: number; resetsAt?: string }[], now: number): Limits {
  const limitOf = (kind: string): Limit | undefined => {
    const reading = readings.find((each) => each.kind === kind);
    if (reading === undefined) return undefined;
    const left = Math.min(100, Math.max(0, Math.round(100 - reading.percentUsed)));
    const resetsAt = Date.parse(reading.resetsAt ?? "");
    if (Number.isNaN(resetsAt)) return { left };
    return resetsAt > now ? { left, resetsAt } : undefined;
  };
  const weekly = limitOf("seven_day");
  const fiveHour = limitOf("five_hour");
  return { ...(weekly && { weekly }), ...(fiveHour && { fiveHour }) };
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

/**
 * What the status line can say; `board` holds the keys that open the board, and `isMarked` says
 * that a turn runs which the footer does not show.
 */
export type Status = { model: string; effort?: string | undefined; energy: number; limits: Limits; board?: string | undefined; isMarked?: boolean };

/**
 * What Claude Code's own footer says while a turn runs, and drops while text is typed. The tools
 * that read this window take it for the sign of the turn, and look for it in the last twelve rows.
 */
export const RUNNING = "esc to interrupt";
const MARK: Run[] = [GAP, { text: RUNNING, paint: "plain", isDim: true }];

/** The parts of the status line, in the order they go when it does not fit. */
const PARTS = ["fiveHour", "time", "effort", "day", "weekly", "bar", "energy", "board"] as const;

/** The name of the board between two eyes, and the keys that open it. */
function boardRuns(keys: string): Run[] {
  return [
    { text: "◉ OBSERVATORY", paint: "gold", isBold: true },
    { text: `  ${keys} `, paint: "plain" },
    { text: "◉", paint: "gold", isBold: true },
  ];
}

function statusWith(parts: ReadonlySet<(typeof PARTS)[number]>, status: Status, now: number): Run[] {
  const { energy, limits: { weekly, fiveHour }, board } = status;
  const runs: Run[] = [
    { text: "◈ NEXUS", paint: "gold" },
    { text: `  ${status.model}`, paint: "plain" },
  ];
  if (status.effort !== undefined && parts.has("effort")) runs.push({ text: ` ${status.effort}`, paint: "plain", isDim: true });
  if (board !== undefined && parts.has("board")) runs.push(GAP, ...boardRuns(board));
  if (parts.has("energy")) {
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
  if (status.isMarked === true) runs.push(...MARK);
  return runs;
}

/** The status line's one row, with as many of its parts as fit. */
export function statusRuns(status: Status, columns: number, now: number): Run[] {
  for (let gone = 0; gone < PARTS.length; gone += 1) {
    const runs = statusWith(new Set(PARTS.slice(gone)), status, now);
    if (runsWidth(runs) <= columns) return runs;
  }
  const least = statusWith(new Set(), status, now);
  if (status.isMarked !== true || runsWidth(least) <= columns) return least;
  // The mark is never what goes.
  return MARK.slice(1);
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

/** What the screen says in place of the cards while none is open. */
export const AT_PEACE = "The Khala is at peace";
const NOTHING: Run[] = [{ text: AT_PEACE, paint: "blue" }];

function needsHead(count: number): Run[] {
  return [{ text: `needs you ${count}`, paint: "red", isBold: true }];
}

/** The rows the open cards take at most, the number above them included. */
const MOST_LINES = 5;
const BETWEEN = " · ";

/**
 * The open cards beside the orb: how many there are, then their titles, whole ones side by
 * side as far as they fit, and how many more there are where the rows end. `newIds` are marked.
 */
export function needsLines(cards: readonly Card[], newIds: ReadonlySet<string>, columns: number, rows: number): Run[][] {
  if (cards.length === 0) return [NOTHING];
  const head = [needsHead(cards.length)];
  const pieces = cards.map(({ id, title }): Run[] => {
    const mark: Run[] = newIds.has(id) ? [{ text: "new ", paint: "red", isBold: true }] : [];
    const room = columns - runsWidth(mark);
    return [...mark, { text: widthOf(title) <= room ? title : cutTo(title, room), paint: "plain" }];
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
  const head: Run = { text: "needs you", paint: "red", isBold: true };
  const more = cards.length > 1 ? `${BETWEEN}+${cards.length - 1} more` : "";
  const title = cards[0]?.title ?? "";
  const room = columns - widthOf(`${head.text}  ${more}`);
  return [head, { text: `  ${widthOf(title) <= room ? title : cutTo(title, room)}${more}`, paint: "plain" }];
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
  if (cards > 0) lines.push([{ text: cards === 1 ? "1 thing needs you" : `${cards} things need you`, paint: "red" }]);
  return lines;
}

/** The fewest columns an item is cut to; with less room the row keeps the number alone. */
const SHORTEST_ITEM = 8;

/** The open cards in one row, where there is no room for the orb: whole titles while they fit, then how many more there are. */
export function needsRow(cards: readonly Card[], columns: number): Run[] {
  if (cards.length === 0) return NOTHING;
  const items = cards.map((card) => card.title);
  const head = needsHead(items.length);
  const room = columns - runsWidth(head) - widthOf(GAP.text);
  const more = (shown: number) => (shown < items.length ? ` · +${items.length - shown} more` : "");
  for (let shown = items.length; shown > 0; shown -= 1) {
    const words = `${items.slice(0, shown).join(" · ")}${more(shown)}`;
    if (widthOf(words) <= room) return [...head, GAP, { text: words, paint: "plain" }];
  }
  const roomForFirst = room - widthOf(more(1));
  if (roomForFirst < SHORTEST_ITEM) return head;
  return [...head, GAP, { text: `${cutTo(items[0] ?? "", roomForFirst)}${more(1)}`, paint: "plain" }];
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

/**
 * The working word that stands for the one Claude Code sampled for the turn, so it changes when
 * that does and stays through the turn as that does. Anything but a single word is not one of
 * its samples but something the line has to say, and is left alone.
 */
export function workingWord(sampled: string): string {
  if (!/^\S+$/.test(sampled)) return sampled;
  let sum = 0;
  for (const char of sampled) sum = (sum * 31 + (char.codePointAt(0) ?? 0)) % 65521;
  return WORKING_WORDS[sum % WORKING_WORDS.length] ?? sampled;
}

/** A turn's length as Claude Code writes it: `3s`, `1m 4s`, `2h 0m 5s`. */
export function durationText(durationMs: number): string {
  const seconds = durationMs < 60_000 ? Math.floor(durationMs / 1000) : Math.round(durationMs / 1000);
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  if (hours > 0) return `${hours}h ${minutes}m ${seconds % 60}s`;
  return minutes > 0 ? `${minutes}m ${seconds % 60}s` : `${seconds}s`;
}

/** How far a turn's end may lie from its start plus its length for the two to be one turn. */
const SAME_TURN_MS = 3000;

/** Whether a closing line drawn now closes the turn that began at `startedAt`. */
export function closesTurn(startedAt: number | undefined, durationMs: number, now: number): boolean {
  return startedAt !== undefined && Math.abs(startedAt + durationMs - now) < SAME_TURN_MS;
}
