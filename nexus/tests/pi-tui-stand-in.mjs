// pi-tui-stand-in.mjs - stands in for the three names .pi/extensions/nexus-protoss.ts takes from
// @earendil-works/pi-tui. Like Pi 1.12.0 it counts no column for a color code and three for a tab.

const PIECE = /\x1b\[[0-9;]*m|./gsu;
const WIDE = /[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uff00-\uff60]|\p{Emoji_Presentation}/u;

function columnsOf(piece) {
  if (piece.startsWith("\x1b[")) return 0;
  if (piece === "\t") return 3;
  return WIDE.test(piece) ? 2 : 1;
}

export function visibleWidth(text) {
  return (text.match(PIECE) ?? []).reduce((width, piece) => width + columnsOf(piece), 0);
}

export function truncateToWidth(text, width, ellipsis = "...") {
  if (ellipsis !== "") throw new Error("the stand-in cuts without an ellipsis only");
  let [kept, used, isFull] = ["", 0, false];
  for (const piece of text.match(PIECE) ?? []) {
    isFull ||= used + columnsOf(piece) > width;
    if (isFull && !piece.startsWith("\x1b[")) continue;
    kept += piece;
    used += columnsOf(piece);
  }
  return kept;
}

export const parseColor = (color) => color;
