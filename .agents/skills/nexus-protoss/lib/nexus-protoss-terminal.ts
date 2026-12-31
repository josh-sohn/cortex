// The drawings of the Protoss screen as terminal text, for a tool that takes rows of it.
import { PICTURE_GAP, type Drawing } from "./nexus-protoss-drawings.ts";
import type { Palette, Run } from "./nexus-protoss-screen.ts";

export type Look = { color?: string | undefined; backgroundColor?: string | undefined; isBold?: boolean | undefined; isDim?: boolean | undefined };
/** Puts a look around a text; colors are `#rrggbb`. */
export type Styler = (text: string, look: Look) => string;

const channels = (color: string): string => [1, 3, 5].map((at) => parseInt(color.slice(at, at + 2), 16)).join(";");

/** For a terminal that shows every color. */
export const trueColor: Styler = (text, { color, backgroundColor, isBold, isDim }) => {
  const codes = [
    ...(isBold ? ["1"] : []),
    ...(isDim ? ["2"] : []),
    ...(color === undefined ? [] : [`38;2;${channels(color)}`]),
    ...(backgroundColor === undefined ? [] : [`48;2;${channels(backgroundColor)}`]),
  ];
  return codes.length === 0 ? text : `\x1b[${codes.join(";")}m${text}\x1b[0m`;
};

/** One row of colored runs. */
export function rowText(runs: readonly Run[], palette: Palette, style: Styler = trueColor): string {
  return runs
    .map(({ text, paint, isBold, isDim }) => style(text, { color: paint === "plain" ? undefined : palette[paint], isBold, isDim }))
    .join("");
}

/** The rows of a drawing, its picture and its words centered on each other. */
export function drawingRows({ picture, lines }: Drawing, palette: Palette, style: Styler = trueColor): string[] {
  const words = lines.map((line) => rowText(line, palette, style));
  if (picture === undefined) return words;
  const drawn = picture.rows.map((cells) => cells.map(({ text, ...look }) => style(text, look)).join(""));
  const height = Math.max(drawn.length, words.length);
  const [aboveDrawn, aboveWords] = [drawn, words].map((rows) => Math.round((height - rows.length) / 2)) as [number, number];
  return Array.from({ length: height }, (_, y) => {
    const word = words[y - aboveWords];
    const cells = drawn[y - aboveDrawn];
    if (word === undefined) return cells ?? "";
    return `${cells ?? " ".repeat(picture.columns)}${" ".repeat(PICTURE_GAP)}${word}`;
  });
}
