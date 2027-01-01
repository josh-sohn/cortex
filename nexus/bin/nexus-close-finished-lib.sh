#!/usr/bin/env bash
# nexus-close-finished-lib.sh - closes a finished worker's herdr window and opens it again when there is something to do, integration points IP9 to IP12.
#
# The switch is the file config/nexus-close-finished of the primary's home. A
# second mate's home follows the primary's file through its own
# .fm-secondmate-parent record and has no switch of its own: nothing is copied,
# and the change counts for every home at its next sweep. A second mate on
# another machine cannot read the file, so its home stays off.
#
# Without the file nothing here closes anything. A lane that is closed already
# still comes back, and is still not reported as lost.
#
# A lane is a ship task on herdr. bin/fm-park.sh owns the record of a stopped
# lane, state/<task>.review-park, with all that reads it: the look at the pull
# request that brings the lane back, the quiet of the watcher, and the cleanup
# at the merge. This file adds which lanes are stopped, and the window:
#
#   sweep    at each tick of bin/fm-park.sh, every lane is looked at once.
#   close    the agent is stopped and its window closed when the worker is
#            idle, reported `done` or `paused`, and what it waits for is not
#            its own to do:
#              - its pull request is open and clean by the gate of
#                bin/fm-park.sh, where a draft, a branch behind its base and a
#                repository without checks count as clean;
#              - its pull request was closed;
#              - it has none, and the backlog holds its item. A person can
#                close such a lane without a hold: bin/fm-park.sh park <task>.
#            The pull request is the recorded one, or else the one among the
#            last three that the worker's reports name whose head is the
#            lane's own commit.
#   keep     a worker in a turn, one that waits for a job of its own or until
#            a time it named, one with an unread instruction or an open
#            question, a window somebody is looking at, and every lane whose
#            work is not proven safe: the copy must be clean, and its commit be
#            the pull request's head or, without one, on a remote branch.
#            What cannot be read keeps the window open.
#   reopen   on what bin/fm-park.sh relaunches a lane for, and on an
#            instruction: bin/fm-send.sh records it as ever and starts the
#            reopening instead of ringing a window that is not there. A fresh
#            agent starts in a window of the lane's own under its home's, or,
#            where that cannot be made, in a tab of the home's.
#   merged   bin/fm-park.sh land, the guarded cleanup, never forced. A refusal
#            is reported once, and tried again when the copy changes or a day
#            has passed. A merged pull request nobody recorded is recorded
#            first, by bin/fm-pr-check.sh, so its merge is reported as any
#            other. A lane that must be kept is not cleaned up either.
#
# Records, in the home's state folder: <task>.nexus-merged, what the last
# cleanup was tried on, and .nexus-close-next, where a sweep that ran out of
# time goes on. Both are the sweep's to delete.
#
# Functions, bash 3.2 compatible and safe under `set -eu`:
#   nexus_close_park <arguments of bin/fm-park.sh>
#       IP9: replaces that script's cmd_park and cmd_resume, and sweeps before
#       a tick. `bin/fm-park.sh would-close [<task>...]` is answered here: it
#       prints what a sweep would do with each lane and why, and does nothing.
#   nexus_close_is_closed <state> <task>
#       IP10, IP11 and IP12: 0 when the lane's window was closed on purpose.
#   nexus_close_is_closed_in <home> <task>
#       the same for any home, for the scripts that show or count its tasks:
#       nexus-sidebar.sh and nexus-cards-lib.sh.
#   nexus_close_send_reopen <state> <task> <instruction>
#       IP10: starts the reopening of a closed lane; 1 when it is not closed.
#
# Regression tests: nexus/tests/close-finished.test.sh.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h | --help)
      sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p;}' "$0"
      exit 0
      ;;
  esac
  echo "nexus-close-finished-lib.sh: sourced by four of Firstmate's scripts, not run; see --help" >&2
  exit 2
fi

NEXUS_CLOSE_BIN=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../bin" && pwd)
NEXUS_CLOSE_INSTRUCTION='an instruction is waiting in its inbox'

nexus_close_on() {
  local config=${FM_CONFIG_OVERRIDE:-$FM_HOME/config}
  if [ -e "$FM_HOME/.fm-secondmate-home" ]; then
    # shellcheck source=bin/fm-secondmate-parent-lib.sh
    declare -F fm_secondmate_parent_record_parse >/dev/null || . "$NEXUS_CLOSE_BIN/fm-secondmate-parent-lib.sh"
    fm_secondmate_parent_record_parse "$FM_HOME/.fm-secondmate-parent" || return 1
    [ "$FM_SECONDMATE_PARENT_ROUTE" = local ] || return 1
    config=$FM_SECONDMATE_PARENT_HOME/config
  fi
  [ -f "$config/nexus-close-finished" ]
}

nexus_close_window_gone() {  # <meta>
  fm_backend_source herdr && fm_backend_herdr_endpoint_confirmed_gone "$(fm_backend_target_of_meta "$1")"
}

nexus_close_is_closed() {  # <state> <task>
  local meta=$1/$2.meta
  [ -f "$1/$2.review-park" ] && [ -f "$meta" ] && [ "$(fm_backend_of_meta "$meta")" = herdr ] || return 1
  # With the switch off, a stopped lane whose window stands is upstream's.
  nexus_close_on || nexus_close_window_gone "$meta"
}

nexus_close_is_closed_in() {  # <home> <task>
  local FM_HOME=$1
  [ -f "$1/state/$2.review-park" ] || return 1
  (
    unset FM_CONFIG_OVERRIDE
    # shellcheck source=/dev/null
    . "$NEXUS_CLOSE_BIN/fm-backend.sh"
    nexus_close_is_closed "$1/state" "$2"
  ) >/dev/null 2>&1
}

nexus_close_send_reopen() {  # <state> <task> <instruction>
  nexus_close_is_closed "$1" "$2" || return 1
  # Marks the instruction as raised already, so the watcher does not report a
  # worker that is on its way. The reopening takes the mark back.
  fm_task_inbox_record_escalated "$1" "$2" "$3" || true
  ( set -m 2>/dev/null || true
    FM_HOME=$FM_HOME FM_STATE_OVERRIDE=$1 nohup "$NEXUS_CLOSE_BIN/fm-park.sh" run "$2" resume \
      --trigger "$NEXUS_CLOSE_INSTRUCTION" </dev/null >/dev/null 2>&1 & )
}

# From here on everything runs inside bin/fm-park.sh and uses its functions.

nexus_close_park() {  # <arguments of bin/fm-park.sh>
  NEXUS_CLOSE_VERB=${1-}
  if [ "$NEXUS_CLOSE_VERB" = would-close ]; then
    shift
    nexus_close_preview "$@"
    exit 0
  fi
  nexus_close_on || return 0
  # shellcheck source=bin/fm-dod-lib.sh
  . "$NEXUS_CLOSE_BIN/fm-dod-lib.sh"
  # shellcheck disable=SC2329 # called by the dispatch of bin/fm-park.sh
  cmd_park() { nexus_close_lane "$@"; }
  # shellcheck disable=SC2329
  cmd_resume() { nexus_close_reopen "$@"; }
  [ "$NEXUS_CLOSE_VERB" != tick ] || nexus_close_sweep
}

# --- which lanes ------------------------------------------------------------

nexus_close_agent_state() {  # <task>
  fm_backend_agent_state herdr "$(fm_backend_target_of_meta "$STATE/$1.meta")" 2>/dev/null || true
}

# Prints what a worker is still busy with, and returns 1.
nexus_close_quiet() {  # <task>
  local id=$1 status=$STATE/$1.status
  if job_wait_declared "$id"; then echo "its worker waits for a job of its own"; return 1; fi
  if [ -n "$(find "$STATE/$id.inbox" -maxdepth 1 -name '*.msg' 2>/dev/null)" ]; then echo "it has an unread instruction"; return 1; fi
  if [ -n "$(status_own_open_decisions "$status")" ] || status_is_captain_held "$(status_declared_wait_line "$status")"; then
    echo "it has an open question"
    return 1
  fi
  case "$(nexus_close_agent_state "$id")" in
    dead | missing) ;;
    alive) agent_idle "$id" || { echo "its worker is not idle"; return 1; } ;;
    *) echo "its window cannot be read"; return 1 ;;
  esac
}

# Prints why a worker's last report does not end its work, and returns 1.
nexus_close_reported() {  # <task>
  local id=$1 status=$STATE/$1.status wait verb='' until crew
  wait=$(status_declared_wait_line "$status")
  status_line_verb "$(last_crew_status_line "$status")" verb
  if [ "$verb" != 'done' ] && ! status_is_paused "$wait"; then
    echo "its worker has not reported an end"
    return 1
  fi
  if until=$(status_paused_until "$wait") && [ "$until" -gt "$(date +%s)" ]; then
    echo "its worker waits until a time it named"
    return 1
  fi
  crew=$(FM_HOME=$FM_HOME FM_STATE_OVERRIDE=$STATE fm_run_timed "$(step_secs 60 || echo 1)" "$CREW_STATE_BIN" "$id" 2>/dev/null | head -1) || true
  case "$crew" in
    'state: done '* | 'state: paused '*) return 0 ;;
    # Of a worker that was stopped before, nothing newer than its report is known.
    'state: unknown '*) [ "$(nexus_close_agent_state "$id")" = alive ] || return 0 ;;
  esac
  echo "its work has not ended (${crew:-no state could be read})"
  return 1
}

# Writes to the lane's log as the home itself does, which wakes nobody.
nexus_close_say() {  # <task> <line>
  fm_wake_status_append_self_announced "$STATE" "$STATE/$1.status" "$2" || true
}

nexus_close_copy_mark() {  # <copy>: its commit and a sum of its changes
  printf '%s %s' "$(git -C "$1" rev-parse HEAD 2>/dev/null)" "$(git -C "$1" status --porcelain 2>/dev/null | cksum)"
}

# Sets NEXUS_CLOSE_PR and NEXUS_CLOSE_SNAP to the lane's pull request and its
# state at the forge. Returns 1 when it has none, 2 when that cannot be read.
nexus_close_find_pr() {  # <task> <commit>
  local id=$1 commit=$2 url unread=0
  NEXUS_CLOSE_PR=$(fm_meta_get "$STATE/$id.meta" pr)
  if [ -n "$NEXUS_CLOSE_PR" ]; then
    NEXUS_CLOSE_SNAP=$(snapshot "$NEXUS_CLOSE_PR") || return 2
    return 0
  fi
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    NEXUS_CLOSE_SNAP=$(snapshot "$url") || { unread=1; continue; }
    [ "$(printf '%s' "$NEXUS_CLOSE_SNAP" | jq -r .head)" = "$commit" ] || continue
    NEXUS_CLOSE_PR=$url
    return 0
  done <<PRS
$(grep -oE 'https://[^][:space:]"<>()]+/(pull|merge_requests)/[0-9]+' "$STATE/$id.status" 2>/dev/null \
    | awk '{ line[NR] = $0 } END { for (i = NR; i > 0 && n < 3; i--) if (!seen[line[i]]++) { print line[i]; n++ } }')
PRS
  [ "$unread" = 0 ] || return 2
  return 1
}

nexus_close_held() {  # <task>
  fm_run_timed "$(step_secs 15 || echo 1)" "$NEXUS_CLOSE_BIN/fm-tasks-axi.sh" show "$1" --full 2>/dev/null | grep -qx '  held: yes'
}

# Judges an open pull request by the gate of bin/fm-park.sh. Sets
# NEXUS_CLOSE_WHY, and returns 1 when there is something to do about it.
nexus_close_judge_open() {
  local waits="waits for its review or its merge" result
  if [ "$(printf '%s' "$NEXUS_CLOSE_SNAP" | jq -r .draft)" = true ]; then
    waits="is held as a draft"
  else
    NEXUS_CLOSE_SNAP=$(snapshot "$NEXUS_CLOSE_PR" --required) || { NEXUS_CLOSE_WHY="its pull request cannot be read"; return 1; }
  fi
  result=$(printf '%s' "$NEXUS_CLOSE_SNAP" | jq -c '
      .draft = false
      | if .conflict == "behind" then .conflict = "none" else . end
      | if .ci == "none" then .ci = "success" else . end' \
    | jq -c --argjson now "$(date +%s)" --argjson quiet "$QUIET_SECS" --arg expect "$NEXUS_CLOSE_HEAD" \
      --argjson bots "$(config_names_json contribution-review-bots)" "$GATE_PROGRAM") || { NEXUS_CLOSE_WHY="its pull request cannot be judged"; return 1; }
  if [ "$(printf '%s' "$result" | jq -r .clean)" != true ]; then
    NEXUS_CLOSE_WHY="$NEXUS_CLOSE_PR: $(printf '%s' "$result" | jq -r '.reasons | join("; ")')"
    return 1
  fi
  NEXUS_CLOSE_WHY="PR $NEXUS_CLOSE_PR $waits"
}

# Decides one lane. Returns 0 to close it, 1 to keep it and 2 when its pull
# request is merged. Sets NEXUS_CLOSE_WHY, and to close it NEXUS_CLOSE_PR and
# NEXUS_CLOSE_HEAD.
nexus_close_decide() {  # <task> [<by hand>]
  local id=$1 by_hand=${2:-} meta=$STATE/$1.meta wt found=0 state=none head unfinished=''
  NEXUS_CLOSE_PR='' NEXUS_CLOSE_SNAP='' NEXUS_CLOSE_HEAD=''
  [ -f "$meta" ] || { NEXUS_CLOSE_WHY="it has no record"; return 1; }
  [ "$(fm_meta_get "$meta" kind)" = ship ] || { NEXUS_CLOSE_WHY="it is not a ship"; return 1; }
  [ "$(fm_backend_of_meta "$meta")" = herdr ] || { NEXUS_CLOSE_WHY="it does not run on herdr"; return 1; }
  wt=$(fm_meta_get "$meta" worktree)
  NEXUS_CLOSE_HEAD=$(git -C "${wt:-/nonexistent}" rev-parse HEAD 2>/dev/null) || { NEXUS_CLOSE_WHY="its local copy cannot be read"; return 1; }
  NEXUS_CLOSE_WHY=$(nexus_close_quiet "$id") || return 1
  # A lane that is not at its end is read at the forge only for a merge.
  if ! unfinished=$(nexus_close_reported "$id") && [ -z "$(fm_meta_get "$meta" pr)" ]; then
    NEXUS_CLOSE_WHY=$unfinished
    return 1
  fi
  nexus_close_find_pr "$id" "$NEXUS_CLOSE_HEAD" || found=$?
  [ "$found" != 2 ] || { NEXUS_CLOSE_WHY="its pull request cannot be read"; return 1; }
  [ "$found" != 0 ] || state=$(printf '%s' "$NEXUS_CLOSE_SNAP" | jq -r .state)
  [ "$state" != merged ] || { NEXUS_CLOSE_WHY="PR $NEXUS_CLOSE_PR is merged"; return 2; }
  [ -z "$unfinished" ] || { NEXUS_CLOSE_WHY=$unfinished; return 1; }
  [ -z "$(git -C "$wt" status --porcelain 2>&1)" ] || { NEXUS_CLOSE_WHY="its local copy has uncommitted work"; return 1; }
  if [ "$state" = none ]; then
    if [ -z "$by_hand" ] && ! nexus_close_held "$id"; then
      NEXUS_CLOSE_WHY="it has no pull request and the backlog does not hold it"
      return 1
    fi
    fm_dod_ref_contains "$wt" refs/remotes "$NEXUS_CLOSE_HEAD" || { NEXUS_CLOSE_WHY="its commit is on no remote branch"; return 1; }
    NEXUS_CLOSE_WHY="shelved with no pull request"
    return 0
  fi
  head=$(printf '%s' "$NEXUS_CLOSE_SNAP" | jq -r .head)
  if [ "$head" != "$NEXUS_CLOSE_HEAD" ]; then
    NEXUS_CLOSE_WHY="its local copy is at ${NEXUS_CLOSE_HEAD:0:12} and its pull request at ${head:0:12}"
    return 1
  fi
  [ "$state" != closed ] || { NEXUS_CLOSE_WHY="PR $NEXUS_CLOSE_PR was closed"; return 0; }
  nexus_close_judge_open
}

# --- closing ----------------------------------------------------------------

nexus_close_unwatched() {  # <task>: 0 when nobody is looking at its window
  fm_backend_source herdr
  fm_backend_herdr_projection_target_tab_mutation_allowed "$(fm_meta_get "$STATE/$1.meta" herdr_session)" \
    "$(fm_meta_get "$STATE/$1.meta" herdr_tab_id)" 2>/dev/null
}

# Herdr's journal of a window that is gone would keep the next one from getting
# a workspace of its own. One that names another window stays, as in cleanup.
nexus_close_retire_journal() {  # <task> <target>
  local journal
  journal=$(fm_backend_herdr_projection_journal_path "$STATE" "$1")
  [ -f "$journal" ] && fm_backend_herdr_projection_journal_snapshot "$journal" "$1" || return 0
  if [ "$FM_BACKEND_HERDR_JOURNAL_VERSION" = 1 ]; then
    fm_backend_herdr_projection_token_workspace_gone "${2%%:*}" "$journal" "$1" || return 0
  else
    [ "$FM_BACKEND_HERDR_JOURNAL_SESSION:$FM_BACKEND_HERDR_JOURNAL_PANE_ID" = "$2" ] || return 0
  fi
  rm -f -- "${journal:?}"
}

# Closes the window of a stopped agent, and nothing else. Returns 1 when the
# window is not proven gone.
nexus_close_window() {  # <task>
  local id=$1 meta=$STATE/$1.meta target
  target=$(fm_backend_target_of_meta "$meta")
  if ! nexus_close_window_gone "$meta"; then
    nexus_close_unwatched "$id" || return 1
    [ "$(nexus_close_agent_state "$id")" = dead ] || return 1
    fm_backend_kill herdr "$target" "" "fm-$id" >/dev/null 2>&1 || true
    nexus_close_window_gone "$meta" || return 1
  fi
  nexus_close_retire_journal "$id" "$target"
}

nexus_close_lane() {  # <task>; fm-park.sh park
  local id=${1-} by_hand='' head pr parked_at lease inbox_lock out rc=0
  task_id_ok "$id" || die "usage: fm-park.sh park <task-id>" 2
  [ "$NEXUS_CLOSE_VERB" != park ] || by_hand=1
  lock_try "$(lane_lock "$id")" || die "another park action holds $id"
  if [ -e "$(record_path "$id")" ]; then
    [ -z "$(record_get "$id" pending)" ] || die "$id is being stopped"
    nexus_close_window "$id" || die "$id is stopped, and its window cannot be closed yet"
    [ -z "$by_hand" ] || printf 'closed the window of %s\n' "$id"
    return 0
  fi
  nexus_close_decide "$id" "$by_hand" || die "refusing to close $id: $NEXUS_CLOSE_WHY"
  nexus_close_unwatched "$id" || nexus_close_window_gone "$STATE/$id.meta" || die "refusing to close $id: somebody is looking at its window"
  head=$NEXUS_CLOSE_HEAD pr=${NEXUS_CLOSE_PR:-none}
  lease=$(slot_lease "$id") || die "refusing to close $id: its pool slot could not be leased durably"
  # What happens at the forge after this moment opens the lane again.
  parked_at=$(date +%s)
  nexus_close_decide "$id" "$by_hand" || die "refusing to close $id: $NEXUS_CLOSE_WHY"
  [ "$NEXUS_CLOSE_HEAD ${NEXUS_CLOSE_PR:-none}" = "$head $pr" ] || die "refusing to close $id: it changed while it was read"
  # bin/fm-send.sh takes this lock to write. An instruction is either here
  # before the record, and keeps the lane open, or finds the record and opens
  # the lane again.
  inbox_lock=$(fm_task_inbox_delivery_lock_path "$STATE" "$id")
  fm_task_inbox_lock_acquire "$inbox_lock" || die "refusing to close $id: its inbox delivery lock could not be acquired"
  LOCKS_HELD="$LOCKS_HELD $inbox_lock"
  out=$(nexus_close_quiet "$id") || die "refusing to close $id: $out"
  record_write "$id" "pr=$pr" "head=$head" "parked_at=$parked_at" "slot_leased=$lease" "pending=1" \
    || die "refusing to close $id: its record could not be written"
  LOCKS_HELD=${LOCKS_HELD% "$inbox_lock"}
  fm_lock_release "$inbox_lock" || true
  out=$(FM_HOME=$FM_HOME fm_run_timed "$ACTION_SECS" "$CONTROL_BIN" "$id" exit 2>&1) || rc=$?
  [ "$rc" = 0 ] || die "$id was not stopped: $(printf '%s\n' "$out" | tail -1); the next tick settles its record"
  record_write "$id" "pr=$pr" "head=$head" "parked_at=$parked_at" "slot_leased=$lease" \
    || die "$id was stopped, but its record could not be completed; the next tick settles it"
  nexus_close_say "$id" "paused: $NEXUS_CLOSE_WHY; window closed, it opens again when there is something to do"
  nexus_close_window "$id" || die "$id is stopped, and its window cannot be closed yet; the next tick tries again"
  [ -z "$by_hand" ] || printf 'closed %s: %s\n' "$id" "$NEXUS_CLOSE_WHY"
}

# --- opening ----------------------------------------------------------------

nexus_close_rebind() {  # <task> <session> <workspace> <tab> <pane>
  local meta=$STATE/$1.meta lock tmp rc=1
  lock=$(fm_meta_lock_path "$meta") || return 1
  fm_lock_acquire_wait_max "$lock" 30 || return 1
  if tmp=$(mktemp "$STATE/.$1.meta.reopen.XXXXXX"); then
    if cp -p "$meta" "$tmp" && awk -v window="$2:$5" -v workspace="$3" -v tab="$4" -v pane="$5" '
        /^window=/ { $0 = "window=" window }
        /^herdr_workspace_id=/ { $0 = "herdr_workspace_id=" workspace }
        /^herdr_tab_id=/ { $0 = "herdr_tab_id=" tab }
        /^herdr_pane_id=/ { $0 = "herdr_pane_id=" pane }
        { print }' "$meta" > "$tmp" && mv -f -- "$tmp" "$meta"; then
      rc=0
    else
      rm -f -- "${tmp:?}"
    fi
  fi
  fm_lock_release "$lock" || true
  return "$rc"
}

# Makes the lane a workspace of its own under its home's, as a first launch
# does, and records it, so the relaunch finds an empty window to start in.
# Fails where that is off or not possible: the relaunch then opens a tab itself.
nexus_close_open_window() (  # <task>
  # The label of integration point IP8 is made from these two.
  # shellcheck disable=SC2034
  ID=$1 KIND=ship
  meta=$STATE/$1.meta lock='' made=0
  session=$(fm_meta_get "$meta" herdr_session)
  export HERDR_SESSION=$session
  trap '[ -z "$lock" ] || fm_lock_release "$lock" || true' EXIT
  fm_backend_source herdr && fm_backend_herdr_server_ensure "$session" && nexus_close_window_gone "$meta" || exit 1
  nexus_close_retire_journal "$1" "$(fm_backend_target_of_meta "$meta")"
  fm_backend_herdr_presentation_enabled "$CONFIG" "$STATE" || exit 1
  [ "${FM_BACKEND_HERDR_PRESENTATION_PREFERENCE:-default}" != default ] \
    || fm_backend_herdr_presentation_default_supported "$STATE" "$session" || exit 1
  path=$(fm_backend_herdr_presentation_session_lock_path "$session") && fm_lock_acquire_wait_max "$path" 60 || exit 1
  lock=$path
  parent_label=$(fm_backend_herdr_workspace_label)
  parent=$(fm_backend_herdr_projection_parent_workspace_exact "$session" "$parent_label") || exit 1
  journal=$(fm_backend_herdr_projection_journal_path "$STATE" "$1")
  token=$(fm_backend_herdr_projection_journal_create "$STATE" "$1") || exit 1
  label=$(fm_backend_herdr_projection_workspace_label "$1" "$token")
  if fm_backend_herdr_projection_create_task "$(fm_meta_get "$meta" worktree)" "$label" "fm-$1"; then
    workspace=$FM_BACKEND_HERDR_PROJECTION_WORKSPACE_ID tab=$FM_BACKEND_HERDR_PROJECTION_TAB_ID
    fm_backend_herdr_projection_order_best_effort "$session" "$workspace" "$parent_label" "$parent"
    ! nexus_close_rebind "$1" "$session" "$workspace" "$tab" "$FM_BACKEND_HERDR_PROJECTION_PANE_ID" || made=1
  fi
  if [ "$made" = 0 ]; then
    if [ "$FM_BACKEND_HERDR_PROJECTION_CLEANUP_SAFE" = 1 ] && fm_backend_herdr_projection_cleanup_exact \
      "$session" "$FM_BACKEND_HERDR_PROJECTION_PANE_ID" "$FM_BACKEND_HERDR_PROJECTION_SEEDED_PANE_ID"; then
      rm -f -- "${journal:?}"
    fi
    exit 1
  fi
  # Without the binding the window works; after a restart of herdr it is a tab.
  if home=$(fm_backend_herdr_projection_home_identity "$FM_HOME") \
    && fm_backend_herdr_projection_live_binding_matches "$session" "$token" "$workspace" "$tab" \
      "$FM_BACKEND_HERDR_PROJECTION_PANE_ID" "$parent" "$parent_label" "$label" "fm-$1"; then
    fm_backend_herdr_projection_journal_bind "$journal" "$1" "$home" "$session" "$workspace" "$tab" \
      "$FM_BACKEND_HERDR_PROJECTION_PANE_ID" "$parent" "$parent_label" "$label" "fm-$1" || true
  fi
)

nexus_close_unmark() {  # <task>: the watcher minds its instructions again
  rm -f -- "${STATE:?}/${1:?}.inbox/.escalated"
}

nexus_close_note() {  # <pull request> <commit> <trigger>
  if [ "$1" = none ]; then
    printf 'This lane was shelved at commit %s with no pull request, so its previous agent was stopped and its window closed.\n' "$2"
  else
    printf 'This lane waited for somebody else on %s at head %s, so its previous agent was stopped and its window closed.\n' "$1" "$2"
  fi
  printf 'You are a fresh agent in the same local copy on the same branch because: %s.\n' "$3"
  printf 'Do what brought you back and nothing more: read the instructions in your inbox, and the new activity on the pull request if there is one.\n'
  printf 'Leave a draft a draft unless told otherwise, then report again exactly as your instructions say.\n'
}

nexus_close_reopen() {  # <task> --trigger <text>; fm-park.sh resume
  local id=${1-} trigger record pr head message out rc=0
  task_id_ok "$id" && [ "${2-}" = --trigger ] && [ -n "${3-}" ] || die "usage: fm-park.sh resume <task-id> --trigger <text>" 2
  trigger=$3
  record=$(record_path "$id")
  [ -f "$record" ] || die "$id is not parked"
  # A closing or another reopening under way ends first.
  fm_lock_acquire_wait_max "$(lane_lock "$id")" "$ACTION_SECS" || die "another park action still holds $id"
  LOCKS_HELD="$LOCKS_HELD $(lane_lock "$id")"
  [ -f "$record" ] && [ -f "$STATE/$id.meta" ] || return 0
  if [ "$(nexus_close_agent_state "$id")" = alive ]; then
    rm -f -- "${record:?}"
    nexus_close_unmark "$id"
    message=$(fm_task_inbox_oldest_unhandled "$STATE" "$id") || return 0
    fm_task_inbox_ring herdr "$(fm_backend_target_of_meta "$STATE/$id.meta")" "$message" "fm-$id" || true
    return 0
  fi
  pr=$(record_get "$id" pr) head=$(record_get "$id" head)
  nexus_close_note "$pr" "$head" "$trigger" > "$PARK_TMP/note"
  # Before the launch, so that the fresh worker's own reports always follow it.
  nexus_close_say "$id" "working: window opened again: $trigger"
  nexus_close_open_window "$id" >/dev/null 2>&1 || true
  out=$(FM_HOME=$FM_HOME fm_run_timed "$ACTION_SECS" "$CONTROL_BIN" "$id" relaunch --note-file "$PARK_TMP/note" 2>&1) || rc=$?
  nexus_close_unmark "$id"
  if [ "$rc" != 0 ]; then
    record_write "$id" "pr=$pr" "head=$head" "parked_at=$(record_get "$id" parked_at)" \
      "slot_leased=$(record_get "$id" slot_leased)" "resume_error=$(date +%s)" || true
    nexus_close_window "$id" || true
    printf 'relaunch-failed %s: PR %s (%s): %s\n' "$id" "$pr" "$trigger" "$(printf '%s\n' "$out" | tail -1)"
    return 1
  fi
  rm -f -- "${record:?}"
  # Whoever sent an instruction knows why the lane is back.
  [ "$NEXUS_CLOSE_VERB:$trigger" = "run:$NEXUS_CLOSE_INSTRUCTION" ] || printf 'relaunched %s: PR %s - %s\n' "$id" "$pr" "$trigger"
}

# --- the sweep --------------------------------------------------------------

# Hands a merged lane to the guarded cleanup. A pull request whose merge poll
# is armed is left to the watcher, which reports the merge first.
nexus_close_merged() {  # <task> <pull request>
  local id=$1 pr=$2 mark=$STATE/$1.nexus-merged step=land now out
  if [ "$(fm_meta_get "$STATE/$id.meta" pr)" != "$pr" ]; then
    step=record
  elif [ -f "$STATE/$id.check.sh" ]; then
    return 0
  fi
  now="$step $pr $(nexus_close_copy_mark "$(fm_meta_get "$STATE/$id.meta" worktree)") $(date +%F)"
  [ "$(cat "$mark" 2>/dev/null)" != "$now" ] || return 0
  printf '%s\n' "$now" > "$mark" || return 0
  if [ "$step" = land ]; then
    # The tick that follows this sweep starts what is queued; a start here too
    # could run the cleanup twice.
    ( cmd_land "$id" --queue ) >/dev/null 2>&1 || true
  elif ! out=$(fm_run_timed "$(step_secs 30 || echo 1)" "$NEXUS_CLOSE_BIN/fm-pr-check.sh" "$id" "$pr" 2>&1); then
    report_write "$id" "cleanup-refused $id: PR $pr merged; it could not be recorded: $(printf '%s\n' "$out" | tail -1)"
  fi
}

nexus_close_visit() {  # <task>
  local id=$1 pr message decided=0 record
  [ -f "$STATE/$id.meta" ] && [ "$(fm_backend_of_meta "$STATE/$id.meta")" = herdr ] || return 0
  ! lane_busy "$id" || return 0
  record=$(record_path "$id")
  if [ ! -e "$record" ]; then
    nexus_close_decide "$id" || decided=$?
    case "$decided" in
      0) action_start "$id" park ;;
      2) nexus_close_merged "$id" "$NEXUS_CLOSE_PR" ;;
    esac
    return 0
  fi
  [ -z "$(record_get "$id" pending)" ] || return 0
  case "$(nexus_close_agent_state "$id")" in
    alive) rm -f -- "${record:?}"; return 0 ;;
    dead) action_start "$id" park; return 0 ;;
  esac
  [ -z "$(record_get "$id" resume_error)" ] || return 0
  if message=$(fm_task_inbox_oldest_unhandled "$STATE" "$id"); then
    nexus_close_send_reopen "$STATE" "$id" "$message" || true
    return 0
  fi
  pr=$(record_get "$id" pr)
  [ "$pr" != none ] && [ ! -f "$STATE/$id.check.sh" ] || return 0
  [ "$(snapshot "$pr" | jq -r .state 2>/dev/null)" != merged ] || nexus_close_merged "$id" "$pr"
}

nexus_close_sweep() {
  local lock=$STATE/.nexus-close-sweep.lock file
  local -a ids=()
  command -v jq >/dev/null 2>&1 && lock_try "$lock" || return 0
  for file in "$STATE"/*.nexus-merged; do
    [ ! -e "$file" ] || [ -e "${file%.nexus-merged}.meta" ] || rm -f -- "${file:?}"
  done
  for file in "$STATE"/*.meta; do
    [ -e "$file" ] || continue
    file=$(basename "$file" .meta)
    ! fm_pr_task_id_valid "$file" || ids+=("$file")
  done
  # The sweep and the tick it runs before share the time the tick has.
  TICK_SECS=$(((TICK_SECS + 1) / 2))
  DEADLINE=$(($(date +%s) + TICK_SECS))
  visit_lanes "$STATE/.nexus-close-next" nexus_close_visit ${ids[@]+"${ids[@]}"} >/dev/null || true
  # shellcheck disable=SC2034 # read by step_secs in bin/fm-park.sh
  DEADLINE=
  LOCKS_HELD=${LOCKS_HELD% "$lock"}
  fm_lock_release "$lock" || true
}

nexus_close_preview() {  # [<task>...]
  local file id decided
  # shellcheck source=bin/fm-dod-lib.sh
  . "$NEXUS_CLOSE_BIN/fm-dod-lib.sh"
  if [ "$#" = 0 ]; then
    for file in "$STATE"/*.meta; do
      [ ! -e "$file" ] || [ "$(fm_meta_get "$file" kind)" = secondmate ] || set -- "$@" "$(basename "$file" .meta)"
    done
  fi
  for id in "$@"; do
    decided=0
    if nexus_close_is_closed "$STATE" "$id"; then
      printf 'closed\t%s\tPR %s\n' "$id" "$(record_get "$id" pr)"
      continue
    fi
    nexus_close_decide "$id" || decided=$?
    case "$decided" in
      0) printf 'close\t%s\t%s\n' "$id" "$NEXUS_CLOSE_WHY" ;;
      2) printf 'clean up\t%s\t%s\n' "$id" "$NEXUS_CLOSE_WHY" ;;
      *) printf 'keep\t%s\t%s\n' "$id" "$NEXUS_CLOSE_WHY" ;;
    esac
  done
}
