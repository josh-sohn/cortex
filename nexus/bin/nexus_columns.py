#!/usr/bin/env python3
# nexus_columns.py - reads the four columns of the Observatory from every home's own records, at each call and without writing any.
#
# Used by nexus/bin/nexus_cards.py, and importable by a script beside it:
#   read_board(primary) -> Board
#
# The homes are the primary and every home on this machine its
# data/secondmates.md names, read side by side. Each says how it was read: ok,
# partly (some record of it could not be read, named in `why`) or unread. An
# unread home is always named, never shown as one with nothing in it; its cards
# are still listed when only its backlog could not be read.
#
# What decides, per home. `backlog row` is what bin/fm-fleet-snapshot.sh
# --contribution-input makes of data/backlog.md, `task record` is
# state/<task>.meta, `said` and `turn` are nexus_cards_facts in
# nexus-cards-lib.sh, and `pull request` is the last saved reading of it in
# data/<task>/contributions.json under the rules of bin/fm-contributions.jq,
# which also decides when a reading is too old to count.
#
# A ship or scout with a task record, the first that fits:
#   ended     its pull request is merged or closed, or its backlog row is
#             done, and it is not in the middle of a turn
#   merge     it has a pull request, from pr= in the task record or from its
#             `done`, that is no draft, and it said nothing newer that keeps it
#             at work; not while its backlog row is parked
#   parked    its backlog row is held, and it is neither in the middle of a turn
#             nor waiting for its own job; or it paused and its worker is gone
#   finished  it said `done` or `failed` without such a pull request
#   working   everything else whose worker herdr does not call gone, and whose
#             window was not closed on purpose, which `turn` says
# A backlog row with no task record:
#   next      it is queued, and is free, or waits for another task or a date
#   parked    it is held without a date to come, or held for the owner and is
#             itself a question, whatever its date
# Ended and finished ones are in no column. What two records disagree on, and
# a worker that failed, finished without a pull request or is gone, is a line
# in the home's `notes`.
#
# `waits_for` is null or {"on", "text"}, and comes from:
#   next      task: a blocked-by of the backlog row that the backlog
#             still holds and does not call done
#             date: its hold-until, which has not come
#   working   job, paused: the wait the worker declared in its status log
#             answer: a question or blocker of its own that is still open
#             date: as for next, while the worker is not in a turn
#   merge     date: as for next
#             checks, teammate, owner, worker, nexus: the pull request's saved
#             reading; owner also when its backlog row is held for the owner,
#             and nexus instead of owner where the task record says yolo=on
#             null: no reading, or one too old. `missing` then says which
import concurrent.futures
import datetime
import json
import os
import re
import subprocess

BIN = os.path.dirname(os.path.abspath(__file__))
CODE = os.path.dirname(os.path.dirname(BIN))
PRIMARY_ID = "nexus"
NAME_LIMIT = 40
READ_SECONDS = 10
# After this long without herdr's answer the records alone decide, and a worker
# that is gone counts as one at work. A test gives its stand-in longer.
HERDR_SECONDS = float(os.environ.get("NEXUS_HERDR_SECONDS") or 1)
# How old a saved reading may be, as bin/fm-contributions.sh has it.
READING_SECONDS = 900

DATE = re.compile(r"[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])")
TICKET = re.compile(r"^\s*[A-Z][A-Z0-9]*-[0-9]+\s*[:,.-]?\s*")

# The reasons of bin/fm-contributions.jq that call for work on the pull request
# itself. Any other one is Nexus's to look at.
WORKER_REASONS = {
    "mergeability conflicting": "a conflict with its base branch to be settled",
    "forge requests changes": "the changes a reviewer asked for",
}


class ReadError(Exception):
    """A record of a home could not be read; the message says which."""


def utc_now():
    return datetime.datetime.now(datetime.timezone.utc)


def iso(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def run(command, home=None, seconds=READ_SECONDS, **options):
    """Runs a read of a home and returns what it prints.

    No FM_ setting of the caller reaches it, because one can point a script at
    another home's folders.
    """
    environment = {key: value for key, value in os.environ.items() if not key.startswith("FM_")}
    if home:
        environment["FM_HOME"] = home
    try:
        done = subprocess.run(
            command, env=environment, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=seconds, check=True, encoding="utf-8", errors="replace",
            **({"stdin": subprocess.DEVNULL} if "input" not in options else {}), **options)
    except (OSError, subprocess.SubprocessError) as error:
        raise ReadError(type(error).__name__) from error
    return done.stdout


def library(function, *arguments, **options):
    """Calls a function of nexus-cards-lib.sh and returns its rows."""
    out = run(["bash", "-c", '. "$1"; shift; "$@"', "bash", os.path.join(BIN, "nexus-cards-lib.sh"),
               function, *arguments], **options)
    return [line.split("\t") for line in out.splitlines()]


def cut(words, limit=NAME_LIMIT):
    words = " ".join(words.split())
    if len(words) <= limit:
        return words
    short = words[:limit - 1]
    if words[limit - 1] != " " and " " in short:
        short = short.rsplit(" ", 1)[0]
    return short.rstrip(" ,;:-") + "…"


def plain_title(title):
    title = TICKET.sub("", title or "").strip()
    return title[:1].upper() + title[1:]


class Home:
    """One home's records, and where its tasks belong."""

    def __init__(self, home_id, path):
        self.id = home_id
        self.path = path
        self.read = "ok"
        self.why = ""
        self.notes = []
        self.next = []
        self.parked = []
        self.working = []
        self.merge = []
        self.names = {}
        self.rows = {}
        self.order = []
        self.metas = {}
        self.facts = {}
        self.pulls = {}

    def state(self, *parts):
        return os.path.join(self.path, "state", *parts)

    def partly(self, why):
        self.read = "partly"
        self.why = f"{self.why}; {why}" if self.why else why

    # Reading.

    def load(self):
        try:
            self.load_records()
        except OSError as error:
            self.read, self.why = "unread", f"its records could not be read: {error.strerror}"

    def load_records(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            snapshot = pool.submit(run, ["bash", os.path.join(CODE, "bin/fm-fleet-snapshot.sh"), "--contribution-input"],
                                   self.path)
            facts = pool.submit(library, "nexus_cards_facts", self.path, home=self.path)
            try:
                canonical = json.loads(snapshot.result())
                backlog = canonical["backlog"]
            except (ReadError, ValueError, KeyError):
                self.read, self.why = "unread", "its backlog could not be read"
                return
            try:
                self.facts = {row[0]: dict(zip(("said", "turn", "url"), row[1:])) for row in facts.result()}
            except ReadError:
                self.partly("its workers' status could not be read")
        if not backlog["present"]:
            self.partly("it has no backlog file")
        self.load_backlog(backlog["records"])
        self.load_metas()
        self.load_names()
        self.load_pulls(canonical)

    def load_backlog(self, records):
        broken = 0
        for record in records:
            if not record["structured"]:
                broken += record["state"] != "done"
                continue
            other = self.rows.get(record["id"])
            if other:
                if "done" not in (record["state"], other["state"]):
                    self.notes.append(f"the backlog lists {record['id']} twice")
                if record["state"] == "done":
                    continue
            if record["hold_until"] and not DATE.fullmatch(record["hold_until"]):
                self.notes.append(f"the backlog gives {record['id']} a hold until {record['hold_until']}, which is no date")
                record["hold_until"] = None
            self.rows[record["id"]] = record
        self.order = list(self.rows)
        if broken:
            self.partly(f"{broken} backlog line{'s' * (broken > 1)} could not be read")

    def load_metas(self):
        for entry in sorted(os.listdir(self.state())):
            task, extension = os.path.splitext(entry)
            if extension != ".meta":
                continue
            try:
                with open(self.state(entry), encoding="utf-8", errors="replace") as file:
                    meta = dict(line.rstrip("\n").split("=", 1) for line in file if "=" in line)
            except OSError:
                self.partly(f"the task record of {task} could not be read")
                continue
            self.metas[task] = meta

    def load_names(self):
        folder = self.state("nexus-names")
        for task in os.listdir(folder) if os.path.isdir(folder) else []:
            if task.startswith("."):
                continue
            try:
                with open(os.path.join(folder, task), encoding="utf-8") as file:
                    self.names[task] = " ".join(file.read().split())
            except (OSError, UnicodeDecodeError):
                self.partly(f"the name of {task} could not be read")

    def load_pulls(self, canonical):
        """Judges the saved reading of each live task's pull request."""
        wanted = []
        tasks = []
        saved = []
        for task, meta in self.metas.items():
            url = self.url(task)
            if meta.get("kind") != "ship" or not url:
                continue
            wanted.append(task)
            known = next((each for each in canonical["tasks"] if each["id"] == task), {})
            tasks.append({**known, "id": task, "kind": "ship",
                          "pr": {"url": url, "head": meta.get("pr_head", "")}})
            try:
                with open(os.path.join(self.path, "data", task, "contributions.json"), encoding="utf-8") as file:
                    saved.append(json.load(file))
            except FileNotFoundError:
                pass
            except (OSError, ValueError):
                self.notes.append(f"the saved reading of {self.name(task)}'s pull request is broken")
        if not wanted:
            return
        given = {"now": int(utc_now().timestamp()), "age": READING_SECONDS, "saved": saved,
                 "input": {"tasks": tasks, "backlog": {"records": [self.rows[task] for task in wanted if task in self.rows]}}}
        program = ('include "fm-contributions"; . as $given | [$given.saved[] | select(valid_record)] as $saved'
                   " | projected($given.input; $saved; $given.now; $given.age)")
        try:
            rows = json.loads(run(["jq", "-L", os.path.join(CODE, "bin"), program], input=json.dumps(given)))
        except (ReadError, ValueError):
            self.partly("its pull requests' saved readings could not be judged")
            return
        for row in rows:
            for task in row["tasks"]:
                if row["url"] == self.url(task):
                    self.pulls[task] = row

    # Asking.

    def fact(self, task, key):
        return self.facts.get(task, {}).get(key, "-")

    def url(self, task):
        said = self.fact(task, "url")
        return self.metas[task].get("pr") or ("" if said == "-" else said)

    def title(self, task):
        return plain_title(self.rows.get(task, {}).get("title"))

    def name(self, task):
        """The task's plain name; never its id, which is a slug."""
        return cut(self.names.get(task) or self.title(task) or "A task without a name")

    def captain_holds(self):
        """The backlog rows held for the owner and not done, by task id."""
        return {task: row for task, row in self.rows.items()
                if row["state"] != "done" and row.get("hold_kind") == "captain"}

    def is_deferred(self, row, today):
        """Whether a hold on the row keeps it out of the queue, a date to come aside."""
        if not row.get("hold_kind") and not row.get("hold_reason"):
            return False
        until = row.get("hold_until")
        if row.get("hold_kind") == "captain":
            return not until or until <= today or row.get("kind") == "captain"
        # Any other hold ends on its date, as tasks-axi has it.
        return not until

    def date_wait(self, row, today):
        """The wait for the date a hold ends on, or None once it has come."""
        until = (row or {}).get("hold_until")
        if not until or until <= today:
            return None
        month = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()[int(until[5:7]) - 1]
        return {"on": "date", "text": f"{month} {int(until[8:])}", "date": until}

    def entry(self, task, waits_for=None, **more):
        return {"home": self.id, "task": task, "name": self.name(task), "waits_for": waits_for, **more}

    # Placing.

    def place(self, agents, today):
        for task, meta in self.metas.items():
            if meta.get("kind") in ("ship", "scout"):
                self.place_worker(task, meta, agents, today)
        for task in self.order:
            if task not in self.metas:
                self.place_row(task, self.rows[task], today)
        self.next.sort(key=lambda each: (each["waits_for"] is not None, each.pop("priority")))

    def place_worker(self, task, meta, agents, today):
        row = self.rows.get(task)
        said, is_busy = self.fact(task, "said"), self.fact(task, "turn") == "busy"
        pull = self.pulls.get(task, {})
        url = self.url(task)
        name = self.name(task)
        is_gone = self.fact(task, "turn") == "closed" or is_worker_gone(meta, agents)
        is_at_work = is_busy or said in ("working", "job", "asks")
        is_held = bool(row) and row["state"] != "done" and self.is_deferred(row, today)
        is_owners = is_held and row.get("hold_bucket") in ("live", "aged")
        date = self.date_wait(row, today)

        if not row:
            self.notes.append(f"{task} has a worker and no backlog item")
        elif row["state"] == "queued" and not is_held:
            self.notes.append(f"{name}: the backlog says queued, and it has a worker")
        if pull.get("final") and not is_busy:
            return
        if row and row["state"] == "done":
            if not is_busy and not url:
                return
            self.notes.append(f"{name}: the backlog says done, and its "
                              f"{'worker is still at work' if is_busy else 'pull request is not known to be merged'}")
        if url and not is_at_work and said != "failed" and pull.get("reason") != "draft delivery" \
                and (not is_held or is_owners):
            self.merge.append(self.entry(task, link=url, **self.merge_waits(meta, pull, is_owners, date)))
            return
        if (is_held and not is_busy and said != "job") or (said == "paused" and is_gone):
            self.parked.append(self.entry(task))
            return
        if said == "failed":
            self.notes.append(f"{name}: its worker stopped with a failure")
            return
        if said == "done" and not is_busy:
            if meta["kind"] == "ship":
                self.notes.append(f"{name}: finished, with no pull request to merge")
            return
        if is_gone:
            self.notes.append(f"{name}: its worker is gone, and it is not finished")
            return
        started = re.match(r"s([0-9]+)\.", meta.get("spawn_gen", ""))
        self.working.append(self.entry(
            task, self.working_waits(said, is_busy, date), kind=meta["kind"],
            since=iso(datetime.datetime.fromtimestamp(int(started[1]), datetime.timezone.utc)) if started else ""))

    def working_waits(self, said, is_busy, date):
        if said == "job":
            return {"on": "job", "text": "its own checks to finish"}
        if is_busy:
            return None
        if said == "asks":
            return {"on": "answer", "text": "an answer from " + ("Nexus" if self.id == PRIMARY_ID else f"archon-{self.id}")}
        if said == "paused":
            return date or {"on": "paused", "text": "something outside this task"}
        return date

    def merge_waits(self, meta, pull, is_owners, date):
        """What a finished pull request waits for, with `missing` when no reading says."""
        def on(what, text):
            return {"waits_for": {"on": what, "text": text}, "missing": ""}

        if date:
            return {"waits_for": date, "missing": ""}
        if is_owners:
            return on("owner", "your approval")
        if not pull.get("checked"):
            checked = pull.get("checked_at")
            return {"waits_for": None, "missing": f"its last saved reading is from {checked}" if checked
                    else "no reading of it is saved yet"}
        if pull["failed_checks"]:
            return on("checks", "checks that failed")
        if pull["pending_checks"]:
            return on("checks", "checks that are still running")
        if pull["reason"] in WORKER_REASONS:
            return on("worker", WORKER_REASONS[pull["reason"]])
        if pull["actor"] == "maintainer":
            return on("teammate", "a teammate's review")
        if pull["actor"] == "captain" and meta.get("yolo") != "on":
            return on("owner", "your approval")
        return on("nexus", "Nexus to merge it" if pull["actor"] == "captain" else "Nexus to look at it")

    def place_row(self, task, row, today):
        if row["state"] == "done":
            return
        if self.is_deferred(row, today):
            self.parked.append(self.entry(task))
        elif row["state"] == "queued":
            # A finished row leaves the backlog for its archive after a while, so
            # one that is not in it blocks nothing, as tasks-axi has it.
            blockers = [each for each in row["unresolved_blocker_ids"] if each in self.rows]
            waits_for = self.date_wait(row, today)
            if blockers:
                more = f" and {len(blockers) - 1} more" if len(blockers) > 1 else ""
                waits_for = {"on": "task", "text": self.name(blockers[0]) + more}
            self.next.append(self.entry(task, waits_for, since=row.get("since") or "", priority=priority(row)))
        elif row.get("requires_child_metadata"):
            self.notes.append(f"{self.name(task)}: the backlog says it is under way, and it has no worker")


def priority(row):
    """The backlog's own number, lowest first; a row without one comes last."""
    value = row.get("priority") or ""
    return int(value) if value.isdigit() else 10**6


def is_worker_gone(meta, agents):
    """Whether herdr answered and does not list the task's pane."""
    panes = agents.get(meta.get("herdr_session")) if meta.get("backend") == "herdr" else None
    return panes is not None and meta.get("herdr_pane_id") not in panes


def read_agents(session):
    """The panes herdr lists an agent in, or None when it does not answer."""
    try:
        answer = json.loads(run(["herdr", "agent", "list", "--session", session], seconds=HERDR_SECONDS))
        return {agent["pane_id"] for agent in answer["result"]["agents"]}
    except (ReadError, ValueError, KeyError, TypeError):
        return None


class Board:
    def __init__(self, homes):
        self.homes = homes

    def column(self, name):
        return [entry for home in self.homes for entry in getattr(home, name)]


def find_homes(primary):
    """The primary and the homes its registry names, none of them read yet."""
    own = PRIMARY_ID
    try:
        with open(os.path.join(primary, ".fm-secondmate-home"), encoding="utf-8") as file:
            own = file.readline().strip() or own
    except OSError:
        pass
    homes = [Home(own, primary)]
    try:
        rows = library("nexus_cards_homes", primary)
    except ReadError:
        homes[0].partly("its list of second mates could not be read")
        rows = []
    for home_id, path, place in rows:
        if path and os.path.realpath(path) == os.path.realpath(primary):
            continue
        home = Home(home_id, path)
        if place != "local":
            home.read = "unread"
            home.why = "it is on another machine" if place == "remote" else "its line in the list of second mates could not be read"
        elif not os.access(home.state(), os.R_OK | os.X_OK):
            home.read, home.why = "unread", "it has no state folder that can be read"
        homes.append(home)
    return homes


def read_board(primary):
    homes = find_homes(primary)
    with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
        list(pool.map(Home.load, [home for home in homes if home.read != "unread"]))
        sessions = sorted({meta["herdr_session"] for home in homes for meta in home.metas.values()
                           if meta.get("backend") == "herdr" and meta.get("herdr_session")})
        agents = dict(zip(sessions, pool.map(read_agents, sessions)))
    today = utc_now().date().isoformat()
    for home in homes:
        home.place(agents, today)
    return Board(homes)
