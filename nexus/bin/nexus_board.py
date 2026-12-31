#!/usr/bin/env python3
# nexus_board.py - the Observatory: the four columns over every home, an opened card with its background, and the one line an answer sends.
#
# Run by nexus/bin/nexus-board.sh, whose header says how it is opened, switched
# and set up. What is in a column is nexus_columns.py's to say and what a card
# holds nexus_cards.py's; this file reads both at each refresh and changes
# neither. nexus_screen.py owns the terminal.
#
# What it can do is type one line into the primary's own chat, on a key
# press in its window, through nexus-board-lib.sh:
#   Observatory: <title> [<key>] -> <option>                      an answer to a card
#   Observatory: <title> [<key>] -> <option>: "<own words>"       with words added
#   Observatory: <title> [<key>] -> own words: "<own words>"      with no option
#   Observatory: <title> [<key>] -> acknowledged                  a card from a message
#   Observatory: task [<task>] of <home> -> start now             a task in the queue
#   Observatory: new task for <home> -> "<own words>"
# An answer to a card with a draft ends in ` (draft <12 characters>)`, the start
# of the SHA-256 of the exact draft that was shown. Nothing a message says is
# ever part of a line: a card or task is named by its key, and for a card that
# nexus_messages.py made the title is its source, such as `Slack message`.
#
# nexus_board_messages.py is the Messages tab, whose keys send no line.
#
# The one file it writes is state/nexus-board.json in the primary's home:
#   kept  an answer or a new task that could not be typed because the prompt
#         held text, for the next time it opens
#   sent  by home and key of each open card, what was answered and which text of
#         the card that was, so it is not asked twice. A card that closes or
#         changes takes its line with it
import concurrent.futures
import contextlib
import dataclasses
import datetime
import hashlib
import json
import os
import queue
import re
import select
import shlex
import signal
import sys
import threading
import time

import nexus_base
import nexus_board_messages as inbox
import nexus_cards
import nexus_columns as columns
import nexus_screen as screens
from nexus_screen import DIM, GOLD, INK, MERGE, NEEDS, NEXT, RULE, WORKING
from nexus_settings import Block, SettingsError

REFRESH_SECONDS = 10
SEND_SECONDS = 60
WORDS_LIMIT = 2000

SINK = 0.72

# Each column: its name in the reading, its title, the plain word, its color and its icon.
COLUMNS = (("next", "GATEWAY", "next", NEXT, screens.GATE), ("working", "WARPING IN", "working", WORKING, screens.WARP),
           ("needs", "HIERARCH", "needs you", NEEDS, screens.CROWN), ("merge", "KHALA", "awaiting merge", MERGE, screens.KHALA))
NEEDS_COLUMN = 2
AT_PEACE = "The Khala is at peace"
KINDS = {"new-work": "new work"}
# What a pull request waits for, in the few words that fit beside a home's name.
MERGE_WAITS = {"checks": "checks", "teammate": "a teammate", "owner": "you", "worker": "its probe", "nexus": "Nexus", "date": "a date"}
NARROWEST_COLUMN = 26
WIDEST_DIALOG = 94
LABEL_COLUMNS = 16

# The prefix and then a, and at once with alt.
HERDR_KEYS = ("prefix+a", "alt+a")
SETTINGS = Block("board", "the Observatory's keys")
KEY_TAKEN = re.compile(r"^[^#\n]*[\"\x27](prefix\+a|alt\+a)[\"\x27]", re.MULTILINE)
PULL = re.compile(r"https?://[^/]+/[^/]+/([^/]+)/(?:pull|-/merge_requests)/([0-9]+)")

BOARD_KEYS = [("← → ↑ ↓", "move"), ("enter", "open"), ("n", "new task"), ("a", "acknowledge"), ("tab", "one archon"),
              ("p", "parked"), ("?", "keys"), ("esc", "back to chat")]
ALL_KEYS = [
    ("← → ↑ ↓", "move between the cards; h j k l do the same"), ("enter", "open the card, and send the answer you chose"),
    ("1 to 9", "open that card under Hierarch, or choose that option in a card"),
    ("n", "a new task: one line, and the archon it goes to"),
    ("a", "acknowledge a card that came from a message, so it leaves the list"),
    ("tab", "all archons, or one after the other"), ("p", "show or hide the parked tasks"),
    *inbox.HELP, ("page up, page down", "read on in a long card"), ("mouse", "click a card, an option or an archon; the wheel moves in a column"),
    ("esc or q", "close the card, and then the Observatory; alt+a closes both at once")]
# What each word of nexus_board_deliver means to the owner. The answer is kept for the first three.
NOT_SENT = {
    "typing": "Not sent: your chat holds text you have not sent. Send or clear it there. Your answer is kept, so just press enter here again.",
    "asking": "Not sent: the chat shows something other than an empty prompt. Look there first. Your answer is kept, so just press enter here again.",
    "gone": "Not sent: Nexus does not run in this herdr session. Your answer is kept.",
    "refused": "Not sent: the chat did not take the line. Press enter to try again.",
    "unsure": "The line was typed, but it is not sure that it was sent. Look at the chat before you press enter again.",
}


def plural(count, word):
    return f"{count} {word}{'' if count == 1 else 's'}"


def ago(moment):
    """How long ago a UTC time was, or since which day."""
    if re.fullmatch(r"\d{4}-\d\d-\d\d", moment or ""):
        return datetime.date.fromisoformat(moment).strftime("since %b ") + str(int(moment[8:]))
    try:
        then = datetime.datetime.strptime(moment or "", "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    except ValueError:
        return ""
    minutes = max(0, int((columns.utc_now() - then).total_seconds() // 60))
    return f"{minutes}m" if minutes < 60 else f"{minutes // 60}h" if minutes < 48 * 60 else f"{minutes // 1440}d"


@dataclasses.dataclass
class Card:
    """One entry of a column, as it is shown."""
    column: int
    entry: dict
    tag: str
    color: str
    foot: str
    answered: str = ""

    @property
    def home(self):
        return self.entry["home"]

    @property
    def id(self):
        return self.home, self.entry.get("key") or self.entry["task"]

    @property
    def title(self):
        return self.entry.get("title") or self.entry["name"]

    @property
    def whose(self):
        """Where it comes from: a home, or the source of a message."""
        return f"✉ {inbox.source_of(self.entry).title}" if inbox.is_message(self.entry) else self.home


def print_of(entry):
    """Tells one text of a card from another."""
    return hashlib.sha256(json.dumps(entry, sort_keys=True).encode()).hexdigest()[:16]


def next_card(entry):
    waits = entry["waits_for"]
    if not waits:
        since = ago(entry.get("since"))
        return Card(0, entry, "ready to start", NEXT, f"in the queue {since}" if since else "in the queue")
    if waits["on"] == "date":
        return Card(0, entry, "waits for a date", NEXT, f"starts {waits['text']}")
    return Card(0, entry, "waits for a task", NEXT, f"after {waits['text']}")


def working_card(entry):
    waits = entry["waits_for"]
    now = {"job": "being checked", "paused": "paused"}.get(waits["on"], f"waits for {waits['text']}") if waits else "at work"
    words = [ago(entry["since"]), now]
    return Card(1, entry, "● " + ("observer" if entry["kind"] == "scout" else "probe"), WORKING, " · ".join(filter(None, words)))


def needs_card(entry, sent):
    answered = sent.get("/".join((entry["home"], entry["key"])), {})
    answered = answered.get("answer", "") if answered.get("print") == print_of(entry) else ""
    pick = next(option["label"] for option in entry["options"] if option.get("pick"))
    return Card(NEEDS_COLUMN, entry, KINDS.get(entry["kind"], entry["kind"]), DIM if answered else NEEDS,
                f"you said: {answered}" if answered else f"my pick: {pick}", answered)


def merge_card(entry):
    waits, pull = entry["waits_for"], PULL.match(entry["link"])
    foot = entry["missing"] or (f"{pull[1]} · pull request {pull[2]}" if pull else entry["link"])
    if not waits:
        return Card(3, entry, "awaiting merge", MERGE, foot)
    return Card(3, entry, f"waits for {MERGE_WAITS[waits['on']]}", MERGE, waits["text"] if waits["on"] in ("checks", "worker") else foot)


class Dialog:
    """What is open over the columns: its background, its options and the line for own words."""

    def __init__(self, head, color, right="", title="", rows=(), options=(), prompt="", owner=None):
        self.head, self.color, self.right, self.title, self.rows = head, color, right, title, rows
        self.options, self.prompt, self.owner = options, prompt, owner
        self.chosen = next((number for number, option in enumerate(options) if option.get("pick")), 0)
        self.words, self.cursor = "", 0
        self.note, self.scroll, self.is_read, self.is_kept = "", 0, True, False
        self.back = None

    @property
    def is_typing(self):
        return bool(self.prompt) and self.chosen == len(self.options)

    @property
    def option(self):
        return self.options[self.chosen] if self.chosen < len(self.options) else None

    def choose(self, value):
        """Takes the option of that value, or the line for own words when there is none."""
        self.chosen = next((number for number, option in enumerate(self.options) if option["value"] == value), len(self.options))

    def move(self, step):
        self.chosen = max(0, min(len(self.options) - (0 if self.prompt else 1), self.chosen + step))

    def type(self, text):
        """Adds what was typed; says no when there would be too much of it."""
        if len(self.words) + len(text) > WORDS_LIMIT:
            self.note = f"That is more than {WORDS_LIMIT} characters. Say it in the chat instead."
            return
        self.words = self.words[:self.cursor] + text + self.words[self.cursor:]
        self.cursor += len(text)

    def edit(self, key):
        if key == "backspace" and self.cursor:
            self.words = self.words[:self.cursor - 1] + self.words[self.cursor:]
            self.cursor -= 1
        elif key == "delete":
            self.words = self.words[:self.cursor] + self.words[self.cursor + 1:]
        elif key == "clear":
            self.words, self.cursor = "", 0
        elif key in ("left", "right", "home", "end"):
            self.cursor = {"left": max(0, self.cursor - 1), "right": min(len(self.words), self.cursor + 1),
                           "home": 0, "end": len(self.words)}[key]


class Board:
    """What is shown and chosen. It draws itself and answers to keys; it reads and sends through `work`."""

    def __init__(self, home, work, memory):
        self.home, self.work, self.memory = home, work, memory
        self.reading = None
        self.archon = None
        self.has_parked = False
        self.cards = [[] for _ in COLUMNS]
        self.column, self.chosen, self.offsets = NEEDS_COLUMN, [None] * len(COLUMNS), [0] * len(COLUMNS)
        self.dialog, self.typed = None, {}
        self.said = ""
        self.sending = None
        self.is_done = False
        self.places = []
        self.messages = inbox.Messages(self)

    # What was read.

    def take(self, reading):
        """Shows a new reading, with what was chosen still chosen."""
        is_first, self.reading = self.reading is None, reading
        self.memory.forget_all_but({"/".join((card["home"], card["key"])): print_of(card) for card in reading["needs"]})
        self.messages.take(reading["messages"])
        if self.archon == inbox.TAB and not self.messages.is_shown:
            self.archon = None
        self.arrange()
        if is_first:
            if not self.cards[self.column]:
                self.column = next((number for number, cards in enumerate(self.cards) if cards), self.column)
            self.open_kept()

    def fail(self, words):
        self.said = f"The records could not be read: {words}. This is the last that is known."

    def arrange(self):
        reading, sent = self.reading, self.memory.sent
        made = [[next_card(entry) for entry in reading["next"]], [working_card(entry) for entry in reading["working"]],
                [needs_card(entry, sent) for entry in reading["needs"]], [merge_card(entry) for entry in reading["merge"]]]
        if self.has_parked:
            made[0] += [Card(0, entry, "parked", DIM, "nobody is on it") for entry in reading["parked"]["items"]]
        made[NEEDS_COLUMN].sort(key=lambda card: bool(card.answered))
        for number, cards in enumerate(made):
            before = [card.id for card in self.cards[number]]
            place = before.index(self.chosen[number]) if self.chosen[number] in before else 0
            self.cards[number] = [card for card in cards if self.archon in (None, inbox.TAB, card.home)]
            ids = [card.id for card in self.cards[number]]
            if self.chosen[number] not in ids:
                self.chosen[number] = ids[min(place, len(ids) - 1)] if ids else None

    def homes(self):
        return self.reading["homes"] if self.reading else []

    def display(self, home):
        """A home's name in the side menu."""
        return "Nexus" if home == self.homes()[0]["id"] else os.environ.get("NEXUS_BOARD_MATE", "archon-") + home

    def card_of(self, key):
        """The open card of the primary's home with that key."""
        return next((card for card in self.cards[NEEDS_COLUMN] if card.id == (self.homes()[0]["id"], key)), None)

    def number_of(self, key):
        """The number an open card has under Hierarch, for as far as they go."""
        keys = [card.id[1] for card in self.cards[NEEDS_COLUMN][:9]]
        return keys.index(key) + 1 if key in keys else None

    def forget_cards(self, keys):
        """Takes cards from messages off the screen before the next reading does."""
        self.reading["needs"] = [card for card in self.reading["needs"] if card["key"] not in keys]
        self.arrange()

    def card(self):
        return next((card for card in self.cards[self.column] if card.id == self.chosen[self.column]), None)

    # Moving.

    def move(self, step):
        cards = self.cards[self.column]
        if cards:
            place = [card.id for card in cards].index(self.chosen[self.column])
            self.chosen[self.column] = cards[max(0, min(len(cards) - 1, place + step))].id

    def tabs(self):
        """All archons, the messages, then each home by itself."""
        return [None] + [inbox.TAB] * self.messages.is_shown + [home["id"] for home in self.homes()]

    def cycle(self, step):
        order = self.tabs()
        self.archon = order[(order.index(self.archon) + step) % len(order)]
        self.arrange()

    # Opening.

    def put_dialog(self, *what, **more):
        """Opens a dialog over the one that is open, which is there again when it closes."""
        back = self.dialog
        self.said = ""
        self.dialog = Dialog(*what, **more)
        self.dialog.back = back

    def tell(self, words):
        """Says something where he is looking."""
        if self.dialog:
            self.dialog.note = words
        else:
            self.said = words

    def open(self, card):
        self.said = ""
        entry = card.entry
        whose = [("Archon", self.display(card.home))]
        if card.column == NEEDS_COLUMN:
            asked = ago(entry["asked_at"])
            rows = [(f"“{entry['quote']}”", None), ("", None)] if entry["quote"] else []
            rows += [tuple(reversed(row)) for row in entry["background"]]
            if entry["link"]:
                rows.append((entry["link"], "Link"))
            if entry["draft"]:
                rows += [("", None), ("The exact text a yes sends:", None), (entry["draft"], "")]
            whom = inbox.source_of(entry).title if inbox.is_message(entry) else self.display(card.home)
            dialog = Dialog(card.tag.upper(), NEEDS, f"from {whom}" + (f" · asked {asked} ago" if asked else ""),
                            card.title, rows, entry["options"], "or answer in your own words…", card)
            dialog.is_read = not entry["draft"]
            if card.answered:
                dialog.note = f"You said: {card.answered}. Nexus has not closed the card yet."
        elif card.column == 0:
            waits = entry["waits_for"]
            rows = whose + [("State", "parked, nobody is on it" if card.tag == "parked" else card.tag)]
            rows += [("Waits for", waits["text"])] if waits else []
            rows += [("In the queue", ago(entry["since"]))] if entry.get("since") else []
            though = f" although it waits for {waits['text']}" if waits else ""
            dialog = Dialog("PARKED" if card.tag == "parked" else "NEXT", card.color, title=card.title,
                            rows=[row[::-1] for row in rows], owner=card, options=[
                                {"value": "leave", "label": "Leave it in the queue", "effect": "changes nothing", "pick": True},
                                {"value": "start", "label": "Start now", "effect": f"asks Nexus to put a probe on it{though}"}])
        else:
            rows = whose + ([("Waits for", entry["waits_for"]["text"])] if entry["waits_for"] else [])
            if card.column == 1:
                rows += [("At it", "an observer, who reads and reports" if entry["kind"] == "scout" else "a probe, who builds")]
                rows += [("Started", f"{ago(entry['since'])} ago")] if entry["since"] else []
            else:
                rows += [("Not known", entry["missing"])] if entry["missing"] else []
                rows += [("Pull request", entry["link"])]
            dialog = Dialog(COLUMNS[card.column][2].upper(), card.color, title=card.title, rows=[row[::-1] for row in rows], owner=card)
        self.dialog = dialog
        if card.id in self.typed:
            dialog.chosen, dialog.words = self.typed.pop(card.id)
            dialog.cursor = len(dialog.words)

    def open_new_task(self):
        if not self.homes():
            return
        self.said = ""
        options = [{"value": home["id"], "label": self.display(home["id"]), "effect": "", "pick": home["id"] == self.archon}
                   for home in self.homes()]
        options[0]["effect"] = "takes it, or finds the archon it belongs to"
        self.dialog = Dialog("NEW TASK", GOLD, options=options, prompt="what should be done…", owner="new")
        if "new" in self.typed:
            self.dialog.chosen, self.dialog.words = self.typed.pop("new")
            self.dialog.cursor = len(self.dialog.words)

    def close_dialog(self):
        dialog, self.dialog = self.dialog, self.dialog.back
        if dialog.is_kept:
            self.memory.keep(None)
        elif dialog.owner == "new" and dialog.words:
            self.typed["new"] = dialog.chosen, dialog.words
        elif isinstance(dialog.owner, Card) and dialog.words:
            self.typed[dialog.owner.id] = dialog.chosen, dialog.words

    def open_kept(self):
        """Opens what could not be sent the last time, as it was."""
        kept = self.memory.kept
        if not kept:
            return
        if kept["of"] == "new":
            self.open_new_task()
        else:
            card = next((card for card in self.cards[NEEDS_COLUMN] if "/".join(card.id) == kept["of"]
                         and print_of(card.entry) == kept["print"]), None)
            if not card:
                self.memory.keep(None)
                self.said = "The card you answered last time has closed or changed, so that answer was not sent."
                return
            self.column, self.chosen[NEEDS_COLUMN] = NEEDS_COLUMN, card.id
            self.open(card)
        dialog = self.dialog
        dialog.words, dialog.cursor, dialog.is_kept = kept["words"], len(kept["words"]), True
        dialog.choose(kept["choice"])
        if dialog.owner == "new" and not dialog.option:
            dialog.chosen = 0
        dialog.note = "Kept from last time, not sent yet. Enter sends it, escape drops it."

    # Sending.

    def line(self):
        """The line an enter would send, and in short what it says; or None while there is nothing to send."""
        dialog, words = self.dialog, " ".join(self.dialog.words.split())
        if dialog.owner == "new":
            return (f'Observatory: new task for {dialog.options[dialog.chosen]["label"]} -> "{words}"', words) if words else None
        card, option = dialog.owner, dialog.option
        if card.column == 0:
            of = f"Observatory: task [{card.entry['task']}] of {self.display(card.home)}"
            return (f"{of} -> start now", "start now") if option["value"] == "start" else None
        if card.column != NEEDS_COLUMN or not (option or words):
            return None
        said = option["label"] if option else "own words"
        said += f': "{words}"' if words else ""
        draft = card.entry["draft"]
        mark = f" (draft {hashlib.sha256(draft.encode()).hexdigest()[:12]})" if draft else ""
        return f"Observatory: {inbox.line_title(card)} [{card.entry['key']}] -> {said}{mark}", said

    def send(self):
        """What enter does in an opened card."""
        dialog = self.dialog
        if self.sending:
            return
        if isinstance(dialog.owner, inbox.About):
            self.messages.choose()
            return
        if not dialog.is_read:
            dialog.scroll += 1000
            dialog.note = "This shows the end of the exact text. Enter sends your answer now."
            return
        found = self.line()
        if found:
            self.start(*found)
        elif dialog.prompt:
            dialog.note = "Type the task first." if dialog.owner == "new" else "Type your answer, or choose an option."
        else:
            self.dialog = None

    def acknowledge(self):
        card = self.dialog.owner if self.dialog else self.card()
        if self.sending or not isinstance(card, Card):
            return
        if inbox.is_message(card.entry):
            self.messages.acknowledge(card.entry)
            return
        if card.column != NEEDS_COLUMN or not card.entry["quote"]:
            words = ("Only a card that came from a message can be acknowledged. This one needs an answer."
                     if card.column == NEEDS_COLUMN else "There is nothing to acknowledge here: this leaves the list by itself.")
            if self.dialog:
                self.dialog.note = words
            self.said = "" if self.dialog else words
            return
        if not self.dialog:
            self.open(card)
        self.start(f"Observatory: {card.title} [{card.entry['key']}] -> acknowledged", "acknowledged")

    def start(self, line, said):
        self.sending = line, said
        self.dialog.note = "Sending…"
        self.work.send(line)

    def sent(self, result):
        """What became of the line that was on its way."""
        (_, said), self.sending = self.sending, None
        dialog = self.dialog
        if result == "sent":
            self.dialog = None
            if dialog.is_kept:
                self.memory.keep(None)
            self.said = f"Sent to the chat: {said}"
            if isinstance(dialog.owner, Card) and dialog.owner.column == NEEDS_COLUMN:
                self.memory.remember_sent("/".join(dialog.owner.id), print_of(dialog.owner.entry), said)
                self.arrange()
            return
        dialog.note = NOT_SENT[result]
        dialog.is_kept = False
        if result in ("typing", "asking", "gone") and said != "acknowledged":
            kept = {"choice": dialog.option["value"] if dialog.option else "", "words": dialog.words}
            if dialog.owner == "new":
                self.memory.keep({"of": "new", **kept})
            elif dialog.owner.column == NEEDS_COLUMN:
                self.memory.keep({"of": "/".join(dialog.owner.id), "print": print_of(dialog.owner.entry), **kept})

    # Keys and clicks.

    def handle(self, kind, value):
        # The key that opened it closes it as well.
        value = "quit" if value == "alt a" else value
        if kind == "click":
            self.click(*value)
        elif kind == "wheel":
            self.wheel(*value)
        elif self.dialog:
            self.handle_dialog(kind, value)
        else:
            self.handle_board(value)

    def handle_board(self, value):
        self.said = ""
        if self.archon == inbox.TAB and self.messages.handle(value):
            return
        steps = {"up": -1, "k": -1, "down": 1, "j": 1, "page up": -5, "page down": 5, "home": -10**6, "end": 10**6}
        if value in ("escape", "q", "quit"):
            self.is_done = True
        elif value in steps:
            self.move(steps[value])
        elif value in ("left", "h", "right", "l"):
            self.column = max(0, min(len(COLUMNS) - 1, self.column + (1 if value in ("right", "l") else -1)))
        elif value == "enter" and self.card():
            self.open(self.card())
        elif value in ("tab", "back tab"):
            self.cycle(1 if value == "tab" else -1)
        elif value == "E":
            self.messages.open_settings()
        elif value in ("n", "+"):
            self.open_new_task()
        elif value == "a":
            self.acknowledge()
        elif value == "p":
            self.toggle_parked()
        elif value == "?":
            self.dialog = Dialog("KEYS", GOLD, rows=[(words, key) for key, words in ALL_KEYS])
        elif value in tuple("123456789") and int(value) <= len(self.cards[NEEDS_COLUMN]):
            card = self.cards[NEEDS_COLUMN][int(value) - 1]
            self.column, self.chosen[NEEDS_COLUMN] = NEEDS_COLUMN, card.id
            self.open(card)

    def handle_dialog(self, kind, value):
        dialog = self.dialog
        is_typing = dialog.is_typing or dialog.owner == "new"
        if value == "quit":
            self.is_done = True
        elif self.sending:
            return
        elif value == "escape":
            self.close_dialog()
        elif value == "enter":
            self.send()
        elif value in ("page up", "page down"):
            dialog.scroll += 10 if value == "page down" else -10
        elif value in ("up", "down") and not dialog.options:
            dialog.scroll += 1 if value == "down" else -1
        elif value in ("up", "down"):
            dialog.move(1 if value == "down" else -1)
            if dialog.owner == "new":
                dialog.chosen = min(dialog.chosen, len(dialog.options) - 1)
        elif value in ("left", "right") and self.messages.step(1 if value == "right" else -1):
            pass
        elif value in ("tab", "back tab") and dialog.owner == "new":
            dialog.chosen = (dialog.chosen + (1 if value == "tab" else -1)) % len(dialog.options)
        elif is_typing and kind == "text":
            dialog.note = ""
            dialog.type(value)
        elif is_typing:
            dialog.edit(value)
        elif value == "q":
            self.close_dialog()
        elif self.messages.act(value):
            pass
        elif value == "a":
            self.acknowledge()
        elif value in ("j", "k"):
            dialog.move(1 if value == "j" else -1)
        elif value in tuple("123456789") and int(value) <= len(dialog.options):
            dialog.chosen = int(value) - 1

    def toggle_parked(self):
        self.has_parked = not self.has_parked
        if self.reading:
            self.arrange()

    def wheel(self, x, y, step):
        if self.dialog:
            self.dialog.scroll += 2 * step
            return
        if self.archon == inbox.TAB:
            self.messages.move(step)
            return
        for left, right, top, bottom, action in self.places:
            if left <= x < right and top <= y < bottom and action[0] == "column":
                self.column = action[1]
                self.move(step)
                return

    def click(self, x, y):
        """Does what is under the pointer; the last thing drawn there counts."""
        if self.sending:
            return
        action = next((action for left, right, top, bottom, action in reversed(self.places)
                       if left <= x < right and top <= y < bottom), None)
        if not action:
            if self.dialog:
                self.close_dialog()
            return
        what, *rest = action
        if what == "card":
            self.column, self.chosen[self.column] = rest[0].column, None
            self.chosen[self.column] = rest[0].id
            self.open(rest[0])
        elif what == "message":
            self.messages.open(rest[0])
        elif what == "home":
            self.archon = rest[0]
            self.arrange()
        elif what == "parked":
            self.toggle_parked()
        elif what == "option":
            self.dialog.chosen = rest[0]
        elif what == "more":
            self.column = rest[0]
            self.move(rest[1])

    # Drawing.

    def draw(self, width, height):
        """The whole picture, and in `places` what can be clicked."""
        screen, self.places = screens.Screen(width, height), []
        top = self.draw_header(screen)
        top = self.draw_tabs(screen, top)
        if self.archon == inbox.TAB:
            self.messages.draw(screen, top, height - 3, self.places)
        else:
            self.draw_columns(screen, top, height - 3)
        if self.dialog:
            screen.dim(SINK)
            self.places = []
            self.draw_dialog(screen)
        self.draw_foot(screen)
        return screen

    def draw_header(self, screen):
        rows = 7 if screen.rows >= 40 else 0
        top = 1 if screen.rows >= 50 else 0
        if rows:
            size = 0.875
            canvas = nexus_base.Canvas(15, rows)
            nexus_base.draw_nexus(canvas, 7, 8 * size, size)
            screen.points(2, top, canvas.points)
        x, y = (20, top + 2) if rows else (2, 0)
        screen.text(x, y, "O B S E R V A T O R Y", GOLD, bold=True)
        if self.reading:
            kinds = [entry["kind"] for entry in self.reading["working"]]
            probes = len(kinds) - kinds.count("scout")
            screen.text(x, y + 1, " · ".join((plural(len(self.homes()) - 1, "archon"), plural(probes, "probe"),
                                              plural(kinds.count("scout"), "observer"))), DIM)
            unread = [f"{self.display(home['id'])} is {'not' if home['read'] == 'unread' else 'only partly'} read: {home['why']}"
                      for home in self.homes() if home["read"] != "ok"]
            if unread:
                screen.text(x, y + 2, screens.fitted("; ".join(unread), screen.columns - x - (34 if rows else 2)), INK)
        else:
            screen.text(x, y + 1, "reading the records…", DIM)
        if rows and screen.columns >= 100:
            screen.picture(screen.columns - 33, top + 1, screens.PROBE, screens.ICON_COLORS)
            screen.picture(screen.columns - 20, top + 3, screens.PYLON_LOW, screens.PYLON_COLORS)
            screen.picture(screen.columns - 11, top + 2, screens.PYLON, screens.PYLON_COLORS)
        return y + 3 if not rows else top + rows + 1

    def draw_tabs(self, screen, y):
        tabs = [(tab, tab or "All") for tab in self.tabs()]
        open_cards = [card["home"] for card in self.reading["needs"]
                      if not needs_card(card, self.memory.sent).answered] if self.reading else []
        labels = []
        for home, name in tabs:
            count = len(open_cards) if home is None else self.messages.count if home == inbox.TAB else open_cards.count(home)
            labels.append((home, f" {name}{f' {count}' if count else ''} "))
        room = screen.columns - 4 - len("esc back to chat") - 2
        active = [home for home, _ in labels].index(self.archon)
        while active and sum(len(label) + 2 for _, label in labels[:active + 1]) > room:
            labels.pop(0)
            active -= 1
        x = 2
        for home, label in labels:
            if x + len(label) > room:
                break
            is_active = home == self.archon
            end = screen.text(x, y, label, nexus_base.NIGHT if is_active else NEXT, GOLD if is_active else None, is_active)
            self.places.append((x, end, y, y + 1, ("home", home)))
            x = end + 2
        screen.text(screen.columns - 2 - len("esc back to chat"), y, "esc back to chat", DIM)
        screen.text(2, y + 1, "─" * (screen.columns - 4), RULE)
        return y + 2

    def draw_columns(self, screen, top, bottom):
        shown = max(1, min(len(COLUMNS), (screen.columns - 2) // (NARROWEST_COLUMN + 2)))
        first = max(0, min(self.column, len(COLUMNS) - shown))
        gap = 3 if screen.columns >= 130 else 2
        wide = (screen.columns - 4 - gap * (shown - 1)) // shown
        lowest = top
        for place in range(shown):
            number = first + place
            x = 2 + place * (wide + gap)
            _, title, word, color, icon = COLUMNS[number]
            self.places.append((x, x + wide, top, bottom, ("column", number)))
            screen.picture(x, top, icon, screens.ICON_COLORS)
            screen.text(x + 10, top, title, color, bold=True)
            end = screen.text(x + 10, top + 1, self.count_words(number, word), DIM)
            if number == 0 and self.parked_count():
                self.places.append((x + 10, end, top + 1, top + 2, ("parked",)))
            lowest = max(lowest, self.draw_cards(screen, number, x, top + 3, wide, bottom))
        self.draw_scene(screen, lowest, bottom)

    def is_at_peace(self):
        """Whether nothing needs the owner, which an unread home leaves open."""
        shown = [home for home in self.homes() if self.archon in (None, home["id"])]
        return bool(shown) and all(home["read"] != "unread" for home in shown)

    def parked_count(self):
        if not self.reading:
            return 0
        parked = self.reading["parked"]["items"]
        return sum(self.archon in (None, entry["home"]) for entry in parked)

    def count_words(self, number, word):
        if not self.reading:
            return word
        if number == 0:
            parked = self.parked_count()
            count = len(self.cards[0]) - (parked if self.has_parked else 0)
            return f"{word} {count}" + (f" · {parked} parked" if parked else "")
        return f"{word} {sum(not card.answered for card in self.cards[number])}"

    def draw_cards(self, screen, number, x, top, wide, bottom):
        """As many cards as fit, the chosen one among them, and how many more there are. Returns the first free row."""
        cards = self.cards[number]
        if not cards:
            if number == NEEDS_COLUMN and self.is_at_peace():
                screen.text(x + 2, top, screens.fitted(AT_PEACE, wide - 2), MERGE)
            return top
        titles = [screens.wrapped(card.title, wide - 4)[:2] for card in cards]
        heights = [4 + len(title) for title in titles]
        place = [card.id for card in cards].index(self.chosen[number])

        def last_from(first):
            """The card after the last that fits when `first` is on top."""
            room = bottom - top - (1 if first else 0)
            end = first
            while end < len(cards):
                room -= heights[end]
                if room < (1 if end + 1 < len(cards) else 0):
                    break
                end += 1
            return max(end, first + 1)

        first = min(self.offsets[number], place)
        while last_from(first) <= place:
            first += 1
        while first and last_from(first - 1) == len(cards):
            first -= 1
        self.offsets[number], end = first, last_from(first)
        y = top
        if first:
            screen.text(x + 2, y, f"↑ {first} more", GOLD)
            self.places.append((x, x + wide, y, y + 1, ("more", number, -1)))
            y += 1
        for index in range(first, end):
            card, is_chosen = cards[index], index == place and number == self.column
            screen.box(x, y, wide, heights[index], GOLD if is_chosen else RULE)
            left = x + 2
            if number == NEEDS_COLUMN and index < 9:
                left = screen.text(left, y + 1, f"{index + 1}  ", GOLD, bold=True)
            whose = screens.fitted(card.whose, 16)
            room = x + wide - 2 - screens.width(whose) - left - 1
            screen.text(left, y + 1, screens.fitted(card.tag, room), card.color)
            screen.text(x + wide - 2 - screens.width(whose), y + 1, whose, DIM)
            for line, text in enumerate(titles[index]):
                screen.text(x + 2, y + 2 + line, text, DIM if card.answered or card.tag == "parked" else INK, bold=is_chosen)
            screen.text(x + 2, y + heights[index] - 2, screens.fitted(card.foot, wide - 4),
                        NEXT if number == NEEDS_COLUMN and not card.answered else DIM)
            self.places.append((x, x + wide, y, y + heights[index], ("card", card)))
            y += heights[index]
        if end < len(cards):
            screen.text(x + 2, y, f"↓ {len(cards) - end} more", GOLD)
            self.places.append((x, x + wide, y, y + 1, ("more", number, end - place)))
            y += 1
        return y

    @staticmethod
    def draw_scene(screen, top, bottom):
        """The large Nexus with its pylons, where the cards leave the room."""
        size, rows = 1.5, 12
        if bottom - top < rows + 2 or screen.columns < 110:
            return
        middle = screen.columns // 2
        canvas = nexus_base.Canvas(31, rows)
        nexus_base.draw_nexus(canvas, 15, 8 * size, size)
        screen.points(middle - 15, bottom - rows, canvas.points)
        for side in (-1, 1):
            for away, picture, colors, above in ((47, screens.PYLON_TALL, screens.PYLON_COLORS, 0),
                                                 (28, screens.PYLON, screens.PYLON_COLORS, 0),
                                                 (31, screens.PROBE, screens.ICON_COLORS, 8)):
                rows_high = (len(picture) + 1) // 2
                left = middle + side * away - len(picture[0]) // 2
                screen.picture(left, bottom - above - rows_high, picture, colors)

    def draw_foot(self, screen):
        y = screen.rows - 1
        dialog, is_inbox = self.dialog, self.archon == inbox.TAB
        if self.said and not dialog:
            screen.text(2, y - 1, screens.fitted(self.said, screen.columns - 4), INK)
        elif is_inbox and not dialog:
            screen.text(2, y - 1, screens.fitted(self.messages.reading(), screen.columns - 4), DIM)
        if not dialog:
            keys = inbox.KEYS if is_inbox else BOARD_KEYS
        elif isinstance(dialog.owner, inbox.About):
            keys = {"place": [("↑ ↓", "choose"), ("enter", "move it")], "conversation": [("↑ ↓", "read on")],
                    "message": [("a", "acknowledge"), *inbox.CARD_KEYS],
                    "settings": [("↑ ↓", "choose"), ("← →", "how often it is read")] if dialog.options else []}[dialog.owner.shows] + [("esc", "close")]
        elif dialog.owner == "new":
            keys = [("enter", "send"), ("↑ ↓ tab", "other archon"), ("esc", "close")]
        elif isinstance(dialog.owner, Card) and dialog.options:
            keys = [("↑ ↓", "choose"), ("enter", "send" if dialog.owner.column == NEEDS_COLUMN else "confirm")]
            is_message = inbox.is_message(dialog.owner.entry)
            keys += [("a", "acknowledge")] if is_message or dialog.owner.entry.get("quote") else []
            keys += inbox.CARD_KEYS if is_message else []
            keys += [("esc", "close")]
        else:
            keys = [("esc", "close")]
        x = 2
        for key, words in keys:
            if x + len(key) + len(words) + 1 > screen.columns:
                break
            x = screen.text(screen.text(x, y, key, GOLD, bold=True) + 1, y, words, DIM) + 4

    def dialog_body(self, wide):
        """The lines above the options: each a list of (column, text, color, bold)."""
        dialog, lines = self.dialog, []
        for text in screens.wrapped(dialog.title, wide) if dialog.title else []:
            lines.append([(0, text, INK, True)])
        if dialog.title:
            lines.append([])
        labels = min(wide // 3, max([len(label) + 2 for _, label in dialog.rows if label] + [LABEL_COLUMNS]))
        for words, label in dialog.rows:
            left = 0 if label is None else 2 if label == "" else 2 + labels
            for number, text in enumerate(screens.wrapped(words, wide - left)):
                parts = [(left, text, INK, False)]
                if label is not None:
                    parts.append((0, "▎", GOLD, False))
                if label and number == 0:
                    parts.append((2, screens.fitted(label, labels - 1), DIM, False))
                lines.append(parts)
        return lines

    def draw_dialog(self, screen):
        dialog = self.dialog
        wide = min(WIDEST_DIALOG, screen.columns - 4)
        inside = wide - 6
        body = self.dialog_body(inside)
        note = screens.wrapped(dialog.note, inside) if dialog.note else []
        if not note and dialog.prompt and self.line():
            note = screens.wrapped("goes to the chat: " + self.line()[0], inside)[:3]
        is_new = dialog.owner == "new"
        field = 3 if dialog.prompt else 0
        most = screen.rows - 3
        # Two rows for an option in a box of its own, or none where the window is low.
        each = 4 if not is_new else 1
        fixed = 5 + field + (len(note) + 1 if note else 0)
        if fixed + each * len(dialog.options) + min(len(body), 6) > most:
            each = 1
        fixed += each * len(dialog.options) + (1 if dialog.options and each == 1 else 0)
        room = max(1, min(len(body), most - fixed))
        height = fixed + (room if body else 0)
        left, top = (screen.columns - wide) // 2, max(1, min(8, (screen.rows - 1 - height) // 2))
        screen.clear(left - 1, top, wide + 2, height)
        screen.box(left, top, wide, height, GOLD)
        self.places.append((left, left + wide, top, top + height, ("dialog",)))
        x, y = left + 3, top + 1
        screen.text(x, y, dialog.head, dialog.color, bold=True)
        right = screens.fitted(dialog.right, inside - len(dialog.head) - 2)
        screen.text(x + inside - screens.width(right), y, right, DIM)
        y += 2
        if is_new:
            y = self.draw_words(screen, x, y, inside)
        dialog.scroll = max(0, min(dialog.scroll, len(body) - room))
        for line in body[dialog.scroll:dialog.scroll + room]:
            for column, text, color, bold in line:
                screen.text(x + column, y, text, color, bold=bold)
            y += 1
        rest = len(body) - room - dialog.scroll
        if rest <= 0:
            dialog.is_read = True
        if len(body) > room:
            screen.text(x, y, f"↓ {plural(rest, 'more line')}" if rest else "↑ page up reads back", GOLD)
        if body:
            y += 1
        for number, option in enumerate(dialog.options):
            y = self.draw_option(screen, x, y, inside, each, number, option)
        if dialog.prompt and not is_new:
            y = self.draw_words(screen, x, y + (1 if each == 1 else 0), inside)
        for number, text in enumerate(note):
            screen.text(x, y + 1 + number, text, INK if dialog.note else DIM)

    def draw_option(self, screen, x, y, wide, each, number, option):
        is_chosen = number == self.dialog.chosen
        is_boxed = each == 4
        if is_boxed:
            screen.box(x, y, wide, 4, GOLD if is_chosen else RULE)
        row, left = (y + 1, x + 2) if is_boxed else (y, x)
        after = screen.text(left, row, "● " if is_chosen else "○ ", GOLD if is_chosen else DIM)
        has_mark = option.get("pick") and self.dialog.owner != "new" and self.dialog.owner.column == NEEDS_COLUMN
        room = x + wide - after - (12 if has_mark else 2)
        end = screen.text(after, row, screens.fitted(option["label"], room), INK, bold=is_chosen)
        if has_mark:
            screen.text(x + wide - 11, row, " my pick ", nexus_base.NIGHT, GOLD, True)
        effect = option.get("effect", "")
        if is_boxed:
            screen.text(after, row + 1, screens.fitted(effect, wide - 6), DIM)
        elif effect and room - (end - after) > 12:
            screen.text(end + 2, row, screens.fitted(effect, room - (end - after) - 2), DIM)
        self.places.append((x, x + wide, y, y + each, ("option", number)))
        return y + each

    def draw_words(self, screen, x, y, wide):
        """The line for own words, moved along so that the cursor is always in it."""
        dialog = self.dialog
        is_active = dialog.is_typing or dialog.owner == "new"
        screen.box(x, y, wide, 3, GOLD if is_active else RULE)
        after = screen.text(x + 2, y + 1, "› ", GOLD, bold=True)
        room = x + wide - 3 - after
        start = 0
        while screens.width(dialog.words[start:dialog.cursor]) > room - 1:
            start += 1
        if dialog.words:
            shown, used = "", 0
            for character in dialog.words[start:]:
                used += screens.width_of(character)
                if used > room:
                    break
                shown += character
            screen.text(after, y + 1, shown, INK)
        else:
            screen.text(after + (1 if is_active else 0), y + 1, dialog.prompt, DIM)
        if is_active:
            at = after + screens.width(dialog.words[start:dialog.cursor])
            under = dialog.words[dialog.cursor:dialog.cursor + 1] or " "
            screen.text(at, y + 1, under, nexus_base.NIGHT, GOLD)
        if dialog.owner != "new":
            self.places.append((x, x + wide, y, y + 3, ("option", len(dialog.options))))
            return y + 3
        return y + 4


class Memory:
    """state/nexus-board.json: what was sent, and what still has to be."""

    def __init__(self, home):
        self.path = os.path.join(home, "state", "nexus-board.json")
        self.kept, self.sent = None, {}
        with contextlib.suppress(FileNotFoundError, ValueError, AttributeError):
            with open(self.path, encoding="utf-8") as file:
                held = json.load(file)
            self.sent = held.get("sent") or {}
            # One that another version wrote otherwise is not guessed at.
            self.kept = held["kept"] if {"of", "choice", "words"} <= set(held.get("kept") or ()) else None

    def write(self):
        if self.kept or self.sent:
            nexus_cards.write_whole(self.path, json.dumps({"kept": self.kept, "sent": self.sent}, ensure_ascii=False) + "\n")
        else:
            with contextlib.suppress(FileNotFoundError):
                os.unlink(self.path)

    def forget_all_but(self, prints):
        sent = {key: value for key, value in self.sent.items() if prints.get(key) == value["print"]}
        if sent != self.sent:
            self.sent = sent
            self.write()

    def remember_sent(self, key, print_, answer):
        self.sent[key] = {"print": print_, "answer": columns.cut(answer, 60)}
        self.write()

    def keep(self, kept):
        """Keeps this answer or task instead of the one before; None keeps nothing."""
        self.kept = kept
        self.write()


def read(home):
    """Everything that is shown."""
    return {**nexus_cards.Report(home).as_json(True), "messages": inbox.messages.Messages(home).listed()}


class Work:
    """Reads and sends beside the window, so keys never wait; `results` holds what came of it."""

    def __init__(self, home, session, wake):
        self.home, self.session, self.wake = home, session, wake
        self.results = queue.Queue()
        # More than the reading and two conversations, which take seconds, so that an answer never waits for them.
        self.pool = concurrent.futures.ThreadPoolExecutor(max_workers=4)
        # What changes something waits for the change before it, so that the last key pressed is the one that counts.
        self.in_order = concurrent.futures.ThreadPoolExecutor(max_workers=1)
        self.is_reading, self.next_read = False, 0

    def run(self, kind, action):
        def act():
            try:
                self.results.put((kind, action()))
            except Exception as error:  # Whatever went wrong is shown; the window stays open.
                self.results.put((kind + " failed", f"{type(error).__name__} {error}".strip()))
            self.wake()
        (self.in_order if kind == "changed" else self.pool).submit(act)

    def read(self):
        if not self.is_reading:
            self.is_reading = True
            self.run("read", lambda: read(self.home))

    def has_read(self):
        self.is_reading, self.next_read = False, time.monotonic() + REFRESH_SECONDS

    def send(self, line):
        # In a session of its own: a window that closes meanwhile must not leave half a line.
        library = os.path.join(columns.BIN, "nexus-board-lib.sh")
        self.run("sent", lambda: columns.run(
            ["bash", "-c", '. "$1"; shift; nexus_board_deliver "$@"', "bash", library, self.home, self.session, line],
            self.home, SEND_SECONDS, start_new_session=True).strip())


def show(home, session):
    ears, mouth = os.pipe()
    os.set_blocking(mouth, False)

    def wake(*_):
        with contextlib.suppress(BlockingIOError):
            os.write(mouth, b"!")

    for number in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(number, lambda *_: sys.exit(0))
    signal.signal(signal.SIGWINCH, wake)
    work = Work(home, session, wake)
    board = Board(home, work, Memory(home))
    terminal = screens.Terminal()
    work.read()
    with terminal.taken():
        while not board.is_done or board.sending or board.messages.changing:
            size = os.get_terminal_size()
            terminal.show(board.draw(max(20, size.columns), max(10, size.lines)))
            until = screens.ESCAPE_SECONDS if terminal.is_waiting else None if work.is_reading else max(0, work.next_read - time.monotonic())
            ready = select.select([sys.stdin, ears], [], [], until)[0]
            events = terminal.give_up() if not ready and terminal.is_waiting else []
            if sys.stdin in ready:
                events = terminal.read()
                if events is None:
                    return
            if ears in ready:
                os.read(ears, 4096)
            for event in events:
                board.handle(*event)
            while not work.results.empty():
                kind, result = work.results.get()
                if kind.startswith("read"):
                    work.has_read()
                    board.fail(result) if kind == "read failed" else board.take(result)
                elif not kind.startswith("sent"):
                    board.messages.done(kind, result)
                    work.next_read = 0
                else:
                    board.sent(result if result in ("sent", *NOT_SENT) else "unsure")
                    work.next_read = 0
            if not work.is_reading and time.monotonic() >= work.next_read:
                work.read()


def key_block(home):
    command = shlex.join(["env", f"FM_HOME={home}", os.path.join(columns.BIN, "nexus-board.sh")])
    return [line for key in HERDR_KEYS for line in (
        "[[keys.command]]", f'key = "{key}"', 'type = "popup"', f"command = {json.dumps(command, ensure_ascii=False)}",
        'description = "the Observatory"', 'width = "100%"', 'height = "100%"')]


def main(arguments):
    command, home, *rest = arguments
    try:
        if command == "show":
            # A signal that closes the window ends it the same way as a key.
            with contextlib.suppress(SystemExit):
                show(home, rest[0])
            # Nothing is on its way any more, and a reading that is must not hold the window open.
            sys.stdout.flush()
            inbox.messages.reader.stop(0)
        elif command == "settings":
            sys.stdout.write(SETTINGS.lines(key_block(home)))
        elif command == "apply":
            SETTINGS.apply(rest[0], key_block(home), KEY_TAKEN, "uses prefix+a or alt+a already")
        elif command == "remove":
            SETTINGS.remove(rest[0])
    except SettingsError as error:
        print(f"nexus-board.sh: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main(sys.argv[1:]))
