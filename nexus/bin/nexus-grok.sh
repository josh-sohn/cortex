#!/usr/bin/env bash
# nexus-grok.sh - prints the Nexus row for the status line of xAI's Grok, and puts the one section that asks for it into Grok's settings.
#
# Usage: nexus-grok.sh settings [--check | --apply | --remove]   (reached as `nexus grok`)
#        nexus-grok.sh row
#        nexus-grok.sh -h | --help
#
#   settings  prints the one section for Grok's settings file, and changes
#             nothing. --check says whether the file has it for this home, and
#             ends with 1 when not. --apply adds it after copying the file to
#             <file>.bak-<epoch>, renews one of an earlier run or another home
#             where it stands, and refuses a file with a status line of its
#             own. --remove takes it out again after a copy of its own, and
#             leaves the rest as it was. A link stays a link. Grok reads the
#             file when it starts
#   row       run by Grok, with its JSON on standard input: prints one row
#
# The file is config.toml in GROK_HOME, or in ~/.grok without it.
#
# The home is the repository this file is in, whatever FM_HOME says: the row
# is run by any session of Grok on the machine, a worker's too, which inherits
# that variable. Grok has one such setting for all its sessions, so one home
# at a time has the row, and only its main session: with the word `protoss` in
# the home's config/nexus-theme, a session that stands in the home gets the
# name, the model, the Observatory's keys, how many cards need the owner and
# the title of one, the energy until Grok compacts, and the weekly limit when
# state/nexus-limits.json has a reading of the grok plan. Every other session
# gets the model, the folder and the energy. What Grok does not say is left
# out. A card that opened or was rewritten in the last minute is marked `new`.
#
# The row is without colors, because Grok's page does not say whether it shows
# them. The word `dark` or `light` in config/nexus-grok-colors, after the
# ground of the window, turns them on from the next row.
#
# The row fits COLUMNS, or else the terminal's width, or else 80 columns. It
# writes nothing, and when it cannot be drawn it prints nothing: Grok would
# show an error in its place. What it says and what goes first in a narrow
# window is decided in .agents/skills/nexus-protoss/. The row needs Node 22.18
# or later, and the settings need python3.
#
# Exit status: row always 0; otherwise 0 done, 1 refused, or not there for
# --check, and 2 usage error.
#
# Regression tests: nexus/tests/grok.test.sh.
set -u

PROG=nexus-grok.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
CODE=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)

row() {
  local size node
  node=$(command -v node) || exit 0
  if [ -z "${COLUMNS:-}" ]; then
    size=$({ stty size < /dev/tty; } 2>/dev/null) || size=
    COLUMNS=${size#* }
  fi
  COLUMNS=$COLUMNS "$node" "$CODE/.agents/skills/nexus-protoss/grok/nexus-protoss-grok.ts" 2>/dev/null
  exit 0
}

settings() {  # show | check | apply | remove
  local file=${GROK_HOME:-${HOME:-}/.grok}/config.toml python=/usr/bin/python3
  if [ "$1" = apply ] && [ -e "$CODE/.fm-secondmate-home" ]; then
    echo "$PROG: $CODE is a second mate's home, and the row is the primary's; nothing was changed" >&2
    exit 1
  fi
  [ -x "$python" ] || python=$(command -v python3) || {
    echo "$PROG: python3 is needed and was not found" >&2
    exit 1
  }
  # -B: no compiled copy is left in the repository.
  "$python" -B "$SCRIPT_DIR/nexus_grok.py" "$1" "$CODE" "$file" || exit 1
  [ "$1" = apply ] || return 0
  [ "$(tr -d '[:space:]' 2>/dev/null < "$CODE/config/nexus-theme")" = protoss ] ||
    echo "it is a plain row until $CODE/config/nexus-theme holds the word protoss"
}

case $#:${1:-}:${2:-} in
  1:-h: | 1:--help:) sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}" ;;
  1:row:) row ;;
  1:settings:) settings show ;;
  2:settings:--check | 2:settings:--apply | 2:settings:--remove) settings "${2#--}" ;;
  *) echo "$PROG: say settings, alone or with --check, --apply or --remove; see --help" >&2; exit 2 ;;
esac
