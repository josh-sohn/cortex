#!/usr/bin/env python3
# nexus_grok.py - the one section of Grok's settings file that has it show the Nexus row, and how it gets there and goes again.
#
# Run by nexus-grok.sh, whose header says what a person sees:
#   nexus_grok.py show | check | apply | remove <the home's checkout> <Grok's settings file>
# Only our section is ever written. Grok drops every comment when it saves its
# settings, the two marker lines too, so the section is also known by the
# command it names. TOML lets a table stand once in a file, so a status line of
# the person's own is never added to or replaced.
import json
import os
import re
import shlex
import sys

from nexus_settings import Block, SettingsError, read, replace

REFRESH_SECONDS = 10
# Our section without its marker lines: the table up to the next one or an empty line, with the row of some home as its command.
UNMARKED = re.compile(r"(?:\A|\n)\[ui\.status_line\]\n(?:[^\[\n].*\n)*?command = .*/nexus/bin/nexus-grok\.sh\b.* row\W*\n(?:[^\[\n].*\n)*")
# A status line in any of TOML's spellings, or a `ui` that is written on one line and can take no section.
# The quotes stand as \x22 and \x27: the test that no script starts an agent reads this file as shell.
OWN_STATUS_LINE = re.compile(r"^[^#\n]*\bstatus_line\b|^[ \t]*[\x22\x27]?ui[\x22\x27]?[ \t]*=", re.MULTILINE)
BY_HAND = "remove its status line by hand and run this again, or leave it as it is; nothing was changed"


class Section(Block):
    def around(self, text):
        marked = super().around(text)
        unmarked = None if marked else UNMARKED.search(text)
        return (text[:unmarked.start()], text[unmarked.end():]) if unmarked else marked


SECTION = Section("grok", "the Nexus row")


def section(home):
    command = shlex.join([os.path.join(home, "nexus/bin/nexus-grok.sh"), "row"])
    return ["[ui.status_line]", 'type = "command"', f"command = {json.dumps(command, ensure_ascii=False)}", f"refresh_interval = {REFRESH_SECONDS}"]


def has_section(path, home):
    return os.path.isfile(path) and "\n".join(["", *section(home), ""]) in "\n" + read(path)


def make(path, home):
    if not os.path.isdir(os.path.dirname(path)):
        raise SettingsError(f"there is no folder {os.path.dirname(path)}; start Grok once, then run this again")
    try:
        # Grok's settings can hold keys, so a new file is the owner's alone.
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as handle:
            handle.write("\n" + SECTION.lines(section(home)))
    except OSError as error:
        raise SettingsError(f"cannot make {path}: {error}") from error
    print(f"made {path} with {SECTION.what}")


def apply(path, home):
    if has_section(path, home):
        print(f"{path} has {SECTION.what} already; nothing was changed")
        return
    if not os.path.lexists(path):
        make(path, home)
    else:
        before = read(path)
        # A section of an earlier run, or of another home, is renewed where it stands.
        head, tail = SECTION.around(before) or (before, "")
        if OWN_STATUS_LINE.search(head + "\n" + tail):
            raise SettingsError(f"{path} has a status line already, or one this command does not understand: {BY_HAND}")
        backup = replace(path, before, head + "\n" + SECTION.lines(section(home)) + tail)
        print(f"added {SECTION.what} to {path}; the file as it was is {backup}")
    print("to go back: nexus grok settings --remove")
    print("Grok reads the file when it starts, so start it again")


def main(command, home, path):
    try:
        if command == "show":
            sys.stdout.write(SECTION.lines(section(home)))
        elif command == "check":
            return 0 if has_section(path, home) else 1
        elif command == "apply":
            apply(path, home)
        elif command == "remove":
            SECTION.remove(path)
    except SettingsError as error:
        print(f"nexus-grok.sh: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main(*sys.argv[1:]))
