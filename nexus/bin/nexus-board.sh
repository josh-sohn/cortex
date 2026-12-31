#!/usr/bin/env bash
# nexus-board.sh - opens the Observatory, the full-screen board of what is next, working, needs the owner or awaits merge.
#
# Usage: nexus-board.sh                               (reached as `nexus board`)
#        nexus-board.sh settings [--apply <file> | --remove <file>]
#        nexus-board.sh -h | --help
#
#   (nothing)  opens the Observatory in this terminal until escape or q. Without
#              config/nexus-board in the home it says so and does nothing
#   settings   prints the lines for herdr's own settings file that open it over
#              the chat with the prefix, then a, or with alt+a. --apply adds
#              them to <file> after copying it to <file>.bak-<epoch>, and
#              refuses a file that uses either already. --remove takes them out
#              again and leaves the rest as it is, after a copy of its own.
#              Neither makes herdr read the file: that is
#              `herdr server reload-config`, run by a person
#
# The home is FM_HOME, which defaults to the repository this file is in. Only
# the primary's has one: a second mate's home is refused. The homes read
# are that one and every home on this machine that its data/secondmates.md
# names. The herdr session is HERDR_SESSION, or `default`.
#
# The Observatory changes no record, asks no model and runs only while it is
# open. A key press in it can type one line into the primary's own chat, never
# while the prompt there holds text: nexus/bin/nexus_board.py owns the lines
# and the one small file it keeps, and nexus/bin/nexus-board-lib.sh how a line
# gets there. nexus/docs/second-mates.md describes what a person sees and how
# it is switched. Needs python3 and jq.
#
# Exit status: 0 done, or switched off; 1 refused, or a file could not be read
# or changed; 2 usage error.
set -u

PROG=nexus-board.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
FM_HOME=${FM_HOME:-$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)}

die() {
  echo "$PROG: $*" >&2
  exit 1
}

# engine <argument>...: the part in python, with the name herdr shows for a second mate's home.
engine() {
  # shellcheck source=nexus/bin/nexus-cards-lib.sh
  . "$SCRIPT_DIR/nexus-cards-lib.sh"
  # shellcheck source=nexus/bin/nexus-herdr-labels-lib.sh
  . "$SCRIPT_DIR/nexus-herdr-labels-lib.sh"
  export NEXUS_BOARD_MATE=$NEXUS_HERDR_LABELS_MATE
  nexus_cards_python "$SCRIPT_DIR/nexus_board.py" "$@"
}

case $#:${1:-} in
  1:-h | 1:--help) sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
  0:)
    if [ ! -e "$FM_HOME/config/nexus-board" ]; then
      echo "the Observatory is switched off: there is no $FM_HOME/config/nexus-board"
      exit 0
    fi
    [ ! -e "$FM_HOME/.fm-secondmate-home" ] || die "$FM_HOME is a second mate's home, and only the primary's has an Observatory"
    [ -d "$FM_HOME/state" ] || die "$FM_HOME has no state folder, so it is not a home"
    [ -t 0 ] && [ -t 1 ] || die "the Observatory needs a terminal"
    engine show "$FM_HOME" "${HERDR_SESSION:-default}"
    ;;
  1:settings) engine settings "$FM_HOME" ;;
  3:settings)
    case $2 in
      --apply | --remove) engine "${2#--}" "$FM_HOME" "$3" ;;
      *) echo "$PROG: settings takes nothing, --apply <file> or --remove <file>; see --help" >&2; exit 2 ;;
    esac
    ;;
  *) echo "$PROG: say nothing or settings; see --help" >&2; exit 2 ;;
esac
