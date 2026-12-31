#!/usr/bin/env python3
# nexus_board_messages.py - the Messages tab of the Observatory, and what its keys do in a card that came from a message.
#
# Imported by nexus/bin/nexus_board.py. Which messages there are, where each
# went and what may be done with one is nexus_messages.py's to say.
#
# The keys here act at once and type nothing into the primary's chat, so no word
# of a message gets there: a and A delete rows, with the card of the one that is
# acknowledged; w puts a message in another place; m reads the whole
# conversation, which is shown and kept nowhere; o opens the message where it
# was written, when its link leads to the source itself. An answer to a card is
# the board's to send, and names a card from a message by its source and key.
import dataclasses
import datetime
import subprocess
import sys

import nexus_messages as messages
import nexus_screen as screens
import nexus_sources as sources
from nexus_screen import DIM, GOLD, INK, NEEDS, NEXT

# The name of the tab among those of the homes, which are ids in small letters.
TAB = "✉ Messages"
WHEN_COLUMNS, FROM_COLUMNS, WENT_COLUMNS = 15, 9, 20
KEYS = [("↑ ↓", "choose"), ("enter", "open"), ("m", "whole conversation"), ("o", "open there"), ("a", "acknowledge"),
        ("A", "all that need nothing"), ("w", "wrong place"), ("tab", "next"), ("esc", "back to chat")]
CARD_KEYS = [("m", "whole conversation"), ("w", "wrong place"), ("o", "open there")]
HELP = [("✉", "Messages: everything read in the last 7 days, and where it went"), ("A", "there: acknowledge every message that needs nothing"),
        ("m", "the whole conversation of a message"), ("w", "a message is in the wrong place"), ("o", "open a message where it was written")]
WENT = {messages.KNOW: "nothing to do", messages.ANSWERED: "you answered", "done": "done"}
MOVES = ((messages.NEEDS, "Needs you", "becomes a card, and so do the next ones like it"),
         (messages.KNOW, "Nothing to do", "stays in this list"),
         (messages.OUT, "Leave it out", "is deleted, and the next ones like it are not listed"))


def is_message(entry):
    """Whether a card came from a message that the checks read."""
    return bool(messages.KEY.fullmatch(entry.get("key", "")))


def source_of(entry):
    return sources.SOURCES[entry["key"].split("-")[0]]


def line_title(card):
    """What a line in the chat calls a card: never the words of a message."""
    return f"{source_of(card.entry).title} message" if is_message(card.entry) else card.title


def local(words):
    """A UTC time as the owner's clock has it, with the day when that is not today."""
    moment = messages.moment_of(words)
    if not moment:
        return ""
    here = moment.astimezone()
    is_today = here.date() == datetime.datetime.now().astimezone().date()
    return here.strftime("%-I:%M %p" if is_today else "%a %-I:%M %p")


@dataclasses.dataclass
class About:
    """What a dialog of this file is about."""
    entry: dict
    shows: str


class Messages:
    """The tab, with its rows and the chosen one. It reads and acts through the board's `work`."""

    def __init__(self, board):
        self.board = board
        self.store = messages.Messages(board.home)
        self.rows, self.sources, self.is_on = [], [], False
        self.chosen, self.offset = None, 0
        # How many changes are on their way; the window waits for them before it closes.
        self.changing = 0

    @property
    def is_shown(self):
        return self.is_on or bool(self.rows)

    @property
    def count(self):
        return sum(row["is_open"] for row in self.rows)

    def take(self, listed):
        """Shows a new reading, with the chosen row still chosen."""
        self.is_on, self.sources = listed["is_on"], listed["sources"]
        self.put(listed["rows"])

    def put(self, rows):
        keys = [row["key"] for row in self.rows]
        place = keys.index(self.chosen) if self.chosen in keys else 0
        self.rows = rows
        if self.chosen not in [row["key"] for row in rows]:
            self.chosen = rows[min(place, len(rows) - 1)]["key"] if rows else None

    def row(self):
        return next((row for row in self.rows if row["key"] == self.chosen), None)

    def about(self):
        """The message the keys are about: the one that is opened, else the chosen row."""
        dialog = self.board.dialog
        if not dialog:
            return self.row()
        entry = dialog.owner.entry if hasattr(dialog.owner, "entry") else {}
        return entry if is_message(entry) else None

    # Keys and clicks.

    def handle(self, value):
        """Takes a key of the tab; says whether it was one."""
        steps = {"up": -1, "k": -1, "down": 1, "j": 1, "page up": -10, "page down": 10, "home": -10**6, "end": 10**6}
        if value in steps:
            self.move(steps[value])
        elif value == "enter" and self.row():
            self.open(self.row())
        elif value == "A":
            self.acknowledge_all()
        elif value not in ("p", "left", "right", "h", "l"):
            return self.act(value)
        return True

    def act(self, value):
        """Takes a key that is about one message; says whether it was one."""
        action = {"a": self.acknowledge, "m": self.show_conversation, "w": self.ask_place, "o": self.open_there}.get(value)
        about = self.about()
        if not action or not about:
            return False
        action(about)
        return True

    def move(self, step):
        keys = [row["key"] for row in self.rows]
        if keys:
            self.chosen = keys[max(0, min(len(keys) - 1, keys.index(self.chosen) + step))]

    def open(self, row):
        self.chosen = row["key"]
        card = self.board.card_of(row["key"])
        if card:
            self.board.open(card)
            return
        rows = [(row["who"] or "not known", "From"), (row["where"], "Where"), (local(row["at"]), "When"), (self.went(row)[0], "Where it went")]
        self.board.put_dialog(f"FROM {source_of(row).title.upper()}", NEXT, title=row["what"],
                              rows=[*rows, *([(row["link"], "Link")] if row["link"] else [])], owner=About(row, "row"))

    def change(self, action):
        self.changing += 1
        self.board.work.run("changed", action)

    def acknowledge(self, entry):
        self.change(lambda: self.store.acknowledge(entry["key"]))
        self.leave([entry["key"]], "Acknowledged.")

    def acknowledge_all(self):
        keys = [row["key"] for row in self.rows if not row["is_open"]]
        if keys:
            self.change(self.store.acknowledge)
            self.leave(keys, f"Acknowledged {len(keys)}. What needs you is still here.")

    def leave(self, keys, words):
        """Takes rows and cards off the screen at once; the next reading confirms it."""
        self.put([row for row in self.rows if row["key"] not in keys])
        self.board.forget_cards(keys)
        self.board.dialog, self.board.said = None, words

    def ask_place(self, entry):
        now = next((row["went"] for row in self.rows if row["key"] == entry["key"]), messages.NEEDS)
        options = [{"value": value, "label": label, "effect": effect} for value, label, effect in MOVES if value != now]
        self.board.put_dialog("WRONG PLACE", GOLD, right=f"from {source_of(entry).title}", title=entry.get("what") or entry["title"],
                              rows=[("Where does it belong? The next ones like it are sorted the same way.", None)],
                              options=options, owner=About(entry, "place"))

    def choose(self):
        """What enter does in a dialog of this file."""
        dialog = self.board.dialog
        if dialog.owner.shows != "place":
            self.board.close_dialog()
            return
        entry, place = dialog.owner.entry, dialog.option
        self.change(lambda: self.store.move(entry["key"], place["value"]))
        self.board.dialog, self.board.said = None, f"Moved: {place['label'].lower()}."
        if place["value"] == messages.OUT:
            self.leave([entry["key"]], self.board.said)

    def show_conversation(self, entry):
        if isinstance(self.board.dialog and self.board.dialog.owner, About) and self.board.dialog.owner.shows == "conversation":
            return
        self.board.put_dialog("THE WHOLE CONVERSATION", NEXT, right=f"from {source_of(entry).title}",
                              rows=[("Reading it now…", None)], owner=About(entry, "conversation"))
        self.board.work.run(f"conversation {entry['key']}", lambda: self.store.conversation(entry["key"]))

    def open_there(self, entry):
        link = sources.own_link(entry["link"], source_of(entry).HOST)
        if not link:
            self.board.tell("Its link does not lead to the source itself, so it is not opened.")
            return
        opener = "open" if sys.platform == "darwin" else "xdg-open"
        self.board.work.run("opened", lambda: subprocess.run([opener, link], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                                             stderr=subprocess.DEVNULL, timeout=20, check=True) and None)

    def done(self, kind, result):
        """What came of something these keys started."""
        dialog, (kind, *about) = self.board.dialog, kind.split(" ")
        self.changing -= kind == "changed"
        words = f"That did not work: {result}" if "failed" in about else ""
        if kind == "conversation":
            # It may come when he is somewhere else already, or at the conversation of another message.
            owner = dialog.owner if dialog and isinstance(dialog.owner, About) else None
            if not owner or owner.shows != "conversation" or owner.entry["key"] != about[0]:
                return
            if words:
                dialog.rows = [(words, None)]
                return
            dialog.rows = [row for who, when, words in result for row in
                           (("", None), (words or "(no words)", ", ".join(filter(None, (who, local(when))))))][1:]
            # The newest is what he wants to see first.
            dialog.scroll = 10**6
        elif words:
            self.board.tell(words)

    # Drawing.

    def went(self, row):
        """Where a message went, in words, and their color."""
        if not row["is_open"]:
            return WENT.get(row["went"], ""), DIM
        number = self.board.number_of(row["key"])
        return "Needs you" + (f", card {number}" if number else ""), NEEDS

    def reading(self):
        """How far each source is read, and what stopped."""
        if not self.is_on:
            return "The message checks are switched off."
        words = []
        for source in self.sources:
            read = messages.moment_of(source.get("read_to"))
            when = f"read to {local(source['read_to'])}" if read else "not read yet"
            if source.get("failures"):
                when += f", then: {messages.reader.REASONS[source['why']][0]}"
            words.append(f"{source['title']} {when}")
        return " · ".join(words)

    def draw(self, screen, top, bottom, places):
        """The rows that fit, the chosen one among them."""
        left, right = 2, screen.columns - 2
        wide = max(8, right - left - WHEN_COLUMNS - FROM_COLUMNS - WENT_COLUMNS)
        starts = (left + 2, left + WHEN_COLUMNS, left + WHEN_COLUMNS + FROM_COLUMNS, left + WHEN_COLUMNS + FROM_COLUMNS + wide)
        for x, name in zip(starts, ("When", "From", "What", "Where it went")):
            screen.text(x, top, name, DIM)
        if not self.rows:
            screen.text(starts[0], top + 2, screens.fitted("Nothing here. What the checks read is listed for 7 days.", right - starts[0]), DIM)
            return
        room = max(1, bottom - top - 4)
        place = [row["key"] for row in self.rows].index(self.chosen)
        self.offset = max(0, min(self.offset, place, len(self.rows) - room), place - room + 1)
        if self.offset:
            screen.text(starts[0], top + 1, f"↑ {self.offset} more", GOLD)
        for number, row in enumerate(self.rows[self.offset:self.offset + room]):
            y, is_chosen = top + 2 + number, row["key"] == self.chosen
            words, color = self.went(row)
            if is_chosen:
                screen.text(left, y, "›", GOLD, bold=True)
            screen.text(starts[0], y, screens.fitted(local(row["at"]), WHEN_COLUMNS - 3), DIM)
            screen.text(starts[1], y, source_of(row).title, NEXT)
            screen.text(starts[2], y, screens.fitted(row["what"], wide - 2), INK if row["is_open"] or is_chosen else NEXT, bold=is_chosen)
            screen.text(starts[3], y, screens.fitted(words, WENT_COLUMNS), color)
            places.append((left, right, y, y + 1, ("message", row)))
        rest = len(self.rows) - self.offset - room
        if rest > 0:
            screen.text(starts[0], top + 2 + room, f"↓ {rest} more", GOLD)
