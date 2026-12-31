#!/usr/bin/env bash
# nexus/tests/sidebar.test.sh - herdr's sidebar: the command nexus sidebar and the mod that runs it, .agents/skills/nexus-sidebar.
#
# Run from the repository root: bash nexus/tests/sidebar.test.sh
# Offline. Prints one line per case and stops at the first that fails.
#
# The real command runs against a stand-in for herdr that keeps the tokens it
# is told, as herdr does, and forgets them when a case says so. Its socket,
# which alone takes the agents view, is a small server of this test. Every home
# is temporary, every name is made up, and no herdr and no agent runs. The
# mod's own suite needs Claude Code itself, submits no turn, and is skipped
# where it is not installed.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

COMMAND=$ROOT/nexus/bin/nexus-sidebar.sh
MOD=$ROOT/.agents/skills/nexus-sidebar
TMP_ROOT=$(fm_test_tmproot nexus-sidebar)
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
# A socket's path has little room, so it is not under TMP_ROOT.
SOCKETS=$(mktemp -d /tmp/nexus-sb.XXXXXX)
export FAKE_SOCKET=$SOCKETS/s
MARK=AbCdEfGhIjKlMnOpQrStUv
PR=https://example.com/app/pull
unset HERDR_ENV HERDR_PANE_ID HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_SOCKET_PATH HERDR_SESSION

cat > "$TMP_ROOT/view-server.py" <<'PY'
import json, os, socketserver, sys
class Answer(socketserver.StreamRequestHandler):
    def handle(self):
        request = json.loads(self.rfile.readline())
        refused = os.path.exists(sys.argv[1] + ".refuse")
        if not refused:
            with open(sys.argv[1] + ".log", "a") as log:
                log.write(json.dumps([request["method"], request["params"]], sort_keys=True) + "\n")
        answer = {"error": {"code": "no"}} if refused else {"result": {"type": "ok"}}
        self.wfile.write((json.dumps(dict(answer, id=request["id"])) + "\n").encode())
socketserver.UnixStreamServer(sys.argv[1], Answer).serve_forever()
PY
python3 "$TMP_ROOT/view-server.py" "$FAKE_SOCKET" &
SERVER=$!
trap 'kill "$SERVER" 2>/dev/null; rm -rf "$SOCKETS"; fm_test_cleanup' EXIT
for _ in {1..100}; do [ ! -S "$FAKE_SOCKET" ] || break; sleep 0.05; done
[ -S "$FAKE_SOCKET" ] || fail "the stand-in for herdr's socket did not start"

mkdir -p "$TMP_ROOT/bin"
cat > "$TMP_ROOT/bin/herdr" <<'PY'
#!/usr/bin/env python3
import json, os, sys
world, words = os.environ["FAKE_WORLD"], sys.argv[1:]
with open(world + "/calls", "a") as log:
    log.write(" ".join(words) + "\n")
with open(world + "/model.json") as handle:
    model = json.load(handle)
if words[-2:] != ["--session", "default"]:
    sys.exit("another session")
if words[:2] == ["api", "snapshot"]:
    print(json.dumps({"result": {"snapshot": model}}))
elif words[:2] == ["status", "--json"]:
    print(json.dumps({"server": {"socket": os.environ["FAKE_SOCKET"]}}))
elif words[1] == "report-metadata" and words[3:5] == ["--source", "nexus"]:
    entry = next(e for e in model[words[0] + "s"] if e[words[0] + "_id"] == words[2])
    pairs = list(zip(words[5:-2:2], words[6:-2:2]))
    if len(pairs) > 16:
        sys.exit("too many tokens")
    for option, value in pairs:
        if option == "--token":
            name, _, text = value.partition("=")
            entry.setdefault("tokens", {})[name] = text
        else:
            del entry["tokens"][value]
    with open(world + "/model.json", "w") as handle:
        json.dump(model, handle)
else:
    sys.exit("unexpected call")
PY
chmod +x "$TMP_ROOT/bin/herdr"

# world <name>: an empty herdr and a primary home that has the switch; sets
# WORLD, HOME_DIR and NEXT, the number of the next workspace.
world() {
  WORLD=$TMP_ROOT/$1
  HOME_DIR=$WORLD/main
  NEXT=1
  home main
  mkdir -p "$HOME_DIR/config"
  : > "$HOME_DIR/config/nexus-sidebar"
  : > "$HOME_DIR/data/secondmates.md"
  printf '{"workspaces":[],"panes":[],"agents":[]}' > "$WORLD/model.json"
  : > "$WORLD/calls"
  : > "$FAKE_SOCKET.log"
}
home() {  # <name>
  mkdir -p "$WORLD/$1/state" "$WORLD/$1/data"
  : > "$WORLD/$1/data/backlog.md"
}
mate() {  # <id>
  home "$1"
  printf -- '- %s - Looks after %s (home: %s; scope: %s; projects: app; added 2026-01-01)\n' "$1" "$1" "$WORLD/$1" "$1" >> "$HOME_DIR/data/secondmates.md"
  workspace "archon-$1"
}
model() { jq "$@" "$WORLD/model.json" > "$WORLD/model.new" && mv "$WORLD/model.new" "$WORLD/model.json"; }
# workspace <label> [no-agent]: sets ID.
workspace() {
  ID=w$NEXT
  NEXT=$((NEXT + 1))
  # shellcheck disable=SC2016 # The program is jq's.
  model --arg id "$ID" --arg label "$1" --arg agent "${2:-agent}" '
    .workspaces += [{workspace_id: $id, label: $label}]
    | .panes += [{pane_id: ($id + ":p1"), workspace_id: $id}]
    | if $agent == "agent" then .agents += [{pane_id: ($id + ":p1"), workspace_id: $id}] else . end'
}
# task <home> <id> <kind> <title and fields> <status line> [<record line>] [no-agent]
task() {
  local mark=probe-
  [ "$3" = ship ] || mark=observer-
  workspace "└ $mark$2 · p:$MARK" "${7:-}"
  printf 'kind=%s\nbackend=herdr\nherdr_session=default\nherdr_workspace_id=%s\nherdr_pane_id=%s:p1\n%s\n' "$3" "$ID" "$ID" "${6:-}" > "$WORLD/$1/state/$2.meta"
  [ -z "$4" ] || printf -- '- [ ] %s - %s (repo: app) (kind: %s)\n' "$2" "$4" "$3" >> "$WORLD/$1/data/backlog.md"
  [ -z "$5" ] || printf '%s\n' "$5" > "$WORLD/$1/state/$2.status"
}
sidebar() { env FM_HOME="$HOME_DIR" FAKE_WORLD="$WORLD" PATH="$TMP_ROOT/bin:$PATH" "$BASH" "$COMMAND" "$@" 2>&1; }
sync_well() { local said; said=$(sidebar sync) || fail "$1: the sync failed: $said"; [ -z "$said" ] || fail "$1: the sync said: $said"; }
reports() { grep -c 'report-metadata' "$WORLD/calls" || true; }

# line <workspace>: "<state>=<text>" of its last row, blanks as spaces.
line() {
  # shellcheck disable=SC2016 # The program is jq's.
  jq -r --arg id "$1" '.workspaces[] | select(.workspace_id == $id) | .tokens // {} | to_entries
    | map(select(.key | test("^nexus_[a-z]")) | "\(.key | ltrimstr("nexus_"))=\(.value | gsub("⠀"; " "))") | join(" ")' "$WORLD/model.json"
}
# duty <workspace>: what the list of who is on duty says of its pane.
duty() {
  # shellcheck disable=SC2016 # The program is jq's.
  jq -r --arg id "$1:p1" '.panes[] | select(.pane_id == $id) | .tokens // {} | [.nexus_rank, .nexus_what, .nexus_state, .nexus_who] | map(select(.)) | join("|")' "$WORLD/model.json"
}

test_off_means_nothing() {
  world off
  workspace nexus
  rm "$HOME_DIR/config/nexus-sidebar"
  sync_well "without the switch"
  assert_equals '' "$(cat "$WORLD/calls")" "calls to herdr without the switch"
  : > "$HOME_DIR/config/nexus-sidebar"
  echo search > "$HOME_DIR/.fm-secondmate-home"
  assert_contains "$(sidebar sync; echo "exit $?")" "exit 1" "a second mate's home"
  assert_equals '' "$(cat "$WORLD/calls")" "calls to herdr from a second mate's home"
  pass "without config/nexus-sidebar, and in a second mate's home, herdr is not called"
}

test_each_state() {
  local want_line want_duty
  world states
  mate search
  # Each row: the task's kind, title, status, record line, whether its worker
  # is there, then its line in the list of spaces and in the list on duty.
  while IFS='~' read -r kind title status record agent want_line want_duty; do
    task search "job-$NEXT" "$kind" "$title" "$status" "$record" "$agent"
    printf '%s~%s~%s\n' "$ID" "$want_line" "$want_duty" >> "$WORLD/want"
  done <<EOF
ship~APP-12: Faster search~~~~working=  Faster search~2|Faster search|building|search
ship~Faster search~working [at=1]: on it~~~working=  Faster search~2|Faster search|building|search
scout~Why it is slow~working [at=1]: on it~~~working=  Why it is slow~2|Why it is slow|looking into it|search
ship~Suite runs~paused [wait=job] [at=1]: the suite~~~working=  Suite runs~2|Suite runs|being checked|search
ship~Needs help~blocked [at=1]: no access~~~working=  Needs help~2|Needs help|stuck|search
ship~Asks the primary~needs-decision [at=1]: a or b~~~working=  Asks the primary~2|Asks the primary|has a question|search
ship~Checks run~paused [wait=job] [at=1]: $PR/5 waits for its checks~~~merge=  Checks run~3|Checks run|checks running|search
ship~In review~paused [at=1]: $PR/6 waits for a review~~~merge=  In review~
ship~Held back~paused [at=1]: holding PR $PR/4 for the other half~~~merge=  Held back~
ship~Finished~done [at=1]: checks green~pr=$PR/7~~merge=  Finished~
ship~Finished too~done [at=1]: pushed, $PR/10 is green~~~merge=  Finished too~
ship~After another~paused [at=1]: it is built; $PR/3 has to land first~~~next=  After another~
ship~Tested meanwhile~paused [wait=job] [at=1]: the suite runs; $PR/3 has to land first~~~working=  Tested meanwhile~2|Tested meanwhile|being checked|search
ship~Fixing the review~working [at=1]: a comment~pr=$PR/8~~working=  Fixing the review~2|Fixing the review|building|search
ship~Waits its turn~paused [at=1]: after the other one~~~next=  Waits its turn~
scout~Report is there~done [at=1]: findings on $PR/3~~~next=  Report is there~
ship~Worker gone~working [at=1]: on it~~no-agent~next=  Worker gone~
ship~Put off (hold: later)~paused [at=1]: $PR/9 stays~~~parked=  Put off~
EOF
  sync_well "every state"
  while IFS='~' read -r ID want_line want_duty; do
    assert_equals "$want_line" "$(line "$ID")" "the line of $ID"
    assert_equals "$want_duty" "$(duty "$ID")" "$ID on duty"
  done < "$WORLD/want"
  pass "a task's state, its color's token and its place on duty follow from its records ($(wc -l < "$WORLD/want" | tr -d ' ') cases)"
}

test_only_a_card_needs_the_owner() {
  world cards
  task main job-a ship "Live tickets" "done [at=1]: $PR/1"
  local a=$ID
  task main job-b ship "Watch the channel" "needs-decision [at=1]: which one"
  local b=$ID
  sync_well "without cards"
  assert_equals "merge=  Live tickets" "$(line "$a")" "a task without a card"
  mkdir "$HOME_DIR/state/nexus-cards"
  echo '{"key": "which-tickets", "hold": "job-a"}' > "$HOME_DIR/state/nexus-cards/which-tickets.json"
  echo '{"key": "job-b", "hold": ""}' > "$HOME_DIR/state/nexus-cards/job-b.json"
  sync_well "with cards"
  assert_equals "needs=  Live tickets" "$(line "$a")" "a task whose hold has a card"
  assert_equals "1|Live tickets|needs you|nexus" "$(duty "$a")" "on duty with a card"
  assert_equals "needs=  Watch the channel" "$(line "$b")" "a task whose own card is open"
  rm "$HOME_DIR"/state/nexus-cards/*
  sync_well "with the cards closed"
  assert_equals "merge=  Live tickets|" "$(line "$a")|$(duty "$a")" "a task whose card was closed"
  echo '{"key"' > "$HOME_DIR/state/nexus-cards/half.json"
  assert_contains "$(sidebar sync)" "half.json cannot be read" "a card that is not JSON"
  pass "only an open card makes a task need the owner, and closing it takes that back"
}

test_names() {
  world names
  mkdir "$HOME_DIR/state/nexus-names"
  task main given ship "APP-3: The backlog's title" ''
  echo "The given name" > "$HOME_DIR/state/nexus-names/given"
  local given=$ID
  task main long ship "APP-4: A title that goes on for a good while longer than that https://example.com/x" ''
  local long=$ID
  task main no-title-here ship '' ''
  sync_well "the names"
  assert_equals "working=  The given name" "$(line "$given")" "a task with a given name"
  assert_equals "working=  A title that goes on for a good while lo" "$(line "$long")" "a long title"
  assert_equals "working=  no title here" "$(line "$ID")" "a task without a title"
  pass "a task is named by its given name, else by its title without the ticket id, cut at 40"
}

test_every_workspace_keeps_a_name() {
  local unknown reused own twin
  world others
  workspace nexus
  assert_equals w1 "$ID" "the primary's workspace"
  workspace "└ probe-left-over · p:$MARK"
  unknown=$ID
  task main job ship "The job" ''
  reused=$ID
  # shellcheck disable=SC2016 # The program is jq's.
  model --arg id "$reused" --arg label "└ probe-another · p:$MARK" '(.workspaces[] | select(.workspace_id == $id) | .label) = $label'
  workspace "my notes"
  own=$ID
  mate search
  mate gone
  twin=$ID
  rm -r "$WORLD/gone"
  assert_contains "$(sidebar sync; echo "exit $?")" "$WORLD/gone cannot be read"$'\n'"exit 0" "a home that is not there"
  assert_equals "name=           N E X U S" "$(line w1)" "the primary's name"
  assert_equals 9 "$(jq '[.workspaces[0].tokens | keys[] | select(test("[0-9]$"))] | length' "$WORLD/model.json")" "the lines of the picture"
  assert_equals "next=  probe-left-over" "$(line "$unknown")" "a task's workspace without a record"
  assert_equals "next=  probe-another" "$(line "$reused")" "a workspace that has the id of another task's"
  assert_equals '' "$(line "$own")" "somebody's own workspace"
  assert_equals "parked=not read" "$(line "$twin")" "the second mate whose home is not there"
  workspace nexus
  sidebar sync >/dev/null
  assert_equals "name=nexus name=nexus" "$(line w1) $(line "$ID")" "two workspaces with the primary's name"
  assert_no_grep "report-metadata $own " "$WORLD/calls" "somebody's own workspace was told something"
  pass "the primary gets the picture, a workspace no record accounts for its own name, and others are left alone"
}

test_only_changes_are_reported() {
  local all view
  world changes
  workspace nexus
  task main job-a ship "First" ''
  task main job-b ship "Second" ''
  sync_well "the first sync"
  all=$(reports)
  assert_equals 5 "$all" "the reports of the first sync"
  view='["agent.view.set", {"filter": {"field": {"token": "nexus_rank"}, "op": "exists"}, "label": "on duty", "sort": [{"field": {"token": "nexus_rank"}}, {"field": "workspace_order"}], "source": "nexus"}]'
  assert_equals "$view" "$(cat "$FAKE_SOCKET.log")" "the agents view"
  : > "$WORLD/calls"
  sync_well "the second sync"
  assert_equals "api snapshot --session default" "$(cat "$WORLD/calls")" "the calls when nothing changed"
  echo "done [at=1]: $PR/1" > "$HOME_DIR/state/job-a.status"
  : > "$WORLD/calls"
  sync_well "after one change"
  assert_equals 2 "$(reports)" "the reports after one task changed"
  assert_equals "merge=  First|" "$(line w2)|$(duty w2)" "the task that changed"
  # herdr restarts: every token and the view are gone.
  model 'del(.workspaces[].tokens, .panes[].tokens)'
  : > "$WORLD/calls"
  : > "$FAKE_SOCKET.log"
  : > "$FAKE_SOCKET.refuse"
  assert_contains "$(sidebar sync; echo "exit $?")" "exit 1" "a view that herdr refuses"
  assert_equals 0 "$(reports)" "the reports after a refused view"
  rm "$FAKE_SOCKET.refuse"
  sync_well "after the restart"
  assert_equals 4 "$(reports)" "the reports after a restart"
  assert_equals "$view" "$(cat "$FAKE_SOCKET.log")" "the agents view after a restart"
  pass "a sync reports only what changed, and everything again to a herdr that has forgotten it"
}

test_clear() {
  world clear
  workspace nexus
  task main job ship "First" ''
  sync_well "before clear"
  model '.workspaces[0].tokens.theirs = "kept"'
  rm "$HOME_DIR/config/nexus-sidebar"
  : > "$FAKE_SOCKET.log"
  sidebar clear || fail "clear failed"
  assert_equals '[{"theirs":"kept"},{},{}]' "$(jq -c '[(.workspaces, .panes)[] | .tokens // empty]' "$WORLD/model.json")" "the tokens after clear"
  assert_equals '["agent.view.clear", {"source": "nexus"}]' "$(cat "$FAKE_SOCKET.log")" "the view after clear"
  pass "clear takes back every token and the view, with the switch gone, and leaves another tool's token"
}

test_settings() {
  local file=$TMP_ROOT/herdr.toml text said
  world settings
  assert_contains "$(sidebar settings)" '[ui.sidebar.agents]' "the printed rows"
  for text in $'[ui]\nsidebar_width = 30\n' $'[ui]\n# [ui.sidebar.spaces]\nsidebar_width = 30' ''; do
    rm -f "$file" "$file".bak-*
    printf '%s' "$text" > "$file"
    cp "$file" "$TMP_ROOT/as-it-was"
    chmod 600 "$file"
    said=$(sidebar settings --apply "$file") || fail "apply: $said"
    cmp -s "$TMP_ROOT/as-it-was" "$file".bak-* || fail "the copy is not the file as it was"
    assert_contains "$(cat "$file")" "$(sidebar settings)" "the file after --apply"
    if python3 -c 'import tomllib' 2>/dev/null; then
      python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$file" || fail "the file is not valid TOML after --apply"
    fi
    cp "$file" "$TMP_ROOT/applied"
    assert_contains "$(sidebar settings --apply "$file"; echo "exit $?")" "exit 1" "a second --apply"
    cmp -s "$TMP_ROOT/applied" "$file" || fail "a refused --apply changed the file"
    said=$(sidebar settings --remove "$file") || fail "remove: $said"
    cmp -s "$TMP_ROOT/as-it-was" "$file" || fail "--remove did not give the file back as it was"
    assert_contains "$(sidebar settings --remove "$file"; echo "exit $?")" "exit 1" "a second --remove"
  done
  for text in '[ui.sidebar.spaces]' '[ ui.sidebar ]' 'ui.sidebar.agents.rows = []' $'[ui]\nsidebar = {}'; do
    printf '%s\n' "$text" > "$file"
    assert_contains "$(sidebar settings --apply "$file"; echo "exit $?")" "exit 1" "a file with $text"
    assert_equals "$text" "$(cat "$file")" "a file with $text after the refusal"
  done
  assert_equals '' "$(cat "$WORLD/calls")" "calls to herdr from settings"
  pass "settings adds the rows after a copy, refuses a file that has some, gives the file back byte for byte, and calls no herdr"
}

test_the_mod_passes_claude_code() {
  local report
  assert_equals nexus-sidebar "$(jq -r .name "$ROOT/.claude/skills/nexus-sidebar/.claude-plugin/plugin.json")" "the mod's name, in the folder Claude Code loads from"
  if ! command -v claude >/dev/null 2>&1; then
    printf 'ok - the mod under Claude Code itself # SKIP claude is not installed\n'
    return 0
  fi
  report=$(claude plugin validate --strict "$MOD" 2>&1) || fail "strict validation refused the mod: $report"
  report=$(cd "$TMP_ROOT" && claude plugin test "$MOD" 2>&1) || fail "the mod's own tests failed: $report"
  printf '%s\n' "$report" | grep -Eq '^ *[1-9][0-9]* pass$' || fail "no test of the mod ran: $report"
  pass "$(claude --version) validates the mod strictly and its own tests pass"
}

test_off_means_nothing
test_each_state
test_only_a_card_needs_the_owner
test_names
test_every_workspace_keeps_a_name
test_only_changes_are_reported
test_clear
test_settings
test_the_mod_passes_claude_code
