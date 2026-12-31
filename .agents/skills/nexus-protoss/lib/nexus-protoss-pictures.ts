// The pictures of the Protoss screen: the Nexus a chat starts with, in three sizes, and the
// pylon above the prompt. Nothing here touches the engine.
//
// A picture is fixed rows of letters, each a color of its table, and `.` is the window's own
// ground. Two rows of letters make one row of the window, because a half block shows two
// colors in a cell. The Nexus is `draw_nexus` of nexus/bin/nexus_base.py at the sizes 1, 1.5
// and 2.4, with its shades brought down to the ones below. All of it is our own drawing.

import { isLow } from "./nexus-protoss-screen";

const NEXUS_COLORS = {
  A: "#d2ecff",
  B: "#c1e2ff",
  C: "#b3dbff",
  D: "#a8d5ff",
  E: "#9cceff",
  F: "#89c5ff",
  G: "#6fb7ff",
  H: "#55a0ed",
  I: "#4e96e1",
  J: "#478bd5",
  K: "#4080c8",
  L: "#3874ba",
  M: "#2e66a9",
  N: "#fad25c",
  O: "#edc657",
  P: "#e4be53",
  Q: "#dbb54e",
  R: "#d2ad4b",
  S: "#c7a246",
  T: "#b9963f",
  U: "#ac8638",
  V: "#b57f2b",
  W: "#aa7828",
  X: "#9f742b",
  Y: "#996b23",
  Z: "#8c611f",
  a: "#6c491b",
  b: "#69461a",
  c: "#664519",
  d: "#644318",
  e: "#624217",
  f: "#604017",
  g: "#5e3f16",
  h: "#5c3d15",
  i: "#593c14",
} as const;
const SMALL = [
  "........A........",
  "........A........",
  ".......EAL.......",
  ".......CAK.......",
  "......ECAJM......",
  "..X...EBAIL...X..",
  "..U..GFCAIKM..U..",
  "..T...FDAIL...T..",
  "..S...GEAJM...S..",
  "..R....EAK....R..",
  "...P...FAL...P...",
  "...ON...A...NO...",
  "....N...A...N....",
  "....TSQONOQST....",
  "..ZZYXWVVVWXYZZ..",
  "ihgedcbaaabcdeghi",
];
const MIDDLE = [
  "............A............",
  "............A............",
  "...........EAL...........",
  "...........CAK...........",
  "..........ECAJM..........",
  "..........EBAIL..........",
  ".........FDBAIKM.........",
  "...X.....ECBAIKM.....X...",
  "...X....FECBAHJLM....X...",
  "...U....GFECAHJLM....U...",
  "...U....GFECAHJLM....U...",
  "...T.....GECAIKM.....T...",
  "...S.....GFCAIKM.....S...",
  "...R......FDAIL......R...",
  "...RQ.....GEAJM.....QR...",
  "....P......EAK......P....",
  "....OO.....FAL.....OO....",
  ".....N......A......N.....",
  "......N.....A.....N......",
  "......TTSQPONOPQSTT......",
  "......TTSQPONOPQSTT......",
  "...ZZZYYXWWVVVWWXYYZZZ...",
  "ihhgfedccbaaaaabccdefghhi",
  "ihhgfedccbaaaaabccdefghhi",
];
const LARGE = [
  "...................A...................",
  "...................A...................",
  "..................DAK..................",
  "..................CAJ..................",
  ".................EBAJL.................",
  ".................DBAIL.................",
  "................FDBAIKM................",
  "................ECBAIKL................",
  "...............FECBAHJLM...............",
  "...............EDCAAHJKM...............",
  "..............FEDBAAHJKLM..............",
  ".....X........FECBAAHIKLM........X.....",
  ".....X.......FEDCBAAHIJLMM.......X.....",
  "....UU.......FEDCBAAHIJKLM.......UU....",
  "....U.......GGFFECBAHIJKLMM.......U....",
  "....U........GGFECBAHIJKLM........U....",
  "....T........GGFEDBAHIJLMM........T....",
  "....T.........GFEDBAHIKLM.........T....",
  "....S.........GGFDBAHJKLM.........S....",
  "....SS.........GFDBAHJKM.........SS....",
  "....TS.........GFECAHJLM.........ST....",
  "....TR..........GECAIKL..........RT....",
  "....SQQ.........GFCAIKM.........QQS....",
  ".....SQ..........FDAIL..........QS.....",
  ".....RPP.........GDAJL.........PPR.....",
  "......QO..........EAJ..........OQ......",
  "......QOO.........FAK.........OOQ......",
  ".......PNN.........A.........NNP.......",
  ".......QON.........A.........NOQ.......",
  ".......QON...................NOQ.......",
  ".......................................",
  "..........TTSRQQPONNNOPQQRSTT..........",
  "..........TTSRQQPONNNOPQQRSTT..........",
  ".....ZZZZYYYXXWWWVVVVVWWWXXYYYZZZZ.....",
  ".....ZZZZYYYXXWWWVVVVVWWWXXYYYZZZZ.....",
  "iihhgffeeddccbbbaaaaaaabbbccddeeffghhii",
  "iihhgffeeddccbbbaaaaaaabbbccddeeffghhii",
  "iihhgffeeddccbbbaaaaaaabbbccddeeffghhii",
];

/** Cells of one row that have the same colors. */
export type Cells = { text: string; color?: string; backgroundColor?: string };
/** A picture as rows of cells. A `Raster` would round every color to one of 16 shades a channel. */
export type Picture = { columns: number; rows: readonly (readonly Cells[])[] };
type Colors = Readonly<Record<string, string>>;

function cellOf(upper: string | undefined, lower: string | undefined): Cells {
  if (upper !== undefined) return { text: "▀", color: upper, ...(lower === undefined ? {} : { backgroundColor: lower }) };
  return lower === undefined ? { text: " " } : { text: "▄", color: lower };
}

function pictureOf(points: readonly string[], colors: Colors): Picture {
  const columns = points[0]?.length ?? 0;
  const rows: Cells[][] = [];
  for (let y = 0; y < points.length; y += 2) {
    const row: Cells[] = [];
    for (let x = 0; x < columns; x += 1) {
      const cell = cellOf(colors[points[y]?.[x] ?? ""], colors[points[y + 1]?.[x] ?? ""]);
      const last = row[row.length - 1];
      const isSame = last?.text[0] === cell.text && last.color === cell.color && last.backgroundColor === cell.backgroundColor;
      if (last !== undefined && isSame) last.text += cell.text;
      else row.push(cell);
    }
    rows.push(row);
  }
  return { columns, rows };
}

/** The Nexus, the largest first. */
export const NEXUS_PICTURES: readonly Picture[] = [LARGE, MIDDLE, SMALL].map((points) => pictureOf(points, NEXUS_COLORS));

/** The crystal of the Nexus alone, as small as it still reads as one. */
const PYLON = [
  "...A...",
  "..CAK..",
  "..CAK..",
  ".EBAIL.",
  "FDBAIKM",
  "GECAIKM",
  ".GDAJM.",
  "..EAK..",
  "..FAL..",
  "...A...",
];
/** The rows of points that stay full however little is left, so that its red can be seen. */
const LAST_ROWS = 3;
/** The colors of those last rows while the energy is low. */
const LOW_COLORS = { A: "#ffd0c0", E: "#ff8a6b", F: "#ff8a6b", K: "#c84a35", L: "#c84a35" };
const OUTLINE = "x";
const OUTLINE_COLOR = "#3e5274";

export const PYLON_COLUMNS = 7;
export const PYLON_ROWS = 5;

/** The first and the last point of a row, without what is between them. */
function outlineOf(row: string): string {
  return row.replace(/[^.]+/, (points) =>
    points.length === 1 ? OUTLINE : `${OUTLINE}${".".repeat(points.length - 2)}${OUTLINE}`,
  );
}

/** The pylon filled to `energy` percent from below, its emptied part an outline, and red when little is left. */
export function pylonPicture(energy: number): Picture {
  const full = Math.max(LAST_ROWS, Math.round((energy / 100) * PYLON.length));
  const points = PYLON.map((row, index) => (index < PYLON.length - full ? outlineOf(row) : row));
  return pictureOf(points, { ...NEXUS_COLORS, ...(isLow(energy) ? LOW_COLORS : {}), [OUTLINE]: OUTLINE_COLOR });
}
