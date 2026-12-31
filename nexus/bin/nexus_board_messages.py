#!/usr/bin/env python3
# nexus_board_messages.py - the Messages tab of the Observatory in its three groups, its settings, and what its keys do in a card that came from a message.
#
# Imported by nexus/bin/nexus_board.py. What stands in each group and what may
# be done with it is nexus_messages.py's to say, and what a source is called and
# where its links lead is nexus_sources.py's: a further source needs nothing here.
#
# From top to bottom: what needs the owner, as its cards; what is worth knowing,
# a line for each topic; and one line for everything that is nothing for them.
# Enter opens a topic or that line to its messages, and closes it again.
#
# The keys here act at once and type nothing into the primary's chat, so no word
# of a message gets there: a and A delete, with the card of the one that is
# acknowledged; w puts a card, a topic or a message in another place; m reads the
# whole conversation, which is shown and kept nowhere; o opens the message where
# it was written, when its link leads to the source itself; E shows how often each
# source is read and changes it. An answer to a card is the board's to send, and
# names a card from a message by its source and key.
import dataclasses
import datetime
import subprocess
import sys

import nexus_messages as messages
import nexus_messages_setup as setup
import nexus_screen as screens
import nexus_sources as sources
from nexus_messages_store import kinds_of, moment_of, summary_of
from nexus_screen import DIM, GOLD, INK, NEEDS, NEXT

# The name of the tab among those of the homes, which are ids in small letters.
TAB = "✉ Messages"
WHEN_COLUMNS, COUNT_COLUMNS, WIDEST_NAME, OPENED = 14, 15, 40, 4
KEYS = [("↑ ↓", "choose"), ("enter", "open or close"), ("m", "whole conversation"), ("o", "open there"), ("a", "acknowledge"),
        ("A", "all that need nothing"), ("w", "wrong place"), ("E", "settings"), ("tab", "next"), ("esc", "back to chat")]
CARD_KEYS = [("m", "whole conversation"), ("w", "wrong place"), ("o", "open there")]
HELP = [("✉", "Messages: what needs you, a line for each topic worth knowing, and what is nothing for you"),
        ("A", "there: acknowledge everything that needs nothing"), ("m", "the whole conversation of a message"),
        ("w", "a message or a topic is in the wrong place"), ("o", "open a message where it was written"),
        ("E", "the settings: how often each source of messages is read")]
MOVES = ((messages.NEEDS, "Needs you", "becomes a card, and so do the next ones like it"),
         (messages.KNOW, "Worth knowing", "gets a line, and so do the next ones like it"),
         (messages.OUT, "Nothing for you", "is only counted, and so are the next ones like it"))
# What ← and → step through for how often a source is read, in minutes; 0 is never.
STEPS = (5, 10, 15, 30, 60, 120, 240, 480, 0)
EVERYTHING_ELSE = "out"


def is_message(entry):
    """Whether a card came from a message that the checks read."""
    return bool(messages.KEY.fullmatch(entry.get("key", "")))


def source_of(entry):
    return sources.SOURCES[entry["source"].split(":")[0]]


def line_title(card):
    """What a line in the chat calls a card: never the words of a message."""
    return f"{source_of(card.entry).title} message" if is_message(card.entry) else card.title


def local(words):
    """A UTC time as the owner's clock has it, with the day when that is not today."""
    moment = moment_of(words)
    if not moment:
        return ""
    here = moment.astimezone()
    is_today = here.date() == datetime.datetime.now().astimezone().date()
    return here.strftime("%-I:%M %p" if is_today else "%a %-I:%M %p")


def count_of(number, what):
    return f"{number} {what}{'' if number == 1 else 's'}"


@dataclasses.dataclass
class About:
    """What a dialog of this file is about."""
    entry: dict
    shows: str


@dataclasses.dataclass
class Line:
    """One line of the tab; one without a key only says something."""
    kind: str
    key: str = ""
    entry: object = None
    words: str = ""
    place: str = ""      # the group it stands in


class Messages:
    """The tab, with its groups and the chosen line. It reads and acts through the board's `work`."""

    def __init__(self, board):
        self.board = board
        self.store = messages.Messages(board.home)
        self.cards, self.topics, self.out, self.sources = [], [], [], []
        self.is_on, self.when = False, ""
        self.opened = set()
        self.chosen, self.offset = None, 0
        # How many changes are on their way; the window waits for them before it closes.
        self.changing = 0

    @property
    def is_shown(self):
        return self.is_on or bool(self.cards or self.topics or self.out)

    @property
    def count(self):
        return len(self.cards)

    def take(self, listed):
        """Shows a new reading, with the chosen line still chosen."""
        self.is_on, self.when, self.sources = listed["is_on"], listed["when"], listed["sources"]
        self.put(listed["cards"], listed["topics"], listed["out"])
        dialog = self.board.dialog
        if dialog and isinstance(dialog.owner, About) and dialog.owner.shows == "settings" and not self.changing:
            dialog.rows, dialog.options = self.settings()

    def put(self, cards, topics, out):
        keys = self.keys()
        place = keys.index(self.chosen) if self.chosen in keys else 0
        self.cards, self.topics, self.out = cards, topics, out
        keys = self.keys()
        if self.chosen not in keys:
            self.chosen = keys[min(place, len(keys) - 1)] if keys else None

    # The lines.

    def lines(self, columns=120):
        """Every line from top to bottom in that many columns, the opened topics and what is in them included."""
        found = [Line("head", words="NEEDS YOU", entry=(len(self.cards), NEEDS))]
        found += [Line("card", card["key"], card, place=messages.NEEDS) for card in self.cards] or [Line("words", words="Nothing.")]
        found += [Line("gap"), Line("head", words="WORTH KNOWING", entry=(len(self.topics), NEXT))]
        for topic in self.topics:
            found.append(Line("topic", topic["key"], topic, place=messages.KNOW))
            if topic["key"] in self.opened:
                # In full here when the topic's own line has no room for it.
                if screens.width(topic["state"]) > self.widths(columns)[1]:
                    found += [Line("words", words=words) for words in screens.wrapped(topic["state"], columns - OPENED)]
                found += [Line("message", each["key"], each, place=messages.KNOW) for each in topic["messages"]]
                older = topic["count"] - len(topic["messages"])
                found += [Line("words", words=f"and {older} before them")] if older > 0 else []
        found += [] if self.topics else [Line("words", words="Nothing.")]
        found += [Line("gap"), Line("head", words="NOTHING FOR YOU", entry=(0, NEXT))]
        found.append(Line("out", EVERYTHING_ELSE) if self.out else Line("words", words="Nothing."))
        if self.out and EVERYTHING_ELSE in self.opened:
            found += [Line("message", each["key"], each, place=messages.OUT) for each in self.out]
        return found

    def keys(self):
        return [line.key for line in self.lines() if line.key]

    def line(self):
        return next((line for line in self.lines() if line.key and line.key == self.chosen), None)

    def about(self):
        """The line the keys are about: the one that is opened over the list, else the chosen one."""
        dialog = self.board.dialog
        if not dialog:
            return self.line()
        entry = dialog.owner.entry if hasattr(dialog.owner, "entry") else {}
        if isinstance(dialog.owner, About) and dialog.owner.shows in ("place", "settings") or "key" not in entry:
            return None
        return next((line for line in self.lines() if line.key == entry["key"]),
                    Line("card", entry["key"], entry, place=messages.NEEDS) if is_message(entry) else None)

    # Keys and clicks.

    def handle(self, value):
        """Takes a key of the tab; says whether it was one."""
        steps = {"up": -1, "k": -1, "down": 1, "j": 1, "page up": -10, "page down": 10, "home": -10**6, "end": 10**6}
        if value in steps:
            self.move(steps[value])
        elif value == "enter" and self.line():
            self.open(self.line())
        elif value == "A":
            self.acknowledge_all()
        elif value not in ("p", "left", "right", "h", "l"):
            return self.act(value)
        return True

    def act(self, value):
        """Takes a key that is about one line; says whether it was one."""
        action = {"a": self.acknowledge, "m": self.show_conversation, "w": self.ask_place, "o": self.open_there}.get(value)
        about = self.about()
        if not action or not about:
            return False
        action(about)
        return True

    def move(self, step):
        keys = self.keys()
        if keys:
            self.chosen = keys[max(0, min(len(keys) - 1, keys.index(self.chosen) + step))]

    def open(self, line):
        self.chosen = line.key
        if line.kind in ("topic", "out"):
            self.opened ^= {line.key}
            return
        card = self.board.card_of(line.key)
        if line.kind == "card" and card:
            self.board.open(card)
        elif line.kind == "message":
            entry = line.entry
            rows = [(entry["who"], "From"), (entry["where"], "Where"), (local(entry["at"]), "When"), (entry.get("kind"), "What it is"), (entry["link"], "Link")]
            self.board.put_dialog(f"FROM {source_of(entry).title.upper()}", NEXT, title=entry["what"],
                                  rows=[(words, name) for words, name in rows if words], owner=About(entry, "message"))

    def change(self, action):
        self.changing += 1
        self.board.work.run("changed", action)

    def acknowledge(self, line):
        keys = [each["key"] for each in self.out] if line.kind == "out" else [line.key]
        self.change(lambda: self.store.acknowledge(*keys))
        self.leave(keys, "Acknowledged.")

    def acknowledge_all(self):
        count = sum(topic["count"] for topic in self.topics) + len(self.out)
        if count:
            self.change(self.store.acknowledge)
            self.leave([each["key"] for each in (*self.topics, *self.out)], f"Acknowledged {count_of(count, 'message')}. What needs you is still here.")

    def leave(self, keys, words):
        """Takes lines and cards off the screen at once; the next reading confirms it."""
        def left(entries):
            return [each for each in entries if each["key"] not in keys]
        topics = [{**topic, "messages": left(topic["messages"])} for topic in left(self.topics)]
        self.put(left(self.cards), [topic for topic in topics if topic["messages"]], left(self.out))
        self.board.forget_cards(keys)
        self.board.dialog, self.board.said = None, words

    def ask_place(self, line):
        if line.kind == "out":
            self.board.tell("Open it with enter and choose the one that is in the wrong place.")
            return
        entry, is_topic = line.entry, line.kind == "topic"
        options = [{"value": value, "label": label, "effect": effect} for value, label, effect in MOVES
                   # One message of a topic may be worth a line of its own.
                   if value != line.place or line.kind == "message" and value == messages.KNOW]
        self.board.put_dialog("WRONG PLACE", GOLD, title=entry["name"] if is_topic else entry.get("what") or entry["title"],
                              right=count_of(entry["count"], "message") if is_topic else f"from {source_of(entry).title}",
                              rows=[("Where does it belong? It is written on your page in one line, which you can take out again.", None)],
                              options=options, owner=About(entry, "place"))

    def choose(self):
        """What enter does in a dialog of this file."""
        dialog = self.board.dialog
        if dialog.owner.shows != "place":
            self.board.close_dialog()
            return
        entry, place = dialog.owner.entry, dialog.option
        self.change(lambda: self.store.move(entry["key"], place["value"]))
        self.leave([entry["key"]], f"Moved: {place['label'].lower()}.")

    def show_conversation(self, line):
        dialog = self.board.dialog
        if dialog and isinstance(dialog.owner, About) and dialog.owner.shows == "conversation":
            return
        if line.kind == "out":
            self.board.tell("Open it with enter and choose a message.")
            return
        entry = line.entry["messages"][0] if line.kind == "topic" else line.entry
        self.board.put_dialog("THE WHOLE CONVERSATION", NEXT, right=f"from {source_of(entry).title}",
                              rows=[("Reading it now…", None)], owner=About(entry, "conversation"))
        self.board.work.run(f"conversation {entry['key']}", lambda: self.store.conversation(entry["key"]))

    def open_there(self, line):
        if line.kind == "out":
            self.board.tell("Open it with enter and choose a message.")
            return
        entry = line.entry["messages"][0] if line.kind == "topic" else line.entry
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

    # The settings.

    def settings(self):
        """How often each source is read, as the rows and options of the dialog."""
        if not self.is_on:
            return [("No messages are read. To begin, run nexus messages setup in a terminal, or ask Nexus to do it.", None)], []
        rows = [(f"The messages are read {self.when}." if self.when else "The settings of the message checks cannot be read.", None)]
        return rows, [{"value": each["id"], "label": f"{each['title']}: {setup.every_words(each['minutes'])}", "minutes": each["minutes"],
                       "effect": f"{each['connection']}, {self.read_to(each)}"} for each in self.sources if self.when]

    def open_settings(self):
        rows, options = self.settings()
        self.board.put_dialog("SETTINGS", GOLD, right="messages", rows=rows, options=options, owner=About({}, "settings"))

    def step(self, step):
        """Reads the chosen source more or less often, from its next check on."""
        dialog = self.board.dialog
        if not isinstance(dialog.owner, About) or dialog.owner.shows != "settings" or not dialog.option:
            return False
        name, now = dialog.option["value"], dialog.option["minutes"]
        place = STEPS.index(now) if now in STEPS else sum(0 < each < now for each in STEPS) - (step > 0)
        minutes = STEPS[max(0, min(len(STEPS) - 1, place + step))]
        for each in self.sources:
            if each["id"] == name:
                each["minutes"] = minutes
        dialog.rows, dialog.options = self.settings()
        self.change(lambda: setup.set_minutes(self.board.home, name, str(minutes or "never")))
        return True

    # Drawing.

    @staticmethod
    def read_to(source):
        words = f"read to {local(source['read_to'])}" if moment_of(source.get("read_to")) else "not read yet"
        return words + (f", then: {messages.reader.REASONS[source['why']][0]}" if source.get("failures") else "")

    def reading(self):
        """How far each source is read, and what stopped."""
        if not self.is_on:
            return "The message checks are switched off."
        return " · ".join(f"{each['title']} {each['connection'] if each['is_missing'] else self.read_to(each)}"
                          for each in self.sources if each["minutes"])

    def draw(self, screen, top, bottom, places):
        """The lines that fit, the chosen one among them."""
        left, right = 2, screen.columns - 2
        lines = self.lines(right - left - 2)
        room = max(1, bottom - top - 2)
        place = next((number for number, line in enumerate(lines) if line.key and line.key == self.chosen), 0)
        # With the chosen line, the head of its group stays in sight.
        first = place - 1 if place and lines[place - 1].kind == "head" else place
        self.offset = max(0, min(self.offset, first, len(lines) - room), place - room + 1)
        if self.offset:
            screen.text(left + 2, top - 1, f" ↑ {self.offset} more ", GOLD)
        for number, line in enumerate(lines[self.offset:self.offset + room]):
            y = top + number
            self.draw_line(screen, left + 2, right, y, line)
            if line.key:
                if line.key == self.chosen:
                    screen.text(left, y, "›", GOLD, bold=True)
                places.append((left, right, y, y + 1, ("message", line)))
        rest = len(lines) - self.offset - room
        if rest > 0:
            screen.text(left + 2, top + room, f"↓ {rest} more", GOLD)

    def draw_line(self, screen, x, right, y, line):
        """One line: what it is, and at the right how much of it there is and when."""
        is_chosen = line.key and line.key == self.chosen
        color = INK if is_chosen else NEXT
        if line.kind == "head":
            count, ground = line.entry
            screen.text(x, y, screens.fitted(f"{line.words}  {count}" if count else line.words, right - x), ground, bold=True)
        elif line.kind == "words":
            screen.text(x + OPENED, y, screens.fitted(line.words, right - x - OPENED), DIM if line.words == "Nothing." else INK)
        elif line.kind == "out":
            sign = "▾" if line.key in self.opened else "▸"
            words = f"{sign} {count_of(len(self.out), 'message')}: {summary_of(kinds_of(self.out))}"
            screen.text(x, y, screens.fitted(words, right - x), color, bold=is_chosen)
        elif line.kind == "message":
            entry = line.entry
            x += OPENED
            whom = ", ".join(filter(None, (entry["who"], entry["where"])))
            screen.text(x, y, screens.fitted(local(entry["at"]), min(WHEN_COLUMNS - 2, right - x)), DIM)
            x += WHEN_COLUMNS
            room = min(34, max(0, (right - x) // 3))
            screen.text(x, y, screens.fitted(whom, room - 2), DIM)
            screen.text(x + room, y, screens.fitted(entry["what"], right - x - room), color, bold=is_chosen)
        elif line.kind == "card":
            number = self.board.number_of(line.key)
            self.draw_right(screen, x, right, y, f"card {number}" if number else "", line.entry["at"])
            screen.text(x, y, screens.fitted(f"{line.entry['title']}, {source_of(line.entry).title}", self.room(right - x)), INK, bold=is_chosen)
        elif line.kind == "topic":
            topic = line.entry
            self.draw_right(screen, x, right, y, count_of(topic["count"], "message"), topic["at"])
            sign = "▾ " if line.key in self.opened else "▸ "
            name, state = self.widths(right - x)
            screen.text(x, y, screens.fitted(sign + topic["name"], name - 2), INK, bold=True)
            screen.text(x + name, y, screens.fitted(topic["state"], state), color)

    @staticmethod
    def room(columns):
        """The columns for what a line says; a narrow window has no others."""
        room = columns - WHEN_COLUMNS - COUNT_COLUMNS - 2
        return room if room > 6 else columns

    def widths(self, columns):
        """The columns for the name of a topic and for its state."""
        room = self.room(columns)
        name = min(WIDEST_NAME, room if room < 40 else max(16, room // 3))
        return name, room - name

    def draw_right(self, screen, x, right, y, words, at):
        if self.room(right - x) < right - x:
            screen.text(right - WHEN_COLUMNS - COUNT_COLUMNS, y, words, DIM)
            when = local(at)
            screen.text(right - screens.width(when), y, when, DIM)
