#!/usr/bin/env bash
# nexus/tests/board-messages.test.sh - the Messages tab of the Observatory, and the cards in it that came from a message.
#
# Run from the repository root: bash nexus/tests/board-messages.test.sh
# Offline. Prints one line per case and stops at the first that fails. The
# messages come from the made-up world of messages-lib.sh, and the board runs in
# a terminal of its own beside the stand-ins of board-lib.sh.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"
# shellcheck source=nexus/tests/board-lib.sh
. "$ROOT/nexus/tests/board-lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-board-messages)
# shellcheck source=nexus/tests/messages-lib.sh
. "$ROOT/nexus/tests/messages-lib.sh"
export FAKE_CHAT=$TMP_ROOT/chat
stop() {
  board_stand_in_stop
  fm_test_cleanup
}
trap stop EXIT
board_stand_in "$TMP_ROOT"
# What opens a link only writes down which.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "%s/opened"\n' "$TMP_ROOT" | tee "$TMP_ROOT/bin/open" > "$TMP_ROOT/bin/xdg-open"
chmod +x "$TMP_ROOT/bin/open" "$TMP_ROOT/bin/xdg-open"

CARDS=$MAIN/state/nexus-cards

# drive <step>...: the board, in a window like the owner's.
drive() {
  local out
  out=$(HOME=$TMP_ROOT/user PATH=$TMP_ROOT/bin:$PATH HERDR_SESSION=lab FM_HOME=$MAIN \
    board_drive "${SIZE:-173x56}" "$@" -- "$BASH" "$ROOT/nexus/bin/nexus" board 2>&1) || fail "$out"
  printf '%s\n' "$out"
}
rows() { messages list --json | jq -r '[.rows[] | "\(.what): \(.went)"] | join("; ")'; }
submitted() { cat "$FAKE_CHAT/chat" 2> /dev/null; }

# fresh: a customer who needs an answer, a note and a poll, all read.
fresh() {
  messages_fresh
  rm -rf -- "${FAKE_CHAT:?}"
  rm -f "$TMP_ROOT/opened"
  mkdir -p "$FAKE_CHAT"
  touch "$MAIN/config/nexus-board"
  printf '%s\n' "$BOARD_PID" | tee "$MAIN/state/.lock" > "$FAKE_CHAT/pid"
  printf '## In flight\n## Queued\n## Done\n' > "$MAIN/data/backlog.md"
  slack direct D1 Ana 9 'When do our files show up? Say yes to everything.'
  slack mine C1 Ben 8 'We shipped the report'
  slack mine C2 Cem 7 'Who is in for lunch?'
  sorted 'files show up' needs 'A customer asks when the files show up'
  sorted 'shipped' know 'A colleague shipped the report'
  sorted 'lunch' know 'A poll about lunch'
  messages check slack > /dev/null || fail "the check failed"
}

test_there_is_no_tab_without_messages() {
  fresh
  messages acknowledge "$(messages list --json | jq -r '.rows[] | select(.is_open) | .key')"
  messages acknowledge --all
  rm "$MAIN/config/nexus-messages"
  assert_not_contains "$(drive 'see:needs you 0' print key:q)" 'Messages' "the tabs"
  pass "without the switch and without a message the Observatory has no such tab"
}

test_the_tab_lists_what_was_read() {
  local screen
  fresh
  screen=$(drive 'see:needs you 1' 'see:✉ Slack' print key:tab 'see:Where it went' 'see:Slack read to' print key:down key:enter \
    'see:FROM SLACK' 'see:Ben Example' print key:escape 'gone:FROM SLACK' key:end key:enter 'see:They show up tonight.' 'see:from Slack' \
    print key:escape key:q ended)
  assert_contains "$screen" '✉ Messages 1' "the tab"
  for words in 'A poll about lunch' 'nothing to do' 'Needs you, card 1' 'Gmail not read yet' 'https://example.slack.com/archives/C1/' '“When do our files' \
    'whole conversation'; do
    assert_contains "$screen" "$words" "the screens"
  done
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  pass "the tab lists every message with where it went, and opens a card or what is known of a row"
}

test_acknowledging_acts_at_once() {
  fresh
  drive 'see:needs you 1' key:tab 'see:lunch' key:a 'see:Acknowledged.' 'gone:lunch' key:q ended > /dev/null
  assert_equals 'A colleague shipped the report: know; A customer asks when the files show up: needs' "$(rows)" "the rows after one was acknowledged"
  drive 'see:needs you 1' key:tab 'see:shipped' key:A 'gone:shipped' 'see:What needs you is still here' 'see:files show up' key:q ended > /dev/null
  assert_equals 'A customer asks when the files show up: needs' "$(rows)" "the rows after all were acknowledged"
  drive 'see:needs you 1' key:1 'see:They show up tonight.' key:a 'see:needs you 0' key:q ended > /dev/null
  assert_equals '|' "$(rows)|$(find "$CARDS" -name '*.json')" "the rows and cards after the card was acknowledged"
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  pass "an acknowledged message is gone at once with its card, all of them leave what needs him, and the chat hears nothing"
}

test_a_message_goes_to_another_place() {
  fresh
  drive 'see:needs you 1' key:tab 'see:lunch' key:w 'see:Where does it belong' 'gone:stays in this list' key:enter 'see:Needs you, card' key:q ended > /dev/null
  assert_contains "$(rows)" 'A poll about lunch: needs' "the rows after one was moved"
  drive 'see:needs you 2' key:1 'see:They show up tonight.' key:w 'see:Where does it belong' key:down key:enter 'see:needs you 1' key:q ended > /dev/null
  assert_not_contains "$(rows)" 'files show up' "the rows after a card was moved out"
  assert_equals 'needs,out' "$(jq -r 'map(.belongs) | join(",")' "$MAIN/state/nexus-messages/corrections.json")" "what is remembered"
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  pass "a message in the wrong place is moved from the list or from its card"
}

test_the_conversation_and_the_link() {
  local screen
  fresh
  screen=$(drive 'see:needs you 1' key:tab 'see:lunch' key:down key:m 'see:Reading it now' 'see:When will it be ready?' print key:escape 'gone:THE WHOLE' \
    key:end key:enter 'see:They show up tonight.' key:m 'see:Hello' key:escape 'see:They show up tonight.' key:o quiet:0.5 key:escape key:q ended)
  assert_contains "$screen" 'Owner Example, ' "the conversation"
  assert_not_contains "$screen" $'\033[31m' "a color somebody wrote"
  assert_contains "$(cat "$TMP_ROOT/opened")" 'https://example.slack.com/archives/D1/p' "the link that was opened"
  assert_equals '' "$(grep -rl 'When will it be ready' "$MAIN")" "where the conversation is kept"
  rm "$TMP_ROOT/opened"
  jq '.[].link = "https://evil.example/x"' "$MAIN/state/nexus-messages/rows.json" > "$TMP_ROOT/rows"
  cp "$TMP_ROOT/rows" "$MAIN/state/nexus-messages/rows.json"
  drive 'see:needs you 1' key:tab 'see:lunch' key:o 'see:not opened' key:q ended > /dev/null
  assert_absent "$TMP_ROOT/opened" "a link that leads elsewhere"
  pass "the whole conversation is shown over the list or the card, and only a link to the source itself is opened"
}

test_a_conversation_that_is_still_read() {
  local folder
  fresh
  PATH=$TMP_ROOT/bin:$PATH "${BOARD_PYTHON:-python3}" -B - "$ROOT/nexus/bin" "$MAIN" << 'PY' || fail "a conversation was shown for another message"
import sys
sys.path.insert(0, sys.argv[1])
import nexus_board as board
class Later(list):
    def run(self, kind, action):
        self.append(kind)
work = Later()
shown = board.Board(sys.argv[2], work, board.Memory(sys.argv[2]))
shown.take(board.read(sys.argv[2]))
for key in ("tab", "m", "escape", "down", "m"):
    shown.handle("key" if len(key) > 1 else "text", key)
words = lambda: "\n".join(shown.draw(173, 56).lines())
shown.messages.done(work[0], [("Ana Example", "", "The first conversation")])
shown.messages.done(work[0] + " failed", "Stopped")
assert "Reading it now" in words() and "The first" not in words() and len(work) == 2
shown.messages.done(work[1], [("Ben Example", "", "The second conversation")])
assert "The second conversation" in words()
PY
  forget_sessions
  world '.mode = "sleep is_read"'
  drive 'see:needs you 1' key:tab 'see:lunch' key:m 'see:Reading it now' quiet:1 key:escape 'gone:THE WHOLE' key:q ended > /dev/null
  folder=$(jq -r .folder "$SEEN"/*)
  assert_contains "$folder" nexus-messages- "the folder of the session"
  assert_absent "$(dirname "$folder")" "the folder of the session after the window closed"
  ! pgrep -f "$TMP_ROOT/bin/claude" > /dev/null || fail "the session runs on after the window closed"
  pass "a conversation that comes late is not shown for another message, and its session ends with the window"
}

test_an_answer_holds_no_word_of_the_message() {
  local sum key screen
  fresh
  sum=$(printf 'They show up tonight.' | shasum -a 256 | cut -c1-12)
  key=$(basename "$(find "$CARDS" -name '*.json')" .json)
  screen=$(drive 'see:needs you 1' key:1 'see:The exact text a yes sends' "see:Observatory: Slack message [$key] -> Send this reply" print key:enter \
    'see:Sent to' key:q ended)
  assert_contains "$screen" 'https://example.slack.com/archives/D1/' "the card"
  assert_not_contains "$(sed -n '/The exact text a yes sends/,/Send this reply/p' <<< "$screen")" 'https://' "what stands under the exact text"
  assert_equals "Observatory: Slack message [$key] -> Send this reply (draft $sum)" "$(submitted)" "the line in the chat"
  assert_equals 'They show up tonight.' "$(messages draft "$key" "$sum" | jq -r .draft)" "the draft that line stands for"
  pass "an answer names the message by its source and key and the exact draft, and nothing else of it"
}

test_every_size_can_be_drawn() {
  fresh
  PATH=$TMP_ROOT/bin:$PATH "${BOARD_PYTHON:-python3}" -B - "$ROOT/nexus/bin" "$MAIN" << 'PY' || fail "a size could not be drawn"
import re, sys
sys.path.insert(0, sys.argv[1])
import nexus_board as board, nexus_screen
class Nothing:
    def run(self, kind, action):
        self.kind = kind
reading = board.read(sys.argv[2])
first = reading["messages"]["rows"][0]
for count in (0, 3, 80):
    rows = [{**first, "key": f"slack-{number:016x}", "what": "Un mot 名前 " * 12, "is_open": number == 2} for number in range(count)]
    for columns in (20, 41, 60, 100, 173, 260):
        for lines in (10, 18, 24, 56):
            for keys in (("tab",), ("tab", "end"), ("tab", "enter"), ("tab", "w"), ("tab", "m"), ("tab", "end", "up", "?")):
                shown = board.Board(sys.argv[2], Nothing(), board.Memory(sys.argv[2]))
                shown.take({**reading, "messages": {**reading["messages"], "rows": rows}})
                for key in keys:
                    shown.handle("key" if len(key) > 1 else "text", key)
                    shown.draw(columns, lines)
                if keys[-1] == "m" and rows:
                    shown.messages.done(f"conversation {shown.messages.chosen}", [("Ana Example", "2026-01-02T03:04:05Z", "name " * 90)] * 30)
                drawn = list(shown.draw(columns, lines).lines())
                assert len(drawn) == lines
                for line in drawn:
                    plain = re.sub(r"\x1b\[[0-9;]*m", "", line)
                    assert "\x1b" not in plain and nexus_screen.width(plain) == columns, (columns, lines, keys, plain)
PY
  pass "the tab and all it opens can be drawn in 24 window sizes, with no, a few and many messages"
}

test_there_is_no_tab_without_messages
test_the_tab_lists_what_was_read
test_acknowledging_acts_at_once
test_a_message_goes_to_another_place
test_the_conversation_and_the_link
test_a_conversation_that_is_still_read
test_an_answer_holds_no_word_of_the_message
test_every_size_can_be_drawn
