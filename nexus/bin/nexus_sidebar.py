#!/usr/bin/env python3
# nexus_sidebar.py - decides what herdr's sidebar and the window of the Nexus show, and tells herdr.
#
# Run only by nexus-sidebar.sh, whose header owns the commands. It passes the
# homes' records on standard input, in the form its facts functions describe,
# and in the environment the names herdr shows for the homes,
# NEXUS_SIDEBAR_PRIMARY and NEXUS_SIDEBAR_MATE, and the file the window reads,
# NEXUS_SIDEBAR_VIEW.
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
#   our own window       nexus_1 to nexus_9, the picture, a line of it each
#   a home's workspace   nexus_working, nexus_idle or nexus_stuck, holding its
#                        name, because a token has one color; and nexus_line,
#                        the dividing line, for the primary's
#   a task's workspace   one of the same three, holding "- " and its name
#   the agents view      no pane, so that the lower list is empty: herdr cannot
#                        take that list away
#
# herdr can hide a value by what the value is, and never by whether a token is
# there. So the rows hide a workspace's own name when it is a home's, a task's
# or our window's, and each of those gets a token: a task's workspace that no
# record accounts for gets its name back without the marks. Any other workspace
# shows its own name and is told nothing.
#
# Our own window is a workspace named nexus-base. A sync makes it, starts
# nexus_base.py in it, puts it first and, when any of that is no longer so,
# does it again. It holds no agent and no record names it, which is what keeps
# it out of every count, cleanup and list of tasks.
#
# herdr takes at most 16 tokens in one report; a workspace here has 13 names.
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

SOURCE = "nexus"
TIMEOUT_SECONDS = 5
NAME_LIMIT = 40
SEPARATOR = "\x1f"

BASE_LABEL = "nexus-base"
BASE_PROGRAM = os.path.join(os.path.dirname(os.path.abspath(__file__)), "nexus_base.py")

# The colors of the three states: nothing else in the list has one.
COLORS = {"working": "#ffd75f", "idle": "#6db3ff", "stuck": "#ff6b6b"}

# U+2800, the blank braille cell: herdr removes ordinary spaces at the start.
BLANK = "\u2800"
# Each line of the picture has one color, because a token has one. It is 30
# columns wide, what herdr leaves in a sidebar of 36, or of 37 beside the
# scrollbar of a long list.
PICTURE = [
    ("#eafaff", "              ▟▙"),
    ("#8fdcff", "    ▖        ▐██▌         ▖"),
    ("#ffeeb5", " ▗▟▛          ▝▛          ▜▙▖"),
    ("#ffe08a", "▗██     ▄▘   ▗▄▄▖   ▝▄     ██▖"),
    ("#ffd75f", "▟██    ██   ▗████▖   ██    ██▙"),
    ("#f2bd48", "▜██▖   ██▖ ▗██▌▐██▖ ▗██   ▗██▛"),
    ("#dca038", "▝███▖  ▝██▄███  ███▄██▘  ▗███▘"),
    ("#bd8128", "  ▜██▙▟████████████████▙▟██▛"),
    ("#8a5c1e", "▗████████████████████████████▄"),
]
# herdr draws the first line of an entry this much further left than the rest.
FIRST_LINE_INDENT = "  "
DIVIDER = "─" * 30

TOKENS = ["nexus_%d" % line for line in range(1, len(PICTURE) + 1)] + ["nexus_" + state for state in COLORS] + ["nexus_line"]
# No pane ever carries it.
NOBODY = "nexus_nobody"

# How a task's workspace is named: bin/backends/herdr.sh, with the words of
# nexus-herdr-labels-lib.sh.
TASK_MARK = "└ "
TASK_TOKEN = re.compile(r" · p:[A-Za-z0-9_-]{22}$")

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
        return (name or one_line(task.replace("-", " ")))[:NAME_LIMIT].rstrip()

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


# --- what is to be shown -------------------------------------------------------


def plan(homes, workspaces, agents, primary, mate):
    """The tokens of each workspace by id, and what our own window draws."""
    by_label = {(mate + home.id if home.id else primary): home for home in homes}
    by_workspace = {task.workspace: (home, task) for home in homes for task in home.tasks}
    tokens = {}
    view = {"primary": primary, "homes": []}
    shown = {}

    def seen(worker):
        workspace, state = agents.get(worker.pane, (None, None))
        return state if workspace == worker.workspace else None

    for workspace in workspaces:
        workspace_id, label = workspace["workspace_id"], workspace["label"]
        home = by_label.get(label)
        if label == BASE_LABEL:
            tokens[workspace_id] = {
                "nexus_%d" % number: ((FIRST_LINE_INDENT if number == 1 else "") + line).replace(" ", BLANK)
                for number, (_, line) in enumerate(PICTURE, 1)
            }
        elif label.startswith(TASK_MARK):
            name = TASK_TOKEN.sub("", label[len(TASK_MARK):])
            state = "idle"
            owner, task = by_workspace.get(workspace_id, (None, None))
            # herdr can give an id out again, so the name has to agree.
            if task and name in (task.id, "probe-" + task.id, "observer-" + task.id):
                name, state = owner.name_of(task.id), task.state(seen(task))
                shown.setdefault(owner.id, []).append({"name": name, "state": state})
            tokens[workspace_id] = {"nexus_" + state: "- " + name}
        elif home or label == primary or label.startswith(mate):
            if home and home.id:
                state = home.worker.state(seen(home.worker))
            else:
                state = primary_state(home, workspace_id, agents)
            tokens[workspace_id] = {"nexus_" + state: label}
            if label == primary:
                tokens[workspace_id]["nexus_line"] = DIVIDER
            if home:
                view["homes"].append({"id": home.id, "name": home.id or primary, "state": state, "workspace": workspace_id})
    for home in view["homes"]:
        home["tasks"] = shown.get(home.pop("id"), [])
    return tokens, view


def primary_state(home, workspace_id, agents):
    """The state of a home that no record gives a pane: any agent of its workspace that no task has."""
    tasks = {task.pane for task in home.tasks} if home else set()
    words = {state for pane, (workspace, state) in agents.items() if workspace == workspace_id and pane not in tasks}
    seen = next((word for word in ("blocked", "working", "idle") if word in words), "idle" if words else None)
    return (home.worker if home else Worker()).state(seen)


def changes(current, wanted):
    """The arguments that turn the reported tokens into the wanted ones."""
    arguments = []
    for name in TOKENS:
        if name in wanted:
            if current.get(name) != wanted[name]:
                arguments += ["--token", "%s=%s" % (name, wanted[name])]
        elif name in current:
            arguments += ["--clear-token", name]
    return arguments


# --- herdr -------------------------------------------------------------------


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
        """The workspaces, the panes, and by pane the workspace and state of each agent."""
        try:
            found = self.call("api", "snapshot")["result"]["snapshot"]
            agents = {agent["pane_id"]: (agent["workspace_id"], agent["agent_status"]) for agent in found["agents"]}
            workspaces = [dict(entry, workspace_id=entry["workspace_id"], label=entry["label"]) for entry in found["workspaces"]]
            return workspaces, found["panes"], agents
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


def keep_base(herdr, workspaces, panes, view_file, home):
    """Makes sure our own window is there, first, and drawn in. Returns the workspaces as they then are."""
    ours = [entry for entry in workspaces if entry["label"] == BASE_LABEL]
    if ours:
        base = ours[0]
        pane = next((pane["pane_id"] for pane in panes if pane["workspace_id"] == base["workspace_id"]), None)
    else:
        made = (herdr.call("workspace", "create", "--label", BASE_LABEL, "--cwd", home, "--no-focus") or {}).get("result") or {}
        try:
            base, pane = dict(made["workspace"], label=BASE_LABEL), made["root_pane"]["pane_id"]
        except (KeyError, TypeError):
            raise SidebarError("herdr did not name the window it made")
        workspaces = workspaces + [base]
    if pane and waits_at_its_shell(herdr, pane):
        herdr.call("pane", "run", pane, "exec " + " ".join(
            shlex.quote(word) for word in (sys.executable, "-B", BASE_PROGRAM, view_file, herdr.program, herdr.session)))
    if workspaces[0] is not base:
        herdr.ask("workspace.move", {"workspace_id": base["workspace_id"], "insert_index": 0})
    return workspaces


def waits_at_its_shell(herdr, pane):
    """Whether nothing but the pane's own shell runs in it."""
    try:
        found = herdr.call("pane", "process-info", "--pane", pane)["result"]["process_info"]
        in_front = found["foreground_processes"]
        return (len(in_front) == 1 and in_front[0]["pid"] == found["shell_pid"]
                and not any(os.path.basename(word) == os.path.basename(BASE_PROGRAM) for word in in_front[0]["argv"]))
    except (KeyError, TypeError):
        raise SidebarError("herdr's word on what runs in pane %s does not have the expected form" % pane)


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


def sync(session, primary, mate, view_file):
    homes = read_homes(sys.stdin)
    herdr = Herdr(session)
    # Two syncs at once would each make a window.
    with open(view_file + ".lock", "w", encoding="utf-8") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return
        workspaces, panes, agents = herdr.snapshot()
        view = plan(homes, workspaces, agents, primary, mate)[1]
        write_view(view_file, view)
        workspaces = keep_base(herdr, workspaces, panes, view_file, homes[0].path)
        tokens = plan(homes, workspaces, agents, primary, mate)[0]
        reports = []
        for entry in workspaces:
            arguments = changes(entry.get("tokens") or {}, tokens.get(entry["workspace_id"], {}))
            if arguments:
                reports.append((entry["workspace_id"], arguments))
        if not reports:
            return
        # A herdr that restarted has forgotten the view together with the tokens.
        # It goes first, so that a view that was refused is asked for again.
        herdr.ask("agent.view.set", {"source": SOURCE, "label": BLANK, "filter": {"op": "exists", "field": {"token": NOBODY}}})
        report_all(herdr, reports)


def clear(session, view_file):
    herdr = Herdr(session)
    workspaces, _, _ = herdr.snapshot()
    herdr.ask("agent.view.clear", {"source": SOURCE})
    for path in (view_file, view_file + ".lock"):
        if os.path.exists(path):
            os.remove(path)
    reports = []
    for entry in workspaces:
        if entry["label"] == BASE_LABEL:
            herdr.call("workspace", "close", entry["workspace_id"])
            continue
        arguments = changes(entry.get("tokens") or {}, {})
        if arguments:
            reports.append((entry["workspace_id"], arguments))
    report_all(herdr, reports)


def report_all(herdr, reports):
    """Reports each, and fails at the end when one was refused: a workspace may have closed since."""
    refused = None
    for workspace, arguments in reports:
        try:
            herdr.call("workspace", "report-metadata", workspace, "--source", SOURCE, *arguments)
        except SidebarError as error:
            refused = error
    if refused:
        raise refused


# --- the rows in herdr's settings file -------------------------------------------


def settings_rows(primary, mate):
    def token(name, *styles):
        return "{ %s }" % ", ".join(["token = " + json.dumps(name), *styles])

    def color(value):
        return "fg = " + json.dumps(value)

    hidden = ["{ %s = %s, hide = true }" % (how, json.dumps(text, ensure_ascii=False)) for how, text in (
        ("equals", BASE_LABEL), ("equals", primary), ("starts_with", mate), ("starts_with", TASK_MARK))]
    own_name = token("workspace", "rules = [%s]" % ", ".join(hidden))
    spaces = [[token("$nexus_%d" % number, color(value))] for number, (value, _) in enumerate(PICTURE, 1)]
    spaces.append([own_name] + [token("$nexus_" + state, color(value)) for state, value in COLORS.items()])
    spaces.append([token("$nexus_line")])
    rows = ["  [%s]," % ", ".join(row) for row in spaces]
    return "\n".join([BLOCK_START, "[ui.sidebar.spaces]", "rows = [", *rows, "]", BLOCK_END]) + "\n"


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
    primary, mate = os.environ["NEXUS_SIDEBAR_PRIMARY"], os.environ["NEXUS_SIDEBAR_MATE"]
    view_file = os.environ["NEXUS_SIDEBAR_VIEW"]
    try:
        if command == "sync":
            sync(rest[0], primary, mate, view_file)
        elif command == "clear":
            clear(rest[0], view_file)
        elif command == "rows":
            sys.stdout.write(settings_rows(primary, mate))
        elif command == "apply":
            apply_settings(rest[0], settings_rows(primary, mate))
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
