#!/usr/bin/env python3
# nexus_recommended.py - compares this computer with the recommended settings and, when told to, brings it to them.
#
# Run by nexus-settings.sh, whose header says what a person sees. A new text is
# worked out in full before a file is touched, so the look without --apply and
# the change with it cannot differ. The lines of the sidebar and the board are
# added by their own commands, to a copy in a temporary folder.
import difflib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

from nexus_settings import SettingsError, replace

BIN = os.path.dirname(os.path.abspath(__file__))
SETTINGS = os.path.join(os.path.dirname(BIN), "settings")
USER = os.path.expanduser("~")
HOME = os.environ["FM_HOME"]

BLOCK_START = ">>> nexus recommended: added by nexus settings recommended --apply"
BLOCK_END = "<<< nexus recommended"

FONT_FILES = "HackNerdFont"
FONT_FOLDERS = [os.path.join(USER, "Library/Fonts"), "/Library/Fonts", os.path.join(USER, ".local/share/fonts"),
                os.path.join(USER, ".fonts"), "/usr/local/share/fonts", "/usr/share/fonts"]
PROGRAMS = [
    ("wezterm", "WezTerm", "brew install --cask wezterm, or https://wezterm.org"),
    ("herdr", "herdr", "brew install herdr, or https://herdr.dev"),
    ("claude", "Claude Code", "https://claude.com/claude-code"),
]

# A table that herdr.toml has too, as a header or as a key of the file's top.
# The quotes stand as \x22 and \x27: the test that no script starts an agent reads this file as shell.
QUOTE = r"[\x22\x27]?"
OWN_TABLE = re.compile(r"^[ \t]*(?:\[[ \t]*Q(?:ui|theme)Q[ \t]*(?:\.[ \t]*QcustomQ[ \t]*)?\]|Q(?:ui|theme)Q[ \t]*[.=])".replace("Q", QUOTE),
                       re.MULTILINE)
TOML_LINE = re.compile(r"^\s*(?:\[\s*([\w.-]+)\s*\]|([\w-]+)\s*=\s*(\x22[^\x22]*\x22|[^#]*?))\s*(?:#.*)?$")
LUA_CONFIG = re.compile(r"^local config\s*=", re.MULTILINE)
LUA_RETURN = re.compile(r"^return config[ \t]*;?\s*\Z", re.MULTILINE)


class LeftAlone(Exception):
    """Why a file is not changed, for the person who runs the command."""


def recommended(name):
    with open(os.path.join(SETTINGS, name), encoding="utf-8") as handle:
        return handle.read()


def read(path):
    """The file's text, or None when there is none."""
    if not os.path.lexists(path):
        return None
    if not os.path.isfile(path):
        raise LeftAlone("it is not a file, or a link to none")
    try:
        with open(path, encoding="utf-8", newline="") as handle:
            return handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise LeftAlone("it cannot be read: %s" % error)


def split_at_block(text, comment):
    """The text before and after the block of an earlier run, or None without one."""
    start, end = "%s %s\n" % (comment, BLOCK_START), "%s %s\n" % (comment, BLOCK_END)
    if BLOCK_START not in text and BLOCK_END not in text:
        return None
    if text.count(start) != 1 or text.count(end) != 1 or text.index(end) < text.index(start):
        raise LeftAlone("the block an earlier run added is no longer whole")
    return text[:text.index(start)], text[text.index(end) + len(end):]


def block(name, comment):
    return "%s %s\n%s%s %s\n" % (comment, BLOCK_START, recommended(name), comment, BLOCK_END)


# --- WezTerm -----------------------------------------------------------------


def wezterm_file():
    named = os.environ.get("WEZTERM_CONFIG_FILE")
    if named:
        return named
    in_home = os.path.join(USER, ".wezterm.lua")
    return in_home if os.path.lexists(in_home) else os.path.join(config_folder(), "wezterm", "wezterm.lua")


def wezterm_text(before):
    ours = block("wezterm.lua", "--")
    if before is None:
        return 'local config = require("wezterm").config_builder()\n\n%s\nreturn config\n' % ours
    around = split_at_block(before, "--")
    if around:
        return around[0] + ours + around[1]
    end = LUA_RETURN.search(before)
    if not end or not LUA_CONFIG.search(before):
        raise LeftAlone("it does not make a `local config` and end in `return config`, so there is no known place for the "
                        "settings; they are in %s" % os.path.join(SETTINGS, "wezterm.lua"))
    return before[:end.start()] + ours + "\n" + before[end.start():]


# --- herdr -------------------------------------------------------------------


def herdr_file():
    return os.environ.get("HERDR_CONFIG_PATH") or os.path.join(config_folder(), "herdr", "config.toml")


def toml_values(text):
    """The plain values of a settings file, as {(table, key): value as written}."""
    values, table = {}, ""
    for line in text.splitlines():
        found = TOML_LINE.match(line)
        if found and found[1]:
            table = found[1]
        elif found:
            values[table, found[2]] = found[3]
    return values


def herdr_text(before):
    """The text with the block, and what is wrong when it cannot have one."""
    ours = block("herdr.toml", "#")
    try:
        before = before or ""
        around = split_at_block(before, "#")
        if OWN_TABLE.search("".join(around) if around else before):
            has = toml_values(before)
            missing = ["[%s] %s = %s" % (*place, value) for place, value in toml_values(ours).items() if has.get(place) != value]
            if not missing:
                return before, None
            return before, "it has a [ui] or [theme] of its own, and a file can have each only once. Set there by hand:\n" + "\n".join(
                "    " + line for line in missing)
    except LeftAlone as reason:
        return before, str(reason)
    if around:
        return around[0] + ours + around[1], None
    if before:
        before += "\n" if before.endswith("\n") else "\n\n"
    return before + ours, None


def with_part(text, part):
    """The text with the lines that part's own command adds, and why not when it refuses."""
    def settings(*arguments):
        return subprocess.run([os.path.join(BIN, "nexus-%s.sh" % part), "settings", *arguments], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, encoding="utf-8")

    lines = settings()
    if lines.returncode != 0:
        return text, lines.stderr.strip()
    if lines.stdout in text:
        return text, None
    with tempfile.TemporaryDirectory(prefix="nexus-settings.") as folder:
        path = os.path.join(folder, "config.toml")
        with open(path, "w", encoding="utf-8", newline="") as handle:
            handle.write(text)
        # Lines of another version make room for these.
        steps = ["--remove", "--apply"] if lines.stdout.split("\n", 1)[0] in text else ["--apply"]
        for step in steps:
            done = settings(step, path)
            if done.returncode != 0:
                return text, done.stderr.strip().replace(path, "the file")
        return read(path), None


# --- the home and Claude Code ------------------------------------------------


def config_folder():
    return os.environ.get("XDG_CONFIG_HOME") or os.path.join(USER, ".config")


def home_rows():
    """(kind, name, value, what it does) for each line of home.tsv."""
    for line in recommended("home.tsv").splitlines():
        place, value, meaning = line.split("\t")
        kind, name = place.split("/")
        yield kind, name, value, meaning


def claude_environment():
    path = os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(USER, ".claude"), "settings.json")
    try:
        settings = json.loads(read(path) or "{}")
        return path, dict(settings.get("env") or {})
    except (LeftAlone, ValueError, TypeError, AttributeError):
        return path, {}


# --- the run -----------------------------------------------------------------


class Run:
    def __init__(self, apply):
        self.apply = apply
        self.way_back = []
        self.changes = 0
        self.failed = False

    def leave(self, path, reason):
        self.failed = True
        print("left alone: %s: %s" % (path, reason))

    def file(self, path, before, after):
        if before == after:
            print("as recommended: %s" % path)
            return
        self.changes += 1
        target = os.path.realpath(path)
        shown = path if target == path else "%s, which is %s" % (path, target)
        if not self.apply:
            print("would %s: %s" % ("make" if before is None else "change", shown))
            lines = after.splitlines() if before is None else difflib.unified_diff(
                before.splitlines(), after.splitlines(), "as it is", "as recommended", n=1, lineterm="")
            for line in lines:
                print("    " + line)
            return
        # Said before the first byte is written, so that a wrong file is named even when the run ends here.
        print("about to write: %s" % shown, flush=True)
        try:
            if before is None:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path, "x", encoding="utf-8", newline="") as handle:
                    handle.write(after)
                print("made: %s" % path)
                self.way_back.append("rm %s" % shlex.quote(path))
            else:
                backup = replace(path, before, after)
                print("changed: %s; the file as it was is %s" % (path, backup))
                self.way_back.append("cp %s %s" % (shlex.quote(backup), shlex.quote(path)))
        except (OSError, SettingsError) as error:
            self.leave(path, str(error))

    def wezterm(self):
        path = wezterm_file()
        try:
            before = read(path)
            self.file(path, before, wezterm_text(before))
        except LeftAlone as reason:
            self.leave(path, reason)

    def herdr(self):
        path = herdr_file()
        try:
            before = read(path)
        except LeftAlone as reason:
            self.leave(path, reason)
            return
        after, *reasons = herdr_text(before)
        for part in ("sidebar", "board"):
            after, reason = with_part(after, part)
            reasons.append(reason)
        # One part that cannot go in does not keep the others out.
        for reason in filter(None, reasons):
            self.leave("a part of " + path, reason)
        if before != after or not any(reasons):
            self.file(path, before, after)

    def switch(self, name, value, meaning):
        path = os.path.join(HOME, "config", name)
        try:
            has = read(path)
        except LeftAlone as reason:
            self.leave(path, reason)
            return
        # An empty value is a switch that is on while the file exists.
        if has is not None and value and has.strip() != value:
            self.leave(path, "it says %s, and %s is recommended: %s" % (json.dumps(has.strip()), value, meaning))
        else:
            self.file(path, has, has if has is not None else value + "\n" if value else "")
            print("  " + meaning)


def missing_programs():
    for command, name, source in PROGRAMS:
        if not shutil.which(command) and not (command == "wezterm" and os.path.exists("/Applications/WezTerm.app")):
            yield "%s is not installed: %s" % (name, source)
    if not any(name.startswith(FONT_FILES) for folder in FONT_FOLDERS for _, _, names in os.walk(folder, followlinks=True) for name in names):
        yield "the font Hack Nerd Font is not installed: brew install --cask font-hack-nerd-font, or https://www.nerdfonts.com"


def grok_row():
    """What to do for the Nexus row on Grok: its settings are changed only by the command that owns them."""
    program, command = "grok", os.path.join(BIN, "nexus-grok.sh")
    if shutil.which(program) and subprocess.run([command, "settings", "--check"], stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode != 0:
        yield "Grok does not show the Nexus row of this home: nexus grok settings --apply"


def main(arguments):
    run = Run(arguments == ["--apply"])
    run.wezterm()
    run.herdr()
    by_hand = [*missing_programs(), *grok_row()]
    for kind, name, value, meaning in home_rows():
        if kind == "config":
            run.switch(name, value, meaning)
            continue
        path, environment = claude_environment()
        if environment.get(name) != value:
            by_hand.append('in %s, under "env", set "%s": "%s". %s' % (path, name, value, meaning))
    if by_hand:
        print("\nby hand:")
        for line in by_hand:
            print("  - " + line)
    if run.way_back:
        print("\nto go back:")
        for line in run.way_back:
            print("  " + line)
        print("\nWezTerm reads its file by itself. A herdr that is running reads its own at: herdr server reload-config")
    elif run.changes and not run.apply:
        print("\nnothing was changed; --apply makes these changes")
    return 1 if run.failed else 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main(sys.argv[1:]))
