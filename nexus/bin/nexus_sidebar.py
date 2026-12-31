#!/usr/bin/env python3
# nexus_sidebar.py - decides what herdr's sidebar and the window of the Nexus show, and tells herdr.
#
# Run only by nexus-sidebar.sh, whose header owns the commands. It passes the
# homes' records on standard input, in the form its facts functions describe,
# and in the environment the names herdr shows for the homes,
# NEXUS_SIDEBAR_PRIMARY and NEXUS_SIDEBAR_MATE, the file the window reads,
# NEXUS_SIDEBAR_VIEW, Claude Code's own folder, NEXUS_SIDEBAR_CLAUDE, and the
# name of the window of the probes, NEXUS_SIDEBAR_PROBES.
#
# The primary, a second mate and a task each have one state, from the first of
# these that holds:
#   stuck     its agent shows a question or a permission form; an open card
#             needs the owner for it; or its agent is gone, unless its last
#             word was that it is done, or a wait for something other than a
#             job of its own: such an agent was stopped on purpose
#   working   its agent is in a turn
#   stuck     its current status is blocked or failed
#   working   it waits for a job of its own
#   idle      everything else, a finished task included
# herdr reads the agent's state from its screen; the rest are the homes' own
# records. A card counts for the task that its key or its hold names, and else
# for its home. One whose again_at is still to come is put off and counts for
# nobody.
#
# What herdr is told, all with the source `nexus`:
#   our own window       nexus_1a to nexus_12a, the picture, a line of it each,
#                        with a b and a c where a line has more than one color
#   a home's workspace   nexus_working, nexus_idle or nexus_stuck, holding its
#                        name, because a token has one color; and nexus_probes and
#                        nexus_observers, how many of its tasks are open
#   a task's pane        one of the same three, holding the task's name;
#                        nexus_home, whose it is; nexus_order, its place; and
#                        nexus_own_1 to nexus_own_4, the agents it runs itself
#   another pane         nexus_gone_1a and on: the tasks whose agent is gone.
#                        herdr lists only panes with an agent, so those stand
#                        in lines of their own at the pane of their second mate,
#                        or of the primary when that one has no agent either
#   the agents view      the panes that have a nexus_order, in that order
#   the order            our own window, the primary, the second mates, any
#                        other workspace, the window of the probes, and last
#                        the workspaces of tasks
#
# herdr can hide a value by what the value is, and never by whether a token is
# there. So the rows hide a workspace's own name when it is a home's, a task's
# or our window's, and a home gets it back as a token. Any other workspace
# shows its own name and is told nothing. A task's workspace leaves an empty
# line, which is why it goes last; a task in a tab has none.
#
# Our own window is a workspace named nexus-base. A sync makes it, starts
# nexus_base.py in it, puts it first and, when any of that is no longer so,
# does it again. It holds no agent and no record names it, which is what keeps
# it out of every count, cleanup and list of tasks.
#
# The window of the probes is a workspace named probes, kept in the same way
# where tasks open in tabs, NEXUS_SIDEBAR_TABS. nexus-herdr-labels-lib.sh has
# the tasks of all homes open there, so that a home's own workspace has one tab
# and herdr shows no row of tabs for it. Only a sync makes it, under its lock.
# Its first tab is ours and draws the Nexus too: it keeps the workspace, which
# herdr closes with its last tab.
import datetime
import fcntl
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import sys
import time
import typing

SOURCE = "nexus"
TIMEOUT_SECONDS = 5
# herdr takes this many tokens in one report, and twice as many for one thing.
TOKENS_IN_A_REPORT = 16
# What fits in one line of the lower list beside the scrollbar, in a sidebar of
# SIDEBAR_COLUMNS. The upper list needs that width for the longest home's name
# and two counts of two digits.
SIDEBAR_COLUMNS = 44
LINE_COLUMNS = 40
SEPARATOR = "\x1f"

BASE_LABEL = "nexus-base"
PROBES_TAB = "nexus"
START_LOOKS, START_WAIT_SECONDS = 12, 0.4
BASE_PROGRAM = os.path.join(os.path.dirname(os.path.abspath(__file__)), "nexus_base.py")

# The colors of the three states: nothing else in the list has one.
COLORS = {"working": "#ffd75f", "idle": "#6db3ff", "stuck": "#ff6b6b"}
# Which tasks the lower list has first.
RANKS = ["stuck", "working", "idle"]

# U+2800, the blank braille cell: herdr removes ordinary spaces at the start.
BLANK = "\u2800"
# The Nexus: a crystal between two golden arms on three steps, 27 columns wide.
# A token has one color, so a line of more colors is more tokens, and herdr
# puts " · " between two: three columns that every such line leaves free.
PICTURE = [
    [("#f2fbff", "             ▄")],
    [("#dff2ff", "            ██▓")],
    [("#c6e7ff", "           ███▓▓")],
    [("#a8762a", "   ▗   "), ("#a9d8ff", "████▓▓▓"), ("#a8762a", "   ▖")],
    [("#b9852f", "  ▗▌  "), ("#8ecaff", "█████▓▓▓▓"), ("#b9852f", "  ▐▖")],
    [("#cb9636", "  ▐▌   "), ("#78bcff", "████▓▓▓"), ("#cb9636", "   ▐▌")],
    [("#dda83f", "  ▝█▖   "), ("#66aefc", "███▓▓"), ("#dda83f", "   ▗█▘")],
    [("#eebb4b", "   ▝█▙   "), ("#559ff2", "██▓"), ("#eebb4b", "   ▟█▘")],
    [("#ffd75f", "     ▀█▖  "), ("#478fe4", "▀"), ("#ffd75f", "  ▗█▀")],
    [("#ffd75f", "       ▄▄▄▄▄▄▄▄▄▄▄▄▄")],
    [("#b9822c", "    ███████████████████")],
    [("#7a521e", "▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀")],
]
# herdr draws the first line of an entry this much further left than the rest.
FIRST_LINE_INDENT = "  "
# Puts the picture in the middle of a sidebar of SIDEBAR_COLUMNS.
PICTURE_INDENT = "     "
# The words beside a name.
DIM = "#7488aa"

# A pane shows this many tasks without an agent, and under a task this many of
# the agents it runs itself; of more, the last line is the number of the rest.
GONE_LINES = 8
OWN_LINES = 4



def picture_tokens():
    """Each part of the picture: its token, its color and its text."""
    for number, parts in enumerate(PICTURE, 1):
        yield [("nexus_%d%s" % (number, "abc"[place]), color, text) for place, (color, text) in enumerate(parts)]


STATE_TOKENS = ["nexus_" + state for state in COLORS]
COUNT_TOKENS = ["nexus_probes", "nexus_observers"]
WORKSPACE_TOKENS = [name for line in picture_tokens() for name, _, _ in line] + STATE_TOKENS + COUNT_TOKENS
# A line for a task without an agent: its name when stuck, when idle, its home.
GONE_TOKENS = [["nexus_gone_%d%s" % (number, part) for part in "abc"] for number in range(1, GONE_LINES + 1)]
OWN_TOKENS = ["nexus_own_%d" % number for number in range(1, OWN_LINES + 1)]
PANE_TOKENS = ["nexus_order"] + STATE_TOKENS + ["nexus_home"] + OWN_TOKENS + [name for line in GONE_TOKENS for name in line]

# How a task's workspace and tab are named: bin/backends/herdr.sh.
TASK_MARK = "└ "
TASK_TAB = "fm-"
# herdr calls the lower list "agents" and shows this at the end of that line.
VIEW_LABEL = "probes"

TICKET = re.compile(r"^[A-Z][A-Z0-9]*-[0-9]+\s*(?:[:-]\s*)?(?=\S)")
BACKLOG_ITEM = re.compile(r"^- \[ \] (\S+) - (.*)$")
# Where the title of a backlog item ends and its fields begin.
BACKLOG_FIELDS = re.compile(r" (?=https?://|blocked-by: |\((?:repo|kind|priority|hold|hold-until): |\(since [0-9])")

BLOCK_START = "# >>> nexus sidebar: added by nexus sidebar settings --apply"
BLOCK_END = "# <<< nexus sidebar"
SIDEBAR_TABLE = re.compile(r"^(?:[^#]*[^#A-Za-z0-9_-])?sidebar\"?\s*[].=]", re.MULTILINE)


class SidebarError(Exception):
    """Something the person who runs the command has to know, in one line."""


def one_line(text):
    return " ".join("".join(c if c.isprintable() else " " for c in text).split())


# --- the homes' records ------------------------------------------------------


def read_text(path):
    """The file's text, or None when there is none."""
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except FileNotFoundError:
        return None
    except OSError as error:
        raise SidebarError("cannot read %s: %s" % (path, error.strerror))


class Worker:
    """What the records and herdr say about one agent: a task's or a home's."""

    def __init__(self, fields=None):
        self.id, self.kind, self.workspace, self.pane, self.verb, job = fields or ("", "", "", "", "", "")
        self.waits_for_job = job == "job"
        self.has_card = False

    def state(self, seen):
        """The state, given herdr's word for the agent, or None without one."""
        rests = self.verb == "done" or (self.verb == "paused" and not self.waits_for_job)
        if seen == "blocked" or self.has_card or (seen is None and not rests):
            return "stuck"
        if seen == "working":
            return "working"
        if self.verb in ("blocked", "failed"):
            return "stuck"
        return "working" if self.waits_for_job else "idle"


class Home:
    """One home: its id, empty for the primary, and what its records say."""

    def __init__(self, home_id, path, is_read):
        self.id = home_id
        self.path = path
        self.is_read = is_read
        self.worker = Worker()
        self.tasks = []
        self.titles = {}
        if is_read:
            self._read_titles()

    def _read_titles(self):
        for line in (read_text(os.path.join(self.path, "data", "backlog.md")) or "").splitlines():
            item = BACKLOG_ITEM.match(line)
            if item:
                self.titles.setdefault(item.group(1), BACKLOG_FIELDS.split(item.group(2), maxsplit=1)[0])

    def name_of(self, task):
        """The task's plain name; its id in words when no record names it."""
        name = one_line(read_text(os.path.join(self.path, "state", "nexus-names", task)) or "")
        if not name:
            name = TICKET.sub("", one_line(self.titles.get(task, "")))
        return name or one_line(task.replace("-", " "))

    def mark_cards(self):
        folder = os.path.join(self.path, "state", "nexus-cards")
        try:
            names = sorted(name for name in os.listdir(folder) if name.endswith(".json"))
        except (FileNotFoundError, NotADirectoryError):
            return
        now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        for name in names:
            try:
                card = json.loads(read_text(os.path.join(folder, name)) or "null")
            except ValueError:
                card = None
            if not isinstance(card, dict):
                warn("the card %s cannot be read" % os.path.join(folder, name))
                continue
            if str(card.get("again_at") or "") > now:
                continue
            named = [task for task in self.tasks if task.id in (card.get("key"), card.get("hold"))]
            for worker in named or [self.worker]:
                worker.has_card = True


def read_homes(lines):
    homes, mates = [], {}
    for line in lines:
        what, *fields = line.rstrip("\n").split(SEPARATOR)
        if what == "home":
            home_id, path, reading = fields
            try:
                home = Home(home_id, path, reading == "read")
            except SidebarError as error:
                warn(str(error))
                home = Home(home_id, path, False)
            homes.append(home)
            if not home.is_read:
                warn("the home %s cannot be read" % (path or home_id))
        elif what == "task":
            worker = Worker(fields)
            if worker.kind == "secondmate":
                mates[worker.id] = worker
            else:
                homes[-1].tasks.append(worker)
    for home in homes:
        if home.id:
            home.worker = mates.get(home.id, home.worker)
        if home.is_read:
            home.mark_cards()
    return homes


# --- the agents a worker runs itself -------------------------------------------


class ClaudeSessions:
    """What Claude Code writes down about its running sessions and the agents each one started.

    It keeps a file per process in sessions/, and beside a session's transcript
    a folder subagents/ with two files per agent: agent-<id>.meta.json, which
    has the description it was started with and gets `finished` when it ends,
    until it is woken again; and agent-<id>.jsonl, its transcript. One that was
    interrupted ends with a line that says so. One whose session ended with it
    gets neither, and was last written to before that session's next process
    began. Checked with Claude Code 2.1.358."""

    INTERRUPTED = "[Request interrupted by user"

    def __init__(self, folder):
        self.projects = os.path.join(folder, "projects")
        self.started, self.folders = {}, {}
        for entry in self._files(os.path.join(folder, "sessions"), ".json"):
            session = self._object(entry)
            pid, began = session.get("pid"), session.get("startedAt")
            if isinstance(pid, int) and isinstance(began, (int, float)) and is_running(pid):
                self.started[session.get("sessionId")] = max(began / 1000, self.started.get(session.get("sessionId"), 0))
                self.folders[session.get("sessionId")] = re.sub(r"[^A-Za-z0-9]", "-", str(session.get("cwd")))

    @staticmethod
    def _files(folder, ending):
        try:
            return [os.path.join(folder, name) for name in os.listdir(folder) if name.endswith(ending)]
        except OSError:
            return []

    @staticmethod
    def _object(path):
        try:
            with open(path, encoding="utf-8", errors="replace") as handle:
                found = json.load(handle)
        except (OSError, ValueError):
            return {}
        return found if isinstance(found, dict) else {}

    def agents_of(self, session):
        """What the session's own running agents are called, the longest running first."""
        if not session or session not in self.started:
            return []
        # The folder of a project is named for where its session was started,
        # which need not be where the session is now.
        projects = [self.folders[session]]
        if not os.path.exists(os.path.join(self.projects, projects[0], session + ".jsonl")):
            try:
                projects = os.listdir(self.projects)
            except OSError:
                return []
        found = []
        for project in projects:
            for path in self._files(os.path.join(self.projects, project, session, "subagents"), ".meta.json"):
                about = self._object(path)
                name = one_line(str(about.get("description") or ""))
                # An agent of an agent is that agent's own.
                if name and not about.get("finished") and about.get("spawnDepth", 1) == 1:
                    since = self._running_since(path, self.started[session])
                    if since is not None:
                        found.append((since, name))
        return [name for _, name in sorted(found)]

    def _running_since(self, path, began):
        """When the agent was started or last woken, or None when it was interrupted or its process is gone."""
        try:
            since = os.stat(path).st_mtime
            with open(path[:-len(".meta.json")] + ".jsonl", "rb") as handle:
                if os.fstat(handle.fileno()).st_mtime < began:
                    return None
                size = handle.seek(0, os.SEEK_END)
                handle.seek(max(0, size - 4096))
                last = handle.read().rstrip(b"\n").rsplit(b"\n", 1)[-1]
        except OSError:
            return None
        try:
            content = json.loads(last.decode("utf-8", "replace"))["message"]["content"]
            text = content if isinstance(content, str) else content[0].get("text", "")
        except (ValueError, KeyError, IndexError, TypeError, AttributeError):
            # Longer than what was read, or another kind of line: work goes on.
            return since
        return None if str(text).startswith(self.INTERRUPTED) else since


def is_running(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except OSError:
        pass
    return True


# --- what is to be shown -------------------------------------------------------


class Names(typing.NamedTuple):
    """The names of the workspaces that are not a task's."""

    primary: str
    mate: str
    probes: str


class Shown:
    """What is to be shown: tokens by workspace and by pane, the order of the workspaces, and what our own window draws."""

    def __init__(self):
        self.workspaces, self.panes, self.order = {}, {}, []
        self.view = {"homes": []}


def plan(homes, workspaces, agents, names, sessions=None):
    primary, mate, probes = names.primary, names.mate, names.probes
    shown = Shown()
    shown.view["primary"] = primary
    by_label = {}
    for workspace in workspaces:
        by_label.setdefault(workspace["label"], workspace["workspace_id"])
    if BASE_LABEL in by_label:
        shown.order.append(by_label[BASE_LABEL])
        shown.workspaces[by_label[BASE_LABEL]] = {
            name: ((FIRST_LINE_INDENT if number == 0 else "") + (PICTURE_INDENT if name.endswith("a") else "") + text).replace(" ", BLANK)
            for number, line in enumerate(picture_tokens()) for name, _, text in line}

    def seen(worker):
        agent = agents.get(worker.pane)
        # herdr can give an id out again, so the tab must not be another task's.
        if agent and agent.workspace == worker.workspace and (
                agent.tab == TASK_TAB + worker.id or not agent.tab.startswith(TASK_TAB)):
            return agent.state
        return None

    lines = []
    labels = [mate + home.id if home.id else primary for home in homes]
    for number, (home, label) in enumerate(zip(homes, labels)):
        workspace = by_label.get(label)
        tasks = [(task, home.name_of(task.id), task.state(seen(task))) for task in home.tasks]
        for task, name, state in tasks:
            lines.append((RANKS.index(state), number, task, name, state))
        if workspace is None:
            continue
        state = home.worker.state(seen(home.worker)) if home.id else primary_state(home, workspace, agents)
        observers = sum(task.kind == "scout" for task in home.tasks)
        shown.order.append(workspace)
        shown.workspaces[workspace] = {
            "nexus_" + state: label, "nexus_probes": "- Probes %d" % (len(tasks) - observers), "nexus_observers": "- Observers %d" % observers}
        shown.view["homes"].append({
            "name": home.id or primary, "state": state, "workspace": workspace,
            "tasks": [{"name": name, "state": state} for _, name, state in tasks]})

    lines.sort(key=lambda line: line[:2])
    short = [home.id or primary for home in homes]
    columns = LINE_COLUMNS - len(" · ") - max(map(len, short), default=0)
    gone = []
    for place, (_, number, task, name, state) in enumerate(lines):
        if seen(task) is None:
            gone.append((place, number, name, state))
            continue
        shown.panes[task.pane] = {
            "nexus_order": "%04d" % place, "nexus_" + state: BLANK * 2 + fitted(name, columns - 2), "nexus_home": short[number]}
        own = ["- " + name for name in sessions.agents_of(agents[task.pane].session)] if sessions else []
        if len(own) > OWN_LINES:
            own[OWN_LINES - 1:] = ["+%d more" % (len(own) - OWN_LINES + 1)]
        shown.panes[task.pane].update(
            (token, BLANK * 2 + fitted(name, LINE_COLUMNS - 4).rstrip(BLANK)) for token, name in zip(OWN_TOKENS, own))
    first = next((pane for pane, agent in agents.items() if agent.workspace == by_label.get(primary) and pane not in shown.panes), None)
    carried, stuck_at = {}, set()
    for place, number, name, state in gone:
        own = homes[number].worker.pane if seen(homes[number].worker) else first
        if state == "stuck":
            stuck_at.add(own)
        # A pane has one place in the list. Idle tasks at one that stands with
        # the stuck would come before those at work.
        pane = first if state != "stuck" and own in stuck_at and first not in stuck_at else own
        carried.setdefault(pane, []).append((place, name, state, short[number]))
    for pane, tasks in carried.items():
        if pane is None:
            continue
        tokens = shown.panes[pane] = {"nexus_order": "%04d" % tasks[0][0]}
        for row, ((stuck, idle, whose), (_, name, state, home)) in enumerate(zip(GONE_TOKENS, tasks)):
            if row == GONE_LINES - 1 and len(tasks) > GONE_LINES:
                name, home = "+%d more" % (len(tasks) - row), "no agent"
            # These lines are all indented as herdr indents a second line.
            tokens[stuck if state == "stuck" else idle] = (BLANK * 2 if row == 0 else "") + fitted(name, columns - 2)
            tokens[whose] = home

    rest = [workspace["workspace_id"] for workspace in workspaces if workspace["workspace_id"] not in shown.order]
    label_of = {workspace["workspace_id"]: workspace["label"] for workspace in workspaces}
    shown.order += sorted(rest, key=lambda workspace: (label_of[workspace].startswith(TASK_MARK), label_of[workspace] == probes))
    return shown


def fitted(name, columns):
    """The name in exactly that many columns, so that what follows stands in one column of its own."""
    return (name if len(name) <= columns else name[:columns - 1].rstrip() + "…").ljust(columns, BLANK)


def primary_state(home, workspace_id, agents):
    """The state of a home that no record gives a pane: any agent of its workspace that no task has."""
    tasks = {task.pane for task in home.tasks} if home else set()
    words = {agent.state for pane, agent in agents.items() if agent.workspace == workspace_id and pane not in tasks}
    seen = next((word for word in ("blocked", "working", "idle") if word in words), "idle" if words else None)
    return (home.worker if home else Worker()).state(seen)


def changes(entries, kind, names, wanted):
    """The reports that turn the tokens herdr has into the wanted ones."""
    reports = []
    for entry in entries:
        entry_id = entry[kind + "_id"]
        current, tokens = entry.get("tokens") or {}, wanted.get(entry_id, {})
        arguments = [["--token", "%s=%s" % (name, tokens[name])] if name in tokens else ["--clear-token", name]
                     for name in names if tokens.get(name) != current.get(name)]
        for start in range(0, len(arguments), TOKENS_IN_A_REPORT):
            reports.append((kind, entry_id, sum(arguments[start:start + TOKENS_IN_A_REPORT], [])))
    return reports


# --- herdr -------------------------------------------------------------------


class Agent(typing.NamedTuple):
    """An agent as herdr sees it; its session only when it is Claude Code."""

    workspace: str
    state: str
    tab: str
    session: typing.Optional[str]


class Found(typing.NamedTuple):
    """herdr's snapshot."""

    workspaces: list
    tabs: list
    panes: list
    agents: dict


class Herdr:
    def __init__(self, session):
        self.session = session
        self.program = shutil.which("herdr")
        if not self.program:
            raise SidebarError("herdr was not found")

    def call(self, *arguments):
        """herdr's answer as an object, or None when it printed nothing."""
        environment = {name: value for name, value in os.environ.items() if name != "HERDR_SOCKET_PATH"}
        environment["HERDR_SESSION"] = self.session
        said = "`herdr %s`" % " ".join(arguments[:2])
        try:
            run = subprocess.run(
                [self.program, *arguments, "--session", self.session],
                env=environment, stdin=subprocess.DEVNULL, capture_output=True, timeout=TIMEOUT_SECONDS,
            )
        except subprocess.TimeoutExpired:
            raise SidebarError("%s did not answer in session %s" % (said, self.session))
        output = run.stdout.decode("utf-8", "replace").strip()
        if run.returncode != 0:
            reason = one_line(run.stderr.decode("utf-8", "replace") or output)[:200]
            raise SidebarError("%s failed in session %s: %s" % (said, self.session, reason or "no reason given"))
        if not output:
            return None
        try:
            answer = json.loads(output)
        except ValueError:
            raise SidebarError("%s gave an answer that is not JSON" % said)
        if not isinstance(answer, dict) or answer.get("error"):
            raise SidebarError("%s was refused in session %s" % (said, self.session))
        return answer

    def snapshot(self):
        """What herdr has: workspaces, tabs, panes, and by pane the agents."""
        try:
            found = self.call("api", "snapshot")["result"]["snapshot"]
            tabs = {tab["tab_id"]: tab["label"] for tab in found["tabs"]}
            agents = {}
            for agent in found["agents"]:
                session = agent.get("agent_session") or {}
                agents[agent["pane_id"]] = Agent(
                    agent["workspace_id"], agent["agent_status"], tabs.get(agent["tab_id"], ""),
                    session.get("value") if session.get("agent") == "claude" else None)
            workspaces = [dict(entry, workspace_id=entry["workspace_id"], label=entry["label"]) for entry in found["workspaces"]]
            return Found(workspaces, found["tabs"], found["panes"], agents)
        except (KeyError, TypeError):
            raise SidebarError("herdr's snapshot of session %s does not have the expected form" % self.session)

    def ask(self, method, parameters):
        """The methods that only herdr's socket takes."""
        path = ((self.call("status", "--json") or {}).get("server") or {}).get("socket")
        if not path:
            raise SidebarError("herdr names no socket for session %s" % self.session)
        request = {"id": SOURCE, "method": method, "params": parameters}
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
                connection.settimeout(TIMEOUT_SECONDS)
                connection.connect(path)
                connection.sendall((json.dumps(request) + "\n").encode())
                with connection.makefile("rb") as answers:
                    answer = json.loads(answers.readline())
        except (OSError, ValueError) as error:
            raise SidebarError("%s got no answer from herdr: %s" % (method, error))
        if not isinstance(answer, dict) or answer.get("error") or "result" not in answer:
            raise SidebarError("herdr refused %s: %s" % (method, one_line(json.dumps(answer))[:200]))


def keep_window(herdr, found, label, tab, command, folder):
    """Makes sure one of our windows is there and drawn in, and adds one that it makes to `found`.

    `tab` is the name of the tab that is drawn in, or None for the only one."""
    window = next((entry for entry in found.workspaces if entry["label"] == label), None)
    if window:
        tabs = [entry["tab_id"] for entry in found.tabs if entry["workspace_id"] == window["workspace_id"] and tab in (None, entry["label"])]
        pane = next((entry["pane_id"] for entry in found.panes if entry["tab_id"] in tabs), None)
    else:
        made = (herdr.call("workspace", "create", "--label", label, "--cwd", folder, "--no-focus") or {}).get("result") or {}
        try:
            entry, pane = dict(made["workspace"], label=label), made["root_pane"]["pane_id"]
            if tab:
                herdr.call("tab", "rename", made["root_pane"]["tab_id"], tab)
        except (KeyError, TypeError):
            raise SidebarError("herdr did not name the window it made")
        found.workspaces.append(entry)
    if pane:
        start_program(herdr, pane, command, window is None)


def start_program(herdr, pane, command, is_new):
    """Starts our program in the pane, unless it runs or something of somebody's does.

    A shell that is still starting can lose what is typed, so this looks
    whether the program came up. Typed twice, the second reaches the program,
    which passes over it."""
    runs = what_runs(herdr, pane)
    if runs == "ours" or (runs == "other" and not is_new):
        return
    for _ in range(START_LOOKS):
        if runs == "shell":
            herdr.call("pane", "run", pane, command)
        time.sleep(START_WAIT_SECONDS)
        runs = what_runs(herdr, pane)
        if runs == "ours":
            return


def what_runs(herdr, pane):
    """What the pane's terminal belongs to: "ours", nothing but its own "shell", or "other"."""
    found = ((herdr.call("pane", "process-info", "--pane", pane) or {}).get("result") or {}).get("process_info") or {}
    in_front = found.get("foreground_processes") or []
    if any(os.path.basename(word) == os.path.basename(BASE_PROGRAM) for process in in_front for word in process.get("argv") or []):
        return "ours"
    # A pane that was only just made has no complete answer yet: that is "other".
    return "shell" if in_front and [process.get("pid") for process in in_front] == [found.get("shell_pid")] else "other"


def write_view(path, view):
    """Replaces the file our own window reads, when what it holds has changed."""
    text = json.dumps(view, ensure_ascii=False, indent=1) + "\n"
    if read_text(path) == text:
        return
    try:
        with open(path + ".new", "w", encoding="utf-8") as handle:
            handle.write(text)
        os.replace(path + ".new", path)
    except OSError as error:
        raise SidebarError("cannot write %s: %s" % (path, error.strerror))


def sync(session, names, view_file, claude_folder, in_tabs):
    homes = read_homes(sys.stdin)
    herdr = Herdr(session)
    # Two syncs at once would each make the windows.
    with open(view_file + ".lock", "w", encoding="utf-8") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return
        found = herdr.snapshot()
        write_view(view_file, plan(homes, found.workspaces, found.agents, names).view)
        program = "exec " + " ".join(map(shlex.quote, (
            sys.executable, "-B", BASE_PROGRAM, view_file, herdr.program, herdr.session)))
        keep_window(herdr, found, BASE_LABEL, None, program, homes[0].path)
        if in_tabs:
            keep_window(herdr, found, names.probes, PROBES_TAB, program, homes[0].path)
        shown = plan(homes, found.workspaces, found.agents, names, ClaudeSessions(claude_folder))
        if [entry["workspace_id"] for entry in found.workspaces] != shown.order:
            herdr.ask("workspace.move_block", {"workspace_ids": shown.order, "before_workspace_id": None})
        reports = (changes(found.workspaces, "workspace", WORKSPACE_TOKENS, shown.workspaces)
                   + changes(found.panes, "pane", PANE_TOKENS, shown.panes))
        if not reports:
            return
        # A herdr that restarted has forgotten the view together with the tokens.
        # It goes first, so that a view that was refused is asked for again.
        herdr.ask("agent.view.set", {
            "source": SOURCE, "label": VIEW_LABEL, "filter": {"op": "exists", "field": {"token": "nexus_order"}},
            "sort": [{"field": {"token": "nexus_order"}}]})
        report_all(herdr, reports)


def clear(session, names, view_file):
    herdr = Herdr(session)
    found = herdr.snapshot()
    herdr.ask("agent.view.clear", {"source": SOURCE})
    kept = []
    for entry in found.workspaces:
        tabs = [tab for tab in found.tabs if tab["workspace_id"] == entry["workspace_id"]]
        if entry["label"] == BASE_LABEL or (entry["label"] == names.probes and [tab["label"] for tab in tabs] == [PROBES_TAB]):
            herdr.call("workspace", "close", entry["workspace_id"])
            continue
        kept.append(entry)
        if entry["label"] == names.probes:
            # Its probes go on. Under another name no launch adds one.
            herdr.call("workspace", "rename", entry["workspace_id"], "old " + names.probes)
            for tab in tabs:
                if tab["label"] == PROBES_TAB:
                    herdr.call("tab", "close", tab["tab_id"])
    for path in (view_file, view_file + ".lock"):
        if os.path.exists(path):
            os.remove(path)
    gone = {entry["workspace_id"] for entry in found.workspaces} - {entry["workspace_id"] for entry in kept}
    panes = [pane for pane in found.panes if pane["workspace_id"] not in gone]
    report_all(herdr, changes(kept, "workspace", WORKSPACE_TOKENS, {}) + changes(panes, "pane", PANE_TOKENS, {}))


def report_all(herdr, reports):
    """Makes each report, and fails at the end when one was refused: a window may have closed since."""
    refused = None
    for kind, entry_id, arguments in reports:
        try:
            herdr.call(kind, "report-metadata", entry_id, "--source", SOURCE, *arguments)
        except SidebarError as error:
            refused = error
    if refused:
        raise refused


# --- the rows in herdr's settings file -------------------------------------------


def settings_rows(names):
    def token(name, *styles):
        return "{ %s }" % ", ".join(["token = " + json.dumps(name), *styles])

    def color(value):
        return "fg = " + json.dumps(value)

    rules = ["{ %s = %s, hide = true }" % (how, json.dumps(text, ensure_ascii=False)) for how, text in (
        ("equals", BASE_LABEL), ("equals", names.primary), ("starts_with", names.mate), ("starts_with", TASK_MARK))]
    rules.append("{ equals = %s, %s }" % (json.dumps(names.probes), color(DIM)))
    own_name = token("workspace", "rules = [%s]" % ", ".join(rules))
    states = [token("$" + name, color(value)) for name, value in zip(STATE_TOKENS, COLORS.values())]
    spaces = [[token("$" + name, color(value)) for name, value, _ in line] for line in picture_tokens()]
    spaces.append([own_name, *states])
    spaces += [[token("$" + name, color(DIM))] for name in COUNT_TOKENS]
    agents = [[token("$" + stuck, color(COLORS["stuck"])), token("$" + idle, color(COLORS["idle"])), token("$" + whose, color(DIM))]
              for stuck, idle, whose in GONE_TOKENS]
    agents.append([*states, token("$nexus_home", color(DIM))])
    agents += [[token("$" + name, color(COLORS["working"]))] for name in OWN_TOKENS]

    def table(name, rows):
        return ["[ui.sidebar.%s]" % name, "rows = [", *("  [%s]," % ", ".join(row) for row in rows), "]"]

    return "\n".join([BLOCK_START, *table("agents", agents), *table("spaces", spaces), BLOCK_END]) + "\n"


def read_settings(path):
    if not os.path.isfile(path):
        raise SidebarError("%s is not a file" % path)
    try:
        with open(path, encoding="utf-8", newline="") as handle:
            return handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise SidebarError("cannot read %s: %s" % (path, error))


def replace_settings(path, before, after):
    """Writes the file in place, so its mode and a link to it stay, after a copy."""
    stamp = int(time.time())
    try:
        while True:
            backup = "%s.bak-%d" % (path, stamp)
            try:
                with open(backup, "x", encoding="utf-8", newline="") as handle:
                    handle.write(before)
                break
            except FileExistsError:
                stamp += 1
        os.chmod(backup, os.stat(path).st_mode & 0o777)
        with open(path, "w", encoding="utf-8", newline="") as handle:
            handle.write(after)
    except OSError as error:
        raise SidebarError("cannot change %s: %s" % (path, error))
    return backup


def apply_settings(path, rows):
    before = read_settings(path)
    if SIDEBAR_TABLE.search(before):
        raise SidebarError("%s defines rows for the sidebar already; nothing was changed" % path)
    # The empty line before the rows goes again with them, so a file that did
    # not end in a line break comes back as it was, too.
    backup = replace_settings(path, before, before + "\n" + rows)
    print("added the sidebar rows to %s; the file as it was is %s" % (path, backup))


def remove_settings(path):
    before = read_settings(path)
    start, end = before.find("\n" + BLOCK_START), before.find(BLOCK_END + "\n")
    if start < 0 or end < start or before.count(BLOCK_START) != 1 or before.count(BLOCK_END) != 1:
        raise SidebarError("%s does not hold the rows as --apply added them; nothing was changed" % path)
    backup = replace_settings(path, before, before[:start] + before[end + len(BLOCK_END) + 1:])
    print("took the sidebar rows out of %s; the file as it was is %s" % (path, backup))


def warn(text):
    print("nexus-sidebar: " + text, file=sys.stderr)


def main(arguments):
    command, *rest = arguments
    names = Names(*(os.environ["NEXUS_SIDEBAR_" + name] for name in ("PRIMARY", "MATE", "PROBES")))
    view_file = os.environ["NEXUS_SIDEBAR_VIEW"]
    try:
        if command == "sync":
            sync(rest[0], names, view_file, os.environ["NEXUS_SIDEBAR_CLAUDE"], bool(os.environ["NEXUS_SIDEBAR_TABS"]))
        elif command == "clear":
            clear(rest[0], names, view_file)
        elif command == "rows":
            sys.stdout.write(settings_rows(names))
        elif command == "apply":
            apply_settings(rest[0], settings_rows(names))
        elif command == "remove":
            remove_settings(rest[0])
    except SidebarError as error:
        warn(str(error))
        return 1
    return 0


if __name__ == "__main__":
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main(sys.argv[1:]))
