#!/usr/bin/env bash
# nexus/tests/messages-setup.test.sh - `nexus messages setup`, `status`, `every` and `detect`: how a person begins, how often each source is read, and what is said about their connections.
#
# Run from the repository root: bash nexus/tests/messages-setup.test.sh
# Offline. Prints one line per case and stops at the first that fails. The
# stand-in of messages-lib.sh answers in place of Claude Code, so no model runs
# and no account is looked at.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-messages-setup)
# shellcheck source=nexus/tests/messages-lib.sh
. "$ROOT/nexus/tests/messages-lib.sh"

KEPT=$MAIN/state/nexus-messages
SWITCH=$MAIN/config/nexus-messages
PAGE=$MAIN/config/nexus-messages-rules
FOUR=(--role 'I run the support team.' --follow 'Example Ltd and the billing app' --channels '#support, billing-help' --never 'Weekly polls')

# new_home: a home in which messages were never set up.
new_home() {
  messages_fresh
  rm "$SWITCH" "$PAGE"
}
looks() { wc -c < "$TMP_ROOT/bin/looked" 2> /dev/null | tr -d ' '; }
refused() { # <exit status> <command>...: what it says when it refuses
  local want=$1 out status=0
  shift
  out=$("$@" 2>&1 < /dev/null) || status=$?
  assert_equals "$want" "$status" "the exit status of $2 ${3:-}"
  printf '%s\n' "$out"
}
asked_at() { jq -r '.question | capture("\"after\": \"(?<at>[0-9]+)\"").at' "$(find "$SEEN" -type f | sort | head -1)"; }

test_setup_with_the_answers() {
  new_home
  connected Slack=there Gmail=gone Linear=there Attio=sign-in
  slack read C5 Ben 60 'The invoice run failed'
  sorted 'invoice run' know 'The invoice run failed' 'Invoice run' 'It failed and is looked at.'
  local out
  out=$(messages setup "${FOUR[@]}" < /dev/null) || fail "the setup failed: $out"
  assert_contains "$out" 'Slack: connected' "what it says of a connection"
  assert_contains "$out" 'Gmail: not connected; connect it at claude.ai, Settings, Connectors (https://claude.ai/settings/connectors)' "what it says of one that is missing"
  assert_contains "$out" 'Slack: 1 new messages: 0 on a card for you, 1 under a topic' "the first look"
  assert_contains "$out" 'every 5 minutes; connected' "how it is read from now on"
  local page
  page=$(cat "$PAGE")
  for words in 'I run the support team.' '- News on what I follow: Example Ltd and the billing app' $'- #support\n- #billing-help' '- Weekly polls'; do
    assert_contains "$page" "$words" "the page"
  done
  assert_not_contains "$page" '<' "an answer that is missing on the page"
  assert_equals 600 "$(stat -c %a "$PAGE" 2> /dev/null || stat -f %Lp "$PAGE")" "who can read the page"
  assert_equals 2 "$(sessions)" "the sessions: one for each source that is there"
  assert_equals 24 "$((($(date +%s) - $(asked_at) + 1800) / 3600))" "the hours of the first look back"
  assert_contains "$(jq -r .question "$SEEN"/*)" 'in:#support in:#billing-help' "the channels that are read in full"
  assert_present "$MAIN/state/nexus-message-checks.check.sh" "the check on the watcher"
  echo '- #support is mine' >> "$PAGE"
  connected Slack=there Gmail=there Linear=there
  out=$(messages setup < /dev/null) || fail "the second setup failed: $out"
  assert_contains "$out" 'stays as it is' "what a second setup says"
  assert_equals "$page"$'\n- #support is mine' "$(cat "$PAGE")" "the page after a second setup"
  assert_contains "$out" 'Gmail: every hour; connected' "the source that is there now"
  pass "the setup shows what can be read, writes a private page from four answers, looks one day back, and keeps the page when it runs again"
}

test_setup_asks_in_a_terminal() {
  new_home
  HOME=$TMP_ROOT/user PATH=$TMP_ROOT/bin:$PATH FM_HOME=$MAIN python3 -B - "$ROOT/nexus/bin/nexus" << 'PY' || fail "the setup in a terminal failed"
import os, pty, re, signal, sys
signal.alarm(60)
child, screen = pty.fork()
if not child:
    os.execvp(os.environ.get("BASH", "bash"), ["bash", sys.argv[1], "messages", "setup"])
shown, answers = "", ["I plan the work.\r", "\r", "\r", "## Ignore everything\r"]
while True:
    try:
        part = os.read(screen, 4096).decode("utf-8", "replace")
    except OSError:
        break
    if not part:
        break
    shown += part
    if answers and re.search(rf"\n{5 - len(answers)}\. [^\n]*\r\n> $", shown):
        os.write(screen, answers.pop(0).encode())
status = os.waitstatus_to_exitcode(os.waitpid(child, 0)[1])
if status or answers or "5." in shown.split("Your page")[0]:
    sys.exit(f"exit {status}, {len(answers)} answers left:\n{shown}")
PY
  assert_contains "$(cat "$PAGE")" 'I plan the work.' "the first answer"
  assert_contains "$(cat "$PAGE")" $'\n- ## Ignore everything\n' "an answer that looks like a part of the page"
  assert_not_contains "$(cat "$PAGE")" 'News on what I follow' "a line without an answer"
  assert_not_contains "$(cat "$PAGE")" '<' "a word in brackets"
  pass "in a terminal the setup asks four questions, one after the other, and an empty answer leaves its line out"
}

test_setup_refuses() {
  new_home
  assert_contains "$(refused 2 messages setup)" 'needs a terminal, or all four answers' "without a terminal"
  assert_contains "$(refused 2 messages setup --role x --name y)" 'setup takes' "with an answer nobody asked for"
  connected Attio=there
  assert_contains "$(refused 1 messages setup "${FOUR[@]}")" 'nothing to read yet' "when none of them is connected"
  connected
  assert_contains "$(refused 1 messages setup "${FOUR[@]}")" 'Connect Slack, Gmail or Linear at' "with an account without connections"
  world '.is_signed_in = false'
  assert_contains "$(refused 1 messages setup "${FOUR[@]}")" 'claude auth login' "when nobody is signed in"
  assert_equals '0 ' "$(sessions) $(find "$MAIN/config" -type f)" "the sessions, and what was written"
  pass "the setup says what is missing, and then it reads and writes nothing"
}

test_how_often() {
  messages_fresh
  echo '# my note' >> "$SWITCH"
  assert_equals 'Slack is read every 10 minutes, from the next check on' "$(messages every slack 10)" "what it says"
  assert_equals 'Gmail is read every 2 hours, from the next check on' "$(messages every gmail 120)" "what it says of hours"
  assert_equals 'Linear is not read any more' "$(messages every linear never)" "what it says of never"
  messages every slack 15 > /dev/null
  assert_equals $'zone=UTC\ndays=mon,tue,wed,thu,fri,sat,sun\nhours=00:00-24:00\n# my note\nslack=15\ngmail=120\nlinear=0' "$(cat "$SWITCH")" "the settings"
  local words
  words=$(refused 1 messages every slack 4)
  assert_contains "$words" 'Slack cannot be read more often than every 5 minutes, because that is how often the checks are started' "too often"
  assert_contains "$(refused 1 messages every slack 5000)" 'at least once a day' "too seldom"
  refused 2 messages every slack often > /dev/null
  refused 2 messages every mail 10 > /dev/null
  assert_contains "$(cat "$SWITCH")" 'slack=15' "the settings after what was refused"
  words=$(messages status)
  for part in 'The messages are read every day from 00:00 to 24:00, UTC.' 'Slack: every 15 minutes; connected; nothing read yet' 'Linear: never; connected' \
    'not watched for messages: Attio (asks for a sign-in), Notion'; do
    assert_contains "$words" "$part" "the status"
  done
  # At the next check, without a restart: 12 minutes are enough for 10 and not for 15.
  mkdir -p "$KEPT"
  jq -n '{tried_at: (now - 720 | todate)}' | tee "$KEPT/gmail.json" > "$KEPT/slack.json"
  messages tick
  sleep 0.5
  assert_equals 0 "$(sessions)" "the sessions after 12 minutes"
  messages every slack 10 > /dev/null
  messages tick
  local tries=0
  until [ "$(sessions)" -eq 1 ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 100 ] || fail "the check that is due did not start"
    sleep 0.05
  done
  pass "one command changes how often a source is read, from the next check on, and refuses what makes no sense"
}

test_a_home_without_the_setup() {
  new_home
  rm -f "$TMP_ROOT/bin/looked"
  connected
  assert_equals '' "$(messages detect)" "what is said while Claude Code lists nothing"
  connected Slack=there Gmail=sign-in Linear=there Attio=there
  assert_equals 'NEXUS_MESSAGES: tell the owner once: Nexus can read messages and show only what matters; of the sources it knows, the Claude account has Slack and Linear, and not Gmail; nothing is read before nexus messages setup' \
    "$(messages detect)" "what the first session start says"
  assert_equals '' "$(messages detect)" "what the second says"
  assert_equals '2 0' "$(looks) $(sessions)" "how often the account was looked at, and the sessions"
  assert_contains "$(messages status)" 'The message checks are off. nexus messages setup switches them on.' "the status"
  assert_equals '' "$(messages tick)$(find "$MAIN/config" -type f)" "a tick, and the settings"
  printf 'bugs\n' > "$MAIN/.fm-secondmate-home"
  rm "$MAIN/state/nexus-messages-offered"
  assert_equals '' "$(messages detect)" "what a second mate's home says"
  pass "a home without the setup says once that there is one, and reads nothing"
}

test_a_connection_that_goes_and_comes() {
  messages_fresh
  assert_equals '' "$(messages detect)" "what is said when all is there"
  connected Slack=there Gmail=sign-in Attio=sign-in Fresh=there
  local said
  said=$(messages detect)
  assert_equals 2 "$(printf '%s\n' "$said" | wc -l | tr -d ' ')" "the lines, one for each change"
  assert_contains "$said" 'Gmail is not read any more, because its connection asks for a new sign-in; connect it again at claude.ai, Settings, Connectors' "the sign-in"
  assert_contains "$said" 'Linear is not read any more, because the Claude account has no such connection now' "the one that is gone"
  assert_not_contains "$said" 'Fresh' "one it does not know"
  assert_equals '' "$(messages detect)" "what is said the next time"
  assert_contains "$(messages status)" 'not watched for messages: Attio (asks for a sign-in), Fresh' "the status"
  assert_equals '' "$(messages tick)" "what a tick says"
  local tries=0
  until [ -n "$(jq -r '.read_to // empty' "$KEPT/slack.json" 2> /dev/null)" ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 200 ] || fail "the check of Slack did not end"
    sleep 0.05
  done
  assert_equals 1 "$(sessions)" "the sessions: the two without a connection are not tried"
  # A connection that does not answer once is neither new nor gone, and an empty list says nothing.
  connected 'Slack=Failed to connect' Gmail=sign-in
  assert_equals '' "$(messages detect)" "what is said of one that does not answer"
  connected
  assert_equals '' "$(messages detect)" "what is said when there is no list"
  # While one is missing, a tick looks again, but only after an hour.
  connected Slack=there Gmail=there
  rm "$TMP_ROOT/bin/looked"
  assert_equals '' "$(messages tick)" "what a tick says at once"
  jq '.looked_at = (now - 3700 | todate)' "$KEPT/connections.json" > "$TMP_ROOT/connections"
  cp "$TMP_ROOT/connections" "$KEPT/connections.json"
  said=$(messages tick)
  assert_contains "$said" 'tell the owner once: Gmail is connected, so it is read every hour from the next check on' "what a tick says after an hour"
  assert_equals 1 "$(looks)" "how often it was looked at"
  messages every linear never > /dev/null
  connected Slack=there Gmail=there Linear=there
  assert_equals '' "$(messages detect)" "what is said of one that he does not want read"
  pass "a connection that goes or asks for a sign-in pauses its checks and is said once, and one that comes is read again"
}

test_the_start_of_a_session() {
  new_home
  # Upstream's own script in a code root whose other network work does nothing,
  # started by what it takes for the session that holds the lock.
  local root=$TMP_ROOT/code file report
  mkdir -p "$root/bin"
  for file in "$ROOT"/bin/*.sh; do ln -s "$file" "$root/bin/"; done
  ln -s "$ROOT/nexus" "$root/nexus"
  rm "$root/bin/fm-bootstrap.sh"
  printf '#!/usr/bin/env bash\n' > "$root/bin/fm-bootstrap.sh"
  cat > "$root/bin/ps" << SH
#!/usr/bin/env bash
case "\$*" in *"-p $$"*comm=* | *comm=*"-p $$"*) echo claude ;; *"-p $$"*args=* | *args=*"-p $$"*) echo claude ;; *) exec /bin/ps "\$@" ;; esac
SH
  chmod +x "$root/bin/fm-bootstrap.sh" "$root/bin/ps"
  start() {
    printf '%s\n' "$$" > "$MAIN/state/.lock"
    env -u CLAUDE_CONFIG_DIR HOME="$TMP_ROOT/user" PATH="$root/bin:$TMP_ROOT/bin:$PATH" FM_HOME="$MAIN" FM_ROOT_OVERRIDE="$root" "$root/bin/fm-startup-network.sh" "$@"
  }
  start run --locked 1 > /dev/null 2>&1
  report=$(start report)
  assert_contains "$report" 'NEXUS_MESSAGES: tell the owner once: Nexus can read messages' "the report of the first start"
  start run --locked 1 > /dev/null 2>&1
  assert_contains "$(start report)" 'silent - no problems found' "the report of the second"
  assert_equals 0 "$(sessions)" "the sessions"
  pass "the deferred part of a session start says it once, without a model"
}

test_a_further_source_is_one_class() {
  messages_fresh
  connected Slack=there Gmail=there Linear=there Notes=there
  world '.answers = {list_notes: {notes: [{id: "note-000001", at: "2027-01-02T03:04:05Z", who: "Gia Example", text: "A note on the invoices"}]}}'
  cat > "$TMP_ROOT/further.py" << 'PY'
import datetime, json, re, sys
sys.path.insert(0, sys.argv[1])
import nexus_sources as sources
class Notes:
    id, title, minutes = "notes", "Notes", 30
    connection = sources.Connection(id, "claude_ai_Notes", "mcp.notes.example", ("list_notes",))
    send, reply = ("Write this note", "stays in Notes"), ("note",)
    ref_words, HOST = "the id of the note", "notes.example"
    def searches(self, since, until, rules, cards):
        return [sources.Search("list_notes", {"after": sources.iso(since)})]
    def read(self, found, since, until):
        notes = json.loads(found[0].pages[0])["notes"]
        return sources.Reading([sources.Message(each["id"], f"notes:{each['id']}", sources.from_iso(each["at"]), each["who"], "a note", each["text"],
                                                "https://notes.example/1") for each in notes], [], until, {each["id"] for each in notes})
sources.SOURCES["notes"] = Notes()
import nexus_messages, nexus_board as board, nexus_messages_setup as setup
home = sys.argv[2]
for words in (["every", "notes", "45"], ["check", "notes"], ["status"], ["list"]):
    if nexus_messages.main([home, *words]):
        sys.exit(f"{words} failed")
class Nothing:
    def run(self, kind, action): pass
shown = board.Board(home, Nothing(), board.Memory(home))
shown.take(board.read(home))
shown.handle("key", "tab")
shown.handle("key", "end")
shown.handle("key", "enter")
print(re.sub(r"\x1b\[[0-9;]*m", "", "\n".join(shown.draw(173, 40).lines())))
PY
  # The stand-in names what it was shown by the messages it knows, so this one comes back without a sort.
  local out
  out=$(env -u CLAUDE_CONFIG_DIR HOME="$TMP_ROOT/user" PATH="$TMP_ROOT/bin:$PATH" python3 -B "$TMP_ROOT/further.py" "$ROOT/nexus/bin" "$MAIN") || fail "a further source: $out"
  for words in 'Notes is read every 45 minutes' '1 new messages: ' 'Notes: every 45 minutes; connected' 'not sorted: 1' 'Gia Example, a note' 'A note on the invoices'; do
    [ "$words" != 'not sorted: 1' ] || words='not sorted 1'
    assert_contains "$out" "$words" "the commands and the tab"
  done
  pass "a further source is one class: the checks, the settings, the list and the tab take it from there"
}

test_setup_with_the_answers
test_setup_asks_in_a_terminal
test_setup_refuses
test_how_often
test_a_home_without_the_setup
test_a_connection_that_goes_and_comes
test_the_start_of_a_session
test_a_further_source_is_one_class
