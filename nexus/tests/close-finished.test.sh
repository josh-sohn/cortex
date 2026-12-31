#!/usr/bin/env bash
# nexus/tests/close-finished.test.sh - integration points IP9 to IP12: the
# window of a finished worker closes, and opens again when there is something
# to do.
#
# Run from the repository root: bash nexus/tests/close-finished.test.sh [<case>...]
# Offline. Prints one line per case and exits non-zero when any case fails.
#
# What these cases protect is work and words: no window closes over work that
# is not proven safe or a worker that is not at its end, and no instruction to
# a closed lane is lost or answered with an error. They run the real
# bin/fm-park.sh, bin/fm-send.sh, bin/fm-session-start.sh's and the fleet
# snapshot's reading, and the real herdr adapter, against the stand-in for
# herdr of nexus/tests/herdr-lib.sh and one for the forge. The stop, the
# relaunch and the cleanup of a worker are stand-ins too, which record how they
# were called. No herdr and no agent runs, and every home is temporary.
# The cases are started by name, at the end.
# shellcheck disable=SC2329
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/fixtures.sh"
# shellcheck source=nexus/tests/herdr-lib.sh
. "$ROOT/nexus/tests/herdr-lib.sh"
fm_git_identity nexustest nexustest@example.invalid

TMP_ROOT=$(fm_test_tmproot nexus-close-finished)
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
PR=https://github.com/example/repo/pull/7
unset HERDR_ENV HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_SOCKET_PATH HERDR_SESSION

# stubs: what the lifecycle owners and the forge answer in WORLD.
stubs() {
  mv "$WORLD/bin/herdr" "$WORLD/bin/herdr-stand-in"
  # A pane that holds an agent shows its process, not an idle shell.
  cat > "$WORLD/bin/herdr" <<SH
#!/usr/bin/env bash
if [ "\$1 \${2:-}" = 'pane process-info' ] && jq -e --arg p "\$4" '.agents | index(\$p)' "$WORLD/model.json" >/dev/null; then
  exec jq -nc --arg p "\$4" '{result: {type: "pane_process_info", process_info: {pane_id: \$p, shell_pid: 99999999,
    foreground_process_group_id: 99999998, foreground_processes: [{pid: 99999998, name: "claude", argv0: "claude"}]}}}'
fi
if [ "\$1 \${2:-} \${3:-}" = 'terminal title clear' ]; then
  [ -e "$WORLD/watched" ] && echo '{"result":{"reason":"cleared"}}' || echo '{"result":{"reason":"no_foreground_client"}}'
  exit 0
fi
# As herdr does, and the stand-in does not: an error is a failure, and a
# workspace goes with its last pane.
answer=\$("$WORLD/bin/herdr-stand-in" "\$@") || exit
printf '%s\n' "\$answer"
case "\$answer" in '{"error"'*) exit 1 ;; esac
[ "\$1 \${2:-}" != 'pane close' ] || { jq '[.panes[].workspace_id] as \$held | .workspaces |= map(select(.workspace_id as \$id | \$held | index(\$id)))' \
  "$WORLD/model.json" > "$WORLD/model.close" && mv "$WORLD/model.close" "$WORLD/model.json"; }
SH
  cat > "$WORLD/bin/gh" <<SH
#!/usr/bin/env bash
case "\$*" in
  *"/rules/branches/"*) echo '[]'; exit 0 ;;
  *"/branches/"*) echo '{"protected":false}'; exit 0 ;;
esac
[ ! -e "$WORLD/forge-down" ] || exit 1
jq -s . "$WORLD/pr.json"
SH
  cat > "$WORLD/bin/control" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$WORLD/control.log"
pane=\$(sed -n 's/^herdr_pane_id=//p' "$HOME_DIR/state/\$1.meta")
case \$2 in
  exit)
    [ ! -e "$WORLD/exit-hook" ] || . "$WORLD/exit-hook"
    jq --arg p "\$pane" '.agents -= [\$p]' "$WORLD/model.json" > "$WORLD/model.exit" && mv "$WORLD/model.exit" "$WORLD/model.json" ;;
  relaunch)
    cat "\$4" > "$WORLD/note"
    [ ! -e "$WORLD/relaunch-fails" ] || { echo 'error: signed out'; exit 1; }
    jq --arg p "\$pane" '.agents += [\$p]' "$WORLD/model.json" > "$WORLD/model.exit" && mv "$WORLD/model.exit" "$WORLD/model.json" ;;
esac
SH
  cat > "$WORLD/bin/teardown" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$WORLD/teardown.log"
[ ! -e "$WORLD/teardown-refuses" ] || { echo 'REFUSED: worktree has uncommitted changes' >&2; exit 1; }
rm -f "$HOME_DIR/state/\$1.meta"
SH
  printf '#!/usr/bin/env bash\ncat "%s/crew" 2>/dev/null || echo "state: done · source: status-log · ready"\n' "$WORLD" > "$WORLD/bin/crew-state"
  chmod +x "$WORLD"/bin/*
}

# world <name> [<second mate's id>]: a home with the switch on and one finished
# lane, `job`, whose pull request is open and clean. Sets WORLD, HOME_DIR,
# STATE and COPY.
world() {
  WORLD=$TMP_ROOT/$1 HOME_DIR=$TMP_ROOT/$1/home COPY=$TMP_ROOT/$1/copy
  STATE=$HOME_DIR/state
  herdr_stand_in "$WORLD"
  mkdir -p "$STATE" "$HOME_DIR/config" "$HOME_DIR/data" "$HOME_DIR/bin/backends" "$HOME_DIR/nexus/bin"
  cp "$ROOT/bin/backends/herdr.sh" "$HOME_DIR/bin/backends/"
  cp "$ROOT/nexus/bin/nexus-herdr-labels-lib.sh" "$HOME_DIR/nexus/bin/"
  touch "$HOME_DIR/config/nexus-close-finished"
  # The stand-in names no server version, on which a home's default depends.
  echo on > "$HOME_DIR/config/herdr-presentation-spaces"
  stubs
  git init -q --bare "$WORLD/origin.git"
  git init -q -b main "$WORLD/project"
  git -C "$WORLD/project" remote add origin "$WORLD/origin.git"
  git -C "$WORLD/project" commit -q --allow-empty -m base
  git -C "$WORLD/project" worktree add -q -b fm/job "$COPY" main
  git -C "$COPY" commit -q --allow-empty -m work
  git -C "$COPY" push -q origin fm/job 2>/dev/null
  herdr_seed "$WORLD" w1 nexus
  herdr_focus "$WORLD" w1
  herdr_seed "$WORLD" w2 "└ probe-job · p:AbCdEfGhIjKlMnOpQrStUv"
  jq '.agents = ["w2:p1"]' "$WORLD/model.json" > "$WORLD/model.new" && mv "$WORLD/model.new" "$WORLD/model.json"
  fm_write_meta "$STATE/job.meta" "backend=herdr" "window=default:w2:p1" "endpoint_task_id=job" "worktree=$COPY" \
    "project=$WORLD/project" "kind=ship" "mode=direct-PR" "harness=claude" "branch=fm/job" "pr=$PR" \
    "herdr_session=default" "herdr_workspace_id=w2" "herdr_tab_id=w2:t1" "herdr_pane_id=w2:p1"
  printf 'gen1\n' > "$STATE/job.busy-gen"
  worker idle Stop
  printf '#!/bin/sh\nexit 0\n' > "$STATE/job.check.sh"
  report "done [at=1]: PR $PR"
  pull_request
}

worker() { printf 'v1 gen=gen1 seq=3 state=%s source=claude-hook event=%s ts=%s\n' "$1" "$2" "$(date +%s)" > "$STATE/job.busy-state"; }
report() { printf '%s\n' "$1" > "$STATE/job.status"; }

# pull_request [<jq edit of the pull request>]: open, clean and long settled.
pull_request() {
  jq -n --arg head "$(git -C "$COPY" rev-parse HEAD)" '{data: {repository: {pullRequest: {
    state: "OPEN", isDraft: false, headRefOid: $head, baseRefName: "main", mergeable: "MERGEABLE", mergeStateStatus: "CLEAN", reviewDecision: null,
    commits: {nodes: [{commit: {oid: $head, committedDate: "2026-01-01T00:00:00Z", checkSuites: {nodes: [{createdAt: "2026-01-01T00:00:00Z"}]},
      statusCheckRollup: {state: "SUCCESS", contexts: {pageInfo: {hasNextPage: false}, nodes: []}}}}]},
    reviewThreads: {totalCount: 0, nodes: []}, reviews: {totalCount: 0, nodes: []},
    comments: {totalCount: 0, nodes: [], pageInfo: {hasNextPage: false}}}}}}' \
    | jq ".data.repository.pullRequest |= (${1:-.})" > "$WORLD/pr.json"
}

in_home() {
  env PATH="$WORLD/bin:$PATH" FM_HOME="$HOME_DIR" FM_HERDR_PS_BIN="$WORLD/ps" FM_PARK_CONTROL_BIN="$WORLD/bin/control" \
    FM_PARK_TEARDOWN_BIN="$WORLD/bin/teardown" FM_PARK_CREW_STATE_BIN="$WORLD/bin/crew-state" "$@"
}
park() { in_home "$BASH" "$ROOT/bin/fm-park.sh" "$@" 2>&1; }
would() { park would-close job | cut -f1,3; }
panes() { jq -r '[.panes[].pane_id] | join(" ")' "$WORLD/model.json"; }

# eventually <what> <command...>: what a detached action does, within a minute.
eventually() {
  local what=$1 try
  shift
  for ((try = 0; try < 600; try++)); do
    ! "$@" || return 0
    sleep 0.1
  done
  fail "$what: $(cat "$WORLD/control.log" 2>/dev/null) / $(park would-close job) / $(cat "$STATE/job.status")"
}
is_closed() { [ -f "$STATE/job.review-park" ] && ! grep -q pending "$STATE/job.review-park" && [ "$(panes)" = w1:p1 ] && park_lock_free; }
is_open() { [ ! -e "$STATE/job.review-park" ] && jq -e '.agents | length == 1' "$WORLD/model.json" >/dev/null && park_lock_free; }
park_lock_free() { [ ! -e "$STATE/.review-park-job.lock" ] && [ ! -L "$STATE/.review-park-job.lock" ]; }
closed() { # a lane that a tick closed
  park tick > "$WORLD/tick.out"
  eventually "the lane did not close" is_closed
}
keeps() { # <what> <why>: the lane stays open, and the tick starts nothing
  case "$(would)" in
    "keep"$'\t'*"$2"*) ;;
    *) fail "$1: $(would)" ;;
  esac
  park tick >/dev/null
  [ ! -e "$WORLD/control.log" ] && [ ! -e "$STATE/job.review-park" ] || fail "$1: the tick touched the lane"
}

test_off_without_the_switch() {
  world off
  rm "$HOME_DIR/config/nexus-close-finished"
  park tick > "$WORLD/out"
  [ ! -s "$WORLD/out" ] && [ ! -e "$WORLD/control.log" ] || fail "a home without the switch was touched"
  world mate-off
  printf 'search\n' > "$HOME_DIR/.fm-secondmate-home"
  printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$WORLD/primary" > "$HOME_DIR/.fm-secondmate-parent"
  mkdir -p "$WORLD/primary/config"
  park tick >/dev/null
  [ ! -e "$WORLD/control.log" ] || fail "a second mate followed a file of its own"
  touch "$WORLD/primary/config/nexus-close-finished"
  # The home's own workspace carries its name.
  jq '(.workspaces[] | select(.workspace_id == "w1") | .label) = "archon-search"' "$WORLD/model.json" > "$WORLD/m" && mv "$WORLD/m" "$WORLD/model.json"
  closed
  pass "only the primary's file switches it on, and a second mate's home follows it"
}

test_a_finished_lane_closes() {
  world ready
  # shellcheck disable=SC2016 # expanded by the shell that loads the library
  watcher() { in_home "$BASH" -c '. "$0/bin/fm-wake-lib.sh"; "$@"' "$ROOT" "$@"; }
  watcher fm_wake_status_mark_current "$STATE" "$STATE/job.status"
  closed
  watcher fm_wake_signal_seen_current "$STATE" "$STATE/job.status" || fail "the closing would wake its own supervisor"
  [ "$(cat "$WORLD/control.log")" = "job exit" ] || fail "the agent was not stopped by its owner"
  [ -f "$STATE/job.meta" ] && [ -d "$COPY" ] || fail "the record or the copy went"
  case "$(tail -1 "$STATE/job.status")" in "paused "*"PR $PR waits for its review or its merge"*) ;; *) fail "the log says $(tail -1 "$STATE/job.status")" ;; esac
  park tick > "$WORLD/out"
  { [ ! -s "$WORLD/out" ] && is_closed; } || fail "a closed lane was not left alone: $(cat "$WORLD/out")"
  pass "a worker whose pull request waits for others is stopped and its window closes; all else stays"
}

test_which_lanes_are_at_their_end() {
  world which
  pull_request '.isDraft = true | .mergeStateStatus = "DRAFT"'
  [ "$(would)" = "close"$'\t'"PR $PR is held as a draft" ] || fail "a held draft: $(would)"
  # Nobody records a draft: the worker's report names it.
  sed -i.bak '/^pr=/d' "$STATE/job.meta"
  report "paused [at=1]: PR $PR held as a draft; https://github.com/example/repo/pull/9 has to land first"
  [ "$(would)" = "close"$'\t'"PR https://github.com/example/repo/pull/9 is held as a draft" ] || fail "an unrecorded draft: $(would)"
  pull_request '.state = "CLOSED"'
  case "$(would)" in "close"$'\t'*"was closed") ;; *) fail "a closed pull request: $(would)" ;; esac
  # A pull request of another lane has another head.
  pull_request '.headRefOid = "1111111111111111111111111111111111111111" | .commits.nodes[0].commit.oid = .headRefOid'
  case "$(would)" in "keep"$'\t'*"no pull request"*) ;; *) fail "another lane's pull request: $(would)" ;; esac
  printf '## In flight\n- [ ] job - A job (kind: ship) (since 2026-01-01) (hold: later)\n## Queued\n## Done\n' > "$HOME_DIR/data/backlog.md"
  cp "$ROOT/.tasks.toml" "$HOME_DIR/"
  if command -v tasks-axi >/dev/null 2>&1; then
    [ "$(would)" = "close"$'\t'"shelved with no pull request" ] || fail "a shelved lane: $(would)"
    pass "a draft, a closed pull request and a shelved item count as finished, another lane's pull request does not"
  else
    pass "a draft and a closed pull request count as finished, another lane's pull request does not"
    printf 'ok - a shelved item counts as finished # SKIP tasks-axi is not installed\n'
  fi
  report "paused [at=1]: waiting for a word"
  rm "$HOME_DIR/data/backlog.md"
  [ "$(park park job)" = "closed job: shelved with no pull request" ] || fail "a person could not close a lane: $(cat "$STATE/job.status")"
  pass "a person closes a lane without a pull request by hand"
}

test_a_worker_with_something_to_do_is_kept() {
  world busy
  worker busy UserPromptSubmit
  keeps "a turn" "not idle"
  worker idle Stop
  report "paused [at=1] [wait=job]: the suite runs"
  keeps "a job of its own" "a job of its own"
  report "paused [at=1]: PR $PR until 2999-01-01T00:00Z"
  keeps "a time it named" "until a time"
  report "needs-decision [at=1] [key=shape]: which one?"$'\n'"paused [at=2]: PR $PR"
  keeps "a question" "open question"
  report "working [at=1]: on it"
  keeps "no end" "not reported an end"
  report "done [at=1]: PR $PR"
  mkdir -p "$STATE/job.inbox"
  printf 'x\n' > "$STATE/job.inbox/001.msg"
  keeps "an instruction" "unread instruction"
  rm -r "$STATE/job.inbox"
  echo 'state: working · source: run-step · tests' > "$WORLD/crew"
  keeps "a run under way" "has not ended"
  rm "$WORLD/crew"
  sed -i.bak 's/^kind=ship/kind=secondmate/' "$STATE/job.meta"
  keeps "a second mate" "not a ship"
  pass "a turn, an own job, a named time, a question, an instruction, a run and a second mate keep a window open"
}

test_a_pull_request_with_something_to_do_is_kept() {
  world todo
  pull_request '.commits.nodes[0].commit.statusCheckRollup.state = "FAILURE"'
  keeps "a failing check" "CI is failure"
  pull_request '.isDraft = true | .mergeable = "CONFLICTING"'
  keeps "a conflict in a draft" "merge conflicts"
  pull_request '.reviewThreads = {totalCount: 1, nodes: [{isResolved: false, comments: {totalCount: 0, nodes: []}}]}'
  keeps "an open review thread" "unresolved"
  touch "$WORLD/forge-down"
  keeps "a forge that does not answer" "cannot be read"
  pass "a failing check, a conflict, an open thread and an unread forge keep a window open"
}

test_work_that_is_not_safe_is_kept() {
  world unsafe
  echo draft > "$COPY/notes.txt"
  keeps "uncommitted work" "uncommitted work"
  git -C "$COPY" add notes.txt && git -C "$COPY" commit -q -m local
  keeps "an unpushed commit" "its local copy is at"
  sed -i.bak '/^pr=/d' "$STATE/job.meta"
  report "paused [at=1]: waiting for a word"
  case "$(park park job)" in *"on no remote branch"*) ;; *) fail "by hand, an unpushed commit was accepted" ;; esac
  [ ! -e "$WORLD/control.log" ] || fail "a worker with unpushed work was stopped"
  pass "uncommitted or unpushed work keeps a window open, by hand too"
}

test_a_window_somebody_looks_at_is_kept() {
  world watched
  herdr_focus "$WORLD" w2
  touch "$WORLD/watched"
  case "$(park park job)" in *"somebody is looking"*) ;; *) fail "a watched window was closed" ;; esac
  [ ! -e "$WORLD/control.log" ] || fail "a watched worker was stopped"
  pass "a window somebody is looking at stays, with its worker"
}

test_an_instruction_opens_a_closed_lane() {
  local text
  for text in "Please rebase it" "/review"; do
    world "send-${#text}"
    closed
    in_home "$BASH" "$ROOT/bin/fm-send.sh" job "$text" > "$WORLD/send.out" 2>&1 || fail "the send failed: $(cat "$WORLD/send.out")"
    ! grep -qiE 'fm-send:|error' "$WORLD/send.out" || fail "the sender was told of a trouble: $(cat "$WORLD/send.out")"
    grep -rqF -- "$text" "$STATE/job.inbox" || fail "the instruction is not in the inbox"
    eventually "the lane did not open" is_open
    [ ! -e "$STATE/job.inbox/.escalated" ] || fail "the watcher would not mind the instruction any more"
    case "$(herdr_shown "$WORLD")" in "w1=nexus new-ws-"*"=└ probe-job · p:"*) ;; *) fail "the window is not the lane's own: $(herdr_shown "$WORLD")" ;; esac
    grep -qx "herdr_pane_id=$(panes | cut -d' ' -f2)" "$STATE/job.meta" || fail "the record names another window"
    grep -q 'an instruction is waiting' "$WORLD/note" || fail "the worker is not told why it is back"
  done
  pass "a text sent to a closed lane, a command too, is kept, answered without trouble and opens a window of the lane's own"
}

test_an_instruction_during_the_closing_is_kept() {
  world race
  # shellcheck disable=SC2016 # expanded when the agent is stopped
  printf 'PATH=%q:$PATH FM_HOME=%q FM_HERDR_PS_BIN=%q FM_PARK_CONTROL_BIN=%q "$BASH" %q job "One more thing" >> %q 2>&1 || echo SEND-FAILED >> %q\nrm %q\n' \
    "$WORLD/bin" "$HOME_DIR" "$WORLD/ps" "$WORLD/bin/control" "$ROOT/bin/fm-send.sh" "$WORLD/send.out" "$WORLD/send.out" "$WORLD/exit-hook" > "$WORLD/exit-hook"
  park tick >/dev/null
  eventually "the lane did not come back" grep -qs relaunch "$WORLD/control.log"
  eventually "the lane did not open" is_open
  ! grep -qE 'SEND-FAILED|error' "$WORLD/send.out" || fail "the sender was told of a trouble: $(cat "$WORLD/send.out")"
  grep -rqF "One more thing" "$STATE/job.inbox" || fail "the instruction is lost"
  pass "an instruction that arrives while the worker is being stopped brings the lane back"
}

test_the_forge_opens_a_closed_lane() {
  world review
  closed
  pull_request '.comments = {totalCount: 1, pageInfo: {hasNextPage: false}, nodes: [{author: {login: "reviewer", __typename: "User"}, createdAt: "2999-01-01T00:00:00Z", updatedAt: "2999-01-01T00:00:00Z"}]}'
  park tick >/dev/null
  eventually "the lane did not open" is_open
  grep -q 'new comments from reviewer' "$WORLD/note" || fail "the worker is not told why it is back: $(cat "$WORLD/note")"
  pass "a review comment opens a closed lane"
}

test_a_failed_opening_is_told_and_leaves_no_window() {
  world failed
  closed
  touch "$WORLD/relaunch-fails"
  in_home "$BASH" "$ROOT/bin/fm-send.sh" job "Please rebase it" >/dev/null 2>&1 || fail "the send failed"
  eventually "nothing was reported" compgen -G "$STATE/.review-park-report-job-*" >/dev/null
  [ "$(panes)" = w1:p1 ] || fail "an empty window stayed: $(panes)"
  case "$(park tick)" in *"relaunch-failed job"*"signed out"*) ;; *) fail "the failure was not told" ;; esac
  rm "$WORLD/relaunch-fails"
  in_home "$BASH" "$ROOT/bin/fm-send.sh" job "Again" >/dev/null 2>&1
  eventually "a later instruction did not open it" is_open
  pass "an opening that fails is reported, leaves no empty window and is tried again on the next instruction"
}

cleanups() { [ "$(wc -l < "$WORLD/teardown.log" | tr -d ' ')" = "$1" ]; }

test_a_merged_lane_is_cleaned_up() {
  world merged
  pull_request '.state = "MERGED"'
  park tick >/dev/null
  [ ! -e "$WORLD/teardown.log" ] || fail "the cleanup overtook the merge poll"
  rm "$STATE/job.check.sh"
  report "working [at=1]: on it"
  park tick >/dev/null
  eventually "the lane was not cleaned up" test ! -e "$STATE/job.meta"
  [ "$(cat "$WORLD/teardown.log")" = job ] || fail "the cleanup was called with $(cat "$WORLD/teardown.log")"
  world merged-refused
  rm "$STATE/job.check.sh"
  pull_request '.state = "MERGED"'
  touch "$WORLD/teardown-refuses"
  park tick >/dev/null
  eventually "the refusal was not kept for the next tick" compgen -G "$STATE/.review-park-report-job-*" >/dev/null
  eventually "the request was not taken back" test ! -e "$STATE/job.review-park-land"
  case "$(park tick)" in *"cleanup-refused job"*"uncommitted changes"*) ;; *) fail "the refusal was not told" ;; esac
  park tick >/dev/null
  [ ! -e "$STATE/job.review-park-land" ] || fail "a refused cleanup was asked for again"
  eventually "the lock was not released" park_lock_free
  cleanups 1 && [ -f "$STATE/job.meta" ] || fail "a refused cleanup was repeated"
  echo more > "$COPY/more.txt"
  park tick >/dev/null
  eventually "a changed copy was not tried again" cleanups 2
  pass "a merged lane goes to the guarded cleanup without force; a refusal is told once and tried again when the copy changes"
}

test_a_closed_lane_is_not_reported_lost() {
  world quiet
  # shellcheck source=/dev/null
  snapshot_says() { in_home "$BASH" "$ROOT/bin/fm-fleet-snapshot.sh" --json 2>/dev/null | jq -c '.tasks[] | select(.id == "job") | .endpoint.exists'; }
  start_says() { in_home env FM_BOOTSTRAP_DETECT_ONLY=1 "$BASH" "$ROOT/bin/fm-session-start.sh" 2>/dev/null | grep '^endpoint:'; }
  closed
  [ "$(snapshot_says)" = null ] || fail "the snapshot says $(snapshot_says)"
  case "$(start_says)" in "endpoint: closed on purpose"*) ;; *) fail "the session start says $(start_says)" ;; esac
  rm "$STATE/job.review-park"
  [ "$(snapshot_says)" = false ] || fail "a lost window reads $(snapshot_says)"
  case "$(start_says)" in "endpoint: dead"*) ;; *) fail "a lost window at the session start: $(start_says)" ;; esac
  pass "neither the session start nor the fleet snapshot calls a closed lane dead, and a lost one still is"
}

test_switched_off_a_closed_lane_still_comes_back() {
  world left
  closed
  rm "$HOME_DIR/config/nexus-close-finished"
  in_home "$BASH" "$ROOT/bin/fm-send.sh" job "Please rebase it" > "$WORLD/send.out" 2>&1 || fail "the send failed"
  eventually "the lane was not relaunched" grep -qs relaunch "$WORLD/control.log"
  pass "a lane that was closed before the switch went off still comes back for an instruction"
}

# Every case has a world of its own, so they run side by side.
CASES=${*:-$(declare -F | awk '$3 ~ /^test_/ { print $3 }')}
for case_name in $CASES; do
  ( "$case_name" ) > "$TMP_ROOT/$case_name.out" 2>&1 &
  printf '%s %s\n' "$!" "$case_name"
done > "$TMP_ROOT/cases"
FAILED=0
while read -r pid case_name; do
  wait "$pid" || FAILED=1
  cat "$TMP_ROOT/$case_name.out"
done < "$TMP_ROOT/cases"
exit "$FAILED"
