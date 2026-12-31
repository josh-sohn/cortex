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
listed() { cat "$MAIN/state/nexus-waiting"; }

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
  assert_equals $'drive\tDrive sync tonight\nprs\t3 PRs to review, "today" \\n & more' "$(listed)" "the file after two cards"
  card "$MATE" login 2 'Which login?'
  assert_equals $'drive\tDrive sync tonight\nlogin\tWhich login?\nprs\t3 PRs to review, "today" \\n & more' \
    "$(nexus waiting list)" "the list with a second mate's card"
  assert_equals "$(nexus waiting list)" "$(listed)" "the file after list"
  pass "the list and its file hold the open cards' titles of every home, oldest first"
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
  assert_equals $'drive\tDrive sync at nine\nlogin\tWhich login?' "$(listed)" "the file after what was refused"
  pass "add gives a card a new title, done closes it, and words without a card are refused"
}

test_a_home_that_cannot_be_read_is_named() {
  mv "$MATE" "$MATE.away"
  assert_contains "$(nexus waiting list 2>&1 > /dev/null)" 'bugs' "what standard error says"
  assert_equals $'drive\tDrive sync at nine' "$(listed)" "the list without that home"
  pass "a home whose cards cannot be read is named and the rest is listed"
}

test_the_list_is_the_open_cards
test_add_and_done_act_on_cards
test_a_home_that_cannot_be_read_is_named
