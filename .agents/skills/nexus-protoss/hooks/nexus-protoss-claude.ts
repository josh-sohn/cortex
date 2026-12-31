// How Claude Code says what the Protoss screen shows: its theme, models, efforts, limits,
// compaction, working words and turns, turned into what ../lib/ takes from any tool.
// Nothing here touches the engine; register.ts beside this file does.
import { DARK, LIGHT, limitsOf, workingWord, type Limits, type Palette } from "../lib/nexus-protoss-screen.ts";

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

/** The limits in Claude Code's own readings. */
export function parseLimits(readings: readonly { kind: string; percentUsed: number; resetsAt?: string }[], now: number): Limits {
  const readingOf = (kind: string) => readings.find((each) => each.kind === kind);
  return limitsOf(readingOf("seven_day"), readingOf("five_hour"), now);
}

/**
 * What Claude Code's own footer says while a turn runs, and drops while text is typed. The tools
 * that read this window take it for the sign of the turn, and look for it in the last twelve rows.
 */
export const RUNNING = "esc to interrupt";

/**
 * The working word that stands for the one Claude Code sampled for the turn, so it changes when
 * that does and stays through the turn as that does. Anything but a single word is not one of
 * its samples but something the line has to say, and is left alone.
 */
export function wordFor(sampled: string): string {
  return /^\S+$/.test(sampled) ? workingWord(sampled) : sampled;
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
