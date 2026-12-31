#!/usr/bin/env bash
# nexus-herdr-labels-lib.sh - Nexus's names for the herdr workspaces of its homes and tasks, integration point IP8.
#
# bin/backends/herdr.sh sources it when this file exists. Without it, that
# script is exactly upstream's.
#
#   workspace of    upstream's label       Nexus's label
#   the primary     firstmate              nexus
#   a second mate   2ndmate-<id>           archon-<id>
#   a ship task     └ <task> · p:<token>   └ probe-<task> · p:<token>
#   a scout         └ <task> · p:<token>   └ observer-<task> · p:<token>
#
# Upstream finds a workspace by its label, in several places. So the names are
# translated once, where the adapter talks to herdr, and all of upstream's own
# code goes on working with upstream's names:
#
#   - Creating. A workspace made under a home's label gets Nexus's label when
#     that home's own folder holds this layer, whichever home launches it. A
#     home on older code, or a home folder without code such as a lab home,
#     keeps upstream's label, which is the only one its code can find. So does
#     a call whose environment names no home in FM_HOME: every launch names
#     one, while upstream's tests fall back to the checkout they run from,
#     which must not take the primary's name.
#     A task's workspace is made under the same condition, by the launch of
#     that task, whose own ID and KIND say which task it is and of what kind.
#     A label those two do not account for passes through unchanged.
#   - Reading, be it a list of workspaces, a single one or a snapshot. Each of
#     Nexus's labels reads as upstream's. A workspace is therefore found under
#     either name, a second one is never made because the name differs, and two
#     workspaces that carry the two names of one home are the duplicate
#     upstream already refuses to choose from. A task whose id itself starts
#     with probe- or observer- may have a workspace under upstream's label; the
#     home's record of that task tells it apart.
#
# Labels of tabs pass through unchanged, and what upstream records keeps
# upstream's names. So do its messages: one that says 'firstmate' means the
# workspace labelled nexus as well.
#
# Nothing here renames a workspace that exists; nexus-herdr-labels.sh renames
# a home's. A task's keeps the name it was made with, a promoted scout's too.
#
# Functions, bash 3.2 compatible and safe under `set -eu`:
#   nexus_herdr_labels_name <upstream's label>
#       prints Nexus's label for it, or any other text as it is.
#   nexus_herdr_labels_task <upstream's label>
#       prints Nexus's label for the workspace of the task being launched, or
#       any other text as it is.
#   nexus_herdr_labels_home <home>
#       0 when that home's folder holds this layer: this file, and an adapter
#       that calls it.
#   nexus_herdr_labels_probes <session>
#       the second hook, once the adapter has the workspace a launch's tab goes
#       to: has a ship task or a scout open in the window of the probes when the
#       session has one and the home has config/herdr-presentation-spaces off.
#       nexus/bin/nexus_sidebar.py makes that workspace and says why. Nothing is
#       made here, and in every doubt the tab goes where upstream puts it: no
#       window or two, one that cannot be read, or a tab of that name there that
#       this home's record does not name, which is a task of the same id in
#       another home.
#   nexus_herdr_labels_workspace <session> workspace|api <argument>...
#       the hook: runs that herdr command through fm_backend_herdr_cli with the
#       labels translated, and returns its status. The line that calls it
#       returns "$?" by name: an aborted launch comes through it in an exit
#       trap, where some versions of bash, 5.2 among them, give a return
#       without a value the status from before the trap.
#
# Regression tests: nexus/tests/herdr-labels.test.sh.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h | --help)
      sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p;}' "$0"
      exit 0
      ;;
  esac
  echo "nexus-herdr-labels-lib.sh: sourced by bin/backends/herdr.sh, not run; see --help" >&2
  exit 2
fi

# The primary's name, and what stands before a second mate's id.
NEXUS_HERDR_LABELS_PRIMARY=nexus
NEXUS_HERDR_LABELS_MATE=archon-
# What stands before a task's name.
NEXUS_HERDR_LABELS_SHIP=probe-
NEXUS_HERDR_LABELS_SCOUT=observer-
# The window that the tasks of every home open in.
# shellcheck disable=SC2034 # nexus-sidebar.sh reads it too.
NEXUS_HERDR_LABELS_PROBES=probes

nexus_herdr_labels_name() {  # <upstream's label>
  case $1 in
    firstmate) printf '%s' "$NEXUS_HERDR_LABELS_PRIMARY" ;;
    2ndmate-*) printf '%s' "$NEXUS_HERDR_LABELS_MATE${1#2ndmate-}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# ID and KIND are fm-spawn.sh's own, the kind it writes into the task's record.
# They count only when the label is the one upstream makes for that ID.
nexus_herdr_labels_task() {  # <upstream's label>
  local name=''
  case ${KIND:-} in
    ship) name=$NEXUS_HERDR_LABELS_SHIP ;;
    scout) name=$NEXUS_HERDR_LABELS_SCOUT ;;
  esac
  if [ -n "$name" ] && [ -n "${ID:-}" ] && [ "$1" = "$(fm_backend_herdr_projection_workspace_label "$ID" "${1##*' · p:'}")" ]; then
    printf '└ %s%s' "$name" "${1#'└ '}"
  else
    printf '%s' "$1"
  fi
}

nexus_herdr_labels_home() {  # <home>
  [ -f "$1/nexus/bin/nexus-herdr-labels-lib.sh" ] &&
    grep -q -F nexus_herdr_labels_workspace "$1/bin/backends/herdr.sh" 2>/dev/null
}

# Prints upstream's label of every recorded task of this home that would read as
# one of Nexus's, one a line.
nexus_herdr_labels_lookalikes() {
  local state=${STATE:-${FM_STATE_OVERRIDE:-$FM_HOME/state}} suffix=$FM_BACKEND_HERDR_PRESENTATION_JOURNAL_SUFFIX journal id token
  for journal in "$state"/{,fm-}{"$NEXUS_HERDR_LABELS_SHIP","$NEXUS_HERDR_LABELS_SCOUT"}*"$suffix"; do
    id=${journal##*/}
    id=${id%"$suffix"}
    token=$(fm_backend_herdr_projection_journal_token "$journal" "$id") || continue
    printf '%s\n' "$(fm_backend_herdr_projection_workspace_label "$id" "$token")"
  done
}

# Prints herdr's answer with Nexus's labels as upstream's. An answer that holds
# none, and text that is not JSON, comes out as it went in.
nexus_herdr_labels_read() {  # <herdr's answer>
  case $1 in
    *"\"$NEXUS_HERDR_LABELS_PRIMARY\""* | *"\"$NEXUS_HERDR_LABELS_MATE"*) ;;
    *" $NEXUS_HERDR_LABELS_SHIP"* | *" $NEXUS_HERDR_LABELS_SCOUT"*) ;;
    *) printf '%s\n' "$1"; return 0 ;;
  esac
  printf '%s\n' "$1" | jq -c --arg primary "$NEXUS_HERDR_LABELS_PRIMARY" --arg mate "$NEXUS_HERDR_LABELS_MATE" \
    --arg ship "$NEXUS_HERDR_LABELS_SHIP" --arg scout "$NEXUS_HERDR_LABELS_SCOUT" --arg lookalikes "$(nexus_herdr_labels_lookalikes)" '
    (.result | (.workspaces[]?, .workspace?, .snapshot?.workspaces[]?) | select((.label | type) == "string") | .label) |=
      if . == $primary then "firstmate"
      elif startswith($mate) and . != $mate and (contains("/") | not) then "2ndmate-" + ltrimstr($mate)
      elif test("^└ (\($ship)|\($scout)).+ · p:[A-Za-z0-9_-]{22}$")
        and (. as $label | $lookalikes | split("\n") | any(. == $label) | not)
      then "└ " + (ltrimstr("└ ") | if startswith($ship) then ltrimstr($ship) else ltrimstr($scout) end)
      else . end
  ' 2>/dev/null || printf '%s\n' "$1"
}

# FM_BACKEND_HERDR_WS_ID and FM_BACKEND_HERDR_WS_SEEDED_TAB_ID are the
# adapter's: the workspace of the tab, and one just made there to close again.
nexus_herdr_labels_probes() {  # <session>
  local window tab recorded=''
  case ${KIND:-} in ship | scout) ;; *) return 0 ;; esac
  [ -n "${ID:-}" ] || return 0
  [ "$(fm_backend_herdr_presentation_preference "${CONFIG:-${FM_CONFIG_OVERRIDE:-$FM_HOME/config}}" 2>/dev/null)" = off ] || return 0
  # shellcheck disable=SC2016 # The programs are jq's.
  window=$(fm_backend_herdr_cli "$1" workspace list 2>/dev/null | jq -r --arg name "$NEXUS_HERDR_LABELS_PROBES" \
    '[.result.workspaces[] | select(.label == $name) | .workspace_id] | if length == 1 then .[0] else empty end' 2>/dev/null) || return 0
  [ -n "$window" ] || return 0
  # shellcheck disable=SC2016
  tab=$(fm_backend_herdr_cli "$1" tab list --workspace "$window" 2>/dev/null | jq -r --arg name "fm-$ID" \
    '.result.tabs | map(select(.label == $name) | .tab_id) | join(" ")' 2>/dev/null) || return 0
  if [ -n "$tab" ]; then
    recorded=$(sed -n 's/^herdr_tab_id=//p' "${STATE:-${FM_STATE_OVERRIDE:-$FM_HOME/state}}/$ID.meta" 2>/dev/null)
    [ "$tab" = "$recorded" ] || return 0
  fi
  # shellcheck disable=SC2034
  FM_BACKEND_HERDR_WS_ID=$window FM_BACKEND_HERDR_WS_SEEDED_TAB_ID=''
}

nexus_herdr_labels_workspace() {  # <session> workspace|api <argument>...
  # Read by fm_backend_herdr_cli: the calls made from here are not translated again.
  # shellcheck disable=SC2034
  local NEXUS_HERDR_LABELS=''
  local session=$1 own out arg previous='' status=0
  local -a args=()
  shift
  case "$1 ${2:-}" in
    'workspace create')
      own=$(fm_backend_herdr_workspace_label)
      for arg in "$@"; do
        # The adapter sets FM_HOME itself when nobody named a home, but does not export it.
        if [ "$previous" = --label ] && printenv FM_HOME >/dev/null && nexus_herdr_labels_home "$FM_HOME"; then
          if [ "$arg" = "$own" ]; then
            arg=$(nexus_herdr_labels_name "$own")
          else
            arg=$(nexus_herdr_labels_task "$arg")
          fi
        fi
        args+=("$arg")
        previous=$arg
      done
      fm_backend_herdr_cli "$session" "${args[@]}"
      ;;
    'workspace list' | 'workspace get' | 'api snapshot')
      out=$(fm_backend_herdr_cli "$session" "$@") || status=$?
      [ -z "$out" ] || nexus_herdr_labels_read "$out"
      return "$status"
      ;;
    *) fm_backend_herdr_cli "$session" "$@" ;;
  esac
}
