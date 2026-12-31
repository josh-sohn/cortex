#!/usr/bin/env python3
# nexus_reader.py - runs one short separate session of Claude Code that can only read the owner's connections, and returns what it answered and what it was shown.
#
# Used by the message checks:
#   ask(folder, model, instructions, question, shape, connections, seconds) -> Told
#   account(folder)   the connections of the owner's Claude account and the state
#                     of each, without a session and so without a model
#
# What keeps such a session to reading, each by itself:
#   its tools     it is started as an agent whose tools are the reading tools
#                 of the connections it is given, which nexus_sources.py lists,
#                 and nothing else, so no other tool exists in it: no shell, no
#                 file tool, nothing that sends, posts, reacts, marks, labels
#                 or drafts
#   permission    only the same list is allowed, in the mode that refuses
#                 everything else and never asks
#   connections   only the addresses of the connections asked for are reached
#   surroundings  no settings, hooks, skills or instructions of the owner or of
#                 a home, and an empty folder of its own as the place it runs in
#   the plan      it gets a handful of variables of this environment and never an
#                 API key, and an answer that was not given on the plan's sign-in
#                 is refused
# What the session says it was started with is compared with this at the end, and
# anything more makes the answer worthless.
#
# The session keeps no transcript. Its folder, and the connection logs Claude
# Code writes for that folder, are deleted when it ends and before the next one.
import contextlib
import dataclasses
import json
import os
import re
import shutil
import signal
import subprocess

ANSWER_TOOL = "StructuredOutput"
AGENT = "nexus-reader"
FLAGS = ("-p", "--output-format", "stream-json", "--verbose", "--no-session-persistence", "--restricted",
         "--permission-mode", "dontAsk", "--permission-prompts", "none", "--disable-slash-commands", "--no-chrome",
         "--tools", "")
ACCOUNT_SECONDS = 20
PASSED_ON = ("HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG", "CLAUDE_CONFIG_DIR")

# Why a session did not give an answer: a word, what happened, and what it takes.
REASONS = {
    "missing": ("Claude Code was not found.", "Install Claude Code, or put it on the PATH Nexus is started with."),
    "time": ("The check took too long and was stopped.", "Nothing if it was once. If it stays, Nexus has to look at it."),
    "sign-in": ("Claude Code is not signed in to your plan.", "Run claude auth login once in a terminal."),
    "limit": ("The usage limit of your plan is reached.", "Nothing. The checks go on when the limit resets."),
    "connection": ("The connection does not answer, or asks to be connected again.",
                   "Open claude.ai, Settings, Connectors, and connect it again."),
    "tools": ("The session had more than the reading tools, so its answer was thrown away.",
              "Nexus has to look at it: Claude Code may have changed."),
    "calls": ("The session did not search the way it was told.", "Nexus has to look at it if it stays."),
    "answer": ("What came back did not have the agreed form.", "Nexus has to look at it if it stays."),
    "settings": ("The settings or the rules of the message checks cannot be read.", "Nexus has to put them right."),
    "ended": ("The session ended with an error.", "Nexus has to look at it if it stays."),
}


# The sessions that run now, by the id of their process group.
RUNNING = {}


class Stopped(Exception):
    """There is no answer; `why` is a word of REASONS and never text from a message."""

    def __init__(self, why):
        super().__init__(REASONS[why][0])
        self.why = why


@dataclasses.dataclass(frozen=True)
class Connection:
    id: str
    server: str          # its name in the name of a tool
    host: str            # where it is reached
    tools: tuple         # its reading tools, and no others


@dataclasses.dataclass
class Call:
    connection: str
    tool: str
    given: dict
    is_error: bool = True
    text: str = ""


@dataclasses.dataclass
class Told:
    answer: dict
    calls: list
    tokens_in: int
    tokens_out: int


def tool_names(connections):
    return [f"mcp__{each.server}__{tool}" for each in connections for tool in each.tools]


def command(agent_file, model, shape, connections):
    settings = {"allowedMcpServers": [{"serverUrl": f"https://{each.host}/*"} for each in connections], "disableAllHooks": True}
    return ["claude", *FLAGS, "--model", model, "--settings", json.dumps(settings), "--agents", agent_file, "--agent", AGENT,
            "--allowedTools", ",".join(tool_names(connections)), "--json-schema", json.dumps(shape)]


def forget(folder):
    """Deletes a session's folder and what Claude Code keeps outside it under that folder's name."""
    named = re.sub(r"[^A-Za-z0-9]", "-", os.path.join(os.path.realpath(folder), "empty"))
    settings = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    for place in (os.path.join(settings, "projects"), os.path.expanduser("~/Library/Caches/claude-cli-nodejs"),
                  os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "claude-cli-nodejs")):
        shutil.rmtree(os.path.join(place, named), ignore_errors=True)
    shutil.rmtree(folder, ignore_errors=True)


def run(words, folder, question, seconds):
    """Runs Claude Code to its end or to the limit, and returns what it printed."""
    environment = {name: os.environ[name] for name in PASSED_ON if name in os.environ}
    # Without this a session starts before its connections are there.
    environment["MCP_CONNECTION_NONBLOCKING"] = "0"
    try:
        session = subprocess.Popen(
            words, cwd=folder, env=environment, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            start_new_session=True, encoding="utf-8", errors="replace")
    except OSError:
        raise Stopped("missing") from None
    RUNNING[session.pid] = os.path.dirname(folder)
    try:
        return session.communicate(question, timeout=seconds)[0]
    except subprocess.TimeoutExpired:
        raise Stopped("time") from None
    finally:
        end(session.pid)
        session.wait()
        RUNNING.pop(session.pid, None)


def end(group):
    with contextlib.suppress(ProcessLookupError, PermissionError):
        os.killpg(group, signal.SIGKILL)


def stop(status):
    """Ends this process and every session it runs, at once."""
    for group, folder in list(RUNNING.items()):
        end(group)
        forget(folder)
    os._exit(status)


def events_of(printed):
    for line in printed.splitlines():
        with contextlib.suppress(ValueError):
            event = json.loads(line)
            if isinstance(event, dict):
                yield event


def blocks_of(event):
    content = event["message"].get("content")
    return content if isinstance(content, list) else []


def why_it_ended(result):
    """The word for an error Claude Code itself reports."""
    said = str(result.get("result") or "").lower()
    if re.search(r"log ?in|sign ?in|authenticat|oauth|\b401\b", said):
        return "sign-in"
    if re.search(r"limit|quota|\b429\b", said):
        return "limit"
    return "ended"


def check_start(start, connections):
    """Refuses a session that was not started as this file says."""
    allowed = {*tool_names(connections), ANSWER_TOOL}
    tools = set(start.get("tools") or [])
    if tools - allowed or start.get("permissionMode") != "dontAsk" or start.get("apiKeySource") != "none":
        raise Stopped("tools")


def read_stream(printed, connections):
    start, result, calls = None, None, {}
    for event in events_of(printed):
        kind = event.get("type")
        if kind == "system" and event.get("subtype") == "init":
            start = event
        elif kind == "assistant":
            for block in blocks_of(event):
                if block.get("type") == "tool_use":
                    calls[block["id"]] = Call("", block["name"], block.get("input") or {})
        elif kind == "user":
            for block in blocks_of(event):
                if block.get("type") == "tool_result" and block.get("tool_use_id") in calls:
                    call, content = calls[block["tool_use_id"]], block.get("content")
                    call.is_error = bool(block.get("is_error"))
                    call.text = content if isinstance(content, str) else "".join(
                        part.get("text", "") for part in content or [] if isinstance(part, dict))
        elif kind == "result":
            result = event
    if result is None or start is None:
        raise Stopped("ended")
    check_start(start, connections)
    if result.get("is_error") or result.get("subtype") != "success":
        raise Stopped(why_it_ended(result))
    named = {each.server: each.id for each in connections}
    made = []
    for call in calls.values():
        if call.tool.startswith("mcp__"):
            server, _, call.tool = call.tool[len("mcp__"):].partition("__")
            call.connection = named.get(server, "")
            made.append(call)
    return start, result, made


@contextlib.contextmanager
def empty_folder(folder):
    """A folder of its own with an empty one in it to run in, both gone afterwards."""
    forget(folder)
    empty = os.path.join(folder, "empty")
    os.mkdir(folder, 0o700)
    os.mkdir(empty, 0o700)
    try:
        yield empty
    finally:
        forget(folder)


def account(folder):
    """The connections of the owner's Claude account as {host: (name, state)}, or None when Claude Code does not say.

    A state is "there", "sign-in" or, for anything else, what Claude Code says of it. A list without any
    connection is as none: it looks the same when the computer is offline or signed out.
    """
    with empty_folder(folder) as empty:
        printed = run(["claude", "mcp", "list"], empty, "", ACCOUNT_SECONDS)
    found = {}
    for line in printed.splitlines():
        # Such as `claude.ai Slack: https://mcp.slack.com/mcp - ✔ Connected`.
        said = re.fullmatch(r"claude\.ai (.{1,60}?): https://([\w.-]+)\S* - \W*(.*?)\s*", line)
        if said:
            words = said[3].lower()
            found[said[2]] = (said[1], "there" if words == "connected" else "sign-in" if "authenticat" in words else said[3][:60])
    return found or None


def is_signed_in(folder):
    """Whether Claude Code is signed in to a plan, whose connections it then has."""
    with empty_folder(folder) as empty:
        try:
            said = json.loads(run(["claude", "auth", "status"], empty, "", ACCOUNT_SECONDS))
        except ValueError:
            return False
    return isinstance(said, dict) and said.get("loggedIn") is True and said.get("authMethod") == "claude.ai"


def ask(folder, model, instructions, question, shape, connections, seconds):
    """One session: what it was asked, answered in `shape`, with the calls it made on the way."""
    with empty_folder(folder) as empty:
        agent_file = os.path.join(folder, "reader.json")
        # In a file: what is on a command line can be read by every program of this computer.
        with open(os.open(agent_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as file:
            json.dump({AGENT: {"description": "Reads messages", "prompt": instructions, "tools": tool_names(connections)}}, file)
        start, result, calls = read_stream(run(command(agent_file, model, shape, connections), empty, question, seconds), connections)
    there = set(start.get("tools") or [])
    if not there & set(tool_names(connections[:1])):
        raise Stopped("connection")
    answer = result.get("structured_output")
    if not isinstance(answer, dict):
        raise Stopped("answer")
    used = result.get("usage") or {}
    return Told(answer, calls, sum(int(used.get(name) or 0) for name in (
        "input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")), int(used.get("output_tokens") or 0))
