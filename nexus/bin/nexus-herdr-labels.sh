#!/usr/bin/env bash
# nexus-herdr-labels.sh - gives the herdr workspace of one running home the name Nexus uses for it.
#
# Usage: nexus-herdr-labels.sh <home> [--apply]     (reached as `nexus herdr-labels`)
#        nexus-herdr-labels.sh -h | --help
#
# A workspace that exists keeps the label it was made with until this command
# renames it: `firstmate` becomes `nexus` for a primary home, and
# `2ndmate-<id>` becomes `archon-<id>` for a second mate's.
# nexus-herdr-labels-lib.sh owns the names and how a workspace is found under
# either; nexus/docs/second-mates.md owns the changeover of an installation.
#
# Without --apply this is a dry run: it prints what it would rename and changes
# nothing. With --apply it renames that one workspace, reads the list back, and
# prints the command that undoes it. The workspace, its tabs and its panes keep
# their ids and go on running, and no task's label or record changes. Running
# it again renames nothing.
#
# It looks in the herdr session a launch from the same shell would use:
# HERDR_SESSION, or `default`.
#
# It refuses, and changes nothing, when:
#   - the folder is not a home, which it tells by the state folder;
#   - the home's folder does not hold code that knows the names, or, for a
#     second mate, the folder of the home that launches it does not: that code
#     would not find the renamed workspace and would make a second one. A
#     second mate whose home names no launching home on this machine gets a
#     note instead of that second check;
#   - more than one workspace carries either name of the home, so which one is
#     the home's cannot be told;
#   - the session's workspaces cannot be read.
#
# Exit status: 0 renamed, nothing to rename, or a dry run; 1 refused or failed;
# 2 usage error.
set -u

PROG=nexus-herdr-labels.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)

usage() {
  sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
}

die_usage() {
  echo "$PROG: $*; see --help" >&2
  exit 2
}

refuse() {
  echo "$PROG: refused: $*; nothing was renamed" >&2
  exit 1
}

HOME_ARG=
APPLY=0
while [ "$#" -gt 0 ]; do
  case $1 in
    -h | --help) usage; exit 0 ;;
    --apply) APPLY=1 ;;
    -*) die_usage "unknown option $1" ;;
    *)
      [ -z "$HOME_ARG" ] || die_usage "takes one home"
      HOME_ARG=$1
      ;;
  esac
  shift
done
[ -n "$HOME_ARG" ] || die_usage "name the home"
FM_HOME=$(CDPATH='' cd -- "$HOME_ARG" 2>/dev/null && pwd -P) || die_usage "$HOME_ARG is not a folder"

# shellcheck source=bin/backends/herdr.sh
. "$CODE_ROOT/bin/backends/herdr.sh"
# shellcheck source=nexus/bin/nexus-herdr-labels-lib.sh
. "$SCRIPT_DIR/nexus-herdr-labels-lib.sh"
# shellcheck source=bin/fm-secondmate-parent-lib.sh
. "$CODE_ROOT/bin/fm-secondmate-parent-lib.sh"

[ -d "$FM_HOME/state" ] || refuse "$FM_HOME is not a home: it has no state folder"
nexus_herdr_labels_home "$FM_HOME" ||
  refuse "the code in $FM_HOME does not know Nexus's names; update that home first"
if [ -f "$FM_HOME/$FM_BACKEND_HERDR_SECONDMATE_MARKER" ]; then
  if fm_secondmate_parent_record_parse "$FM_HOME/.fm-secondmate-parent" && [ -n "$FM_SECONDMATE_PARENT_HOME" ]; then
    nexus_herdr_labels_home "$FM_SECONDMATE_PARENT_HOME" ||
      refuse "the code in $FM_SECONDMATE_PARENT_HOME, which launches this second mate, does not know Nexus's names; update that home first"
  else
    echo "$PROG: note: $FM_HOME names no launching home on this machine, so the code that launches it was not checked" >&2
  fi
fi

OLD=$(fm_backend_herdr_workspace_label)
NEW=$(nexus_herdr_labels_name "$OLD")
SESSION=$(fm_backend_herdr_session)
fm_backend_herdr_tool_check || exit 1

# own_workspaces: "<id> <label>" of every workspace that carries either name,
# with the labels as herdr shows them.
own_workspaces() {
  NEXUS_HERDR_LABELS='' fm_backend_herdr_cli "$SESSION" workspace list |
    jq -er --arg old "$OLD" --arg new "$NEW" '
      .result.workspaces
      | if type == "array" then . else error("no workspace list") end
      | [.[] | select(.label == $old or .label == $new) | "\(.workspace_id) \(.label)"] | join("\n")
    ' 2>/dev/null
}

FOUND=$(set -o pipefail; own_workspaces) || refuse "cannot read the workspaces of herdr session $SESSION"
case $FOUND in
  '')
    echo "no workspace in herdr session $SESSION is labelled $OLD or $NEW; the next launch that needs one makes it as $NEW"
    exit 0
    ;;
  *$'\n'*) refuse "more than one workspace in herdr session $SESSION carries a name of this home (${FOUND//$'\n'/, }); close or rename the ones that are not the home's" ;;
esac
WORKSPACE=${FOUND%% *}
if [ "${FOUND#* }" = "$NEW" ]; then
  echo "workspace $WORKSPACE in herdr session $SESSION is already labelled $NEW; nothing to rename"
  exit 0
fi
if [ "$APPLY" -eq 0 ]; then
  echo "would rename workspace $WORKSPACE in herdr session $SESSION from $OLD to $NEW; add --apply to do it"
  exit 0
fi

if ! fm_backend_herdr_cli "$SESSION" workspace rename "$WORKSPACE" "$NEW" >/dev/null; then
  echo "$PROG: herdr did not rename workspace $WORKSPACE in session $SESSION; run this again without --apply to see its label" >&2
  exit 1
fi
FOUND=$(set -o pipefail; own_workspaces) || FOUND=
if [ "$FOUND" != "$WORKSPACE $NEW" ]; then
  echo "$PROG: workspace $WORKSPACE in herdr session $SESSION did not read back as $NEW alone (${FOUND:-no answer})" >&2
  exit 1
fi
echo "renamed workspace $WORKSPACE in herdr session $SESSION from $OLD to $NEW"
echo "way back: herdr workspace rename $WORKSPACE $OLD --session $SESSION"
