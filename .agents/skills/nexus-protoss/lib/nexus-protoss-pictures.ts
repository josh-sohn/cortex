// The pictures of the Protoss screen: the Nexus a chat starts with, in three sizes, and the
// shield dome above the prompt. Nothing here touches the engine.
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

/** The shield dome over a small Nexus: a thin crystal on its ground. */
const DOME = [
  " ⢀⡴⠒⠛⠛⠒⢦⡀ ",
  "⢰⠋  ╱╲  ⠙⡆",
  "⠏   ╲╱   ⠹",
  "▔▔▔▔▔▔▔▔▔▔",
];
/** What each of its cells is: `A` and `B` the crystal, `G` the ground, a number the part of the shield that empties then. */
const DOME_PARTS = [
  " 43211234 ",
  "65  AA  56",
  "7   BB   7",
  "GGGGGGGGGG",
];
const SHIELD_PARTS = 7;

type DomeColors = { shield: string; empty: string; A: string; B: string; G: string };
const DOME_COLORS = {
  dark: {
    full: { shield: "#5fafff", empty: "#2f3f5c", A: "#d2ecff", B: "#5fafff", G: "#ffd75f" },
    low: { shield: "#c84a35", empty: "#2f3f5c", A: "#ff8a6b", B: "#c84a35", G: "#b9822c" },
  },
  light: {
    full: { shield: "#2e7fd1", empty: "#c3cedf", A: "#5fafff", B: "#1f5fa8", G: "#b9822c" },
    low: { shield: "#c84a35", empty: "#c3cedf", A: "#e0694c", B: "#c84a35", G: "#8c611f" },
  },
} as const satisfies Record<"dark" | "light", Record<"full" | "low", DomeColors>>;

export const DOME_COLUMNS = 10;
export const DOME_ROWS = DOME.length;

/** The dome with `energy` percent of its shield, emptied from the top. The last part always stays, so that its red can be seen. */
export function domePicture(energy: number, isLight: boolean): Picture {
  const colors: DomeColors = DOME_COLORS[isLight ? "light" : "dark"][isLow(energy) ? "low" : "full"];
  const empty = SHIELD_PARTS - Math.max(1, Math.round((energy / 100) * SHIELD_PARTS));
  const rows = DOME.map((line, y) => {
    const row: Cells[] = [];
    [...line].forEach((text, x) => {
      const part = DOME_PARTS[y]?.[x] ?? " ";
      if (part === " ") addCell(row, { text });
      else if (part === "A" || part === "B" || part === "G") addCell(row, { text, color: colors[part] });
      else addCell(row, { text, color: Number(part) <= empty ? colors.empty : colors.shield });
    });
    return row;
  });
  return { columns: DOME_COLUMNS, rows };
}
