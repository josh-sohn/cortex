#!/usr/bin/env bash
# nexus-working.sh - counts the second mates, workers and scouts that are working right now, across this machine's homes.
#
# Usage: nexus-working.sh          (reached as `nexus working`)
#        nexus-working.sh -h | --help
#
# Prints three lines, always in this order:
#
#   archons <n>|-      second mates in the middle of a turn
#   probes <n>|-       ship workers in the middle of a turn
#   observers <n>|-    scouts in the middle of a turn
#
# A `-` means the number could not be read: at least one of that kind could
# not be told. It is never printed as 0.
#
# The homes are the primary, which is FM_HOME or the repository this file is
# in, and every home on this machine that its data/secondmates.md names. A
# second mate on another machine is not counted, and neither is what works in
# its home. In each home every state/<id>.meta is one task, and its `kind` says
# which line it belongs to.
#
# Whether a task is working comes from two sources, asked in this order:
#   1. herdr's own list of agents, one call per herdr session that a record
#      names. A task whose pane is not in the list has ended, whatever its last
#      record says.
#   2. the task's own turn record, read by bin/fm-busy-lib.sh, which owns the
#      format. Where that record says neither working nor idle, herdr's word for
#      the pane decides.
# A task on another terminal manager, or a herdr that does not answer, leaves
# the turn record alone to decide.
#
# Read-only: it writes nothing, sends nothing to a session, contacts no other
# machine and starts no model. The Protoss screen calls it at most every 30
# seconds; nexus/docs/launcher.md describes the screen.
#
# Exit status: 0 the three lines were printed; 1 there is no such home; 2 usage
# error.
set -u
export LC_ALL=C

PROG=nexus-working.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_HOME=${FM_HOME:-$CODE_ROOT}

usage() {
  sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
}

case ${1:-} in
  '') ;;
  -h | --help) usage; exit 0 ;;
  *) echo "$PROG: takes no argument; see --help" >&2; exit 2 ;;
esac
[ -d "$FM_HOME/state" ] || { echo "$PROG: $FM_HOME has no state folder, so it is not a home" >&2; exit 1; }

# shellcheck source=bin/fm-busy-lib.sh
. "$CODE_ROOT/bin/fm-busy-lib.sh"
# shellcheck source=bin/fm-secondmate-registry-lib.sh
. "$CODE_ROOT/bin/fm-secondmate-registry-lib.sh"

ARCHONS=0 PROBES=0 OBSERVERS=0

# HERDR_SESSIONS holds a line per herdr session asked, `<session> ok` or
# `<session> failed`, and HERDR_AGENTS a line per agent, `<session>:<pane>
# <status>`. bash 3.2 has no associative arrays.
HERDR_SESSIONS=$'\n'
HERDR_AGENTS=$'\n'

ask_herdr() {  # <session>
  local answer
  case $HERDR_SESSIONS in *$'\n'"$1 "*) return 0 ;; esac
  if answer=$(HERDR_SESSION="$1" herdr agent list --session "$1" 2>/dev/null) &&
    answer=$(jq -r --arg session "$1" \
      '.result.agents[] | "\($session):\(.pane_id) \(.agent_status)"' <<< "$answer" 2>/dev/null); then
    HERDR_SESSIONS+="$1 ok"$'\n'
    HERDR_AGENTS+=$answer$'\n'
  else
    HERDR_SESSIONS+="$1 failed"$'\n'
  fi
}

# Sets STATUS to herdr's word for a pane, `gone` when herdr answered without
# naming it, or nothing when herdr did not answer.
STATUS=
herdr_status() {  # <session> <pane>
  STATUS=
  ask_herdr "$1"
  case $HERDR_SESSIONS in *$'\n'"$1 failed"$'\n'*) return 0 ;; esac
  STATUS=gone
  case $HERDR_AGENTS in
    *$'\n'"$1:$2 "*)
      STATUS=${HERDR_AGENTS#*$'\n'"$1:$2 "}
      STATUS=${STATUS%%$'\n'*}
      ;;
  esac
}

# Sets VERDICT for one task: working, idle, or unknown.
VERDICT=
read_task() {  # <state folder> <id> <harness> <backend> <herdr session> <pane>
  local record
  STATUS=
  [ "$4" != herdr ] || herdr_status "$5" "$6"
  if [ "$STATUS" = gone ]; then
    VERDICT=idle
    return 0
  fi
  record=$(fm_busy_classify "$4" '' "$3" "$2" "$1")
  case ${record%% *}:$STATUS in
    busy:*) VERDICT=working ;;
    idle:*) VERDICT=idle ;;
    *:working) VERDICT=working ;;
    *:idle | *:done | *:blocked) VERDICT=idle ;;
    *) VERDICT=unknown ;;
  esac
}

# Adds the task read last to its counter, which stays `-` once it is.
tally() {  # <counter name>
  local now=${!1}
  [ "$now" != - ] || return 0
  case $VERDICT in
    working) printf -v "$1" '%s' "$((now + 1))" ;;
    unknown) printf -v "$1" '%s' - ;;
  esac
}

read_home() {  # <home>
  local state=$1/state meta line id kind harness backend session pane
  for meta in "$state"/*.meta; do
    [ -f "$meta" ] || continue
    id=${meta##*/}
    id=${id%.meta}
    kind='' harness='' backend=tmux session='' pane=''
    while IFS= read -r line || [ -n "$line" ]; do
      case $line in
        kind=*) kind=${line#*=} ;;
        harness=*) harness=${line#*=} ;;
        backend=*) backend=${line#*=} ;;
        herdr_session=*) session=${line#*=} ;;
        herdr_pane_id=*) pane=${line#*=} ;;
        remote_host=*) kind=remote ;;
      esac
    done 2>/dev/null < "$meta"
    case $kind in
      secondmate) read_task "$state" "$id" "$harness" "$backend" "$session" "$pane"; tally ARCHONS ;;
      ship) read_task "$state" "$id" "$harness" "$backend" "$session" "$pane"; tally PROBES ;;
      scout) read_task "$state" "$id" "$harness" "$backend" "$session" "$pane"; tally OBSERVERS ;;
    esac
  done
}

read_home "$FM_HOME"
REGISTRY=$FM_HOME/data/secondmates.md
if [ -f "$REGISTRY" ]; then
  while IFS= read -r LINE || [ -n "$LINE" ]; do
    case $LINE in '- '*) ;; *) continue ;; esac
    if ! secondmate_registry_parse_line "$LINE"; then
      # A home that cannot be found may hold working ones.
      PROBES=- OBSERVERS=-
      continue
    fi
    [ "$SECONDMATE_REGISTRY_REMOTE" -eq 0 ] || continue
    [ "$SECONDMATE_REGISTRY_HOME" -ef "$FM_HOME" ] || read_home "$SECONDMATE_REGISTRY_HOME"
  done < "$REGISTRY"
fi

printf 'archons %s\nprobes %s\nobservers %s\n' "$ARCHONS" "$PROBES" "$OBSERVERS"
