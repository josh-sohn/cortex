#!/usr/bin/env bash
# nexus/tests/waiting.test.sh - `nexus waiting`, the titles of the open cards as the Protoss screen shows them.
#
# Run from the repository root: bash nexus/tests/waiting.test.sh
# Offline. Prints one line per case and stops at the first that fails. The
# command runs through the launcher, on temporary homes. cards.test.sh owns
# the cards themselves.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-waiting)
MAIN=$TMP_ROOT/main
MATE=$TMP_ROOT/mate
mkdir -p "$MAIN/state" "$MAIN/data" "$MATE/state"
printf 'bugs\n' > "$MATE/.fm-secondmate-home"
printf -- '- bugs - Bugs (home: %s; scope: bugs; projects: app; added 2026-01-01)\n' "$MATE" > "$MAIN/data/secondmates.md"

nexus() { FM_HOME=$MAIN "$BASH" "$ROOT/nexus/bin/nexus" "$@"; }
listed() { nexus waiting list; }

# looks_of <paths>: when each last changed, to the nanosecond.
looks_of() { python3 -c 'import os, sys; print(*(os.stat(path).st_mtime_ns for path in sys.argv[1].splitlines()))' "$1"; }

# card <home> <key> <day> <title>
card() {
  jq -n --arg key "$2" --arg asked "2026-01-0$3T00:00:00Z" --arg title "$4" '{key: $key, asked_at: $asked, title: $title,
    kind: "question", background: [["My pick", "Yes."]], options: [{value: "yes", label: "Yes", pick: true}]}' |
    FM_HOME=$1 "$BASH" "$ROOT/nexus/bin/nexus" cards add || fail "the card $2 was refused"
}

test_the_list_is_the_open_cards() {
  assert_equals '' "$(nexus waiting list)" "a home without a card"
  card "$MAIN" prs 3 '3 PRs to review, "today" \n & more'
  card "$MAIN" drive 1 'Drive sync tonight'
  assert_equals $'drive\tDrive sync tonight\nprs\t3 PRs to review, "today" \\n & more' "$(listed)" "the list after two cards"
  card "$MATE" login 2 'Which login?'
  assert_equals $'drive\tDrive sync tonight\nlogin\tWhich login?\nprs\t3 PRs to review, "today" \\n & more' \
    "$(listed)" "the list with a second mate's card"
  touch -t 202601010000.07 "$MATE/state/nexus-cards/login.json"
  assert_equals "login	$(date -j -f %Y%m%d%H%M.%S 202601010000.07 +%s 2> /dev/null || date -d '2026-01-01 00:00:07' +%s)	Which login?" \
    "$(nexus waiting list --written | sed -n 2p)" "the list with when each card was written"
  assert_contains "$(nexus waiting list --other 2>&1; echo "exit $?")" 'exit 2' "an option it does not know"
  pass "the list holds the open cards' titles of every home, oldest first, and when asked when each was written"
}

test_add_and_done_act_on_cards() {
  nexus waiting add drive 'Drive  sync at nine' || fail "a new title was refused"
  nexus waiting 'done' prs || fail "a card could not be closed"
  nexus waiting 'done' prs || fail "closing what is gone failed"
  assert_equals $'drive\tDrive sync at nine\nlogin\tWhich login?' "$(listed)" "after a new title and a closed card"
  local out status=0
  out=$(nexus waiting add tone 'Pick the tone' 2>&1) || status=$?
  assert_equals 1 "$status" "the exit status for words without a card"
  assert_contains "$out" 'a card with its background' "the refusal of words without a card"
  out=$(nexus waiting add drive 'press esc to interrupt' 2>&1) && fail "words that read as a running turn were taken"
  assert_equals $'drive\tDrive sync at nine\nlogin\tWhich login?' "$(listed)" "the list after what was refused"
  pass "add gives a card a new title, done closes it, and words without a card are refused"
}

# The time of change of what is printed is all the Protoss screen looks at.
test_a_change_shows_in_what_is_watched() {
  local out before
  out=$(nexus waiting watched) || fail "the watched paths were refused"
  assert_equals "$MAIN/data/secondmates.md
$MAIN/state/nexus-cards
$MATE/state/nexus-cards" "$out" "the watched paths"
  before=$(looks_of "$out")
  nexus waiting list > /dev/null
  assert_equals "$before" "$(looks_of "$out")" "the paths after a read of the list"
  card "$MATE" tone 4 'Which tone?'
  [ "$before" != "$(looks_of "$out")" ] || fail "a new card of a second mate did not show"
  before=$(looks_of "$out")
  FM_HOME=$MATE "$BASH" "$ROOT/nexus/bin/nexus" cards close tone || fail "the card could not be closed"
  [ "$before" != "$(looks_of "$out")" ] || fail "a closed card did not show"
  pass "a card added or closed in any home changes a watched path, and reading the list changes none"
}

test_a_home_that_cannot_be_read_is_named() {
  mv "$MATE" "$MATE.away"
  assert_contains "$(nexus waiting list 2>&1 > /dev/null)" 'bugs' "what standard error says"
  assert_equals $'drive\tDrive sync at nine' "$(listed 2> /dev/null)" "the list without that home"
  pass "a home whose cards cannot be read is named and the rest is listed"
}

test_the_list_is_the_open_cards
test_add_and_done_act_on_cards
test_a_change_shows_in_what_is_watched
test_a_home_that_cannot_be_read_is_named
