// What stands at the start of a chat and above its prompt: which picture fits, and the words beside it.
import { NEXUS_PICTURES, ORB_COLUMNS, ORB_ROWS, orbPicture, type Picture } from "./nexus-protoss-pictures.ts";
import { needsLines, needsRow, runsWidth, startLines, type Card, type Counts, type Run } from "./nexus-protoss-screen.ts";

/** Rows of words, beside a picture where one fits, both centered on each other. */
export type Drawing = { picture?: Picture | undefined; lines: readonly (readonly Run[])[] };

/** The empty columns between a picture and its words, and the fewest the words beside the orb get. */
export const PICTURE_GAP = 3;
const ORB_WORDS = 30;
/** The rows of the window that are not left to the picture a chat starts with. */
const ROWS_BESIDE_START = 16;

/** The start of a chat, with the largest Nexus that a window of this size has room for. */
export function startDrawing(counts: Counts, cards: number, columns: number, rows: number): Drawing {
  const lines = startLines(counts, cards);
  const words = Math.max(...lines.map(runsWidth));
  const picture = NEXUS_PICTURES.find(
    (each) => each.columns + PICTURE_GAP + words <= columns && each.rows.length + ROWS_BESIDE_START <= rows,
  );
  return { picture, lines };
}

/** What the place above the prompt shows; `cards` is absent until they could be read. */
export type Needs = { cards: readonly Card[] | undefined; newIds: ReadonlySet<string>; energy: number; isLight: boolean };

/** The psi orb beside the open cards, or the cards in one row where it has no room. Nothing for a row without words. */
export function needsDrawing({ cards, newIds, energy, isLight }: Needs, columns: number, rows: number): Drawing | undefined {
  const room = columns - ORB_COLUMNS - PICTURE_GAP;
  if (room < ORB_WORDS || rows < ORB_ROWS) return cards && { lines: [needsRow(cards, columns)] };
  return { picture: orbPicture(energy, isLight), lines: cards === undefined ? [] : needsLines(cards, newIds, room, rows) };
}
