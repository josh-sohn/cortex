#!/usr/bin/env python3
# nexus_sidebar.py - decides what herdr's sidebar shows of Nexus's homes and tasks, and reports it to herdr.
#
# Run only by nexus-sidebar.sh, whose header owns the commands. It passes the
# homes' records on standard input, in the form its facts functions describe,
# and the names herdr shows for the homes in NEXUS_SIDEBAR_PRIMARY and
# NEXUS_SIDEBAR_MATE.
#
# A task's state, from the first of these that holds:
#   needs     an open card of its home carries the task as its key or its hold
#   parked    the backlog holds its item
#   merge     its worker is done or waits, and it has a pull request: the one in
#             the task's record or, for a ship, the one that its current status
#             line names when it is done, or starts with when it waits. One
#             named further on may be another task's that it waits for
#   next      its worker is done, waits for something other than a job of its
#             own, or is no longer there
#   working   everything else
# Only a card makes a state `needs`; a captain hold or a question to the
# primary does not. On duty are the tasks whose worker is there and that need
# the owner, are working, or wait for a job of their own.
#
# What herdr is told, all with the source `nexus`:
#   the primary's workspace   nexus_1 to nexus_9, the picture, and nexus_name
#   a task's own workspace    one of nexus_needs, nexus_working, nexus_merge,
#                             nexus_next and nexus_parked, holding its name
#   a second mate's           nexus_parked, only to say its home is not read
#   the pane of a task on duty   nexus_what, nexus_state, nexus_who, nexus_rank
#   the agents view           the panes that carry nexus_rank, in its order
#
# herdr can hide a value by what the value is, and never by whether a token is
# there. So the rows hide a workspace's own name only when it is the primary's
# or starts like a task's, and every such workspace gets a token of its own:
# one that no record accounts for gets its name back without the marks. Any
# other workspace, a second mate's included, shows its own name.
#
# herdr takes at most 16 tokens in one report; a workspace here has 15 names.
import json
import os
import re
import socket
import subprocess
import sys
import time

SOURCE = "nexus"
VIEW_LABEL = "on duty"
TIMEOUT_SECONDS = 5
NAME_LIMIT = 40
SEPARATOR = "\x1f"

# U+2800, the blank braille cell: herdr removes ordinary spaces at the start.
BLANK = "\u2800"
# Each line of the picture has one color, because a token has one. It fills the
# 30 columns herdr leaves in a sidebar of 35.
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
PICTURE_NAME = " " * 11 + "N E X U S"
# herdr draws the first line of an entry this much further left than the rest.
FIRST_LINE_INDENT = "  "
TASK_INDENT = "  "

NAME_COLOR = "#eeeeee"
COLORS = {
    "needs": "#ffd75f",
    "working": "#6db3ff",
    "merge": "#8fce8f",
    "next": "#a8a8a8",
    "parked": "#6c6c6c",
}
CHECKS_RUNNING = "checks running"
NEEDS_YOU = "needs you"

WORKSPACE_TOKENS = ["nexus_%d" % line for line in range(1, len(PICTURE) + 1)] + ["nexus_name"] + ["nexus_" + state for state in COLORS]
PANE_TOKENS = ["nexus_what", "nexus_state", "nexus_who", "nexus_rank"]

# How a task's workspace is named: bin/backends/herdr.sh, with the words of
# nexus-herdr-labels-lib.sh.
TASK_MARK = "└ "
TASK_TOKEN = re.compile(r" · p:[A-Za-z0-9_-]{22}$")

PULL_REQUEST = re.compile(r"https://[^\s\"<>)]+/(?:pull|merge_requests)/[0-9]+")
STARTS_WITH_PULL_REQUEST = re.compile(r"(?:holding )?(?:PR )?" + PULL_REQUEST.pattern)
TICKET = re.compile(r"^[A-Z][A-Z0-9]*-[0-9]+\s*(?:[:-]\s*)?(?=\S)")
BACKLOG_ITEM = re.compile(r"^- \[ \] (\S+) - (.*)$")
# Where the title of a backlog item ends and its fields begin.
BACKLOG_FIELDS = re.compile(r" (?=https?://|blocked-by: |\((?:repo|kind|priority|hold|hold-until): |\(since [0-9])")
BACKLOG_HOLD = re.compile(r" \(hold: ")

BLOCK_START = "# >>> nexus sidebar: added by `nexus sidebar settings --apply`"
BLOCK_END = "# <<< nexus sidebar"
SIDEBAR_TABLE = re.compile(r"^(?:[^#]*[^#A-Za-z0-9_-])?sidebar\"?\s*[].=]", re.MULTILINE)


class SidebarError(Exception):
    """Something the person who runs the command has to know, in one line."""


def one_line(text):
    return " ".join("".join(c if c.isprintable() else " " for c in text).split())


def drawn(text):
    return text.replace(" ", BLANK)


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


class Home:
    """One home: its id, empty for the primary, and what its records say."""

    def __init__(self, home_id, path, is_read):
        self.id = home_id
        self.path = path
        self.is_read = is_read
        self.titles = {}
        self.held = set()
        self.carded = set()
        if is_read:
            self._read_backlog()
            self._read_cards()

    def _read_backlog(self):
        for line in (read_text(os.path.join(self.path, "data", "backlog.md")) or "").splitlines():
            item = BACKLOG_ITEM.match(line)
            if not item or item.group(1) in self.titles:
                continue
            self.titles[item.group(1)] = BACKLOG_FIELDS.split(item.group(2), maxsplit=1)[0]
            if BACKLOG_HOLD.search(item.group(2)):
                self.held.add(item.group(1))

    def _read_cards(self):
        folder = os.path.join(self.path, "state", "nexus-cards")
        try:
            names = sorted(name for name in os.listdir(folder) if name.endswith(".json"))
        except (FileNotFoundError, NotADirectoryError):
            return
        for name in names:
            try:
                card = json.loads(read_text(os.path.join(folder, name)) or "null")
            except ValueError:
                card = None
            if not isinstance(card, dict):
                warn("the card %s cannot be read" % os.path.join(folder, name))
                continue
            self.carded.update(card[field] for field in ("key", "hold") if isinstance(card.get(field), str))

    def name_of(self, task):
        """The task's plain name; its id in words when no record names it."""
        name = one_line(read_text(os.path.join(self.path, "state", "nexus-names", task)) or "")
        if not name:
            name = TICKET.sub("", one_line(self.titles.get(task, "")))
        return (name or one_line(task.replace("-", " ")))[:NAME_LIMIT].rstrip()


class Task:
    def __init__(self, home, fields):
        self.home = home
        self.id, self.kind, self.workspace, self.pane, pull_request, self.verb, job, note = fields
        self.waits_for_job = job == "job"
        names_its_own = PULL_REQUEST.search(note) if self.verb == "done" else STARTS_WITH_PULL_REQUEST.match(note)
        self.has_pull_request = bool(pull_request or (self.kind == "ship" and names_its_own))
        self.name = home.name_of(self.id)

    def state(self, is_live):
        is_done = self.verb == "done"
        waits = self.verb in ("paused", "captain-held")
        if self.id in self.home.carded:
            return "needs"
        if self.id in self.home.held:
            return "parked"
        if (is_done or waits) and self.has_pull_request:
            return "merge"
        if is_done or (waits and not self.waits_for_job) or not is_live:
            return "next"
        return "working"

    def duty(self, state):
        """The word and the rank for the list of who is on duty, or None."""
        if state == "needs":
            return NEEDS_YOU, 1
        if state == "merge" and self.waits_for_job:
            return CHECKS_RUNNING, 3
        if state != "working":
            return None
        if self.waits_for_job:
            return "being checked", 2
        if self.verb in ("blocked", "failed"):
            return "stuck", 2
        if self.verb == "needs-decision":
            return "has a question", 2
        return ("looking into it" if self.kind == "scout" else "building"), 2


def read_records(lines):
    homes, tasks = [], []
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
        elif what == "task" and homes[-1].is_read:
            tasks.append(Task(homes[-1], fields))
    return homes, tasks


# --- what the sidebar should hold ----------------------------------------------


def plan(homes, tasks, workspaces, live_panes, primary, mate):
    """The tokens of each workspace and of each pane, by id."""
    unread = {mate + home.id for home in homes if not home.is_read}
    by_workspace = {task.workspace: task for task in tasks}
    primaries = [w["workspace_id"] for w in workspaces if w["label"] == primary]
    in_workspaces, in_panes = {}, {}
    for workspace in workspaces:
        workspace_id, label = workspace["workspace_id"], workspace["label"]
        tokens = {}
        if label == primary:
            if len(primaries) == 1:
                for number, (_, line) in enumerate(PICTURE, 1):
                    tokens["nexus_%d" % number] = drawn((FIRST_LINE_INDENT if number == 1 else "") + line)
                tokens["nexus_name"] = drawn(PICTURE_NAME)
            else:
                # Which one is the primary's cannot be told.
                tokens["nexus_name"] = label
        elif label.startswith(TASK_MARK):
            own_name = TASK_TOKEN.sub("", label[len(TASK_MARK):])
            task = by_workspace.get(workspace_id)
            # herdr can give an id out again, so the name has to agree.
            if task and own_name in (task.id, "probe-" + task.id, "observer-" + task.id):
                tokens["nexus_" + task.state(task.pane in live_panes)] = drawn(TASK_INDENT) + task.name
            else:
                tokens["nexus_next"] = drawn(TASK_INDENT) + own_name
        elif label in unread:
            tokens["nexus_parked"] = "not read"
        in_workspaces[workspace_id] = tokens
    for task in tasks:
        if live_panes.get(task.pane) != task.workspace:
            continue
        duty = task.duty(task.state(True))
        if duty:
            in_panes[task.pane] = {
                "nexus_what": task.name,
                "nexus_state": duty[0],
                "nexus_who": task.home.id or primary,
                "nexus_rank": str(duty[1]),
            }
    return in_workspaces, in_panes


def changes(current, wanted, owned):
    """The arguments that turn the reported tokens into the wanted ones."""
    arguments = []
    for name in owned:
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

    def call(self, *arguments):
        """herdr's answer as an object, or None when it printed nothing."""
        environment = {name: value for name, value in os.environ.items() if name != "HERDR_SOCKET_PATH"}
        environment["HERDR_SESSION"] = self.session
        said = "`herdr %s`" % " ".join(arguments[:2])
        try:
            run = subprocess.run(
                ["herdr", *arguments, "--session", self.session],
                env=environment, stdin=subprocess.DEVNULL, capture_output=True, timeout=TIMEOUT_SECONDS,
            )
        except FileNotFoundError:
            raise SidebarError("herdr was not found")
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
        """The workspaces, the panes, and the workspace of each pane that holds an agent."""
        try:
            found = self.call("api", "snapshot")["result"]["snapshot"]
            agents = {agent["pane_id"]: agent["workspace_id"] for agent in found["agents"]}
            for entry in found["workspaces"]:
                entry["workspace_id"], entry["label"]  # pylint: disable=pointless-statement
            return found["workspaces"], found["panes"], agents
        except (KeyError, TypeError):
            raise SidebarError("herdr's snapshot of session %s does not have the expected form" % self.session)

    def report(self, what, target, arguments):
        self.call(what, "report-metadata", target, "--source", SOURCE, *arguments)

    def view(self, method, parameters):
        """agent.view.set or .clear, which only herdr's socket takes."""
        path = ((self.call("status", "--json") or {}).get("server") or {}).get("socket")
        if not path:
            raise SidebarError("herdr names no socket for session %s" % self.session)
        request = {"id": SOURCE, "method": method, "params": dict(parameters, source=SOURCE)}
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


def sync(session, primary, mate):
    homes, tasks = read_records(sys.stdin)
    herdr = Herdr(session)
    workspaces, panes, live_panes = herdr.snapshot()
    in_workspaces, in_panes = plan(homes, tasks, workspaces, live_panes, primary, mate)
    reports = []
    for what, entries, wanted, owned in (
        ("workspace", workspaces, in_workspaces, WORKSPACE_TOKENS),
        ("pane", panes, in_panes, PANE_TOKENS),
    ):
        for entry in entries:
            target = entry[what + "_id"]
            arguments = changes(entry.get("tokens") or {}, wanted.get(target, {}), owned)
            if arguments:
                reports.append((what, target, arguments))
    if not reports:
        return
    # A herdr that restarted has forgotten the view together with the tokens.
    # It goes first, so that a view that was refused is asked for again.
    herdr.view("agent.view.set", {
        "label": VIEW_LABEL,
        "filter": {"op": "exists", "field": {"token": "nexus_rank"}},
        "sort": [{"field": {"token": "nexus_rank"}}, {"field": "workspace_order"}],
    })
    report_all(herdr, reports)


def clear(session):
    herdr = Herdr(session)
    workspaces, panes, _ = herdr.snapshot()
    herdr.view("agent.view.clear", {})
    report_all(herdr, [
        (what, entry[what + "_id"], arguments)
        for what, entries, owned in (("workspace", workspaces, WORKSPACE_TOKENS), ("pane", panes, PANE_TOKENS))
        for entry in entries
        for arguments in [changes(entry.get("tokens") or {}, {}, owned)]
        if arguments
    ])


def report_all(herdr, reports):
    """Reports each, and fails at the end when one was refused: a workspace may have closed since."""
    refused = None
    for what, target, arguments in reports:
        try:
            herdr.report(what, target, arguments)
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

    hides_tasks = "{ starts_with = %s, hide = true }" % json.dumps(TASK_MARK, ensure_ascii=False)
    own_name = token("workspace", "rules = [%s]" % ", ".join([
        "{ equals = %s, hide = true }" % json.dumps(primary),
        hides_tasks,
        "{ starts_with = %s, %s, bold = true }" % (json.dumps(mate), color(NAME_COLOR)),
    ]))
    spaces = [[token("$nexus_%d" % number, color(value))] for number, (value, _) in enumerate(PICTURE, 1)]
    spaces.append(
        [own_name, token("$nexus_name", color(NAME_COLOR), "bold = true")]
        + [token("$nexus_" + state, color(value)) for state, value in COLORS.items()])
    # Until the view is set, and once it is cleared, herdr lists every agent.
    agents = [
        [token("$nexus_what", color(NAME_COLOR), "bold = true"), token("workspace", "rules = [%s]" % hides_tasks)],
        [token("$nexus_state", color(COLORS["working"]), "rules = [%s]" % ", ".join([
            "{ equals = %s, %s }" % (json.dumps(NEEDS_YOU), color(COLORS["needs"])),
            "{ equals = %s, %s }" % (json.dumps(CHECKS_RUNNING), color(COLORS["merge"])),
        ])), token("$nexus_who", "dim = true")],
    ]
    lines = [BLOCK_START]
    for table, rows in (("spaces", spaces), ("agents", agents)):
        lines += ["[ui.sidebar.%s]" % table, "rows = [", *("  [%s]," % ", ".join(row) for row in rows), "]"]
    return "\n".join(lines + [BLOCK_END]) + "\n"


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
    try:
        if command == "sync":
            sync(rest[0], primary, mate)
        elif command == "clear":
            clear(rest[0])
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
