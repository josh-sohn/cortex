#!/usr/bin/env python3
# nexus_settings.py - adds a marked block of lines to herdr's settings file and takes it out again, each after a copy.
#
# Imported by nexus_sidebar.py and nexus_board.py, which own what their block
# says. A block stands between two lines of its own:
#   # >>> nexus <name>: added by nexus <name> settings --apply
#   # <<< nexus <name>
# Blocks of different names stay apart, and taking one out leaves the rest of
# the file byte for byte as it was. Nothing here makes herdr read the file.
import os
import time


class SettingsError(Exception):
    """The settings file could not be read or changed; the message says why."""


class Block:
    def __init__(self, name, what):
        """`name` is the command's, and `what` says in a message what the lines are."""
        self.what = what
        self.start = f"# >>> nexus {name}: added by nexus {name} settings --apply"
        self.end = f"# <<< nexus {name}"

    def lines(self, body):
        return "\n".join([self.start, *body, self.end]) + "\n"

    def apply(self, path, body, taken, reason):
        """Adds the block to the file, unless `taken`, a pattern, finds in it what the block would double."""
        before = read(path)
        if taken.search(before):
            raise SettingsError(f"{path} {reason}; nothing was changed")
        # The empty line before the block goes again with it, so a file that did
        # not end in a line break comes back as it was, too.
        backup = replace(path, before, before + "\n" + self.lines(body))
        print(f"added {self.what} to {path}; the file as it was is {backup}")

    def remove(self, path):
        before = read(path)
        start, end = before.find("\n" + self.start), before.find(self.end + "\n")
        if start < 0 or end < start or before.count(self.start) != 1 or before.count(self.end) != 1:
            raise SettingsError(f"{path} does not hold {self.what} as --apply added them; nothing was changed")
        backup = replace(path, before, before[:start] + before[end + len(self.end) + 1:])
        print(f"took {self.what} out of {path}; the file as it was is {backup}")


def read(path):
    if not os.path.isfile(path):
        raise SettingsError(f"{path} is not a file")
    try:
        with open(path, encoding="utf-8", newline="") as handle:
            return handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise SettingsError(f"cannot read {path}: {error}") from error


def replace(path, before, after):
    """Writes the file in place, so its mode and a link to it stay, after a copy."""
    stamp = int(time.time())
    try:
        while True:
            backup = f"{path}.bak-{stamp}"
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
        raise SettingsError(f"cannot change {path}: {error}") from error
    return backup
