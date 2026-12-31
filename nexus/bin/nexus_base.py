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

# Sizes in points, two to a row and one to a column, for a picture of size 1.
NEXUS_HEIGHT, NEXUS_WIDTH, ORB_HEIGHT = 16, 18, 8
LARGEST, SMALLEST = 2.4, 0.4
# A list is cut only when the picture would otherwise be smaller than this part
# of what the window allows, and to no fewer tasks than this before it is.
SHRINK, FEW_TASKS = 0.7, 3
WIDEST_TEXT = 40
# Empty rows between the ring and what is above, below and inside it.
RING_ROOM = 2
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


def lines_of(home, tasks, width):
    """The home's name and at most that many of its tasks, the rest as a number, none wider than that."""
    lines = [("- " + task["name"], task["state"], False) for task in home["tasks"]]
    if len(lines) > tasks:
        # The number has the state that needs somebody most.
        rest = {state for _, state, _ in lines[tasks:]}
        lines = lines[:tasks] + [("+%d more" % (len(lines) - tasks), next(state for state in ("stuck", "working", "idle") if state in rest), False)]
    return [(text if len(text) <= width else text[:max(0, width - 1)] + "…", state, bold)
            for text, state, bold in [(home["name"], home["state"], True)] + lines]


class Layout:
    """Where everything stands at one size: a row of archons above the ring, one below it, and one at each side.

    Each has a box of its own that holds its orb and its lines, and the ring
    holds the Nexus, so nothing covers anything as long as `fits`."""

    def __init__(self, center, archons, columns, rows, size, tasks):
        self.size = size
        beside = 2 if len(archons) > 1 else 0
        above = (len(archons) - beside + 1) // 2
        # Clockwise from the upper left.
        self.above, rest = archons[:above], archons[above:]
        self.right, rest = rest[:beside // 2], rest[beside // 2:]
        below = len(rest) - beside // 2
        self.below, self.left = rest[:below][::-1], rest[below:]
        self.orb = math.ceil(ORB_HEIGHT * size / 2)

        def text(home, width):
            return lines_of(home, tasks, int(min(WIDEST_TEXT, width - 2)))

        def height(blocks):
            return max((self.orb + len(lines) for _, lines in blocks), default=0)

        self.step = min(WIDEST_TEXT + 6, columns / max(1, len(self.above), len(self.below)))
        self.top = [(home, text(home, self.step)) for home in self.above]
        self.bottom = [(home, text(home, self.step)) for home in self.below]
        # The ring is wide enough that the last line of the Nexus stays inside.
        self.nexus = math.ceil(NEXUS_HEIGHT * size / 2)
        lines = text(center, WIDEST_TEXT + 2) if center else []
        inside = self.nexus + len(lines)
        self.high = inside / 2 + RING_ROOM
        narrowing = math.sqrt(1 - (inside / 2 / self.high) ** 2)
        self.half = max([NEXUS_WIDTH * size / 2] + [len(line[0]) / 2 for line in lines])
        self.wide = max(self.half / narrowing + 2, 2 * self.high)
        self.side = min(WIDEST_TEXT + 4, columns / 2 - self.wide - 2)
        self.sides = [(home, text(home, self.side)) for home in self.left + self.right]
        self.lines, self.inside = lines, inside
        self.heights = height(self.top), max(math.ceil(2 * self.high) + 1, height(self.sides)), height(self.bottom)
        self.spare = rows - sum(self.heights)
        orbs = ORB_HEIGHT * size + 2
        self.fits = (self.spare >= 0 and self.step >= orbs and (self.side >= max(orbs, 16) if beside else columns / 2 >= self.wide))


def layout_for(center, archons, columns, rows):
    """The largest picture that fits, with whole lists if that does not make it small."""
    largest = min(LARGEST, columns / 50, rows / 29)
    most = max([len(home["tasks"]) for home in archons + ([center] if center else [])] or [0])
    sizes = [max(SMALLEST, largest * part / 20) for part in range(20, 0, -1)]
    good = [size for size in sizes if size >= SHRINK * largest]
    tries = [(size, most) for size in good]
    tries += [(good[-1], tasks) for tasks in range(most - 1, FEW_TASKS - 1, -1)]
    tries += [(size, tasks) for size in sizes for tasks in range(min(most, FEW_TASKS), -1, -1)]
    for size, tasks in tries:
        layout = Layout(center, archons, columns, rows, size, tasks)
        if layout.fits:
            break
    return layout


def draw(view, columns, rows, primary):
    """The picture, and the places in it that can be clicked: left, right, top, bottom, workspace."""
    canvas, places = Canvas(columns, rows), []
    center = next((home for home in view["homes"] if home["name"] == primary), None)
    archons = [home for home in view["homes"] if home is not center]
    layout = layout_for(center, archons, columns, rows)
    size, middle = layout.size, columns / 2
    gap = max(0, min(3, layout.spare / 4))
    first = int(max(0, (layout.spare - 2 * gap) / 2))
    ring = first + layout.heights[0] + (gap if layout.top else 0) + layout.heights[1] / 2
    last = int(ring + layout.heights[1] / 2 + gap)

    boxes = []
    for row, blocks in ((first, layout.top), (last, layout.bottom)):
        for place, (home, lines) in enumerate(blocks):
            boxes.append((home, lines, middle + (place - (len(blocks) - 1) / 2) * layout.step, row, layout.step))
    for home, lines in layout.sides:
        away = layout.wide + 2 + layout.side / 2
        row = ring - (layout.orb + len(lines)) / 2
        boxes.append((home, lines, middle + (away if home in layout.right else -away), row, layout.side))

    top = int(ring - layout.inside / 2)
    y = 2 * top + NEXUS_HEIGHT * size / 2
    for degree in range(720):
        # Flat at its four ends, where rounding would leave a single point.
        across, down = (max(-0.99, min(0.99, turn(math.radians(degree / 2)))) for turn in (math.cos, math.sin))
        canvas.point(middle + layout.wide * across, 2 * (ring + layout.high * down), ORBIT)
    for home, _, x, row, _ in boxes:
        reach = x - middle, 2 * row + ORB_HEIGHT * size / 2 - y
        length = math.hypot(*reach)
        for dot in range(int(length / max(3, 2 * size))):
            along = dot * max(3, 2 * size) / length
            x_at, y_at = middle + reach[0] * along, y + reach[1] * along
            in_ring = ((x_at - middle) / layout.wide) ** 2 + ((y_at / 2 - ring) / layout.high) ** 2 < 0.9
            if in_ring and (abs(x_at - middle) > layout.half + 2 or y_at < 2 * top - 1):
                canvas.point(x_at, y_at, mix(NAMES[home["state"]], NIGHT, 0.55))
    draw_nexus(canvas, middle, y, size)

    def write(lines, x, row):
        for number, (text, state, bold) in enumerate(lines):
            canvas.text(int(x - len(text) / 2 + 0.5), row + number, text, NAMES[state], bold)

    if center:
        write(layout.lines, middle, top + layout.nexus)
        places.append((middle - layout.wide, middle + layout.wide, ring - layout.high, ring + layout.high, center["workspace"]))
    for home, lines, x, row, width in boxes:
        row = int(row)
        draw_archon(canvas, x, 2 * row + ORB_HEIGHT * size / 2, size, home["state"])
        write(lines, x, row + layout.orb)
        places.append((x - width / 2, x + width / 2 - 1, row, row + layout.orb + len(lines) - 1, home["workspace"]))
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
