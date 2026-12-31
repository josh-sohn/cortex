#!/usr/bin/env python3
# nexus_messages_store.py - what the message checks keep between two checks, and how a topic begins, goes and comes back.
#
# Used by nexus_messages.py and nexus_messages_setup.py, whose changes happen
# under the lock of the cards. What is kept is all in state/nexus-messages:
#   <source>.json      how far the source is read, when it was last tried, how
#                      often in a row it failed and why, and the counts of the
#                      last check and of the day
#   connections.json   how each connection was when it was last looked at, so
#                      that a change is said once
#   topics.json        topics: {key, name, state, at, until, is_away, count, messages}
#                      out: what is nothing for the owner, each with its kind
#
# A topic is one matter, whoever speaks of it and wherever, with its latest state
# in one sentence. It is away after two days without news on which the checks run
# (`until`), or when the owner acknowledges it. Then its messages are deleted and
# only its name and state stay, for 7 days after its last message, so that news
# finds it again and brings it back. What is nothing for the owner goes after the
# same two days. A message is one line in our words with who, where, when and its
# link; never its text.
import collections
import contextlib
import copy
import datetime
import fcntl
import hashlib
import json
import os
import unicodedata

import nexus_cards
import nexus_columns as columns
from nexus_cards import Refused
from nexus_sources import from_iso, iso

SCHEMA = "nexus-messages.v2"
KEPT = datetime.timedelta(days=7)
QUIET_DAYS = 2
TOPICS_LIMIT, MESSAGES_LIMIT, OUT_LIMIT = 60, 50, 200
NAME_LIMIT, WHAT_LIMIT, STATE_LIMIT, KIND_LIMIT = 48, 120, 160, 32
MESSAGE = {"key", "source", "at", "who", "where", "what", "link"}
TOPIC = {"key", "name", "state", "at", "until", "is_away", "count", "messages"}


def clean(words, limit, is_line=True):
    """Somebody else's words without what could steer a terminal or hide something, and no longer than the limit."""
    words = "".join(each if each == "\n" else " " if each in "\t\r" else each for each in str(words)
                    if each in "\n\t\r" or unicodedata.category(each)[0] != "C")
    if is_line:
        return columns.cut(words, limit)
    while "\n\n\n" in words:
        words = words.replace("\n\n\n", "\n\n")
    words = words.strip()
    return words if len(words) <= limit else words[:limit - 1].rstrip() + "…"


def key_of(place):
    """The key of a card, by the place it is about."""
    return f"{place.split(':')[0]}-{hashlib.sha256(place.encode()).hexdigest()[:16]}"


def moment_of(words):
    """A time this program wrote, or None when it is not one."""
    try:
        return from_iso(words)
    except (AttributeError, TypeError, ValueError):
        return None


class Store:
    """The files of state/nexus-messages."""

    def __init__(self, home):
        self.home = home
        self.folder = os.path.join(home, "state", "nexus-messages")

    def path(self, name):
        return os.path.join(self.folder, f"{name}.json")

    def read(self, name):
        """A file that is gone or broken is as empty: the next check looks back as the first one did."""
        try:
            with open(self.path(name), encoding="utf-8") as file:
                found = json.load(file)
        except (OSError, ValueError):
            return {}
        return found if isinstance(found, dict) else {}

    def write(self, name, content):
        os.makedirs(self.folder, mode=0o700, exist_ok=True)
        nexus_cards.write_whole(self.path(name), json.dumps(content, ensure_ascii=False, indent=1) + "\n")

    def kept(self, now):
        return Kept(self.read("topics"), now)

    @contextlib.contextmanager
    def changed(self, now):
        """What is kept, to be changed: under the lock, and written at the end when it is another."""
        with nexus_cards.locked(self.home):
            before = self.read("topics")
            kept = Kept(copy.deepcopy(before), now)
            yield kept
            after = kept.as_json()
            if after != before and (before or kept.topics or kept.out):
                self.write("topics", after)

    @contextlib.contextmanager
    def only_one(self, name, waits=False):
        """Yields whether this is the only one at work on it. The kernel frees the lock of one that dies."""
        os.makedirs(self.folder, mode=0o700, exist_ok=True)
        with open(os.path.join(self.folder, f".{name}.lock"), "a", encoding="utf-8") as file:
            try:
                fcntl.flock(file, fcntl.LOCK_EX | (0 if waits else fcntl.LOCK_NB))
            except BlockingIOError:
                yield False
                return
            yield True


class Kept:
    """The topics and what is nothing for the owner, as they are now."""

    def __init__(self, found, now):
        self.now = iso(now)
        topics, out = (found.get(name) if isinstance(found.get(name), list) else [] for name in ("topics", "out"))
        self.topics = [topic for topic in topics if isinstance(topic, dict) and TOPIC <= set(topic) and topic["at"] > iso(now - KEPT)]
        self.out = [each for each in out if isinstance(each, dict) and MESSAGE | {"kind", "until"} <= set(each) and each["until"] > self.now]
        for topic in self.topics:
            topic["messages"] = [each for each in topic["messages"] if isinstance(each, dict) and MESSAGE <= set(each)]
            if topic["until"] <= self.now:
                self.put_away(topic)

    def as_json(self):
        newest = {"key": lambda each: each["at"], "reverse": True}
        self.topics = sorted(self.topics, **newest)[:TOPICS_LIMIT]
        self.out = sorted(self.out, **newest)[:OUT_LIMIT]
        return {"topics": self.topics, "out": self.out}

    @property
    def open_topics(self):
        return sorted((topic for topic in self.topics if not topic["is_away"]), key=lambda topic: topic["at"], reverse=True)

    def topic(self, key):
        return next((topic for topic in self.topics if topic["key"] == key), None)

    def named(self, name):
        return next((topic for topic in self.topics if topic["name"].casefold() == name.casefold()), None)

    def message(self, key):
        """A message by its key, with the topic it is in, or None for what is nothing for the owner."""
        for topic in self.topics:
            for each in topic["messages"]:
                if each["key"] == key:
                    return each, topic
        return next(((each, None) for each in self.out if each["key"] == key), (None, None))

    def file(self, topic, messages, state, until):
        """Puts messages under a topic, given by its key or its name, and says how it stands now. One that is there already stays."""
        messages = [each for each in messages if not self.message(each["key"])[0]]
        if not messages:
            return
        found = self.topic(topic) or self.named(topic)
        if not found:
            found = {"key": f"topic-{hashlib.sha256((topic + messages[0]['key']).encode()).hexdigest()[:16]}", "name": clean(topic, NAME_LIMIT),
                     "state": "", "at": "", "until": "", "is_away": False, "count": 0, "messages": []}
            self.topics.append(found)
        found["messages"] = sorted([*found["messages"], *messages], key=lambda each: each["at"], reverse=True)[:MESSAGES_LIMIT]
        found["count"] += len(messages)
        found.update(is_away=False, until=iso(until), at=max(found["at"], found["messages"][0]["at"]),
                     state=clean(state, STATE_LIMIT) or found["messages"][0]["what"])

    def leave_out(self, messages, until):
        self.out += [{**each, "until": iso(until)} for each in messages if not self.message(each["key"])[0]]

    @staticmethod
    def put_away(topic):
        topic.update(is_away=True, count=0, messages=[])

    def take(self, key):
        """Takes a topic with its messages, or one message, out of its place. Returns them."""
        topic = self.topic(key)
        if topic:
            messages = topic["messages"]
            self.put_away(topic)
            return messages
        message, topic = self.message(key)
        if not message:
            raise Refused(f"there is no message {key}")
        if topic:
            topic["messages"].remove(message)
            topic["count"] -= 1
            if not topic["messages"]:
                self.put_away(topic)
        else:
            self.out.remove(message)
        return [message]


def kinds_of(out):
    """How many there are of each kind of what is nothing for the owner, the most first."""
    return collections.Counter(each["kind"] for each in sorted(out, key=lambda each: each["at"])).most_common()


def summary_of(kinds, most=3):
    """Such as `deploy notices 8, invitations 3 and 2 more`."""
    named = [f"{kind} {count}" for kind, count in kinds[:most]]
    rest = sum(count for _, count in kinds[most:])
    return ", ".join(named) + (f" and {rest} more" if rest else "")
