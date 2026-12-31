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
export type Paint = "gold" | "blue" | "low" | "plain";
export type Run = { text: string; paint: Paint };
export type Palette = Record<Exclude<Paint, "plain">, string>;

/** Gold and blue on a dark ground, and darker ones that can be read on a light ground. */
const DARK: Palette = { gold: "#ffd75f", blue: "#5fafff", low: "error" };
const LIGHT: Palette = { gold: "#875f00", blue: "#005faf", low: "error" };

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

const BAR_STEPS = 10;
/** Under this much energy the bar and its number change color. */
const LOW_ENERGY = 20;
const GAP: Run = { text: "   ", paint: "plain" };

/**
 * The status line's one row: the name, the model, how much of the context window is left, and
 * who is working. What does not fit goes, the counts first, from the right, then the bar, then
 * the energy.
 */
export function statusRuns(
  session: { model: string; percentUsed: number | undefined; counts: Counts },
  columns: number,
): Run[] {
  const name: Run[] = [
    { text: "◈ NEXUS", paint: "gold" },
    { text: `  ${session.model}`, paint: "plain" },
  ];
  const choices: Run[][] = [name];
  if (session.percentUsed !== undefined) {
    const energy = Math.min(100, Math.max(0, Math.round(100 - session.percentUsed)));
    const isLow = energy < LOW_ENERGY;
    const steps = Math.floor(energy / BAR_STEPS);
    const label: Run = { text: "energy ", paint: "blue" };
    const number: Run = { text: `${energy}%`, paint: isLow ? "low" : "gold" };
    const bar: Run = { text: `${"▰".repeat(steps)}${"▱".repeat(BAR_STEPS - steps)} `, paint: isLow ? "low" : "blue" };
    choices.push([...name, GAP, label, number], [...name, GAP, label, bar, number]);
  }
  for (const countName of COUNT_NAMES) {
    const count = session.counts[countName];
    if (count === undefined) continue;
    const fuller = choices[choices.length - 1] ?? name;
    choices.push([...fuller, GAP, { text: `${countName} `, paint: "blue" }, { text: String(count), paint: "gold" }]);
  }
  return [...choices].reverse().find((runs) => runsWidth(runs) <= columns) ?? name;
}

/** The words of each item in the list `nexus waiting` keeps, in its order. */
export function parseWaiting(list: string | undefined): string[] {
  const items: string[] = [];
  for (const line of (list ?? "").split("\n")) {
    const words = line.slice(line.indexOf("\t") + 1).trim();
    if (line.includes("\t") && words !== "") items.push(words);
  }
  return items;
}

function cutTo(text: string, columns: number): string {
  let kept = "";
  for (const char of text) {
    if (widthOf(kept + char) > columns - widthOf(CUT)) break;
    kept += char;
  }
  return `${kept.trimEnd()}${CUT}`;
}

/** The fewest columns an item is cut to; with less room the row keeps the number alone. */
const SHORTEST_ITEM = 8;

/** The row above the prompt, or nothing without an item: whole items while they fit, then how many more there are. */
export function waitingRuns(items: readonly string[], columns: number): Run[] {
  if (items.length === 0) return [];
  const head: Run[] = [
    { text: "waiting on you ", paint: "blue" },
    { text: String(items.length), paint: "gold" },
  ];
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
