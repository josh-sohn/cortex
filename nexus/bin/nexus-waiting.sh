#!/usr/bin/env bash
# nexus-waiting.sh - keeps the short list of what waits for the owner, which the Protoss screen shows above the prompt.
#
# Usage: nexus-waiting.sh add <key> "<words>"     (reached as `nexus waiting`)
#        nexus-waiting.sh done <key>
#        nexus-waiting.sh list
#        nexus-waiting.sh -h | --help
#
#   add    puts an item at the end of the list; a key that is in it already
#          keeps its place and gets the new words
#   done   takes the item out; a key that is not in the list changes nothing
#   list   prints each item as <key>, a tab and its words, in the order added
#
# <key> is lowercase letters, digits and dashes, at most 40 characters,
# starting with a letter or digit. <words> is one line of text: runs of blanks
# become one space, and a line break or any other control character is refused.
#
# The screen is also read by the tools that type into the primary's window, and
# they take some phrases for a turn that is still running. Words that hold one,
# such as `esc to interrupt`, are refused, because they would keep every message
# from being delivered for as long as the item stays. bin/fm-composer-lib.sh
# owns the phrases, and its own matcher is what is asked.
#
# The list is <home>/state/nexus-waiting, one `<key><tab><words>` line per item.
# It is replaced as a whole and under a lock, so a reader never sees half of it
# and two changes at once both count. The home is FM_HOME, which defaults to
# the repository this file is in. The list can be kept with or without the
# screen; nexus/docs/launcher.md describes the screen and how it is switched on.
#
# Exit status: 0 done; 1 the list could not be read or changed; 2 usage error.
set -u

PROG=nexus-waiting.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_HOME=${FM_HOME:-$CODE_ROOT}
STATE=$FM_HOME/state
LIST=$STATE/nexus-waiting
LOCK=$STATE/.nexus-waiting.lock
LOCK_SECONDS=5

usage() {
  sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
}

die_usage() {
  echo "$PROG: $*; see --help" >&2
  exit 2
}

die() {
  echo "$PROG: $*" >&2
  exit 1
}

check_key() {  # <key>
  case $1 in
    '' | *[!a-z0-9-]* | -*) die_usage "a key is lowercase letters, digits and dashes, starting with a letter or digit" ;;
  esac
  [ "${#1}" -le 40 ] || die_usage "a key has at most 40 characters"
}

# Sets WORDS to the text as the list holds it, or refuses it.
WORDS=
clean_words() {  # <words>
  local harness
  if printf '%s' "$1" | LC_ALL=C tr '\t' ' ' | LC_ALL=C grep -q '[[:cntrl:]]' || [[ $1 == *$'\n'* ]]; then
    die_usage "the words are one line of plain text"
  fi
  WORDS=$(printf '%s' "$1" | awk '{ $1 = $1; print }')
  [ -n "$WORDS" ] || die_usage "say in a few words what waits"
  # shellcheck source=bin/fm-composer-lib.sh
  . "$CODE_ROOT/bin/fm-composer-lib.sh"
  # The two ways the primary's window is read: as Claude Code's, and with no
  # harness named.
  for harness in claude ''; do
    if printf '%s' "$WORDS" | fm_busy_lines_match "$harness"; then
      die_usage "the tools that read this window would take these words for a running turn; use others"
    fi
  done
}

# change <awk program> [<key> <words>]: replaces the list with what the program
# prints for it. The words reach awk through the environment, because -v would
# read a backslash in them as an escape.
change() {
  local program=$1 next
  # shellcheck source=bin/fm-wake-lib.sh
  . "$CODE_ROOT/bin/fm-wake-lib.sh"
  fm_lock_acquire_wait_max "$LOCK" "$LOCK_SECONDS" || die "the list is being changed by another call; try again"
  trap 'fm_lock_release "$LOCK"' EXIT
  next=$(mktemp "$STATE/.nexus-waiting.XXXXXX") || die "cannot write in $STATE"
  if ! { [ ! -f "$LIST" ] || cat -- "$LIST"; } |
    ITEM_KEY=${2:-} ITEM_WORDS=${3:-} awk -F '\t' "$program" > "$next" || ! mv -f -- "$next" "$LIST"; then
    rm -f -- "$next"
    die "cannot replace $LIST"
  fi
}

COMMAND=${1:-}
case $COMMAND in
  -h | --help) usage; exit 0 ;;
  add) [ "$#" -eq 3 ] || die_usage "add takes a key and its words, the words in quotes" ;;
  done) [ "$#" -eq 2 ] || die_usage "done takes one key" ;;
  list) [ "$#" -eq 1 ] || die_usage "list takes nothing" ;;
  *) die_usage "say add, done or list" ;;
esac
[ -d "$STATE" ] || die "$FM_HOME has no state folder, so it is not a home"

# shellcheck disable=SC2016 # The programs are awk's.
case $COMMAND in
  add)
    check_key "$2"
    clean_words "$3"
    change '
      BEGIN { item = ENVIRON["ITEM_KEY"] "\t" ENVIRON["ITEM_WORDS"] }
      $1 == ENVIRON["ITEM_KEY"] { print item; found = 1; next }
      { print }
      END { if (!found) print item }' "$2" "$WORDS"
    ;;
  done)
    check_key "$2"
    [ ! -f "$LIST" ] || change '$1 != ENVIRON["ITEM_KEY"]' "$2"
    ;;
  list)
    [ ! -f "$LIST" ] || cat -- "$LIST" || die "cannot read $LIST"
    ;;
esac
