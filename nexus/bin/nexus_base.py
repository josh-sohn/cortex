#!/usr/bin/env python3
# nexus_base.py - draws the Nexus with its archons and their tasks around it, in the window that `nexus sidebar` keeps for it.
#
# Usage: nexus_base.py <view file> <herdr> <session>
#
# Started by nexus_sidebar.py in a pane of its own, never by hand. The view
# file is that script's, one JSON object: `primary`, its name, and `homes`,
# each with its name, state, workspace and tasks. The picture is drawn again
# when that file or the window's size changes, so a window nobody changes costs
# one look at the file every second. A click on the Nexus or on an archon has
# <herdr> show that workspace in <session>.
#
# It ends when the file is gone, which closes the window with it, and starts
# itself again when its own code has changed.
import json
import math
import os
import re
import select
import signal
import subprocess
import sys
import termios
import tty

LOOK_EVERY_SECONDS = 1.0
CLICK_TIMEOUT_SECONDS = 5

WORKING, IDLE, STUCK = "#ffd75f", "#6db3ff", "#ff6b6b"
# The heart, the body and the glow of an archon, by state.
ORBS = {"working": ("#fff3c4", WORKING, "#5a4416"), "idle": ("#d2ecff", IDLE, "#1d3f6e"), "stuck": ("#ffe1e1", STUCK, "#5e1f26")}
NAMES = {"working": WORKING, "idle": IDLE, "stuck": STUCK}
NIGHT = "#0b0f1a"
GOLD, AMBER, BRONZE = "#ffd75f", "#b9822c", "#6e4a1c"
ICE, BLUE, DEEP = "#d2ecff", "#5fafff", "#1f4f8f"
ORBIT = "#1a3357"

# The picture is laid out on a field of 50 by 58 points, two points to a row,
# and drawn as large as the window allows.
FIELD_WIDTH, FIELD_HEIGHT = 50, 58
CENTER = (25, 26)
CLICK = re.compile(r"\x1b\[<0;(\d+);(\d+)M")


def channels(color):
    return [int(color[i:i + 2], 16) for i in (1, 3, 5)]


def mix(first, second, share):
    share = max(0.0, min(1.0, share))
    return "#%02x%02x%02x" % tuple(round(a + (b - a) * share) for a, b in zip(channels(first), channels(second)))


class Canvas:
    """Points of color, two to a cell, with text over them. A point without one is the window's own ground."""

    def __init__(self, columns, rows):
        self.columns, self.rows = columns, rows
        self.points = [[None] * columns for _ in range(rows * 2)]
        self.cells = {}

    def point(self, x, y, color):
        x, y = int(math.floor(x + 0.5)), int(math.floor(y + 0.5))
        if 0 <= x < self.columns and 0 <= y < self.rows * 2:
            self.points[y][x] = color

    def text(self, column, row, text, color, bold=False):
        for i in range(-1, len(text) + 1):
            x = column + i
            if 0 <= x < self.columns and 0 <= row < self.rows:
                self.points[2 * row][x] = self.points[2 * row + 1][x] = None
                if 0 <= i < len(text):
                    self.cells[(x, row)] = (text[i], color, bold)

    def lines(self):
        def paint(color, ground):
            code = 48 if ground else 38
            return "%d" % (code + 1) if color is None else "%d;2;%d;%d;%d" % (code, *channels(color))

        for row in range(self.rows):
            line, last = [], None
            for column in range(self.columns):
                upper, lower = self.points[2 * row][column], self.points[2 * row + 1][column]
                if (column, row) in self.cells:
                    glyph, color, bold = self.cells[(column, row)]
                    style = "%d;%s;49" % (1 if bold else 22, paint(color, False))
                elif upper == lower:
                    glyph, style = " ", "22;39;" + paint(upper, True)
                elif upper is None:
                    glyph, style = "▄", "22;%s;49" % paint(lower, False)
                else:
                    glyph, style = "▀", "22;%s;%s" % (paint(upper, False), paint(lower, True))
                if style != last:
                    line.append("\x1b[%sm" % style)
                    last = style
                line.append(glyph)
            yield "".join(line) + "\x1b[0m"


def draw_nexus(canvas, x, y, size):
    """The crystal in its golden arms, on three steps."""
    for step, (half, color) in enumerate(((4, GOLD), (6, AMBER), (8, BRONZE))):
        for row in range(int((5 + step) * size), int((6 + step) * size)):
            for column in range(int(-half * size), int(half * size) + 1):
                canvas.point(x + column, y + row, mix(color, "#3a2608", abs(column) / (half * size) * 0.4))
    reach = int(5 * size)
    for part in range(4 * reach + 1):
        share = part / (4 * reach)
        out, up = 4 + 2.2 * math.sin(share * math.pi * 0.72), 4 - 7.5 * share
        for thick in range(max(1, int(size * (1.3 - share)))):
            for side in (-1, 1):
                canvas.point(x + side * (out * size + thick), y + up * size, mix(GOLD, BRONZE, share * 0.7 + thick * 0.12))
    width, height = 3 * size, 6 * size
    for row in range(int(-height), int(height) + 1):
        half = width * (1 - abs(row) / height)
        for column in range(int(-half), int(half) + 1):
            edge = abs(column) / (half + 0.6)
            color = mix(ICE, BLUE, edge * 1.1) if column <= 0 else mix(BLUE, DEEP, edge * 0.95)
            if column < 0 and row < 0:
                color = mix(color, "#ffffff", 0.25)
            canvas.point(x + column, y - 2 * size + row, color)


def draw_archon(canvas, x, y, size, state):
    heart, body, glow = ORBS[state]
    reach = 3.9 * size
    for row in range(int(-reach), int(reach) + 1):
        for column in range(int(-reach), int(reach) + 1):
            distance = math.hypot(column, row) / size
            if distance < 1.1:
                canvas.point(x + column, y + row, mix(heart, body, distance / 2.2))
            elif distance < 2.3:
                canvas.point(x + column, y + row, body)
            elif distance < 3.9:
                canvas.point(x + column, y + row, mix(glow, NIGHT, (distance - 2.3) / 1.6))


def draw(view, columns, rows, primary):
    """The picture, and the places in it that can be clicked: left, right, top, bottom, workspace."""
    canvas, places = Canvas(columns, rows), []
    size = max(0.4, min(columns / FIELD_WIDTH, rows * 2 / FIELD_HEIGHT))
    left, top = (columns - FIELD_WIDTH * size) / 2, (rows * 2 - FIELD_HEIGHT * size) / 2
    x, y = left + CENTER[0] * size, top + CENTER[1] * size
    center = next((home for home in view["homes"] if home["name"] == primary), None)
    archons = [home for home in view["homes"] if home is not center]
    for degree in range(0, 360, max(1, int(4 / size))):
        angle = math.radians(degree)
        canvas.point(x + 15 * size * math.cos(angle), y + 14 * size * math.sin(angle), ORBIT)
    spots = []
    for number, archon in enumerate(archons):
        # Clockwise from the upper left, as far apart as they go.
        angle = math.radians(-120 + 360 * number / len(archons))
        spots.append((archon, x + 20 * size * math.cos(angle), y + 19 * size * math.sin(angle)))
        for dot in range(int(4 * size), int(17 * size), max(2, int(1.5 * size))):
            share = dot / (18 * size)
            canvas.point(x + (spots[-1][1] - x) * share, y + (spots[-1][2] - y) * share, mix(NAMES[archon["state"]], NIGHT, 0.55))
    draw_nexus(canvas, x, y, size)

    def write(home, middle, row):
        """The home's name and its tasks below each other, whole lines inside the window."""
        lines = [(home["name"], home["state"], True)] + [("- " + task["name"], task["state"], False) for task in home["tasks"]]
        room = max(4, int(min(middle, columns - middle) + 12 * size) - 1)
        for text, state, bold in lines:
            text = text if len(text) <= room else text[:room - 1] + "…"
            start = max(0, min(columns - len(text), int(middle - len(text) / 2 + 0.5)))
            canvas.text(start, row, text, NAMES[state], bold)
            row += 1
        return row

    if center:
        first = int((y + 8 * size) / 2) + 1
        places.append((x - 9 * size, x + 9 * size, (y - 9 * size) / 2, write(center, x, first), center["workspace"]))
    for archon, middle, height in spots:
        draw_archon(canvas, middle, height, size, archon["state"])
    for archon, middle, height in spots:
        last = write(archon, middle, int((height + 4 * size) / 2) + 1)
        places.append((middle - 10 * size, middle + 10 * size, (height - 4 * size) / 2, last, archon["workspace"]))
    return canvas, places


def stamp(path):
    try:
        return os.stat(path).st_mtime_ns
    except FileNotFoundError:
        return None


def show(herdr, session, workspace):
    environment = {name: value for name, value in os.environ.items() if name != "HERDR_SOCKET_PATH"}
    try:
        subprocess.run([herdr, "workspace", "focus", workspace, "--session", session], env=environment,
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=CLICK_TIMEOUT_SECONDS)
    except (OSError, subprocess.TimeoutExpired):
        pass  # The window stays as it is, and another click asks again.


def run(view_file, herdr, session):
    code = stamp(os.path.abspath(__file__))
    drawn, places, typed = None, [], ""
    while True:
        now = (stamp(view_file), os.get_terminal_size())
        if now[0] is None:
            return
        if stamp(os.path.abspath(__file__)) not in (code, None):
            os.execv(sys.executable, [sys.executable, "-B", os.path.abspath(__file__), view_file, herdr, session])
        if now != drawn:
            with open(view_file, encoding="utf-8") as handle:
                view = json.load(handle)
            canvas, places = draw(view, now[1].columns, now[1].lines, view["primary"])
            sys.stdout.write("\x1b[H" + "\r\n".join(canvas.lines()))
            sys.stdout.flush()
            drawn = now
        if not select.select([sys.stdin], [], [], LOOK_EVERY_SECONDS)[0]:
            continue
        read = os.read(sys.stdin.fileno(), 4096)
        if not read:
            return
        typed = (typed + read.decode("utf-8", "replace"))[-64:]
        for click in CLICK.finditer(typed):
            column, row = int(click.group(1)) - 1, int(click.group(2)) - 1
            for first, last, top, bottom, workspace in places:
                if first <= column <= last and top <= row <= bottom:
                    show(herdr, session, workspace)
                    break
            typed = ""


def main(arguments):
    if len(arguments) != 3:
        sys.exit("nexus_base.py: the sidebar command starts this, not a person")
    before = termios.tcgetattr(sys.stdin)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    try:
        tty.setcbreak(sys.stdin)
        # Its own screen, no cursor, no wrapping, and clicks sent to it.
        sys.stdout.write("\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[2J\x1b[?1000h\x1b[?1006h")
        run(*arguments)
    except KeyboardInterrupt:
        pass
    finally:
        sys.stdout.write("\x1b[?1006l\x1b[?1000l\x1b[?7h\x1b[?25h\x1b[?1049l")
        sys.stdout.flush()
        termios.tcsetattr(sys.stdin, termios.TCSADRAIN, before)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    main(sys.argv[1:])
