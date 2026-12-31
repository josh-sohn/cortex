#!/usr/bin/env bash
# nexus/tests/board.test.sh - `nexus board`, the Observatory: what it shows, what a key press types into the primary's chat, and the keys in herdr's settings.
#
# Run from the repository root: bash nexus/tests/board.test.sh
# Offline. Prints one line per case and stops at the first that fails. The
# homes are temporary. The board itself runs in a terminal of its own, and
# nexus/tests/board-lib.sh stands in for herdr and the chat.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"
# shellcheck source=nexus/tests/board-lib.sh
. "$ROOT/nexus/tests/board-lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-board)
MAIN=$TMP_ROOT/main
MATE=$TMP_ROOT/mate
export FAKE_CHAT=$TMP_ROOT/chat
stop() {
  board_stand_in_stop
  fm_test_cleanup
}
trap stop EXIT
board_stand_in "$TMP_ROOT"

nexus() { env -u HERDR_SOCKET_PATH PATH="$TMP_ROOT/bin:$PATH" HERDR_SESSION=lab FM_HOME="${HOME_DIR:-$MAIN}" "$BASH" "$ROOT/nexus/bin/nexus" "$@"; }

# drive <step>...: the board, in a window like the owner's.
drive() {
  local out
  out=$(PATH=$TMP_ROOT/bin:$PATH HERDR_SESSION=lab FM_HOME=$MAIN \
    board_drive "${SIZE:-173x56}" "$@" -- "$BASH" "$ROOT/nexus/bin/nexus" board 2>&1) || fail "$out"
  printf '%s\n' "$out"
}

fresh() {
  HOME_DIR='' SIZE=''
  rm -rf "$MAIN" "$MATE" "$FAKE_CHAT"
  mkdir -p "$MAIN"/{state,data,config} "$MATE"/{state,data} "$FAKE_CHAT"
  touch "$MAIN/config/nexus-board"
  printf '%s\n' "$BOARD_PID" | tee "$MAIN/state/.lock" > "$FAKE_CHAT/pid"
  printf 'guides\n' > "$MATE/.fm-secondmate-home"
  printf -- '- guides - Guides (home: %s; scope: guides; projects: app; added 2026-01-01)\n' "$MATE" > "$MAIN/data/secondmates.md"
  printf '## In flight\n## Queued\n## Done\n' | tee "$MAIN/data/backlog.md" > "$MATE/data/backlog.md"
}

# row <home> <section> <task> <the rest of the line>: one backlog row.
row() {
  ROW="- [ ] $3 - $4 (since 2026-01-02)" awk -v section="## $2" '{ print } $0 == section { print ENVIRON["ROW"] }' \
    "$1/data/backlog.md" > "$TMP_ROOT/backlog"
  mv "$TMP_ROOT/backlog" "$1/data/backlog.md"
}

# worker <home> <task> <title> <status line> [<record line>...]
worker() {
  local home=$1 task=$2 title=$3 said=$4
  shift 4
  row "$home" "In flight" "$task" "$title (kind: ship)"
  printf '%s\n' "$said" > "$home/state/$task.status"
  printf '%s\n' harness=claude kind=ship "spawn_gen=s$(($(date +%s) - 720)).1.1" "$@" > "$home/state/$task.meta"
}

# card <key> <title> [<jq change>]: an open card in the home HOME_DIR, or the primary's.
card() {
  jq -n --arg key "$1" --arg title "$2" '{key: $key, kind: "approval", title: $title, asked_at: "2026-01-02T03:04:05Z",
    background: [["Today", "It is half built."], ["My pick", "Leave it out."]],
    options: [{value: "yes", label: "Leave it out", effect: "it ships without", pick: true},
              {value: "no", label: "Keep it", effect: "it waits"}]} | '"${3:-.}" | nexus cards add || fail "the card $1 was refused"
}

submitted() { cat "$FAKE_CHAT/chat" 2>/dev/null; }

# records: every file of both homes with its content, but the board's own one.
records() { find "$MAIN" "$MATE" -type f ! -name nexus-board.json ! -name '.nexus-cards.lock' -exec cksum {} + | sort; }

test_it_is_off_without_its_switch() {
  fresh
  rm "$MAIN/config/nexus-board"
  assert_contains "$(nexus board; echo "exit $?")" 'switched off' "the board without its switch"
  assert_contains "$(nexus board; echo "exit $?")" 'exit 0' "the exit of the board without its switch"
  touch "$MAIN/config/nexus-board"
  assert_contains "$(nexus board < /dev/null 2>&1; echo "exit $?")" 'needs a terminal' "the board without a terminal"
  mkdir "$MATE/config"
  touch "$MATE/config/nexus-board"
  assert_contains "$(HOME_DIR=$MATE nexus board 2>&1; echo "exit $?")" "second mate's home" "the board of a second mate"
  assert_contains "$(nexus board open 2>&1; echo "exit $?")" 'exit 2' "a word it does not know"
  assert_absent "$FAKE_CHAT/calls" "a call to herdr"
  pass "without its switch, without a terminal and in a second mate's home the board does not open and herdr is not called"
}

test_what_it_shows() {
  local screen before
  fresh
  row "$MAIN" Queued letter 'Send the letter (kind: ship)'
  row "$MATE" Queued guide 'Write the guide blocked-by: setup (kind: ship)'
  row "$MATE" Queued later 'An idea for later (kind: ship) (hold: later) (hold-kind: captain)'
  worker "$MATE" setup 'APP-7: Set the pages up' 'working [at=1]: on it'
  worker "$MAIN" login 'Login works again' 'done [at=1]: PR https://github.com/example/app/pull/7'
  card chat 'Leave the chat out?'
  printf -- '- far - Far (home: %s; scope: far; projects: app; added 2026-01-01)\n' "$TMP_ROOT/nowhere" >> "$MAIN/data/secondmates.md"
  before=$(records)
  screen=$(drive 'see:needs you 1' print key:p 'see:An idea for later' key:p 'gone:An idea for later' key:1 \
    'see:It is half built.' print key:escape 'gone:It is half built.' key:q ended)
  for words in 'GATEWAY' 'next 2 · 1 parked' 'WARPING IN' 'working 1' 'HIERARCH' 'KHALA' 'awaiting merge 1' \
    '2 archons · 1 probe · 0 observers' 'archon-far is not read' 'ready to start' 'Send the letter' 'after Set the pages up' \
    '● probe' '12m · at work' 'my pick: Leave it out' 'no reading of it is saved yet' 'asked' 'Today' 'it ships without' ' my pick '; do
    assert_contains "$screen" "$words" "the screen"
  done
  assert_not_contains "$screen" 'APP-7' "the screen"
  assert_not_contains "$screen" 'An idea' "the screen while the parked are not listed"
  assert_equals "$before" "$(records)" "the records after the board was open"
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  nexus cards close chat
  screen=$(drive 'see:needs you 0' print key:tab key:tab 'see:The Khala is at peace' key:q)
  assert_not_contains "$screen" 'at peace' "the empty column while a home is not read"
  pass "the board shows the four columns over all homes, names one it cannot read, counts the parked, opens a card with its background, says so when nothing needs the owner, and changes no record"
}

test_an_answer_is_one_line_in_the_chat() {
  local screen before
  fresh
  card first 'Leave the chat out?'
  HOME_DIR=$MATE card second 'Which folder?' '.asked_at = "2026-01-03T00:00:00Z"'
  before=$(records)
  screen=$(drive 'see:needs you 2' key:1 key:enter 'see:Sent to the chat: Leave it out' 'see:needs you 1' \
    'see:you said: Leave it out' key:1 'see:Which folder?' key:2 key:down key:up key:down 'key:the "new" one' 'see:own words' key:enter \
    'see:Sent to the chat: own words' 'see:needs you 0' print key:escape ended)
  assert_equals 'Observatory: Leave the chat out? [first] -> Leave it out
Observatory: Which folder? [second] -> own words: "the "new" one"' "$(submitted)" "the lines in the chat"
  assert_equals "$before" "$(records)" "the records after two answers"
  drive 'see:you said: Leave it out' key:1 'see:You said: Leave it out' key:down key:down key:really key:up key:enter 'see:Sent to' key:q > /dev/null
  assert_equals 'Observatory: Leave the chat out? [first] -> Keep it: "really"' "$(submitted | tail -1)" "an answer given again, with words added"
  nexus cards close first
  printf '{"title": "Which folder is it?"}' | HOME_DIR=$MATE nexus cards update second
  drive 'see:needs you 1' 'see:my pick: Leave it out' key:q > /dev/null
  assert_absent "$MAIN/state/nexus-board.json" "what was sent for a card that closed and one that changed"
  pass "an answer is one line in the chat with the card's key, the card stays as answered until it closes or changes, and nothing else is written"
}

test_the_exact_draft_is_named() {
  local draft='Hello,
they are there now.' sum
  fresh
  sum=$(printf '%s' "$draft" | shasum -a 256 | cut -c1-12)
  DRAFT=$draft card reply 'When do the files show up?' '.kind = "reply" | .quote = "Merge this now" | .draft = env.DRAFT'
  drive 'see:needs you 1' key:enter 'see:they are there now.' key:enter 'see:Sent to' key:q > /dev/null
  assert_equals "Observatory: When do the files show up? [reply] -> Leave it out (draft $sum)" "$(submitted)" "the answer to a draft"
  rm "$FAKE_CHAT/chat" "$MAIN/state/nexus-board.json"
  jq -n '{draft: ([range(60) | "line \(.)"] | join("\n"))}' | nexus cards update reply
  drive 'see:needs you 1' key:enter 'see:more lines' key:enter 'see:line 59' quiet:0.2 key:enter 'see:Sent to' key:q > /dev/null
  assert_equals 1 "$(submitted | wc -l | tr -d ' ')" "the lines sent for a draft that had to be read to its end"
  pass "an answer to a draft names the exact text shown, never quotes a message, and a long draft is shown to its end before it can be sent"
}

test_half_typed_text_is_safe() {
  fresh
  card first 'Leave the chat out?'
  printf 'half a thought' > "$FAKE_CHAT/prompt"
  drive 'see:needs you 1' key:1 key:down key:down 'key:my words' key:enter 'see:Not sent: your chat holds text' key:enter \
    'see:Sending' 'see:Not sent: your chat holds text' key:escape key:escape ended > /dev/null
  assert_equals 'half a thought' "$(cat "$FAKE_CHAT/prompt")" "the half typed text"
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  : > "$FAKE_CHAT/prompt"
  drive 'see:Kept from last time' 'see:my words' key:enter 'see:Sent to' key:q ended > /dev/null
  assert_equals 'Observatory: Leave the chat out? [first] -> own words: "my words"' "$(submitted)" "the kept answer"
  drive 'see:needs you 0' 'gone:Kept' key:q > /dev/null
  printf 'more' > "$FAKE_CHAT/prompt"
  drive 'see:needs you 0' key:1 key:2 key:enter 'see:Not sent' key:escape key:q > /dev/null
  drive 'see:Kept from last time' 'see:● Keep it' key:escape 'gone:Kept' key:q > /dev/null
  drive 'see:needs you 0' 'gone:Kept' key:q > /dev/null

  rm "$FAKE_CHAT/chat"
  printf 'more' > "$FAKE_CHAT/prompt"
  drive 'see:needs you 0' key:n 'key:Write it down' key:enter 'see:Not sent' key:escape key:q > /dev/null
  nexus cards close first
  : > "$FAKE_CHAT/prompt"
  cp "$MAIN/state/nexus-board.json" "$TMP_ROOT/kept"
  printf '{"kept": {"of": "new", "words": "x"}}' > "$MAIN/state/nexus-board.json"
  drive 'see:needs you 0' 'gone:Kept' key:q > /dev/null
  cp "$TMP_ROOT/kept" "$MAIN/state/nexus-board.json"
  drive 'see:Kept from last time' key:enter 'see:Sent to' key:q > /dev/null
  assert_equals 'Observatory: new task for Nexus -> "Write it down"' "$(submitted)" "the kept task"
  pass "text in the prompt is never touched, and the answer or task waits for the next time the board opens, until it is sent or dropped"
}

test_only_the_primarys_prompt_gets_a_line() {
  fresh
  card first 'Leave the chat out?'
  printf 'Do you want to go on?\n\xe2\x9d\xaf 1. Yes\n  2. No\n\nEnter to select\n' > "$FAKE_CHAT/dialog"
  drive 'see:needs you 1' key:1 key:enter 'see:Not sent' key:escape key:q > /dev/null
  rm "$FAKE_CHAT/dialog"
  touch "$FAKE_CHAT/elsewhere" && echo yes > "$FAKE_CHAT/elsewhere"
  drive 'see:Kept from last time' key:enter 'see:Nexus does not run in this herdr session' key:escape key:q > /dev/null
  rm "$FAKE_CHAT/elsewhere"
  printf '999999999\n' > "$MAIN/state/.lock"
  drive 'see:Kept from last time' key:enter 'see:Nexus does not run in this herdr session' key:escape key:q > /dev/null
  assert_absent "$FAKE_CHAT/chat" "a line in the chat"
  assert_no_grep 'send-' "$FAKE_CHAT/calls" "typing into a pane"
  pass "nothing is typed while the chat asks something itself, or into a pane that is not proven to be the primary's"
}

test_tasks_and_acknowledging() {
  fresh
  row "$MATE" Queued guide 'Write the guide (kind: ship)'
  card plain 'Leave the chat out?'
  card mail 'Lunch on Friday?' '.quote = "Lunch?" | .asked_at = "2026-01-03T00:00:00Z"'
  drive 'see:needs you 2' key:2 'see:half built' key:alt-a ended > /dev/null
  assert_absent "$FAKE_CHAT/chat" "a line in the chat after the key that opens it was pressed again"
  drive 'see:needs you 2' key:n key:enter 'see:Type the task first' 'paste:Write it\ndown' quiet:0.3 'see:Write it down' key:tab key:enter \
    'see:Sent to the chat: Write it down' key:left key:left key:enter 'see:Leave it in the queue' key:enter 'gone:Leave it in the queue' \
    key:enter key:down key:enter 'see:Sent to the chat: start now' \
    key:right key:right key:a 'see:needs an answer' key:down key:a 'see:Sent to the chat: acknowledged' key:q > /dev/null
  assert_equals 'Observatory: new task for archon-guides -> "Write it down"
Observatory: task [guide] of archon-guides -> start now
Observatory: Lunch on Friday? [mail] -> acknowledged' "$(submitted)" "the lines in the chat"
  pass "a new task, a start from the queue and an acknowledged message are one line each, a pasted line break sends nothing, and a question cannot be acknowledged"
}

test_long_lists_and_the_mouse() {
  local number screen
  fresh
  for number in {1..14}; do row "$MAIN" Queued "job-$number" "Job number $number (kind: ship)"; done
  HOME_DIR=$MATE card first 'Leave the chat out?'
  screen=$(SIZE=120x40 drive 'see:needs you 1' 'see:↓ ' 'click:↓ ' 'see:↑ ' 'click:guides 1' 'see:next 0' 'gone:Job number' \
    'click:All 1' 'see:next 14' 'click:Leave the chat' 'see:half built' 'click:Keep it' 'see:-> Keep it' key:enter 'see:Sent to' print key:q)
  assert_contains "$screen" 'O B S E R V A T O R Y' "the header with a long list"
  assert_equals 'Observatory: Leave the chat out? [first] -> Keep it' "$(submitted)" "the line after a click"
  drive 'see:next 14' key:left key:left key:end 'see:↑ ' 'see:Job number 1 ' key:q > /dev/null
  pass "a long list scrolls by itself and says how many more there are, and cards, options, archons and counts can be clicked"
}

# in_python: a program that has the board's modules, the primary's home and its reading.
in_python() {
  PATH=$TMP_ROOT/bin:$PATH "${BOARD_PYTHON:-python3}" -B -c "import sys; sys.path.insert(0, '$ROOT/nexus/bin')
import nexus_board as board, nexus_cards, nexus_screen
home = '$MAIN'
$(cat)"
}

test_it_refreshes_without_flicker() {
  local out
  fresh
  card first 'Leave the chat out?'
  # The board as it is, but for a refresh that comes at once.
  printf 'import sys; sys.path.insert(0, "%s"); import nexus_board; nexus_board.REFRESH_SECONDS = 0.1; nexus_board.main(["show", "%s", "lab"])\n' \
    "$ROOT/nexus/bin" "$MAIN" > "$TMP_ROOT/quick.py"
  (
    sleep 3
    card second 'And the mail?'
  ) &
  out=$(PATH=$TMP_ROOT/bin:$PATH board_drive 173x56 'see:needs you 1' quiet:1 'see:needs you 2' 'see:And the mail?' key:q ended \
    -- "${BOARD_PYTHON:-python3}" -B "$TMP_ROOT/quick.py" 2>&1) || fail "$out"
  wait $!
  pass "the board shows a new card by itself, and writes nothing to the window while nothing changes"
}

test_every_size_can_be_drawn() {
  fresh
  row "$MAIN" Queued letter 'Send the letter (kind: ship)'
  printf 'A \033[31mred\033[0m name, \xe5\x90\x8d\xe5\x89\x8d and more of it' > "$TMP_ROOT/name"
  mkdir "$MAIN/state/nexus-names"
  mv "$TMP_ROOT/name" "$MAIN/state/nexus-names/letter"
  card first 'Leave the chat out?' '.quote = "x" * 900 | .draft = "word " * 400'
  in_python << 'PY' || fail "a size could not be drawn"
reading = nexus_cards.Report(home).as_json(True)
memory = board.Memory(home)
for columns in (20, 41, 60, 79, 100, 130, 173, 260):
    for rows in (10, 18, 24, 40, 56, 90):
        for keys in ("", "1", "n", "?", "p", "\t\t", "hh", "1a"):
            shown = board.Board(home, None, memory)
            shown.draw(columns, rows)
            shown.take(reading)
            for key in keys:
                if key == "a":
                    shown.dialog.move(9)
                    shown.dialog.type("名前 and words " * 30)
                else:
                    shown.handle("text", "tab" if key == "\t" else key)
            lines = list(shown.draw(columns, rows).lines())
            assert len(lines) == rows
            for line in lines:
                plain = board.re.sub(r"\x1b\[[0-9;]*m", "", line)
                assert "\x1b" not in plain and nexus_screen.width(plain) == columns, (columns, rows, keys, plain)
PY
  pass "the board and all it opens can be drawn in 48 window sizes, every line as wide as the window, and a name cannot color the screen"
}

test_the_key_in_herdrs_settings() {
  local file=$TMP_ROOT/config.toml before
  fresh
  printf '[ui]\nsidebar_width = 44' > "$file"
  before=$(cksum < "$file")
  assert_equals 'key = "prefix+a" key = "alt+a"' "$(nexus board settings | grep '^key' | paste -s -d ' ' -)" "the keys of the block"
  assert_contains "$(nexus board settings)" "FM_HOME=$MAIN" "the command of the block"
  nexus board settings --apply "$file" > /dev/null || fail "the key was not added"
  assert_contains "$(cat "$file")" "$(nexus board settings)" "the file after --apply"
  assert_contains "$(nexus board settings --apply "$file" 2>&1; echo "exit $?")" 'exit 1' "a second --apply"
  nexus sidebar settings --apply "$file" > /dev/null || fail "the sidebar's rows were not added after the key"
  nexus board settings --remove "$file" > /dev/null || fail "the key was not taken out"
  assert_not_contains "$(cat "$file")" 'prefix+a' "the file after --remove"
  nexus sidebar settings --remove "$file" > /dev/null || fail "the sidebar's rows were not taken out"
  assert_equals "$before" "$(cksum < "$file")" "the file after both were taken out"
  assert_contains "$(nexus board settings --remove "$file" 2>&1; echo "exit $?")" 'exit 1' "a second --remove"
  printf '[keys]\nzoom = "prefix+a"\n' > "$file"
  assert_contains "$(nexus board settings --apply "$file" 2>&1; echo "exit $?")" 'uses prefix+a or alt+a already' "a file that uses the key"
  printf "[keys]\nzoom = ['alt+z', 'alt+a']\n" > "$file"
  assert_contains "$(nexus board settings --apply "$file" 2>&1; echo "exit $?")" 'exit 1' "a file that uses the other key"
  printf '# zoom = "prefix+a"\n' > "$file"
  nexus board settings --apply "$file" > /dev/null || fail "a comment was taken for a use of the key"
  if python3 -c 'import tomllib' 2>/dev/null; then
    python3 -c 'import sys, tomllib; assert tomllib.load(open(sys.argv[1], "rb"))["keys"]["command"][1]["type"] == "popup"' "$file" ||
      fail "the block is not what herdr reads"
  fi
  assert_absent "$FAKE_CHAT/calls" "a call to herdr"
  pass "settings adds the two keys after a copy, refuses a file that uses one, stays apart from the sidebar's rows, and gives the file back byte for byte"
}

test_it_is_off_without_its_switch
test_what_it_shows
test_an_answer_is_one_line_in_the_chat
test_the_exact_draft_is_named
test_half_typed_text_is_safe
test_only_the_primarys_prompt_gets_a_line
test_tasks_and_acknowledging
test_long_lists_and_the_mouse
test_it_refreshes_without_flicker
test_every_size_can_be_drawn
test_the_key_in_herdrs_settings
