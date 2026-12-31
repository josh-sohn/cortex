#!/usr/bin/env bash
# nexus-sidebar.sh - shows the homes above and their tasks below in herdr's sidebar, colored by state, with the Nexus and a window of its own on top.
#
# Usage: nexus-sidebar.sh sync                        (reached as `nexus sidebar`)
#        nexus-sidebar.sh clear
#        nexus-sidebar.sh settings [--apply <file> | --remove <file>]
#        nexus-sidebar.sh -h | --help
#
#   sync      reads the homes' records and herdr once, keeps the window of the
#             Nexus and the order of the workspaces, and reports to herdr only
#             what changed. Without config/nexus-sidebar in the home it does
#             nothing and calls nothing.
#             Where tasks open in tabs, config/herdr-presentation-spaces off,
#             it keeps the window of the probes as well
#   clear     closes those windows and takes everything sync reported away
#             again, with or without the switch. While the switch is there, the
#             next sync puts it back. A window of the probes that still has a
#             task stays, renamed to `old probes`
#   settings  prints the sidebar rows for herdr's own settings file. --apply
#             adds them to <file> after copying it to <file>.bak-<epoch>, and
#             refuses a file that defines the sidebar's rows already. --remove
#             takes them out again and leaves the rest as it is, after a copy
#             of its own. Neither makes herdr read the file: that is
#             `herdr server reload-config`, run by a person
#
# The home is FM_HOME, which defaults to the repository this file is in. Only
# the primary's draws: a second mate's home is refused. The homes read are that
# one and every home on this machine that its data/secondmates.md names. The
# herdr session is HERDR_SESSION, or `default`. The agents a task runs itself
# are read from the files of Claude Code, in CLAUDE_CONFIG_DIR or ~/.claude.
#
# Nothing here changes a record, renames a workspace of anybody else, sends
# anything to an agent or starts a model. The one file written is state/nexus-sidebar.json in
# the home, for the window, with a lock beside it. nexus/bin/nexus_sidebar.py
# owns what a state is, the tokens, the picture and the rows, and
# nexus/bin/nexus_base.py what the window draws. nexus/docs/second-mates.md
# describes what a person sees and how it is switched. Needs python3.
#
# Exit status: 0 done, or switched off; 1 herdr or a file refused or could not
# be read; 2 usage error.
set -u

PROG=nexus-sidebar.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_HOME=${FM_HOME:-$CODE_ROOT}
SESSION=${HERDR_SESSION:-default}

usage() {
  sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
}

die_usage() {
  echo "$PROG: $*; see --help" >&2
  exit 2
}

# engine <command> [<argument>...]: the part in python, with the names herdr
# shows for the homes. -B: no compiled copy is left in the repository.
engine() {
  local python=/usr/bin/python3
  [ -x "$python" ] || python=$(command -v python3) || {
    echo "$PROG: python3 is needed and was not found" >&2
    return 1
  }
  # shellcheck source=nexus/bin/nexus-herdr-labels-lib.sh
  . "$SCRIPT_DIR/nexus-herdr-labels-lib.sh"
  local in_tabs=
  # Firstmate's setting: with it off, tasks open in tabs.
  [ "$(tr -d '[:space:]' 2>/dev/null < "$FM_HOME/config/herdr-presentation-spaces")" != off ] || in_tabs=1
  NEXUS_SIDEBAR_PRIMARY=$NEXUS_HERDR_LABELS_PRIMARY NEXUS_SIDEBAR_MATE=$NEXUS_HERDR_LABELS_MATE \
    NEXUS_SIDEBAR_PROBES=$NEXUS_HERDR_LABELS_PROBES NEXUS_SIDEBAR_TABS=$in_tabs \
    NEXUS_SIDEBAR_VIEW=$FM_HOME/state/nexus-sidebar.json NEXUS_SIDEBAR_CLAUDE=${CLAUDE_CONFIG_DIR:-$HOME/.claude} \
    "$python" -B "$SCRIPT_DIR/nexus_sidebar.py" "$@"
}

is_closed() {  # <home> <task>
  local FM_HOME=$1
  [ -f "$1/state/$2.review-park" ] || return 1
  (
    unset FM_CONFIG_OVERRIDE
    # shellcheck source=/dev/null
    . "$CODE_ROOT/bin/fm-backend.sh"
    # shellcheck source=nexus/bin/nexus-close-finished-lib.sh
    . "$SCRIPT_DIR/nexus-close-finished-lib.sh"
    nexus_close_is_closed "$1/state" "$2"
  ) >/dev/null 2>&1
}

# facts_home <id> <home>: the home's line, then one line per ship, scout or
# second mate that herdr runs in this session, with 0x1f between the fields:
#   home <id> <home> read|unread
#   task <task> <kind> <workspace> <pane> <verb> job|-
# <verb> is the first word of the status line that bin/fm-classify-lib.sh takes
# for the current one, empty without a status yet, and `job` says that this
# line waits for a job of the worker's own. A task whose window was closed on
# purpose has no line until it is opened again; nexus-close-finished-lib.sh
# says which those are.
SEP=$'\037'
facts_home() {
  local id=$1 home=$2 meta line task kind backend session workspace pane current verb job
  if [ ! -r "$home/state" ] || [ ! -x "$home/state" ]; then
    printf 'home%s%s%s%s%sunread\n' "$SEP" "$id" "$SEP" "$home" "$SEP"
    return 0
  fi
  printf 'home%s%s%s%s%sread\n' "$SEP" "$id" "$SEP" "$home" "$SEP"
  for meta in "$home"/state/*.meta; do
    [ -f "$meta" ] || continue
    task=${meta##*/}
    task=${task%.meta}
    kind='' backend='' session='' workspace='' pane=''
    while IFS= read -r line || [ -n "$line" ]; do
      case $line in
        kind=*) kind=${line#*=} ;;
        backend=*) backend=${line#*=} ;;
        herdr_session=*) session=${line#*=} ;;
        herdr_workspace_id=*) workspace=${line#*=} ;;
        herdr_pane_id=*) pane=${line#*=} ;;
      esac
    done 2>/dev/null < "$meta"
    case $kind in ship | scout | secondmate) ;; *) continue ;; esac
    [ "$backend" = herdr ] && [ "$session" = "$SESSION" ] || continue
    ! is_closed "$home" "$task" || continue
    current=$(status_current_line "$home/state/$task.status" "$kind" 2>/dev/null)
    verb=$(status_line_verb "$current")
    job=-
    ! status_is_job_wait "$current" || job=job
    printf 'task%s%s%s%s%s%s%s%s%s%s%s%s\n' "$SEP" "$task" "$SEP" "$kind" "$SEP" "$workspace" "$SEP" "$pane" \
      "$SEP" "$verb" "$SEP" "$job"
  done
}

facts() {
  local line id
  # shellcheck source=bin/fm-classify-lib.sh
  . "$CODE_ROOT/bin/fm-classify-lib.sh"
  # shellcheck source=bin/fm-secondmate-registry-lib.sh
  . "$CODE_ROOT/bin/fm-secondmate-registry-lib.sh"
  facts_home '' "$FM_HOME"
  [ -f "$FM_HOME/data/secondmates.md" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in '- '*) ;; *) continue ;; esac
    if ! secondmate_registry_parse_line "$line"; then
      id=${line#- }
      printf 'home%s%s%s%sunread\n' "$SEP" "${id%% *}" "$SEP" "$SEP"
    elif [ "$SECONDMATE_REGISTRY_REMOTE" -eq 0 ]; then
      facts_home "$SECONDMATE_REGISTRY_ID" "$SECONDMATE_REGISTRY_HOME"
    fi
  done < "$FM_HOME/data/secondmates.md"
}

COMMAND=${1:-}
[ "$#" -eq 0 ] || shift
case $COMMAND in
  -h | --help) usage; exit 0 ;;
  sync)
    [ "$#" -eq 0 ] || die_usage "sync takes nothing"
    [ -e "$FM_HOME/config/nexus-sidebar" ] || exit 0
    if [ -e "$FM_HOME/.fm-secondmate-home" ]; then
      echo "$PROG: $FM_HOME is a second mate's home, and only the primary's draws the sidebar" >&2
      exit 1
    fi
    FACTS=$(facts) || exit 1
    engine sync "$SESSION" <<< "$FACTS"
    ;;
  clear)
    [ "$#" -eq 0 ] || die_usage "clear takes nothing"
    engine clear "$SESSION"
    ;;
  settings)
    case $#:${1:-} in
      0:) engine rows ;;
      2:--apply) engine apply "$2" ;;
      2:--remove) engine remove "$2" ;;
      *) die_usage "settings takes nothing, --apply <file> or --remove <file>" ;;
    esac
    ;;
  *) die_usage "say sync, clear or settings" ;;
esac
