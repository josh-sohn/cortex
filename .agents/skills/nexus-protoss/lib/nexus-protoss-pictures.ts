// The pictures of the Protoss screen: the Nexus a chat starts with, in three sizes, and the
// pylon above the prompt. Nothing here touches the engine.
//
// A picture is fixed rows of letters, each a color of its table, and `.` is the window's own
// ground. Two rows of letters make one row of the window, because a half block shows two
// colors in a cell. The Nexus is `draw_nexus` of nexus/bin/nexus_base.py at the sizes 1, 1.5
// and 2.4, with its shades brought down to the ones below. All of it is our own drawing.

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

const PYLON = [
  "....c....",
  "...cCb...",
  ".g.cCb.g.",
  "gG.cCb.Gg",
  "gG.cCb.Gg",
  ".gG.C.Gg.",
  "..gGcGg..",
  "....g....",
];
/** The rows of its crystal that can empty, from the top; the one in the setting always shows. */
const CRYSTAL_ROWS = 6;
const SETTING = { g: "#b97f25", G: "#ffdf86" };
const CRYSTAL = { c: "#dff7ff", C: "#6cc7ff", b: "#2b82dc" };
const LOW_CRYSTAL = { c: "#ffd0c0", C: "#ff8a6b", b: "#c84a35" };
const EMPTY = "x";

export const PYLON_COLUMNS = 9;
export const PYLON_ROWS = 4;

/** The pylon with its crystal filled to `energy` percent, from below, and red when that is low. */
export function pylonPicture(energy: number, isLow: boolean): Picture {
  const empty = Math.min(CRYSTAL_ROWS - 1, Math.round((1 - energy / 100) * (CRYSTAL_ROWS + 1)));
  const points = PYLON.map((row, index) => (index < empty ? row.replace(/[cCb]/g, EMPTY) : row));
  return pictureOf(points, { ...SETTING, ...(isLow ? LOW_CRYSTAL : CRYSTAL), [EMPTY]: "#2a3646" });
}
