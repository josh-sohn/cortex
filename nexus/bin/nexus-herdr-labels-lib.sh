#!/usr/bin/env bash
# nexus-herdr-labels-lib.sh - Nexus's names for the herdr workspaces of its homes, integration point IP8.
#
# bin/backends/herdr.sh sources it when this file exists. Without it, that
# script is exactly upstream's.
#
#   home            upstream's label   Nexus's label
#   the primary     firstmate          nexus
#   a second mate   2ndmate-<id>       archon-<id>
#
# Upstream finds a home's workspace by its label, in several places. So the
# names are translated once, where the adapter talks to herdr, and all of
# upstream's own code goes on working with upstream's names:
#
#   - Creating. A workspace made under a home's label gets Nexus's label when
#     that home's own folder holds this layer, whichever home launches it. A
#     home on older code, or a home folder without code such as a lab home,
#     keeps upstream's label, which is the only one its code can find. So does
#     a call whose environment names no home in FM_HOME: every launch names
#     one, while upstream's tests fall back to the checkout they run from,
#     which must not take the primary's name.
#   - Listing. Each of Nexus's labels reads as upstream's. A workspace is
#     therefore found under either name, a second one is never made because the
#     name differs, and two workspaces that carry the two names of one home
#     are the duplicate upstream already refuses to choose from.
#
# Labels of task workspaces and tabs pass through unchanged, and what upstream
# records keeps upstream's names. So do its messages: one that says
# 'firstmate' means the workspace labelled nexus as well.
#
# Nothing here renames a workspace that exists; nexus-herdr-labels.sh does.
#
# Functions, bash 3.2 compatible and safe under `set -eu`:
#   nexus_herdr_labels_name <upstream's label>
#       prints Nexus's label for it, or any other text as it is.
#   nexus_herdr_labels_home <home>
#       0 when that home's folder holds this layer: this file, and an adapter
#       that calls it.
#   nexus_herdr_labels_workspace <session> workspace <argument>...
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

nexus_herdr_labels_name() {  # <upstream's label>
  case $1 in
    firstmate) printf '%s' "$NEXUS_HERDR_LABELS_PRIMARY" ;;
    2ndmate-*) printf '%s' "$NEXUS_HERDR_LABELS_MATE${1#2ndmate-}" ;;
    *) printf '%s' "$1" ;;
  esac
}

nexus_herdr_labels_home() {  # <home>
  [ -f "$1/nexus/bin/nexus-herdr-labels-lib.sh" ] &&
    grep -q -F nexus_herdr_labels_workspace "$1/bin/backends/herdr.sh" 2>/dev/null
}

# Prints a workspace list with Nexus's labels as upstream's. A list that holds
# none, and text that is not a list, comes out as it went in.
nexus_herdr_labels_read() {  # <herdr's answer>
  case $1 in
    *"\"$NEXUS_HERDR_LABELS_PRIMARY\""* | *"\"$NEXUS_HERDR_LABELS_MATE"*) ;;
    *) printf '%s\n' "$1"; return 0 ;;
  esac
  printf '%s\n' "$1" | jq -c --arg primary "$NEXUS_HERDR_LABELS_PRIMARY" --arg mate "$NEXUS_HERDR_LABELS_MATE" '
    (.result.workspaces[]? | select((.label | type) == "string") | .label) |=
      if . == $primary then "firstmate"
      elif startswith($mate) and . != $mate and (contains("/") | not) then "2ndmate-" + ltrimstr($mate)
      else . end
  ' 2>/dev/null || printf '%s\n' "$1"
}

nexus_herdr_labels_workspace() {  # <session> workspace <argument>...
  # Read by fm_backend_herdr_cli: the calls made from here are not translated again.
  # shellcheck disable=SC2034
  local NEXUS_HERDR_LABELS=''
  local session=$1 own out arg previous='' status=0
  local -a args=()
  shift
  case ${2:-} in
    create)
      own=$(fm_backend_herdr_workspace_label)
      for arg in "$@"; do
        # The adapter sets FM_HOME itself when nobody named a home, but does not export it.
        if [ "$previous" = --label ] && [ "$arg" = "$own" ] && printenv FM_HOME >/dev/null && nexus_herdr_labels_home "$FM_HOME"; then
          arg=$(nexus_herdr_labels_name "$own")
        fi
        args+=("$arg")
        previous=$arg
      done
      fm_backend_herdr_cli "$session" "${args[@]}"
      ;;
    list)
      out=$(fm_backend_herdr_cli "$session" "$@") || status=$?
      [ -z "$out" ] || nexus_herdr_labels_read "$out"
      return "$status"
      ;;
    *) fm_backend_herdr_cli "$session" "$@" ;;
  esac
}
