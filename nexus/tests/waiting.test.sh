#!/usr/bin/env bash
# nexus/tests/waiting.test.sh - `nexus waiting`, the list of what waits for the owner.
#
# Run from the repository root: bash nexus/tests/waiting.test.sh
# Offline. Prints one line per case and stops at the first that fails. The
# command runs through the launcher, on a temporary home.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-waiting)

# home <name>: an empty home; sets HOME_DIR.
home() {
  HOME_DIR=$TMP_ROOT/$1
  mkdir -p "$HOME_DIR/state"
}

waiting() { FM_HOME=$HOME_DIR "$BASH" "$ROOT/nexus/bin/nexus" waiting "$@"; }

# refused <why> <argument>...: the command stops with a usage error that says
# why, and the list is as it was.
refused() {
  local why=$1 before out status=0
  shift
  before=$(waiting list)
  out=$(waiting "$@" 2>&1) || status=$?
  assert_equals 2 "$status" "the exit status of: $*"
  assert_contains "$out" "$why" "the refusal of: $*"
  assert_equals "$before" "$(waiting list)" "the list after: $*"
}

test_the_list_keeps_its_order() {
  home order
  assert_equals '' "$(waiting list)" "a new home's list"
  waiting add drive 'Drive  sync tonight' || fail "the first item was refused"
  waiting add prs '3 PRs to review, "today" \n & more' || fail "the second item was refused"
  assert_equals $'drive\tDrive sync tonight\nprs\t3 PRs to review, "today" \\n & more' "$(waiting list)" "two items"
  waiting add drive 'Drive sync at nine' || fail "new words for a key were refused"
  assert_equals $'drive\tDrive sync at nine\nprs\t3 PRs to review, "today" \\n & more' "$(waiting list)" "after new words for the first key"
  waiting 'done' drive || fail "an item could not be taken out"
  waiting 'done' drive || fail "taking out a key that is gone failed"
  waiting add drive 'Drive sync again' || fail "a key could not come back"
  assert_equals $'prs\t3 PRs to review, "today" \\n & more\ndrive\tDrive sync again' "$(waiting list)" "after the first key left and came back"
  pass "items keep the order they were added in, new words keep a key's place, and taking out what is gone changes nothing"
}

test_what_is_refused() {
  home refused
  waiting add kept 'Stays as it is' || fail "a plain item was refused"
  refused 'a key is' add 'Two Words' 'x'
  refused 'a key is' 'done' '-x'
  refused 'at most 40' add "$(printf 'k%.0s' {1..41})" 'x'
  refused 'one line' add line $'one\ntwo'
  refused 'one line' add color $'\033[31mred'
  refused 'what waits' add blank '   '
  refused 'the words in quotes' add key two words
  refused 'say add' remove kept
  # Phrases the tools that read the window take for a running turn.
  refused 'running turn' add phrase 'press esc to interrupt'
  refused 'running turn' add phrase 'Working… on it'
  refused 'running turn' add phrase 'waits… (5m left)'
  mkdir "$TMP_ROOT/no-home"
  HOME_DIR=$TMP_ROOT/no-home
  waiting add key words 2>/dev/null && fail "a folder that is no home got a list"
  assert_absent "$TMP_ROOT/no-home/state" "a folder that is no home got a state folder"
  pass "a bad key, words that are not one plain line, words that read as a running turn and a folder that is no home are refused"
}

test_changes_at_once_all_count() {
  local n pids=() pid
  home race
  for n in 1 2 3 4 5 6 7 8; do
    waiting add "key-$n" "Item $n" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do wait "$pid" || fail "one of the changes failed"; done
  assert_equals 'Item 1 Item 2 Item 3 Item 4 Item 5 Item 6 Item 7 Item 8' "$(waiting list | cut -f2 | sort | tr '\n' ' ' | sed 's/ $//')" "the items"
  pass "eight changes made at once are all in the list"
}

test_the_list_keeps_its_order
test_what_is_refused
test_changes_at_once_all_count
