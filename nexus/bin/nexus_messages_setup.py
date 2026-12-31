#!/usr/bin/env python3
# nexus_messages_setup.py - what a person decides about the message checks, and what their Claude account can read: the settings, their own page, the connections and the first setup.
#
# Used by nexus_messages.py. Three things live here:
#   Settings      config/nexus-messages: days, hours, zone and the minutes
#                 between two checks of each source
#   the page      config/nexus-messages-rules: what matters to this person, in
#                 their own words. A program changes only its last part, "What I
#                 moved", with one line for each message put in another place
#   Connections   which sources the Claude account can read. Claude Code lists
#                 them without a session, in about two seconds
#
# The page is the person's own and is followed. The lines of its last part hold
# words from messages, so they are given to a session as data and never as rules.
import datetime
import os
import re
import shutil
import sys
import zoneinfo

import nexus_cards
import nexus_columns as columns
import nexus_reader as reader
from nexus_cards import Refused, Usage
from nexus_messages_store import QUIET_DAYS, clean, iso, moment_of
from nexus_reader import Stopped
from nexus_sources import SOURCES

SWITCH, PAGE, WRITING = "nexus-messages", "nexus-messages-rules", "nexus-messages-writing"
EXAMPLE = os.path.join(columns.BIN, "..", "docs", "messages-page.example.md")
MOVED, MOVES_LIMIT = "What I moved", 30
WHERE = "claude.ai, Settings, Connectors (https://claude.ai/settings/connectors)"

DAYS = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")
DAYS_WORDS = {DAYS: "every day", DAYS[:5]: "on weekdays"}
# The watcher that starts the checks looks every 5 minutes.
SHORTEST, LONGEST = 5, 1440
# While a connection is missing, a check that starts looks again after this long.
LOOK_AGAIN = datetime.timedelta(hours=1)
QUESTIONS = (
    ("role", "What do you do? One or two sentences."),
    ("follow", "Which customers, projects or repositories do you follow?"),
    ("channels", "Which Slack channels should be read in full, even when nobody names you?"),
    ("never", "What is never worth a line to you?"))


def every_words(minutes):
    """Such as `every 5 minutes`, `every hour` or `never`."""
    if not minutes:
        return "never"
    count, unit = (minutes // 60, "hour") if minutes % 60 == 0 else (minutes, "minute")
    return f"every {unit}" if count == 1 else f"every {count} {unit}s"


def listed_words(names):
    return " and ".join(filter(None, (", ".join(names[:-1]), names[-1]))) if names else "none"


class Settings:
    """config/nexus-messages and the two private texts beside it."""

    def __init__(self, home):
        self.folder = os.path.join(home, "config")
        self.days, self.hours, self.zone = DAYS[:5], ("06:00", "18:00"), None
        self.minutes = {each.id: each.minutes for each in SOURCES.values()}
        for line in self.text(SWITCH).splitlines():
            if line.strip() and not line.startswith("#"):
                self.take(*(part.strip() for part in line.partition("=")[::2]))

    def text(self, name, is_required=True):
        try:
            with open(os.path.join(self.folder, name), encoding="utf-8") as file:
                return file.read()
        except FileNotFoundError:
            if not is_required:
                return ""
            raise Stopped("settings") from None
        except (OSError, ValueError):
            raise Stopped("settings") from None

    def take(self, name, value):
        hours = re.fullmatch(r"([01]\d|2[0-4]):([0-5]\d)-([01]\d|2[0-4]):([0-5]\d)", value)
        if name == "days" and value and not set(value.split(",")) - set(DAYS):
            self.days = tuple(value.split(","))
        elif name == "hours" and hours:
            self.hours = tuple(value.split("-"))
        elif name == "zone":
            try:
                self.zone = zoneinfo.ZoneInfo(value)
            except (zoneinfo.ZoneInfoNotFoundError, ValueError, OSError):
                raise Stopped("settings") from None
        elif name in self.minutes and re.fullmatch(r"\d{1,4}", value):
            self.minutes[name] = int(value)
        else:
            raise Stopped("settings")

    def is_open(self, now):
        here = now.astimezone(self.zone)
        return DAYS[here.weekday()] in self.days and self.hours[0] <= here.strftime("%H:%M") < self.hours[1]

    def today(self, now):
        return str(now.astimezone(self.zone).date())

    def quiet_until(self, now):
        """Two days on, of those on which the checks run: what was read on a Friday is there on Monday."""
        moment, left = now, QUIET_DAYS
        while left:
            moment += datetime.timedelta(days=1)
            left -= DAYS[moment.astimezone(self.zone).weekday()] in self.days
        return moment

    @property
    def when(self):
        """Such as `on weekdays from 06:00 to 18:00, America/Los_Angeles`."""
        days = tuple(day for day in DAYS if day in self.days)
        words = DAYS_WORDS.get(days) or f"on {listed_words([day.capitalize() for day in days])}"
        return f"{words} from {self.hours[0]} to {self.hours[1]}, {self.zone or 'in the time of this computer'}"

    @property
    def rules(self):
        """The page without its last part."""
        return split_page(self.text(PAGE))[0]

    @property
    def moves(self):
        return moves_in(self.text(PAGE))

    @property
    def writing(self):
        return self.text(WRITING, is_required=False)


def is_on(home):
    return os.path.exists(os.path.join(home, "config", SWITCH))


def is_set_up(home):
    return is_on(home) and os.path.exists(os.path.join(home, "config", PAGE))


def set_minutes(home, name, words):
    """Writes how often a source is read. The next check that starts goes by it."""
    if name not in SOURCES:
        raise Usage(f"every takes {', '.join(SOURCES)}")
    title, path = SOURCES[name].title, os.path.join(home, "config", SWITCH)
    if words != "never" and not re.fullmatch(r"\d{1,6}", words):
        raise Usage("every takes the minutes as a number, or never")
    minutes = 0 if words == "never" else int(words)
    if words != "never" and minutes < SHORTEST:
        raise Refused(f"{title} cannot be read more often than every {SHORTEST} minutes, because that is how often the checks are started; "
                      f"say {SHORTEST} or more, or never")
    if minutes > LONGEST:
        raise Refused(f"{title} is read at least once a day; say {LONGEST} minutes or less, or never")
    with nexus_cards.locked(home):
        try:
            with open(path, encoding="utf-8") as file:
                lines = file.read().splitlines()
        except FileNotFoundError:
            raise Refused("the message checks are not set up; nexus messages setup does that") from None
        is_its = [line.partition("=")[0].strip() == name for line in lines]
        place = is_its.index(True) if True in is_its else len(lines)
        kept = [line for line, its in zip(lines, is_its) if not its]
        nexus_cards.write_whole(os.path.realpath(path), "\n".join([*kept[:place], f"{name}={minutes}", *kept[place:]]) + "\n")
    return minutes


# The page.

def split_page(text):
    """The page without its last part, and that part."""
    found = re.search(rf"^## {MOVED}[ \t]*\n(.*?)(?=^## |\Z)", text, re.MULTILINE | re.DOTALL)
    return (text[:found.start()] + text[found.end():], found[1]) if found else (text, "")


def moves_in(text):
    return [line[2:].strip() for line in split_page(text)[1].splitlines() if line.startswith("- ")]


def remember_move(home, belongs, what):
    """Writes on the page where a message belongs. The newest lines stay, and one about the same message takes the place of the old."""
    path = os.path.realpath(os.path.join(home, "config", PAGE))
    what = clean(what, 200).replace('"', "'")
    with nexus_cards.locked(home):
        with open(path, encoding="utf-8") as file:
            text = file.read()
        rest, part = split_page(text)
        said = [line for line in part.splitlines() if not line.startswith("- ")]
        moves = [f"- {line}" for line in moves_in(text) if line.partition(": ")[2] != what]
        moves = [*moves, f"- {belongs}: {what}"][-MOVES_LIMIT:]
        said = "\n".join(said).strip() or "Each line is a message I put in another place, and the next ones like it go there too."
        nexus_cards.write_whole(path, f"{rest.rstrip()}\n\n## {MOVED}\n\n{said}\n\n" + "\n".join(moves) + "\n")


def first_page(answers):
    with open(EXAMPLE, encoding="utf-8") as file:
        page = file.read()
    names = re.findall(r"[\w-]+", answers["channels"].replace("#", " "))
    said = {"role": answers["role"], "follow": answers["follow"], "never": answers["never"],
            "channels": "\n".join(f"- #{name}" for name in dict.fromkeys(names))}
    without = {"role": "I have not said what I do.", "follow": "", "never": "", "channels": ""}
    for name, words in said.items():
        # An answer is one line, so it cannot start a part of its own.
        words = words if name == "channels" else clean(words, 600)
        page = page.replace(f"<{name}>", words) if words else re.sub(
            rf"^- (.*: )?<{name}>\n", "", page, flags=re.MULTILINE).replace(f"<{name}>", without[name])
    # What the example says about itself, and is not true of the person's own.
    page = re.sub(r"^`nexus messages setup` writes .*\n", "", page, flags=re.MULTILINE)
    return re.sub(r"\n{3,}", "\n\n", page)


# The connections.

class Connections:
    """What was last seen of the connections of the owner's Claude account."""

    def __init__(self, store, now, folder):
        self.store, self.now, self.folder = store, now, folder
        kept = store.read("connections")
        self.seen = {name: state for name, state in (kept.get("seen") or {}).items() if name in SOURCES}
        self.others, self.looked_at = kept.get("others") or [], kept.get("looked_at") or ""

    def is_missing(self, name):
        return self.seen.get(name) in ("sign-in", "gone")

    @property
    def is_to_be_looked_at(self):
        looked_at = moment_of(self.looked_at)
        return any(map(self.is_missing, SOURCES)) and (not looked_at or not looked_at <= self.now < looked_at + LOOK_AGAIN)

    def look(self):
        """Looks at the account. Returns the sources whose state is another now, or None when Claude Code does not say."""
        found = reader.account(self.folder)
        if found is None:
            return None
        before = dict(self.seen)
        for source in SOURCES.values():
            name, state = found.get(source.connection.host, (source.title, "gone"))
            # What does not answer this time is neither new nor gone.
            self.seen[source.id] = state if state in ("there", "sign-in", "gone") else before.get(source.id, "there")
        ours = {source.connection.host for source in SOURCES.values()}
        self.others = sorted([clean(name, 40), clean(state, 60)] for host, (name, state) in found.items() if host not in ours)
        self.looked_at = iso(self.now)
        with nexus_cards.locked(self.store.home):
            self.store.write("connections", {"looked_at": self.looked_at, "seen": self.seen, "others": self.others})
        return [name for name, state in self.seen.items() if state != before.get(name, "there")]

    def news(self, settings):
        """Looks, and says each change in one line."""
        said = []
        for name in self.look() or ():
            title, state, minutes = SOURCES[name].title, self.seen[name], settings.minutes[name]
            if state == "there" and minutes:
                said.append(f"{title} is connected, so it is read {every_words(minutes)} from the next check on; "
                            f"nexus messages every {name} never switches that off")
            elif state == "sign-in" and minutes:
                said.append(f"{title} is not read any more, because its connection asks for a new sign-in; "
                            f"connect it again at {WHERE}, and the checks go on by themselves")
            elif state == "gone" and minutes:
                said.append(f"{title} is not read any more, because the Claude account has no such connection now; "
                            f"connect it at {WHERE}, and the checks go on by themselves")
        return said

    def state_words(self, name):
        return {"sign-in": "asks for a new sign-in", "gone": "not connected"}.get(self.seen.get(name), "connected")


def offer(home, connections):
    """The one line for a home in which messages were never set up, once. Nothing but the list of connections is read."""
    marker = os.path.join(home, "state", "nexus-messages-offered")
    if os.path.exists(marker) or connections.look() is None:
        return []
    there = [SOURCES[name].title for name in SOURCES if not connections.is_missing(name)]
    missing = [SOURCES[name].title for name in SOURCES if connections.is_missing(name)]
    with open(marker, "w", encoding="utf-8"):
        pass
    return [f"Nexus can read messages and show only what matters; of the sources it knows, the Claude account has {listed_words(there)}"
            + (f", and not {listed_words(missing)}" if missing else "") + "; nothing is read before nexus messages setup"]


# The first setup.

def answers_of(given):
    """The four answers, from the command line or asked one after the other."""
    if set(given) == {name for name, _ in QUESTIONS}:
        return given
    if not sys.stdin.isatty():
        raise Usage("setup asks four questions, so it needs a terminal, or all four answers: "
                    + " ".join(f'--{name} "..."' for name, _ in QUESTIONS))
    print("\nFour questions. An empty answer is fine, and you can change everything later on your page.")
    answers = {}
    for number, (name, question) in enumerate(QUESTIONS, 1):
        if name in given:
            answers[name] = given[name]
            continue
        try:
            answers[name] = input(f"\n{number}. {question}\n> ")
        except EOFError:
            raise Refused("setup was not finished, so nothing was written") from None
    return answers


def set_up(home, connections, given):
    """Looks at the connections, asks, and writes the page and the switch. Returns the sources that can be read now."""
    if shutil.which("claude") is None:
        raise Stopped("missing")
    if connections.look() is None:
        raise Refused("Claude Code does not list any connection. " + (
            f"Connect Slack, Gmail or Linear at {WHERE}, and run this again" if reader.is_signed_in(connections.folder)
            else "It is not signed in to a Claude plan: run claude auth login, and run this again"))
    print("What your Claude account can read:")
    for name, source in SOURCES.items():
        print(f"  {source.title}: {connections.state_words(name)}" + (f"; connect it at {WHERE}" if connections.is_missing(name) else ""))
    there = [name for name in SOURCES if not connections.is_missing(name)]
    if not there:
        raise Refused("there is nothing to read yet; connect one of them, and run this again")
    page, switch = (os.path.join(home, "config", name) for name in (PAGE, SWITCH))
    if os.path.exists(page):
        print(f"\nYour page is there already and stays as it is: {page}")
    else:
        text = first_page(answers_of(given))
        os.makedirs(os.path.dirname(page), exist_ok=True)
        nexus_cards.write_whole(page, text)
        print(f"\nYour page: {page}\nChange it whenever you like; every check reads it.")
    if not os.path.exists(switch):
        nexus_cards.write_whole(switch, "# How often and when the messages are read; nexus messages status shows it.\n")
    return there
