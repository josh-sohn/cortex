#!/usr/bin/env bash
# nexus/tests/working.test.sh - `nexus working`, how many are working right now across this machine's homes.
#
# Run from the repository root: bash nexus/tests/working.test.sh
# Offline. Prints one line per case and stops at the first that fails. The
# homes are temporary, and the only herdr that runs is a stand-in that prints
# the agents a case gives it, in the form of herdr 0.9.5's `agent list`.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-working)
MAIN=$TMP_ROOT/main
MATE=$TMP_ROOT/mate
AGENTS=$TMP_ROOT/agents
mkdir -p "$TMP_ROOT/bin"
cat > "$TMP_ROOT/bin/herdr" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$TMP_ROOT/herdr-log"
cat "$AGENTS" 2>/dev/null
SH
chmod +x "$TMP_ROOT/bin/herdr"

working() { PATH=$TMP_ROOT/bin:$PATH FM_HOME=$MAIN "$BASH" "$ROOT/nexus/bin/nexus" working | tr '\n' ' '; }

# task <home> <kind> <pane> <turn record: busy, idle or none>: one task on
# herdr, named after its pane.
task() {
  printf 'harness=claude\nkind=%s\nbackend=herdr\nherdr_session=lab\nherdr_pane_id=%s\n' "$2" "$3" > "$1/state/$3.meta"
  [ "$4" != none ] || return 0
  printf 'g1\n' > "$1/state/$3.busy-gen"
  printf 'v1 gen=g1 seq=1 state=%s source=claude-hook event=turn ts=1\n' "$4" > "$1/state/$3.busy-state"
}

# agents <pane>=<status>...: what herdr lists.
agents() {
  local each
  for each in "$@"; do
    jq -n --arg pane "${each%=*}" --arg status "${each#*=}" '{pane_id: $pane, agent_status: $status}'
  done | jq -s '{result: {agents: .}}' > "$AGENTS"
}

fresh() {
  rm -rf "$MAIN" "$MATE" "$AGENTS" "$TMP_ROOT/herdr-log"
  mkdir -p "$MAIN/state" "$MAIN/data" "$MATE/state"
  printf -- '- bugs - Bugs (home: %s; scope: bugs; projects: app; added 2026-01-01)\n' "$MATE" > "$MAIN/data/secondmates.md"
}

test_every_home_is_counted_by_kind() {
  fresh
  assert_equals 'archons 0 probes 0 observers 0 ' "$(working)" "homes with no task"
  task "$MAIN" secondmate p1 busy
  task "$MAIN" secondmate p2 idle
  task "$MAIN" ship p3 busy
  task "$MATE" ship p4 busy
  task "$MATE" ship p5 idle
  task "$MATE" scout p6 busy
  agents p1=working p2=idle p3=working p4=idle p5=working p6=working
  assert_equals 'archons 1 probes 2 observers 1 ' "$(working)" "the counts"
  assert_equals 1 "$(grep -c 'agent list --session lab' "$TMP_ROOT/herdr-log")" "the calls to herdr"
  pass "second mates, workers and scouts in the middle of a turn are counted over both homes, with one call to herdr"
}

test_an_ended_task_is_not_working() {
  fresh
  task "$MAIN" ship p1 busy
  task "$MATE" ship p2 busy
  agents p2=working
  assert_equals 'archons 0 probes 1 observers 0 ' "$(working)" "the counts"
  pass "a task whose pane is gone is not counted, whatever its last record says"
}

test_what_cannot_be_told_is_no_number() {
  fresh
  task "$MAIN" ship p1 none
  task "$MAIN" ship p2 busy
  task "$MAIN" scout p3 none
  agents p1=working p2=working p3=unknown
  assert_equals 'archons 0 probes 2 observers - ' "$(working)" "without a turn record herdr decides, unless it does not know"
  rm "$AGENTS"
  assert_equals 'archons 0 probes - observers - ' "$(working)" "without herdr the records alone decide"
  printf -- '- broken line\n' >> "$MAIN/data/secondmates.md"
  rm "$MAIN"/state/*
  assert_equals 'archons 0 probes - observers - ' "$(working)" "a second mate's home that cannot be found"
  pass "a kind with one that cannot be told has no number, never a 0"
}

test_other_machines_are_left_out() {
  fresh
  printf 'harness=claude\nkind=secondmate\nremote_host=box\n' > "$MAIN/state/far.meta"
  printf -- '- far - Far (host: box; root: /r; home: /h; scope: far; projects: app; added 2026-01-01)\n' >> "$MAIN/data/secondmates.md"
  assert_equals 'archons 0 probes 0 observers 0 ' "$(working)" "the counts"
  pass "a second mate on another machine is not counted and does not take the numbers away"
}

test_every_home_is_counted_by_kind
test_an_ended_task_is_not_working
test_what_cannot_be_told_is_no_number
test_other_machines_are_left_out
