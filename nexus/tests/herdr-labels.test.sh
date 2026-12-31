#!/usr/bin/env bash
# nexus/tests/herdr-labels.test.sh - integration point IP8: the names Nexus
# gives the herdr workspaces of its homes and tasks, and the command that
# renames a home's.
#
# Run from the repository root: bash nexus/tests/herdr-labels.test.sh
# Offline. Prints one line per case and stops at the first that fails.
#
# What these cases protect is a running installation: a home's workspace is
# found by its label, so a home that looked for the new name alone would make a
# second workspace and lose sight of its sessions. They run the real adapter,
# bin/backends/herdr.sh, the real launch and cleanup scripts and the real
# command against the stand-in for herdr of nexus/tests/herdr-lib.sh. No herdr
# and no agent runs, and every home is temporary.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/fixtures.sh"
# shellcheck source=nexus/tests/herdr-lib.sh
. "$ROOT/nexus/tests/herdr-lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-herdr-labels)
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
COMMAND=$ROOT/nexus/bin/nexus-herdr-labels.sh
TOKEN=AbCdEfGhIjKlMnOpQrStUv
unset HERDR_ENV HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_SOCKET_PATH HERDR_SESSION

# world <name>: a fresh stand-in with no workspace; sets WORLD.
world() {
  WORLD=$TMP_ROOT/$1
  herdr_stand_in "$WORLD"
}

# home <name> [<second mate's id> [<launching home>]]: a home on this code;
# sets HOME_DIR.
home() {
  HOME_DIR=$WORLD/homes/$1
  mkdir -p "$HOME_DIR/state" "$HOME_DIR/bin/backends" "$HOME_DIR/nexus/bin"
  cp "$ROOT/bin/backends/herdr.sh" "$HOME_DIR/bin/backends/"
  cp "$ROOT/nexus/bin/nexus-herdr-labels-lib.sh" "$HOME_DIR/nexus/bin/"
  [ "$#" -lt 2 ] || printf '%s\n' "$2" > "$HOME_DIR/.fm-secondmate-home"
  [ "$#" -lt 3 ] || printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$3" > "$HOME_DIR/.fm-secondmate-parent"
}

seed() { herdr_seed "$WORLD" "$@"; }
shown() { herdr_shown "$WORLD"; }
in_world() { env PATH="$WORLD/bin:$PATH" "$@"; }

# adapter <home> <script> [<argument>...]: shell code run with the adapter
# loaded, from the code root CODE, for that home.
CODE=$ROOT
adapter() {
  local at=$1 script=$2
  shift 2
  # shellcheck disable=SC2016 # expanded by the shell the adapter runs in
  in_world env FM_HOME="$at" "$BASH" -c '. "$0/bin/backends/herdr.sh"; '"$script" "$CODE" "$@"
}

# container <home>: the workspace a launch into that home's own container gets.
container() {
  local answer
  answer=$(adapter "$1" 'fm_backend_herdr_container_ensure /tmp other-home') || return 1
  answer=${answer%%$'\t'*}
  printf '%s' "${answer#*:}"
}

# task_workspace <home> <id> <kind>: the workspace a launch of that task asks
# for, by the two names bin/fm-spawn.sh knows it under.
task_workspace() {
  # shellcheck disable=SC2016 # expanded by the shell the adapter runs in
  adapter "$1" 'ID=$1 KIND=$2; fm_backend_herdr_cli default workspace create --cwd /tmp --label "$(fm_backend_herdr_projection_workspace_label "$ID" "$3")" --no-focus' "$2" "$3" "$TOKEN" >/dev/null
}

# record <home> <task>: the record of a task that has a workspace.
record() { printf 'version=1\ntask_id=%s\nprojection_id=%s\n' "$2" "$TOKEN" > "$1/state/$2.herdr-presentation"; }

relabel() { in_world "$BASH" "$COMMAND" "$@" 2>&1; }

test_a_fresh_home_gets_the_new_name() {
  world fresh
  home main
  container "$HOME_DIR" >/dev/null || fail "no container for the primary"
  home mate bugs-b2
  container "$HOME_DIR" >/dev/null || fail "no container for the second mate"
  assert_equals "new-ws-1=nexus new-ws-2=archon-bugs-b2" "$(shown)" "the workspaces made"
  assert_equals new-ws-2 "$(container "$HOME_DIR")" "a second launch into the second mate's home"
  pass "a home without a workspace gets one named nexus, a second mate's home one named archon-<id>, and the next launch finds it"
}

test_every_order_of_the_changeover_is_safe() {
  local order step at id before
  for order in 'alpha main bravo' 'main bravo alpha'; do
    world "order-${order// /-}"
    home main
    home alpha alpha-a1 "$WORLD/homes/main"
    home bravo bravo-b2 "$WORLD/homes/main"
    seed w1 firstmate
    seed w2 2ndmate-alpha-a1
    seed w3 2ndmate-bravo-b2
    seed w4 "└ job · p:$TOKEN"
    before=$(jq -c '[.tabs, .panes]' "$WORLD/model.json")
    for step in none $order; do
      if [ "$step" != none ]; then
        at=$(shown)
        assert_contains "$(relabel "$WORLD/homes/$step")" "would rename workspace " "$order, $step: the dry run"
        assert_equals "$at" "$(shown)" "$order, $step: the workspaces after the dry run"
        assert_contains "$(relabel "$WORLD/homes/$step" --apply)" "way back: herdr workspace rename " "$order, $step: the rename"
        assert_contains "$(relabel "$WORLD/homes/$step" --apply)" "nothing to rename" "$order, $step: the second run"
      fi
      for id in main=w1 alpha=w2 bravo=w3; do
        assert_equals "${id#*=}" "$(container "$WORLD/homes/${id%=*}")" "$order, after $step: the workspace of ${id%=*}"
        assert_equals "default:${id#*=}:p1"$'\t'fm-job "$(adapter "$WORLD/homes/${id%=*}" 'fm_backend_herdr_list_live default')" "$order, after $step: the live tasks of ${id%=*}"
      done
    done
    assert_equals "w1=nexus w2=archon-alpha-a1 w3=archon-bravo-b2 w4=└ job · p:$TOKEN" "$(shown)" "$order: the names at the end"
    assert_equals "$before" "$(jq -c '[.tabs, .panes]' "$WORLD/model.json")" "$order: the tabs and panes"
    assert_no_grep 'workspace create' "$WORLD/herdr-log" "$order: a second workspace was made"
    assert_equals 3 "$(grep -c 'workspace rename' "$WORLD/herdr-log")" "$order: the renames herdr was asked for"
  done
  pass "in any order, and after every step, each home finds its own workspace and tasks under either name, and only the command renames, once"
}

# place <home> <id> <kind> [<relationship>]: the workspace, and the tab to close
# in it again, that the launch of a task gets from the adapter.
place() {
  # shellcheck disable=SC2016 # expanded by the shell the adapter runs in
  adapter "$1" 'ID=$1 KIND=$2; fm_backend_herdr_container_ensure /tmp "$3"' "$2" "$3" "${4:-launcher-home}" | tr '\t' ' '
}

test_a_task_opens_in_the_window_of_the_probes() {
  local kind
  world probes
  home main
  mkdir -p "$HOME_DIR/config"
  seed w1 nexus
  echo off > "$HOME_DIR/config/herdr-presentation-spaces"
  assert_equals "default:w1 " "$(place "$HOME_DIR" new ship)" "a session without the window"
  seed w9 probes
  for kind in ship scout; do
    assert_equals "default:w9 " "$(place "$HOME_DIR" new "$kind")" "a $kind with the window there"
  done
  assert_equals "default:w1 " "$(place "$HOME_DIR" main secondmate other-home)" "a second mate"
  # The window holds a tab fm-job.
  assert_equals "default:w1 " "$(place "$HOME_DIR" job ship)" "a task with the id of another home's task there"
  echo "herdr_tab_id=w9:t1" > "$HOME_DIR/state/job.meta"
  assert_equals "default:w9 " "$(place "$HOME_DIR" job ship)" "a task whose own tab is there"
  rm "$HOME_DIR/config/herdr-presentation-spaces"
  assert_equals "default:w1 " "$(place "$HOME_DIR" new ship)" "a home without the setting"
  echo off > "$HOME_DIR/config/herdr-presentation-spaces"
  seed w8 probes
  assert_equals "default:w1 " "$(place "$HOME_DIR" new ship)" "a session with two such windows"
  assert_no_grep 'workspace create' "$WORLD/herdr-log" "a launch made a workspace"
  pass "a task opens in the window of the probes when the session has one, and in every doubt in its home's workspace"
}

# A task's own workspace is tied to its parent by the parent's label, and to
# its record by its own, and the record keeps both in upstream's form.
test_a_task_workspace_keeps_its_parent() {
  local name task
  # shellcheck disable=SC2016 # expanded by the shell the adapter runs in
  local bound='parent=$(fm_backend_herdr_projection_parent_workspace_exact default "$(fm_backend_herdr_workspace_label)") &&
    fm_backend_herdr_projection_live_binding_matches default "$1" w2 w2:t1 w2:p1 "$parent" firstmate "└ job · p:$1" fm-job'
  for name in firstmate nexus; do
    for task in job probe-job observer-job; do
      world "parent-$name-$task"
      home main
      seed w1 "$name"
      seed w2 "└ $task · p:$TOKEN"
      seed w3 archon-alpha
      adapter "$HOME_DIR" "$bound" "$TOKEN" || fail "under $name the workspace named $task lost its parent or its record"
      assert_equals "firstmate └ job · p:$TOKEN 2ndmate-alpha" "$(adapter "$HOME_DIR" 'fm_backend_herdr_cli default workspace list' | jq -r '[.result.workspaces[].label] | join(" ")')" "the names upstream's code reads under $name"
    done
  done
  pass "a task workspace belongs to its parent under the old and the new name of either, and upstream's code reads both in upstream's form"
}

# launch <id> [<argument>...]: the real launch of a task from HOME_DIR.
launch() {
  local id=$1 out
  shift
  fm_test_spawn_brief "$HOME_DIR" "$id"
  out=$(in_world env -u FM_ROOT_OVERRIDE FM_HOME="$HOME_DIR" HOME="$WORLD/user-home" FM_SPAWN_NO_GUARD=1 FM_FAKE_SLOT="$WORLD/slot-$id" \
    "$ROOT/bin/fm-spawn.sh" "$id" "$WORLD/project" 'sleep 60' --backend herdr "$@" 2>&1) || fail "the launch of $id: $out"
}

test_a_task_is_named_by_its_kind_and_cleaned_up_under_any_name() {
  local id token kind
  world kinds
  home main
  fm_test_spawn_home "$HOME_DIR"
  mkdir -p "$WORLD/user-home"
  echo manual > "$HOME_DIR/config/backlog-backend"
  echo on > "$HOME_DIR/config/herdr-presentation-spaces"
  fm_git_init_commit "$WORLD/project"
  # shellcheck disable=SC2016 # expanded by the stand-in
  printf '#!/usr/bin/env bash\n[ "${1:-}" != --root ] || shift 2\n[ "${1:-}" != get ] || { [ -d "$FM_FAKE_SLOT" ] || git clone -q "$PWD" "$FM_FAKE_SLOT"; echo "$FM_FAKE_SLOT"; }\n' > "$WORLD/bin/treehouse"
  chmod +x "$WORLD/bin/treehouse"
  seed w1 nexus
  herdr_focus "$WORLD" w1
  launch fix --mode no-mistakes --yolo off
  launch look --scout
  assert_equals "w1=nexus new-ws-1=└ probe-fix new-ws-3=└ observer-look" "$(shown | sed -E 's/ · p:[A-Za-z0-9_-]{22}//g')" "the workspaces of a ship and of a scout"
  assert_equals "fm-fix fm-look" "$(jq -r '[.tabs[] | select(.workspace_id != "w1") | .label] | join(" ")' "$WORLD/model.json")" "their tabs"
  for id in fix look; do
    token=$(sed -n 's/^projection_id=//p' "$HOME_DIR/state/$id.herdr-presentation")
    assert_equals "└ $id · p:$token" "$(sed -n 's/^workspace_label=//p' "$HOME_DIR/state/$id.herdr-presentation")" "the label in the record of $id"
    rm "$HOME_DIR/state/$id.meta"
  done

  # Two made by upstream's code; the second one's own id starts like a new name.
  seed w5 "└ old · p:${TOKEN%v}w"
  seed w6 "└ probe-lamp · p:$TOKEN"
  record "$HOME_DIR" probe-lamp
  record "$HOME_DIR" old
  sed -i.bak "s/$TOKEN/${TOKEN%v}w/" "$HOME_DIR/state/old.herdr-presentation" && rm "$HOME_DIR/state/old.herdr-presentation.bak"
  jq '.agents = []' "$WORLD/model.json" > "$WORLD/model.new" && mv "$WORLD/model.new" "$WORLD/model.json"
  in_world env FM_HOME="$HOME_DIR" FM_HERDR_PS_BIN="$WORLD/ps" "$BASH" "$ROOT/bin/fm-herdr-session-cleanup.sh" > "$WORLD/cleanup" 2>&1
  assert_equals w1:p1 "$(jq -r '[.panes[].pane_id] | join(" ")' "$WORLD/model.json")" "the panes after the cleanup, which said: $(cat "$WORLD/cleanup")"
  assert_equals "" "$(find "$HOME_DIR/state" -name '*.herdr-presentation')" "the records after the cleanup"

  for kind in '' secondmate ship; do
    world "kind-${kind:-none}"
    home main
    [ "$kind" != ship ] || rm "$HOME_DIR/nexus/bin/nexus-herdr-labels-lib.sh"
    task_workspace "$HOME_DIR" fix "$kind"
    # shellcheck disable=SC2016 # expanded by the shell the adapter runs in
    ID=other KIND=ship adapter "$HOME_DIR" 'fm_backend_herdr_cli default workspace create --cwd /tmp --label "$1"' "└ fix · p:$TOKEN" >/dev/null
    assert_equals "new-ws-1=└ fix · p:$TOKEN new-ws-2=└ fix · p:$TOKEN" "$(shown)" "a workspace of the kind '$kind' and one of another task"
  done
  pass "a ship's workspace is made as probe-<task> and a scout's as observer-<task>, one of an unknown kind or of a home on older code keeps the original's label, and the cleanup closes each, old ones included"
}

test_two_candidates_are_refused() {
  local out
  world both
  home main
  seed w1 firstmate
  seed w2 nexus
  out=$(container "$HOME_DIR" 2>&1) && fail "a launch chose between two workspaces: $out"
  assert_contains "$out" "(w1 w2)" "the launch does not name both"
  out=$(relabel "$HOME_DIR" --apply) && fail "the command chose between two workspaces: $out"
  assert_contains "$out" "w1 firstmate, w2 nexus" "the command does not name both"
  assert_equals "w1=firstmate w2=nexus" "$(shown)" "the workspaces"
  pass "two workspaces that carry the two names of one home are refused by a launch and by the command, which name both"
}

test_a_home_on_older_code_keeps_the_old_name() {
  local out half
  for half in library adapter; do
    world "older-$half"
    home main
    home mate bugs-b2 "$WORLD/homes/main"
    case $half in
      library) rm "$HOME_DIR/nexus/bin/nexus-herdr-labels-lib.sh" ;;
      adapter) printf '# an adapter without the hook\n' > "$HOME_DIR/bin/backends/herdr.sh" ;;
    esac
    container "$HOME_DIR" >/dev/null || fail "no container for a home on older code"
    assert_equals "new-ws-1=2ndmate-bugs-b2" "$(shown)" "the workspace made for a home whose $half is older"
    out=$(relabel "$HOME_DIR" --apply) && fail "the command renamed the workspace of a home on older code: $out"
    assert_contains "$out" "$HOME_DIR does not know" "the refusal does not name the home"

    home mate bugs-b2 "$WORLD/homes/main"
    rm "$WORLD/homes/main/nexus/bin/nexus-herdr-labels-lib.sh"
    out=$(relabel "$HOME_DIR" --apply) && fail "the command renamed a workspace its launching home would not find: $out"
    assert_contains "$out" "$WORLD/homes/main, which launches this second mate" "the refusal does not name the launching home"
    assert_equals "new-ws-1=2ndmate-bugs-b2" "$(shown)" "the workspace after the refusals"
  done
  pass "a home on older code gets the only name its code can find, and the command refuses it, and a second mate whose launching home is on older code"
}

# Two of upstream's real-herdr tests name no home, so the adapter falls back to
# the folder its code is in. A state folder there says nothing: the tests that
# ran before leave one behind.
test_a_call_that_names_no_home_keeps_the_old_name() {
  local caller out want
  # shellcheck disable=SC2016 # expanded by the shell the adapter runs in
  local load='. "$0/bin/fm-backend.sh"; fm_backend_source herdr; '
  for caller in nobody environment launch; do
    world "named-by-$caller"
    mkdir -p "$WORLD/code/state"
    cp -R "$ROOT/bin" "$ROOT/nexus" "$WORLD/code/"
    want=nexus
    # shellcheck disable=SC2016 # expanded by the shell the adapter runs in
    case $caller in
      nobody)
        want=firstmate
        in_world env -u FM_HOME -u FM_ROOT_OVERRIDE "$BASH" -c "$load"'fm_backend_herdr_container_ensure /tmp other-home' "$WORLD/code"
        ;;
      environment)
        in_world env -u FM_ROOT_OVERRIDE FM_HOME="$WORLD/code" "$BASH" -c "$load"'fm_backend_herdr_container_ensure /tmp other-home' "$WORLD/code"
        ;;
      launch) # as bin/fm-spawn.sh names the home, for the one call
        in_world env -u FM_HOME -u FM_ROOT_OVERRIDE "$BASH" -c "$load"'answer=$(FM_HOME="$0" fm_backend_herdr_container_ensure /tmp other-home)' "$WORLD/code"
        ;;
    esac >/dev/null || fail "no container for a home named by $caller"
    assert_equals "new-ws-1=$want" "$(shown)" "the workspace made for a home named by $caller"
  done
  rm -r "$WORLD/code/state"
  out=$(relabel "$WORLD/code" --apply) && fail "the command took a folder without state for a home: $out"
  assert_contains "$out" "$WORLD/code is not a home" "the refusal does not say why"
  pass "a call that names no home keeps the original's name, a home named in the environment or for the one call gets the new one, and the command refuses a folder that is no home"
}

# An aborted launch reads the workspaces in its exit trap before it closes
# what it made. A `return` without a value answers there with the status from
# before the trap in some versions of bash, 5.2 among them but not 3.2 or 5.3,
# so only such a version can fail this case for that reason.
test_an_exit_trap_gets_herdrs_own_status() {
  # shellcheck disable=SC2016 # expanded by the shell the adapter runs in
  local script='trap '\''fm_backend_herdr_cli default workspace list >/dev/null 2>&1 && echo read || echo failed'\'' EXIT; exit "$1"'
  world trap
  home main
  assert_equals read "$(adapter "$HOME_DIR" "$script" 1)" "the list, read while a failed launch ends"
  touch "$WORLD/down"
  assert_equals failed "$(adapter "$HOME_DIR" "$script" 0)" "the list herdr did not give, while a launch that worked ends"
  pass "a workspace command run in an exit trap answers with herdr's status, not with the status the shell is ending with"
}

test_without_the_layer_every_name_is_upstreams() {
  world plain
  mkdir -p "$WORLD/code"
  cp -R "$ROOT/bin" "$WORLD/code/bin"
  home main
  CODE=$WORLD/code
  container "$HOME_DIR" >/dev/null || fail "no container for the primary"
  home mate bugs-b2
  container "$HOME_DIR" >/dev/null || fail "no container for the second mate"
  task_workspace "$HOME_DIR" fix ship
  seed w9 nexus
  seed w8 "└ probe-fix · p:$TOKEN"
  assert_equals "$(in_world herdr workspace list)" "$(adapter "$HOME_DIR" 'fm_backend_herdr_cli default workspace list')" "herdr's answer"
  CODE=$ROOT
  assert_equals "new-ws-1=firstmate new-ws-2=2ndmate-bugs-b2 new-ws-3=└ fix · p:$TOKEN w9=nexus w8=└ probe-fix · p:$TOKEN" "$(shown)" "the workspaces made"
  pass "with nexus/ absent the adapter names, finds and lists workspaces exactly as upstream's"
}

test_the_command_says_what_it_cannot_do() {
  local out code
  world failures
  home main
  assert_contains "$(relabel "$HOME_DIR" --apply)" "no workspace in herdr session default" "a home without a workspace"
  seed w1 firstmate
  touch "$WORLD/rename-fails"
  out=$(relabel "$HOME_DIR" --apply) && fail "a failed rename was reported as done: $out"
  assert_contains "$out" "did not rename workspace w1" "the failed rename"
  touch "$WORLD/down"
  out=$(relabel "$HOME_DIR") && fail "an unreadable session was accepted: $out"
  assert_contains "$out" "cannot read the workspaces" "the unreadable session"
  assert_equals "w1=firstmate" "$(shown)" "the workspaces"
  for out in '' "$TMP_ROOT/absent" "$HOME_DIR --aply" "$HOME_DIR $HOME_DIR"; do
    # shellcheck disable=SC2086 # each word is one argument
    relabel $out >/dev/null
    code=$?
    expect_code 2 "$code" "the arguments '$out'"
  done
  pass "the command says when there is nothing to rename, when herdr fails and when its arguments are wrong, and renames nothing"
}

test_a_fresh_home_gets_the_new_name
test_every_order_of_the_changeover_is_safe
test_a_task_opens_in_the_window_of_the_probes
test_a_task_workspace_keeps_its_parent
test_a_task_is_named_by_its_kind_and_cleaned_up_under_any_name
test_two_candidates_are_refused
test_a_home_on_older_code_keeps_the_old_name
test_a_call_that_names_no_home_keeps_the_old_name
test_an_exit_trap_gets_herdrs_own_status
test_without_the_layer_every_name_is_upstreams
test_the_command_says_what_it_cannot_do
