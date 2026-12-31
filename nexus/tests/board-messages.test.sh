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
listed() { messages list --json | jq -r '[(.cards[] | "card " + .title), (.topics[] | "\(.name) \(.count)"), (.out[] | .kind + ": " + .what)] | join("; ")'; }
submitted() { cat "$FAKE_CHAT/chat" 2> /dev/null; }

# fresh: a customer who needs an answer, two notes on one topic and a poll, all read.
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
  slack mine C3 Dan 7 'The report has a mistake'
  slack mine C2 Cem 6 'Who is in for lunch?'
  sorted 'files show up' needs 'A customer asks when the files show up'
  sorted 'shipped' know 'A colleague shipped the report' 'Monthly report' 'The report is out.'
  sorted 'mistake' know 'A colleague found a mistake in it' 'Monthly report' 'The report is out, and a mistake in it is being corrected.'
  sorted 'lunch' out 'A poll about lunch' 'small talk'
  messages check slack > /dev/null || fail "the check failed"
}

test_there_is_no_tab_without_messages() {
  fresh
  messages acknowledge "$(messages list --json | jq -r '.cards[].key')"
  messages acknowledge --all
  rm "$MAIN/config/nexus-messages"
  assert_not_contains "$(drive 'see:needs you 0' print key:q)" 'Messages' "the tabs"
  pass "without the switch and without a message the Observatory has no such tab"
}

test_the_tab_has_three_groups() {
  local screen
  fresh
  screen=$(drive 'see:needs you 1' 'see:✉ Slack' key:tab 'see:NEEDS YOU' 'see:Slack read to' print key:down 'see:› ▸ Monthly' key:enter 'see:Ben Example, #app' \
    print key:enter 'gone:Ben Example' key:end key:enter 'see:A poll about lunch' print key:end key:enter 'see:FROM SLACK' print key:escape 'gone:FROM SLACK' \
    key:home key:enter 'see:They show up tonight.' 'see:from Slack' print key:escape 'gone:They show up tonight.' key:q ended)
  assert_contains "$screen" '✉ Messages 1' "the tab"
  for words in 'NEEDS YOU 1' 'A customer asks when the files show up, Slack' 'card 1' 'WORTH KNOWING 1' '2 messages' 'NOTHING FOR YOU' '▸ 1 message: small talk 1' \
    '▾ Monthly report' 'A colleague found a mistake in it' '▾ 1 message' 'What it is' 'https://example.slack.com/archives/C2/' '“When do our files' 'Gmail not read yet'; do
    assert_contains "$screen" "$words" "the screens"
  done
  # The order from top to bottom, and the state that is in full once the topic is open.
  assert_equals 'NEEDS WORTH NOTHING' "$(grep -oE 'NEEDS YOU|WORTH KNOWING|NOTHING FOR' <<< "$screen" | head -3 | cut -d' ' -f1 | tr '\n' ' ' | sed 's/ $//')" "the groups"
  assert_contains "$screen" 'The report is out, and a mistake in it is being corrected.' "the state"
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  pass "the tab has what needs him, a line for each topic and one for the rest, and enter opens each of them"
}

test_acknowledging_acts_at_once() {
  fresh
  drive 'see:needs you 1' key:tab 'see:Monthly report' key:down key:enter 'see:Ben Example' key:end key:up key:a 'see:Acknowledged.' 'gone:Ben Example' key:q ended > /dev/null
  assert_equals 'card A customer asks when the files show up; Monthly report 1; small talk: A poll about lunch' "$(listed)" "the list after one message was acknowledged"
  drive 'see:needs you 1' key:tab 'see:Monthly report' key:down key:a 'gone:Monthly report' key:q ended > /dev/null
  assert_equals 'card A customer asks when the files show up; small talk: A poll about lunch' "$(listed)" "the list after a topic was"
  drive 'see:needs you 1' key:tab 'see:small talk' key:A 'gone:small talk' 'see:What needs you is still here' 'see:files show up' key:q ended > /dev/null
  assert_equals 'card A customer asks when the files show up' "$(listed)" "the list after all were acknowledged"
  drive 'see:needs you 1' key:1 'see:They show up tonight.' key:a 'see:needs you 0' key:q ended > /dev/null
  assert_equals '|' "$(listed)|$(find "$CARDS" -name '*.json')" "the list and the cards after the card was"
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  pass "what is acknowledged is gone at once, a message, a topic or a card, all of them leave what needs him, and the chat hears nothing"
}

test_a_message_goes_to_another_place() {
  fresh
  drive 'see:needs you 1' key:tab 'see:small talk' key:end key:w 'see:choose the one' key:enter 'see:A poll about lunch' key:end key:w 'see:Where does it belong' \
    'gone:Nothing for you' key:down key:enter 'see:Moved: worth knowing' 'see:▸ A poll about lunch' key:q ended > /dev/null
  assert_contains "$(listed)" 'A poll about lunch 1; Monthly report 2' "the list after a message was moved"
  drive 'see:needs you 1' key:tab 'see:Monthly report' key:down key:down key:w 'see:2 messages' key:enter 'see:card 2' key:q ended > /dev/null
  assert_contains "$(listed)" 'card Monthly report' "the cards after a topic was moved"
  drive 'see:needs you 2' key:2 'see:Read the whole conversation' key:w 'see:Where does it belong' key:down key:enter 'see:needs you 1' key:q ended > /dev/null
  assert_equals '- Worth knowing: - Needs me: - Nothing for me:' "$(sed -n '/^## What I moved/,$p' "$MAIN/config/nexus-messages-rules" | grep -o '^- [^:]*:' | tr '\n' ' ' | sed 's/ $//')" "his page"
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  pass "a message, a topic or a card in the wrong place is moved, and his page says so"
}

test_the_conversation_and_the_link() {
  local screen
  fresh
  screen=$(drive 'see:needs you 1' key:tab 'see:Monthly' key:down key:m 'see:Reading it now' 'see:When will it be ready?' print key:escape 'gone:THE WHOLE' \
    key:home key:enter 'see:They show up tonight.' key:m 'see:Hello' key:escape 'see:They show up tonight.' key:o quiet:0.5 key:escape 'gone:They show up tonight.' key:q ended)
  assert_contains "$screen" 'Owner Example, ' "the conversation"
  assert_not_contains "$screen" $'\033[31m' "a color somebody wrote"
  assert_contains "$(cat "$TMP_ROOT/opened")" 'https://example.slack.com/archives/D1/p' "the link that was opened"
  assert_equals '' "$(grep -rl 'When will it be ready' "$MAIN")" "where the conversation is kept"
  rm "$TMP_ROOT/opened"
  jq '.topics[].messages[].link = "https://evil.example/x"' "$MAIN/state/nexus-messages/topics.json" > "$TMP_ROOT/topics"
  cp "$TMP_ROOT/topics" "$MAIN/state/nexus-messages/topics.json"
  drive 'see:needs you 1' key:tab 'see:Monthly' key:down key:o 'see:not opened' key:q ended > /dev/null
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
for key in ("tab", "down", "enter", "down", "m", "escape", "down", "m"):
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
  drive 'see:needs you 1' key:tab 'see:Monthly' key:m 'see:Reading it now' quiet:1 key:escape 'gone:THE WHOLE' key:q ended > /dev/null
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

test_the_settings() {
  local switch=$MAIN/config/nexus-messages screen
  fresh
  screen=$(drive 'see:needs you 1' key:E 'see:SETTINGS' 'see:Slack: every 5 minutes' print key:right 'see:Slack: every 10 minutes' key:down key:left 'see:Gmail: every 30 minutes' \
    key:down key:right key:right key:right 'see:Linear: never' key:escape 'gone:SETTINGS' key:q ended)
  assert_contains "$screen" 'The messages are read every day from 00:00 to 24:00, UTC.' "when they are read"
  assert_contains "$screen" 'connected, read to' "how a source is"
  assert_equals 'slack=10 gmail=30 linear=0' "$(grep -E '^(slack|gmail|linear)=' "$switch" | tr '\n' ' ' | sed 's/ $//')" "the settings"
  # Two quick presses are written in the order they were made, also when the first takes longer.
  assert_equals 'first second' "$(python3 -B - "$ROOT/nexus/bin" "$MAIN" << 'PY'
import sys, time
sys.path.insert(0, sys.argv[1])
import nexus_board as board
work, written = board.Work(sys.argv[2], "lab", lambda: None), []
work.run("changed", lambda: time.sleep(0.3) or written.append("first"))
work.run("changed", lambda: written.append("second"))
work.results.get(timeout=20), work.results.get(timeout=20)
print(*written)
PY
  )" "the order of two changes"
  rm "$switch"
  assert_contains "$(drive 'see:needs you 1' key:E 'see:SETTINGS' print key:escape 'gone:SETTINGS' key:q ended)" 'nexus messages setup' "the settings without the switch"
  pass "the settings show how often each source is read and change it"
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
card, topic, out = reading["messages"]["cards"][0], reading["messages"]["topics"][0], reading["messages"]["out"][0]
long = "Un mot 名前 " * 12
for count in (0, 3, 80):
    cards = [{**card, "key": f"slack-{number:016x}", "title": long} for number in range(min(count, 12))]
    topics = [{**topic, "key": f"topic-{number:016x}", "name": long, "state": long, "count": 90,
               "messages": [{**out, "key": f"gmail-{number:08x}{each:08x}", "what": long} for each in range(count)]} for number in range(count)]
    rest = [{**out, "key": f"linear-{number:016x}", "what": long, "kind": f"kind {number % 7}"} for number in range(count)]
    for columns in (20, 41, 60, 100, 173, 260):
        for lines in (10, 18, 24, 56):
            for keys in (("tab",), ("tab", "end"), ("tab", "end", "enter", "end"), ("tab", "enter"), ("tab", "w"), ("tab", "m"), ("tab", "E", "right"),
                         ("tab", *["down"] * min(count, 12), "enter", "down", "w"), ("tab", "end", "up", "?")):
                shown = board.Board(sys.argv[2], Nothing(), board.Memory(sys.argv[2]))
                shown.take({**reading, "messages": {**reading["messages"], "cards": cards, "topics": topics, "out": rest}})
                for key in keys:
                    shown.handle("key" if len(key) > 1 else "text", key)
                    shown.draw(columns, lines)
                if keys[-1] == "m" and count:
                    shown.messages.done(f"conversation {shown.messages.chosen}", [("Ana Example", "2026-01-02T03:04:05Z", "name " * 90)] * 30)
                drawn = list(shown.draw(columns, lines).lines())
                assert len(drawn) == lines
                for line in drawn:
                    plain = re.sub(r"\x1b\[[0-9;]*m", "", line)
                    assert "\x1b" not in plain and nexus_screen.width(plain) == columns, (columns, lines, keys, plain)
                if shown.messages.chosen and not shown.dialog and lines > 18 and columns > 20:
                    assert any(re.match(r"  ›", re.sub(r"\x1b\[[0-9;]*m", "", line)) for line in drawn), (columns, lines, keys, "the chosen line")
PY
  pass "the tab and all it opens can be drawn in 24 window sizes, with no, a few and many messages"
}

test_there_is_no_tab_without_messages
test_the_tab_has_three_groups
test_acknowledging_acts_at_once
test_a_message_goes_to_another_place
test_the_conversation_and_the_link
test_a_conversation_that_is_still_read
test_an_answer_holds_no_word_of_the_message
test_the_settings
test_every_size_can_be_drawn
