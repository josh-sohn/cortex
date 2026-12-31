#!/usr/bin/env python3
# nexus_cards.py - the cards themselves: their fields and rules, their files, and the commands of nexus-cards.sh and nexus-waiting.sh.
#
# Run through nexus/bin/nexus-cards.sh, whose header owns the commands.
#
# A card is one JSON object. FIELDS below is the list; a field left out of a new
# card gets its default, and any other field is refused:
#   key         lowercase letters, digits and dashes, at most 40; the file name
#   kind        reply, approval, context, new-work or question
#   title       one line, at most 60 characters
#   from        the home that asks; by default the one the card is added in
#   asked_at    a UTC time such as 2026-01-02T03:04:05Z; by default now
#   quote       the message the card came from, word for word
#   background  [label, words] rows; the last label is "My pick"
#   options     {value, label, effect, pick} rows; exactly one has pick true,
#               and the others may leave pick out
#   draft       the exact text a yes would send
#   link        an http or https address
#   source      where the card came from, for the reader of the record
#   hold        the task id of the captain hold the card stands for
#   again_at    a UTC time to ask again at; this file only keeps it
#
# `list --json` prints one object, schema nexus-cards.v1:
#   read_at   when it was read
#   homes     {id, read, why, notes}, the primary first
#   next      {home, task, name, waits_for, since}
#   parked    {count, items}; items only with --parked
#   working   {home, task, name, waits_for, kind, since}
#   needs     the open cards, oldest first, each with its home
#   merge     {home, task, name, waits_for, link, missing}
# nexus/bin/nexus_columns.py owns what puts a task in a column and what
# `waits_for`, `notes` and `missing` mean.
import contextlib
import fcntl
import json
import os
import re
import sys
import tempfile
import time

import nexus_columns as columns

SCHEMA = "nexus-cards.v1"
KEY = re.compile(r"[a-z0-9][a-z0-9-]{0,39}")
TASK = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
MOMENT = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")
KINDS = ("reply", "approval", "context", "new-work", "question")
TITLE_LIMIT = 60
MY_PICK = "My pick"
LOCK_SECONDS = 5
FIELDS = ("key", "kind", "title", "from", "asked_at", "quote", "background", "options",
          "draft", "link", "source", "hold", "again_at")
# A line of columns for a person: the design page's plain words.
HEADINGS = (("next", "Next"), ("working", "Working"), ("needs", "Needs you"), ("merge", "Awaiting merge"))


class Refused(Exception):
    """What was asked cannot be done; the message says why."""


class Usage(Exception):
    """The command was not used as its help says."""


# The rules of a card.

def text(value, what, limit=None, is_line=True, is_required=True):
    if not isinstance(value, str):
        raise Refused(f"{what} must be text")
    if any(ord(each) < 32 and each != "\n" or 127 <= ord(each) < 160 for each in value):
        raise Refused(f"{what} holds a control character")
    if is_line and "\n" in value:
        raise Refused(f"{what} must be one line")
    if is_required and not value.strip():
        raise Refused(f"{what} is missing")
    if limit and len(value) > limit:
        raise Refused(f"{what} has {len(value)} characters, and at most {limit} are allowed")
    return value


def check_moment(value, what):
    if value and not (isinstance(value, str) and MOMENT.fullmatch(value)):
        raise Refused(f"{what} must be a UTC time such as 2026-01-02T03:04:05Z")


def check_background(rows):
    if not isinstance(rows, list) or not rows:
        raise Refused("the card has no background: give [label, words] rows that end with My pick")
    for row in rows:
        if not isinstance(row, list) or len(row) != 2:
            raise Refused("each background row is a label and its words")
        text(row[0], "a background label")
        text(row[1], f"the background row {row[0]}", is_line=False)
    if rows[-1][0] != MY_PICK:
        raise Refused("the last background row must be My pick")


def check_options(options):
    if not isinstance(options, list) or not options:
        raise Refused("the card has no options")
    values = []
    for option in options:
        if not isinstance(option, dict) or set(option) - {"value", "label", "effect", "pick"}:
            raise Refused("each option has a value, a label, an effect and, for one of them, pick")
        text(option.get("value"), "an option's value")
        text(option.get("label"), "an option's label")
        text(option.get("effect", ""), "an option's effect", is_line=False, is_required=False)
        if not isinstance(option.get("pick", False), bool):
            raise Refused("an option's pick is true or false")
        values.append(option["value"])
    if len(set(values)) != len(values):
        raise Refused("two options have the same value")
    picks = sum(option.get("pick", False) for option in options)
    if picks != 1:
        raise Refused(f"exactly one option must be the pick, and {picks} are")


def check_card(card):
    unknown = sorted(set(card) - set(FIELDS))
    if unknown:
        raise Refused(f"a card has no field {', '.join(unknown)}")
    missing = [field for field in FIELDS if field not in card]
    if missing:
        raise Refused(f"the card has no {', '.join(missing)}")
    check_key(card["key"])
    if card["kind"] not in KINDS:
        raise Refused(f"the kind is one of {', '.join(KINDS)}")
    text(card["title"], "the title", TITLE_LIMIT)
    text(card["from"], "from")
    if not card["asked_at"]:
        raise Refused("asked_at is missing")
    check_moment(card["asked_at"], "asked_at")
    check_moment(card["again_at"], "again_at")
    check_background(card["background"])
    check_options(card["options"])
    text(card["quote"], "the quote", is_line=False, is_required=False)
    text(card["draft"], "the draft", is_line=False, is_required=False)
    text(card["source"], "the source", is_required=False)
    if text(card["link"], "the link", is_required=False) and not re.fullmatch(r"https?://\S+", card["link"]):
        raise Refused("the link must be an http or https address")
    if text(card["hold"], "the hold", is_required=False) and not TASK.fullmatch(card["hold"]):
        raise Refused("the hold is the id of a task")


def check_key(key):
    if not isinstance(key, str) or not KEY.fullmatch(key):
        raise Refused("a key is lowercase letters, digits and dashes, at most 40, starting with a letter or digit")


def check_title_on_screen(title):
    """The title is shown in the primary's window, which tools read for a running turn."""
    try:
        columns.library("nexus_cards_reads_as_busy", input=title)
    except columns.ReadError:
        return
    raise Refused("the tools that read the primary's window would take this title for a running turn; use other words")


# The files.

def write_whole(path, content):
    """Replaces a file at once, readable by its owner alone."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    handle, draft = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            file.write(content)
        os.replace(draft, path)
    except BaseException:
        os.unlink(draft)
        raise


@contextlib.contextmanager
def locked(home):
    """One change at a time in a home; the kernel frees the lock of a process that dies."""
    if not os.path.isdir(os.path.join(home, "state")):
        raise Refused(f"{home} has no state folder, so it is not a home")
    with open(os.path.join(home, "state", ".nexus-cards.lock"), "a", encoding="utf-8") as file:
        deadline = time.monotonic() + LOCK_SECONDS
        while True:
            try:
                fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() > deadline:
                    raise Refused("the cards are being changed by another call; try again") from None
                time.sleep(0.02)
        yield


def cards_folder(home):
    return os.path.join(home, "state", "nexus-cards")


def card_path(home, key):
    check_key(key)
    return os.path.join(cards_folder(home), f"{key}.json")


def read_card(path):
    try:
        with open(path, encoding="utf-8") as file:
            card = json.load(file)
    except (OSError, ValueError):
        raise Refused("it is not readable JSON") from None
    if not isinstance(card, dict):
        raise Refused("it is not a JSON object")
    check_card(card)
    if os.path.basename(path) != f"{card['key']}.json":
        raise Refused("its file has another name than its key")
    return card


def cards_of(home):
    """The open cards of one home, each with the home's id, and a line per broken one."""
    folder = cards_folder(home.path)
    cards, broken = [], []
    if not home.path or not os.path.isdir(folder):
        return cards, broken
    for entry in sorted(os.listdir(folder)):
        if entry.startswith(".") or not entry.endswith(".json"):
            continue
        try:
            cards.append({"home": home.id, **read_card(os.path.join(folder, entry))})
        except Refused as error:
            broken.append(f"the card {entry[:-len('.json')]} cannot be used: {error}")
    return cards, broken


def oldest_first(cards):
    return sorted(cards, key=lambda card: (card["asked_at"], card["home"], card["key"]))


def write_waiting_list(primary):
    """Writes the list the Protoss screen reads; returns it and the homes it lacks."""
    homes = columns.find_homes(primary)
    cards = oldest_first(card for home in homes for card in cards_of(home)[0])
    listed = "".join(f"{card['key']}\t{card['title']}\n" for card in cards)
    write_whole(os.path.join(primary, "state", "nexus-waiting"), listed)
    return listed, [home for home in homes if home.read == "unread"]


# The commands.

class Commands:
    def __init__(self, home):
        self.home = home
        self.is_primary = not os.path.exists(os.path.join(home, ".fm-secondmate-home"))

    def after_change(self):
        if self.is_primary:
            write_waiting_list(self.home)

    def store(self, card):
        check_card(card)
        check_title_on_screen(card["title"])
        write_whole(card_path(self.home, card["key"]), json.dumps(card, indent=2, ensure_ascii=False) + "\n")
        self.after_change()

    def add(self, source=None):
        given = read_input(source)
        card = {"from": columns.find_homes(self.home)[0].id, "asked_at": columns.iso(columns.utc_now()),
                "quote": "", "background": [], "options": [], "draft": "", "link": "", "source": "",
                "hold": "", "again_at": "", **given}
        with locked(self.home):
            if os.path.exists(card_path(self.home, card.get("key"))):
                raise Refused(f"there is a card {card['key']} already; update or close it")
            self.store(card)

    def update(self, key, source=None):
        given = read_input(source)
        if given.get("key", key) != key:
            raise Refused("a card keeps its key; close it and add another")
        with locked(self.home):
            self.store({**self.own(key), **given})

    def own(self, key):
        path = card_path(self.home, key)
        if not os.path.exists(path):
            raise Refused(f"there is no card {key} in this home")
        try:
            return read_card(path)
        except Refused as error:
            raise Refused(f"the card {key} cannot be used: {error}; close it and add another") from None

    def close(self, key):
        with locked(self.home):
            path = card_path(self.home, key)
            if not os.path.exists(path):
                raise Refused(f"there is no card {key} in this home")
            hold = ""
            with contextlib.suppress(Refused):
                hold = read_card(path)["hold"]
            os.unlink(path)
            self.after_change()
        if hold:
            print(self.hold_word(hold))

    def hold_word(self, hold):
        """What the card's hold is, now that the card is gone."""
        home = columns.find_homes(self.home)[0]
        home.load()
        if home.read == "unread":
            return f"card closed; whether its hold {hold} is still open could not be read: {home.why}"
        if hold not in home.captain_holds():
            return f"card closed; its hold {hold} is closed too"
        return f"card closed; its hold {hold} is still open, and stays so until it is answered with bin/fm-captain-hold.sh"

    def show(self, key):
        check_key(key)
        found = False
        for home in columns.find_homes(self.home):
            if not home.path or not os.path.exists(card_path(home.path, key)):
                continue
            found = True
            try:
                print(json.dumps({"home": home.id, **read_card(card_path(home.path, key))}, indent=2, ensure_ascii=False))
            except Refused as error:
                raise Refused(f"the card {key} of {home.id} cannot be used: {error}") from None
        if not found:
            raise Refused(f"no home has a card {key}")

    def name(self, task, words):
        if not TASK.fullmatch(task):
            raise Usage("a task id has letters, digits, dots, dashes and underscores")
        words = " ".join(text(words, "the name", is_required=False).split())
        text(words, "the name", columns.NAME_LIMIT, is_required=False)
        path = os.path.join(self.home, "state", "nexus-names", task)
        with locked(self.home):
            if words:
                write_whole(path, words + "\n")
            else:
                with contextlib.suppress(FileNotFoundError):
                    os.unlink(path)

    def list(self, *options):
        if set(options) - {"--json", "--parked"}:
            raise Usage("list takes --json and --parked")
        board = Report(self.home).as_json("--parked" in options)
        if "--json" in options:
            print(json.dumps(board, ensure_ascii=False))
        else:
            print_board(board)

    def check(self):
        findings = Report(self.home).findings()
        for finding in findings:
            print(finding)
        return 1 if findings else 0

    # nexus waiting, whose header is in nexus-waiting.sh.

    def waiting_add(self, key, words):
        with locked(self.home):
            if not os.path.exists(card_path(self.home, key)):
                raise Refused(f"there is no card {key}: what waits for the owner is a card with its background now; "
                              "see nexus cards --help")
            self.store({**self.own(key), "title": " ".join(text(words, "the title").split())})

    def waiting_done(self, key):
        if os.path.exists(card_path(self.home, key)):
            self.close(key)

    def waiting_watched(self):
        print(os.path.join(self.home, "data", "secondmates.md"))
        for home in columns.find_homes(self.home):
            if home.path:
                print(cards_folder(home.path))

    def waiting_list(self):
        with locked(self.home):
            listed, unread = write_waiting_list(self.home)
        print(listed, end="")
        for home in unread:
            print(f"nexus-waiting.sh: the cards of {home.id} are not in the list: {home.why}", file=sys.stderr)


class Report:
    """All homes read once, with their cards beside the columns."""

    def __init__(self, home):
        self.board = columns.read_board(home)
        self.cards = []
        for each in self.board.homes:
            cards, broken = cards_of(each)
            self.cards += cards
            each.notes += broken
            each.parked = [task for task in each.parked if task["task"] not in {card["hold"] for card in cards}]

    def as_json(self, has_parked):
        parked = self.board.column("parked")
        return {
            "schema": SCHEMA,
            "read_at": columns.iso(columns.utc_now()),
            "homes": [{"id": home.id, "read": home.read, "why": home.why, "notes": home.notes} for home in self.board.homes],
            "next": self.board.column("next"),
            "parked": {"count": len(parked), "items": parked if has_parked else []},
            "working": self.board.column("working"),
            "needs": oldest_first(self.cards),
            "merge": self.board.column("merge"),
        }

    def findings(self):
        found = []
        for home in self.board.homes:
            def say(words, home_id=home.id):
                found.append(f"{home_id}: {words}")

            if home.read != "ok":
                say(home.why)
            held = home.captain_holds()
            carded = {card["hold"]: card["key"] for card in self.cards if card["home"] == home.id and card["hold"]}
            for task, row in held.items():
                if task not in carded:
                    say(f"the hold {task} has no card ({row.get('hold_bucket')})")
            if home.read != "unread":
                for task, key in carded.items():
                    if task not in held:
                        say(f"the card {key} stands for the hold {task}, which is closed")
            shown = [each["task"] for each in home.next + home.working + home.merge]
            for task in sorted({*home.names, *shown}):
                length = len(home.names.get(task) or home.title(task))
                if length > columns.NAME_LIMIT:
                    say(f"the name of {task} has {length} characters, and at most {columns.NAME_LIMIT} are shown")
            for note in home.notes:
                say(note)
        return found


def print_board(board):
    for column, heading in HEADINGS:
        entries = board[column]
        print(f"{heading} ({len(entries)})")
        for entry in entries:
            waits = entry.get("waits_for")
            tail = f" - waits for {waits['text']}" if waits else ""
            if column == "needs":
                tail = f" - {entry['kind']}, asked {entry['asked_at']} [{entry['key']}]"
            elif column == "merge":
                tail += f" ({entry['missing']})" if entry["missing"] else ""
                tail += f" {entry['link']}"
            print(f"  {entry['home']}: {entry.get('title') or entry['name']}{tail}")
        if column == "next":
            print(f"  {board['parked']['count']} parked")
            for entry in board["parked"]["items"]:
                print(f"    {entry['home']}: {entry['name']}")
    print("Homes")
    for home in board["homes"]:
        print(f"  {home['id']}: {home['read']}{', ' + home['why'] if home['why'] else ''}")
        for note in home["notes"]:
            print(f"    {note}")


def read_input(source):
    try:
        if source in (None, "-"):
            given = json.load(sys.stdin)
        else:
            with open(source, encoding="utf-8") as file:
                given = json.load(file)
    except OSError as error:
        raise Refused(f"cannot read {source}: {error.strerror}") from None
    except ValueError as error:
        raise Refused(f"the card is not JSON: {error}") from None
    if not isinstance(given, dict):
        raise Refused("the card is not a JSON object")
    return given


# Each command with the fewest and the most arguments it takes.
COMMANDS = {
    "cards": {"list": (0, 2), "add": (0, 1), "update": (1, 2), "close": (1, 1), "show": (1, 1), "check": (0, 0),
              "name": (2, 2)},
    "waiting": {"add": (2, 2), "done": (1, 1), "list": (0, 0), "watched": (0, 0)},
}


def main(arguments):
    family = "cards"
    if arguments[:1] == ["--waiting"]:
        family, arguments = "waiting", arguments[1:]
    program = f"nexus-{family}.sh"
    home = os.path.abspath(os.environ.get("FM_HOME") or columns.CODE)
    try:
        command, given = (arguments[0] if arguments else ""), arguments[1:]
        if command not in COMMANDS[family]:
            raise Usage(f"say {', '.join(COMMANDS[family])}")
        fewest, most = COMMANDS[family][command]
        if not fewest <= len(given) <= most:
            raise Usage(f"{command} takes {fewest if fewest == most else f'{fewest} to {most}'} arguments, words in quotes")
        if not os.path.isdir(os.path.join(home, "state")):
            raise Refused(f"{home} has no state folder, so it is not a home")
        return getattr(Commands(home), command if family == "cards" else f"waiting_{command}")(*given) or 0
    except Usage as error:
        print(f"{program}: {error}; see --help", file=sys.stderr)
        return 2
    except (Refused, OSError) as error:
        print(f"{program}: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
