// The pictures of the Protoss screen: the Nexus a chat starts with, in three sizes, and the
// psi orb above the prompt. Nothing here touches the engine.
//
// A Nexus is fixed rows of letters, each a color of its table, and `.` is the window's own
// ground. Two rows of letters make one row of the window, because a half block shows two
// colors in a cell. It is `draw_nexus` of nexus/bin/nexus_base.py at the sizes 1, 1.5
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

/** Adds a cell to a row, to the ones before it where the colors are the same. */
function addCell(row: Cells[], cell: Cells): void {
  const last = row[row.length - 1];
  if (last !== undefined && last.color === cell.color && last.backgroundColor === cell.backgroundColor) last.text += cell.text;
  else row.push(cell);
}

function pictureOf(points: readonly string[]): Picture {
  const colors: Colors = NEXUS_COLORS;
  const columns = points[0]?.length ?? 0;
  const rows: Cells[][] = [];
  for (let y = 0; y < points.length; y += 2) {
    const row: Cells[] = [];
    for (let x = 0; x < columns; x += 1) addCell(row, cellOf(colors[points[y]?.[x] ?? ""], colors[points[y + 1]?.[x] ?? ""]));
    rows.push(row);
  }
  return { columns, rows };
}

/** The Nexus, the largest first. */
export const NEXUS_PICTURES: readonly Picture[] = [LARGE, MIDDLE, SMALL].map(pictureOf);

/** The psi orb: two currents that curl around a bright core, with dark between them, in braille dots. */
const ORB = [
  " ⣠⡴⠞⠛⠛⠳⢦⣄ ",
  "⣰⠏⢀⡴⠛⠛⠳⣦⠹⣆",
  "⣿ ⠸⠇⢾⡷⢰⡆ ⣿",
  "⠹⣆⠻⢦⣤⣤⠞⠁⣰⠏",
  " ⠙⠳⢦⣤⣤⡴⠞⠋ ",
];
/** What each of its cells is: `r` the rim, `c` a current, `C` the core. */
const ORB_PARTS = [
  " rrrrrrrr ",
  "rrccccccrr",
  "r ccCCcc r",
  "rrccccccrr",
  " rrrrrrrr ",
];

type OrbColors = { empty: string; r: string; c: string; C: string };
const ORB_COLORS = {
  dark: {
    full: { empty: "#2f3f5c", r: "#5fafff", c: "#89c5ff", C: "#d2ecff" },
    low: { empty: "#2f3f5c", r: "#c84a35", c: "#ff8a6b", C: "#ff8a6b" },
  },
  light: {
    full: { empty: "#c3cedf", r: "#2e7fd1", c: "#4a98e8", C: "#1f5fa8" },
    low: { empty: "#c3cedf", r: "#c84a35", c: "#e0694c", C: "#c84a35" },
  },
} as const satisfies Record<"dark" | "light", Record<"full" | "low", OrbColors>>;

export const ORB_COLUMNS = 10;
export const ORB_ROWS = ORB.length;
/** A cell of braille is four rows of dots. */
const DOT_ROWS = 4;
/** The rows of dots that stay full however little is left, so that their red can be seen. */
const LAST_DOT_ROWS = 4;

/** The rows, from 0 to 3, of the dots in a braille cell. */
function dotRowsOf(cell: string): number[] {
  const dots = (cell.codePointAt(0) ?? 0) - 0x2800;
  return [0, 1, 2, 0, 1, 2, 3, 3].filter((_, bit) => (dots >> bit) & 1);
}

/** The orb filled to `energy` percent from below. What is empty stays faint, and what is left turns red when it is little. */
export function orbPicture(energy: number, isLight: boolean): Picture {
  const colors: OrbColors = ORB_COLORS[isLight ? "light" : "dark"][isLow(energy) ? "low" : "full"];
  const dotRows = ORB_ROWS * DOT_ROWS;
  const top = dotRows - Math.max(LAST_DOT_ROWS, Math.round((energy / 100) * dotRows));
  const rows = ORB.map((line, y) => {
    const row: Cells[] = [];
    [...line].forEach((text, x) => {
      const part = ORB_PARTS[y]?.[x];
      if (part !== "r" && part !== "c" && part !== "C") return addCell(row, { text });
      const dots = dotRowsOf(text);
      const isFull = dots.filter((dot) => y * DOT_ROWS + dot >= top).length * 2 >= dots.length;
      addCell(row, { text, color: isFull ? colors[part] : colors.empty });
    });
    return row;
  });
  return { columns: ORB_COLUMNS, rows };
}
