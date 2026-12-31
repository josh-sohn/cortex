#!/usr/bin/env python3
# nexus_screen.py - the terminal under the Observatory: a screen of colored cells, the keys and clicks it is sent, and the small fixed pictures.
#
# Imported by nexus/bin/nexus_board.py, which says what is on the screen. The
# Nexus itself is drawn by nexus_base.py; the pictures here are fixed arrays.
# A cell without a ground of its own shows the window's.
import contextlib
import os
import re
import sys
import termios
import tty
import unicodedata

from nexus_base import NIGHT, channels, mix

# What the colors stand for: gold is for frames and keys, and a state has one of the last four.
GOLD, INK, DIM, RULE = "#ffd75f", "#d3dcea", "#7488aa", "#2a3a58"
WORKING, NEEDS, MERGE, NEXT = "#ffd75f", "#ff6b6b", "#6db3ff", "#a9b9d3"

# Four icons of 8 by 4 points, one for each column, and a probe of 9 by 5.
ICON_COLORS = {"c": "#dff7ff", "C": "#6cc7ff", "b": "#2b82dc", "g": "#b97f25", "G": "#ffdf86"}
GATE = ["..gGGg..", ".gG..Gg.", "gG.cC.Gg", "gG.Cb.Gg"]
WARP = ["..gGGg..", "gGGcCGGg", ".gGCbGg.", "..b..b.."]
CROWN = ["g..cC..g", "gG.Cb.Gg", "gGGcCGGg", ".gGGGGg."]
KHALA = [".cC..Cb.", "cCCbcCCb", ".CbC.Cb.", "...bb..."]
PROBE = ["..ggGGg..", "ggGGcCGgg", ".gGGCbGg.", "...ggg...", "..b...b.."]
# Pylons in their glow, from dark to light.
PYLON_COLORS = {"a": "#082030", "b": "#082039", "c": "#102038", "d": "#102440", "e": "#10284a", "f": "#242d39",
                "g": "#113158", "h": "#113a64", "i": "#2c3d4c", "j": "#4d4b3b", "k": "#1c4979", "l": "#746139",
                "m": "#336893", "n": "#a9751b", "o": "#166dc7", "p": "#8e8f74", "q": "#439fea", "r": "#eab742",
                "s": "#87d5f4", "t": "#dbf8f8"}
PYLON_LOW = ["...e....", ".ceshd..", ".imtoic.", "cpktolf.", ".pjsknf.", ".jrpln..", "ceinjed."]
PYLON = [".cmkc...", "dgsqedc.", "imtskgd.", "pmtsmldc", "pktqknjc", "rgsqgrj.", "rnpmnn..", "jnnlnf..", "hgllhgge"]
PYLON_TALL = ["........d.........", ".....acbseca......", "...acbdmtodbba....", "..abdegstqhedb....", "..bdegmstqogedba..",
              ".abdjhqttqqhifbc..", "..bjphqstqokjldc..", "..bpphmstqokjrdc..", ".abrrhkstqkhlrf...", "..crrihqtohgnrf...",
              "...prnektoelrra...", "...irrnfshjnrl....", "....lrnnpjnnn.....", ".....jnnrnnj......", "degggggnnniggggeeb",
              "beegggggggggggeeb."]

# How long the rest of a key that starts with escape may take to arrive.
ESCAPE_SECONDS = 0.05
KEYS = {
    "\x1b[A": "up", "\x1b[B": "down", "\x1b[C": "right", "\x1b[D": "left",
    "\x1bOA": "up", "\x1bOB": "down", "\x1bOC": "right", "\x1bOD": "left",
    "\x1b[H": "home", "\x1b[F": "end", "\x1b[1~": "home", "\x1b[4~": "end", "\x1bOH": "home", "\x1bOF": "end",
    "\x1b[5~": "page up", "\x1b[6~": "page down", "\x1b[3~": "delete", "\x1b[Z": "back tab",
    "\r": "enter", "\n": "enter", "\t": "tab", "\x7f": "backspace", "\x08": "backspace", "\x15": "clear", "\x03": "quit",
}
SEQUENCE = re.compile(r"\x1b(?:\[[0-9;<?]*[ -/]*[@-~]|O[ -~])")
# The start of a sequence whose end has not come yet.
UNFINISHED = re.compile(r"\x1b(?:\[[0-9;<?]*[ -/]*|O)?\Z")
MOUSE = re.compile(r"\x1b\[<(\d+);(\d+);(\d+)([Mm])")
PASTE_START, PASTE_END = "\x1b[200~", "\x1b[201~"


def width_of(character):
    """The columns a character takes: none for one that joins the one before it."""
    if unicodedata.combining(character) or unicodedata.category(character) in ("Cf", "Me", "Mn"):
        return 0
    return 2 if unicodedata.east_asian_width(character) in "WF" else 1


def width(text):
    return sum(map(width_of, text))


def fitted(text, columns):
    """The text on one line of that many columns, with an ellipsis when it is cut."""
    text = " ".join(text.split())
    if width(text) <= columns:
        return text
    kept, used = [], 0
    for character in text:
        used += width_of(character)
        if used > columns - 1:
            break
        kept.append(character)
    return "".join(kept).rstrip() + "…" if columns > 0 else ""


def wrapped(text, columns):
    """The text as lines of at most that many columns, broken at spaces where there are any."""
    # A wide character needs two: with less room no word would ever get shorter.
    columns, lines = max(2, columns), []
    for paragraph in text.split("\n"):
        line = ""
        for word in paragraph.split():
            while width(word) > columns:
                room = columns - (width(line) + 1 if line else 0)
                if room < 8 and line:
                    lines.append(line)
                    line, room = "", columns
                part = ""
                while word and width(part) + width_of(word[0]) <= room:
                    part, word = part + word[0], word[1:]
                lines.append(f"{line} {part}" if line else part)
                line = ""
            if line and width(line) + 1 + width(word) > columns:
                lines.append(line)
                line = word
            elif word:
                line = f"{line} {word}" if line else word
        lines.append(line)
    return lines


class Screen:
    """Cells of (character, color, ground, bold); the second cell of a wide character is empty."""

    def __init__(self, columns, rows):
        self.columns, self.rows = columns, rows
        self.cells = [[(" ", None, None, False)] * columns for _ in range(rows)]

    def put(self, x, y, character, color, ground=None, bold=False):
        if 0 <= x < self.columns and 0 <= y < self.rows:
            row = self.cells[y]
            # What covers one half of a wide character leaves a blank in place of the other.
            if character and not row[x][0] and x:
                row[x - 1] = (" ", *row[x - 1][1:])
            if row[x][0] and width_of(row[x][0]) == 2 and x + 1 < self.columns:
                row[x + 1] = (" ", *row[x + 1][1:])
            row[x] = (character, color, ground, bold)

    def text(self, x, y, text, color, ground=None, bold=False):
        """Writes one line and returns the column after it."""
        for character in text:
            columns = width_of(character)
            if columns == 0 or not character.isprintable():
                continue
            if x + columns > self.columns:
                break
            self.put(x, y, character, color, ground, bold)
            if columns == 2:
                self.put(x + 1, y, "", color, ground, bold)
            x += columns
        return x

    def clear(self, x, y, columns, rows):
        for row in range(y, y + rows):
            for column in range(x, x + columns):
                self.put(column, row, " ", None)

    def box(self, x, y, columns, rows, color):
        across = "─" * (columns - 2)
        self.text(x, y, f"╭{across}╮", color)
        for row in range(y + 1, y + rows - 1):
            self.put(x, row, "│", color)
            self.put(x + columns - 1, row, "│", color)
        self.text(x, y + rows - 1, f"╰{across}╯", color)

    def points(self, x, y, points):
        """A picture of points, two to a cell; the first two rows of points are in row y."""
        for row in range(0, len(points), 2):
            lower_row = points[row + 1] if row + 1 < len(points) else [None] * len(points[row])
            for column, (upper, lower) in enumerate(zip(points[row], lower_row)):
                if upper or lower:
                    glyph, color, ground = ("▀", upper, lower) if upper else ("▄", lower, None)
                    self.put(x + column, y + row // 2, glyph, color, ground)

    def picture(self, x, y, rows, colors):
        self.points(x, y, [[colors.get(point) for point in row] for row in rows])

    def dim(self, share):
        """Lets everything drawn so far sink that far into the night."""
        self.cells = [[(character, color and mix(color, NIGHT, share), ground and mix(ground, NIGHT, share), bold)
                       for character, color, ground, bold in row] for row in self.cells]

    def lines(self):
        for row in self.cells:
            line, last = [], None
            for character, color, ground, bold in row:
                style = "\x1b[%d;%s;%sm" % (1 if bold else 22, "38;2;%d;%d;%d" % tuple(channels(color)) if color else "39",
                                            "48;2;%d;%d;%d" % tuple(channels(ground)) if ground else "49")
                if character and style != last:
                    line.append(style)
                    last = style
                line.append(character)
            yield "".join(line) + "\x1b[0m"


class Terminal:
    """The window itself, on a screen of its own that is given back at the end."""

    def __init__(self):
        self.drawn, self.size, self.typed = [], None, ""

    @contextlib.contextmanager
    def taken(self):
        before = termios.tcgetattr(sys.stdin)
        try:
            tty.setraw(sys.stdin)
            # No cursor, no wrapping, clicks and pasted text marked as such.
            self.write("\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[2J\x1b[?1000h\x1b[?1006h\x1b[?2004h")
            yield self
        finally:
            self.write("\x1b[?2004l\x1b[?1006l\x1b[?1000l\x1b[?7h\x1b[?25h\x1b[?1049l")
            termios.tcsetattr(sys.stdin, termios.TCSADRAIN, before)

    @staticmethod
    def write(text):
        sys.stdout.write(text)
        sys.stdout.flush()

    def show(self, screen):
        """Writes only the lines that changed, all at once, so nothing flickers."""
        size, lines = (screen.columns, screen.rows), list(screen.lines())
        if size != self.size:
            self.drawn, self.size = [None] * len(lines), size
        changed = [f"\x1b[{number + 1};1H{line}" for number, line in enumerate(lines) if line != self.drawn[number]]
        if changed:
            self.write("\x1b[?2026h" + "".join(changed) + "\x1b[?2026l")
            self.drawn = lines

    def read(self):
        """What has been typed, as (kind, value) events, or None when the window is gone."""
        got = os.read(sys.stdin.fileno(), 65536)
        if not got:
            return None
        self.typed += got.decode("utf-8", "replace")
        return self.events()

    @property
    def is_waiting(self):
        """Whether an escape stands alone that may still become a key."""
        return bool(self.typed)

    def give_up(self):
        """An escape that nothing followed was the escape key."""
        self.typed, was = "", self.typed
        return [("key", "escape")] if was.startswith("\x1b") and not was.startswith(PASTE_START) else []

    def events(self):
        events = []
        while self.typed:
            typed = self.typed
            if typed.startswith(PASTE_START):
                if PASTE_END not in typed:
                    break
                pasted, self.typed = typed[len(PASTE_START):].split(PASTE_END, 1)
                events.append(("text", " ".join(pasted.split())))
                continue
            if typed[0] != "\x1b":
                if typed[0] in KEYS:
                    events.append(("key", KEYS[typed[0]]))
                elif typed[0].isprintable():
                    events.append(("text", typed[0]))
                self.typed = typed[1:]
                continue
            if UNFINISHED.match(typed):
                break
            sequence = SEQUENCE.match(typed)
            if not sequence and typed[1].isprintable():
                # A key with alt. It must not count as escape and then that key.
                events += [("key", "alt " + typed[1])]
                self.typed = typed[2:]
                continue
            if not sequence:
                events.append(("key", "escape"))
                self.typed = typed[1:]
                continue
            self.typed = typed[sequence.end():]
            mouse = MOUSE.fullmatch(sequence[0])
            if mouse:
                button, x, y = int(mouse[1]), int(mouse[2]) - 1, int(mouse[3]) - 1
                if button in (64, 65):
                    events.append(("wheel", (x, y, 1 if button == 65 else -1)))
                elif button == 0 and mouse[4] == "M":
                    events.append(("click", (x, y)))
            elif sequence[0] in KEYS:
                events.append(("key", KEYS[sequence[0]]))
        return events
