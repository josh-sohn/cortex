#!/usr/bin/env bash
# nexus/tests/sidebar.test.sh - herdr's sidebar: the command nexus sidebar, the window of the Nexus and the mod that runs the command, .agents/skills/nexus-sidebar.
#
# Run from the repository root: bash nexus/tests/sidebar.test.sh
# Offline. Prints one line per case and stops at the first that fails.
#
# The real command runs against a stand-in for herdr that keeps the tokens it
# is told, as herdr does, and forgets them when a case says so. Its socket,
# which alone moves a workspace and takes the agents view, is a small server of
# this test. The window's program runs for real, in a terminal of the test's.
# Every home is temporary, every name is made up, and no herdr and no agent
# runs. The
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
        method, params = request["method"], request["params"]
        refused = os.path.exists(sys.argv[1] + ".refuse")
        if not refused:
            with open(sys.argv[1] + ".log", "a") as log:
                log.write(json.dumps([method, params], sort_keys=True) + "\n")
        if method == "workspace.move":
            path = open(sys.argv[1] + ".world").read() + "/model.json"
            model = json.load(open(path))
            moved = next(w for w in model["workspaces"] if w["workspace_id"] == params["workspace_id"])
            model["workspaces"].remove(moved)
            model["workspaces"].insert(params["insert_index"], moved)
            json.dump(model, open(path, "w"))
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
import json, os, shlex, sys
world, words = os.environ["FAKE_WORLD"], sys.argv[1:]
with open(world + "/calls", "a") as log:
    log.write(" ".join(words) + "\n")
with open(world + "/model.json") as handle:
    model = json.load(handle)
def save():
    with open(world + "/model.json", "w") as handle:
        json.dump(model, handle)
if words[-2:] != ["--session", "default"]:
    sys.exit("another session")
if words[:2] == ["api", "snapshot"]:
    print(json.dumps({"result": {"snapshot": model}}))
elif words[:2] == ["status", "--json"]:
    print(json.dumps({"server": {"socket": os.environ["FAKE_SOCKET"]}}))
elif words[:2] == ["workspace", "create"]:
    base = {"workspace_id": "base", "label": words[words.index("--label") + 1]}
    pane = {"pane_id": "base:p1", "workspace_id": "base"}
    model["workspaces"].append(base)
    model["panes"].append(pane)
    save()
    print(json.dumps({"result": {"workspace": base, "root_pane": pane}}))
elif words[:2] == ["workspace", "close"]:
    for kind in ("workspaces", "panes"):
        model[kind] = [e for e in model[kind] if e["workspace_id"] != words[2]]
    model.pop("runs", None)
    save()
elif words[:2] == ["pane", "run"]:
    model["runs"] = words[3]
    save()
elif words[:2] == ["pane", "process-info"]:
    argv = shlex.split(model.get("runs", "exec -sh"))
    # `exec` puts the program in the shell's place.
    front = {"pid": 7, "argv": argv[1:]} if argv[0] == "exec" else {"pid": 8, "argv": argv}
    print(json.dumps({"result": {"process_info": {"shell_pid": 7, "foreground_processes": [front]}}}))
elif words[:2] == ["workspace", "report-metadata"] and words[3:5] == ["--source", "nexus"]:
    entry = next(e for e in model["workspaces"] if e["workspace_id"] == words[2])
    pairs = list(zip(words[5:-2:2], words[6:-2:2]))
    if len(pairs) > 16:
        sys.exit("too many tokens")
    for option, value in pairs:
        if option == "--token":
            name, _, text = value.partition("=")
            entry.setdefault("tokens", {})[name] = text
        else:
            del entry["tokens"][value]
    save()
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
  printf '%s' "$WORLD" > "$FAKE_SOCKET.world"
}
home() {  # <name>
  mkdir -p "$WORLD/$1/state" "$WORLD/$1/data"
  : > "$WORLD/$1/data/backlog.md"
}
# mate <id> [<agent>]: a second mate's home, its workspace and the primary's
# record of it.
mate() {
  home "$1"
  printf -- '- %s - Looks after %s (home: %s; scope: %s; projects: app; added 2026-01-01)\n' "$1" "$1" "$WORLD/$1" "$1" >> "$HOME_DIR/data/secondmates.md"
  workspace "archon-$1" "${2:-idle}"
  record main "$1" secondmate
}
# record <home> <id> <kind>: the record of the agent in workspace ID.
record() { printf 'kind=%s\nbackend=herdr\nherdr_session=default\nherdr_workspace_id=%s\nherdr_pane_id=%s:p1\n' "$3" "$ID" "$ID" > "$WORLD/$1/state/$2.meta"; }
model() { jq "$@" "$WORLD/model.json" > "$WORLD/model.new" && mv "$WORLD/model.new" "$WORLD/model.json"; }
# workspace <label> [<agent>]: sets ID. <agent> is herdr's word for the agent
# in it, or none.
workspace() {
  ID=w$NEXT
  NEXT=$((NEXT + 1))
  # shellcheck disable=SC2016 # The program is jq's.
  model --arg id "$ID" --arg label "$1" --arg agent "${2:-none}" '
    .workspaces += [{workspace_id: $id, label: $label}]
    | .panes += [{pane_id: ($id + ":p1"), workspace_id: $id}]
    | if $agent == "none" then . else .agents += [{pane_id: ($id + ":p1"), workspace_id: $id, agent_status: $agent}] end'
}
# task <home> <id> <title and fields> <status line> [<agent>]
task() {
  workspace "└ probe-$2 · p:$MARK" "${5:-idle}"
  record "$1" "$2" ship
  [ -z "$3" ] || printf -- '- [ ] %s - %s (repo: app) (kind: ship)\n' "$2" "$3" >> "$WORLD/$1/data/backlog.md"
  [ -z "$4" ] || printf '%s\n' "$4" > "$WORLD/$1/state/$2.status"
}
sidebar() { env FM_HOME="$HOME_DIR" FAKE_WORLD="$WORLD" PATH="$TMP_ROOT/bin:$PATH" "$BASH" "$COMMAND" "$@" 2>&1; }
sync_well() { local said; said=$(sidebar sync) || fail "$1: the sync failed: $said"; [ -z "$said" ] || fail "$1: the sync said: $said"; }
reports() { grep -c 'report-metadata' "$WORLD/calls" || true; }

# line <workspace>: "<state>=<text>" of what its line says.
line() {
  # shellcheck disable=SC2016 # The program is jq's.
  jq -r --arg id "$1" '.workspaces[] | select(.workspace_id == $id) | .tokens // {} | to_entries
    | map(select(.key | test("^nexus_(working|idle|stuck)$")) | "\(.key | ltrimstr("nexus_"))=\(.value)") | join(" ")' "$WORLD/model.json"
}
labels() { jq -r '[.workspaces[].label] | join("|")' "$WORLD/model.json"; }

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
  local want title status agent
  world states
  mate search
  # Each row: the state wanted, what the case is, the status, herdr's word.
  while IFS='~' read -r want title status agent; do
    task search "job-$NEXT" "$title" "$status" "$agent"
    printf '%s~%s=- %s\n' "$ID" "$want" "$title" >> "$WORLD/want"
  done <<EOF
working~In a turn~~working
working~In a turn on an open pull request~paused [at=1]: $PR/9 waits for a review~working
working~In a turn after it was blocked~blocked [at=1]: no access~working
working~Waits for its own job~paused [wait=job] [at=1]: the suite~idle
idle~Between two turns~working [at=1]: on it~idle
idle~Waits for a review~paused [at=1]: $PR/9 is open~idle
idle~Asks the primary~needs-decision [at=1]: a or b~idle
idle~Finished~done [at=1]: $PR/9~idle
idle~Finished and gone~done [at=1]: $PR/9~none
idle~Shelved and gone~paused [at=1]: held for later~none
stuck~Shows a form~working [at=1]: on it~blocked
stuck~Says it is blocked~blocked [at=1]: no access~idle
stuck~Failed~failed [at=1]: gave up~idle
stuck~Gone~working [at=1]: on it~none
stuck~Gone while its job ran~paused [wait=job] [at=1]: the suite~none
EOF
  sync_well "every state"
  while IFS='~' read -r ID want; do
    assert_equals "$want" "$(line "$ID")" "the line of $ID"
  done < "$WORLD/want"
  pass "a task's state follows from its records and herdr's word for its agent ($(wc -l < "$WORLD/want" | tr -d ' ') cases)"
}

test_homes_have_the_same_states() {
  local nexus turn form gone card
  world homes
  workspace nexus working
  nexus=$ID
  mate turn working; turn=$ID
  mate form blocked; form=$ID
  mate gone none; gone=$ID
  mate card; card=$ID
  task card job "A job" "working [at=1]: on it"
  mkdir "$WORLD/card/state/nexus-cards"
  echo '{"key": "a-question", "hold": ""}' > "$WORLD/card/state/nexus-cards/a-question.json"
  sync_well "the homes"
  assert_equals "working=nexus" "$(line "$nexus")" "the primary in a turn"
  assert_equals "working=archon-turn" "$(line "$turn")" "a second mate in a turn"
  assert_equals "stuck=archon-form" "$(line "$form")" "a second mate that shows a form"
  assert_equals "stuck=archon-gone" "$(line "$gone")" "a second mate whose agent is gone"
  assert_equals "stuck=archon-card" "$(line "$card")" "a second mate whose card names no task"
  assert_equals "idle=- A job" "$(line "$ID")" "a task that the card does not name"
  assert_equals 1 "$(jq '[.workspaces[] | select(.tokens.nexus_line)] | length' "$WORLD/model.json")" "the dividing lines"
  pass "the primary and the second mates have the same states, and the dividing line stands under the primary alone"
}

test_a_card_needs_the_owner() {
  local a b
  world cards
  task main job-a "Live tickets" "done [at=1]: $PR/1"; a=$ID
  task main job-b "Watch the channel" ''; b=$ID
  mkdir "$HOME_DIR/state/nexus-cards"
  echo '{"key": "which-tickets", "hold": "job-a"}' > "$HOME_DIR/state/nexus-cards/which-tickets.json"
  echo '{"key": "job-b", "hold": "", "again_at": "2999-01-01T00:00:00Z"}' > "$HOME_DIR/state/nexus-cards/job-b.json"
  sync_well "with cards"
  assert_equals "stuck=- Live tickets" "$(line "$a")" "a task whose hold has a card"
  assert_equals "idle=- Watch the channel" "$(line "$b")" "a task whose card is put off"
  echo '{"key": "job-b", "hold": "", "again_at": "2000-01-01T00:00:00Z"}' > "$HOME_DIR/state/nexus-cards/job-b.json"
  rm "$HOME_DIR/state/nexus-cards/which-tickets.json"
  sync_well "with one closed and one due"
  assert_equals "idle=- Live tickets" "$(line "$a")" "a task whose card was closed"
  assert_equals "stuck=- Watch the channel" "$(line "$b")" "a task whose card is due again"
  echo '{"key"' > "$HOME_DIR/state/nexus-cards/half.json"
  assert_contains "$(sidebar sync)" "half.json cannot be read" "a card that is not JSON"
  pass "an open card makes its task red, one put off or closed does not"
}

test_names() {
  world names
  mkdir "$HOME_DIR/state/nexus-names"
  task main given "APP-3: The backlog's title" ''
  echo "The given name" > "$HOME_DIR/state/nexus-names/given"
  local given=$ID
  task main long "APP-4: A title that goes on for a good while longer than that https://example.com/x" ''
  local long=$ID
  task main no-title-here '' ''
  sync_well "the names"
  assert_equals "idle=- The given name" "$(line "$given")" "a task with a given name"
  assert_equals "idle=- A title that goes on for a good while lo" "$(line "$long")" "a long title"
  assert_equals "idle=- no title here" "$(line "$ID")" "a task without a title"
  pass "a task is named by its given name, else by its title without the ticket id, cut at 40"
}

test_every_workspace_keeps_a_name() {
  local unknown reused own
  world others
  workspace "└ probe-left-over · p:$MARK"; unknown=$ID
  task main job "The job" ''; reused=$ID
  # shellcheck disable=SC2016 # The program is jq's.
  model --arg id "$reused" --arg label "└ probe-another · p:$MARK" '(.workspaces[] | select(.workspace_id == $id) | .label) = $label'
  workspace "my notes"; own=$ID
  mate gone
  rm -r "$WORLD/gone"
  assert_contains "$(sidebar sync; echo "exit $?")" "$WORLD/gone cannot be read"$'\n'"exit 0" "a home that is not there"
  assert_equals "idle=- probe-left-over" "$(line "$unknown")" "a task's workspace without a record"
  assert_equals "idle=- probe-another" "$(line "$reused")" "a workspace that has the id of another task's"
  assert_equals "idle=archon-gone" "$(line "$ID")" "the second mate whose home is not there"
  assert_no_grep "report-metadata $own " "$WORLD/calls" "somebody's own workspace was told something"
  pass "a workspace that no record accounts for gets its own name back, and somebody's own is left alone"
}

test_the_window_is_kept() {
  world window
  workspace nexus idle
  task main job "First" ''
  sync_well "the first sync"
  assert_equals "nexus-base|nexus|└ probe-job · p:$MARK" "$(labels)" "the workspaces after the first sync"
  assert_equals 9 "$(jq '[.workspaces[0].tokens | keys[] | select(test("[0-9]$"))] | length' "$WORLD/model.json")" "the lines of the picture"
  assert_contains "$(jq -r .runs "$WORLD/model.json")" "nexus_base.py $HOME_DIR/state/nexus-sidebar.json $TMP_ROOT/bin/herdr default" "what runs in the window"
  assert_equals '[{"name":"nexus","state":"idle","workspace":"w1","tasks":[{"name":"First","state":"idle"}]}]' "$(jq -c .homes "$HOME_DIR/state/nexus-sidebar.json")" "what the window draws"
  # herdr restarts: the window is there, with a shell in it. Somebody put
  # another first.
  model 'del(.runs) | .workspaces |= [.[1], .[0], .[2]]'
  sync_well "after a restart"
  assert_equals "nexus-base|nexus|└ probe-job · p:$MARK" "$(labels)" "the workspaces after a restart"
  assert_contains "$(jq -r .runs "$WORLD/model.json")" nexus_base.py "what runs in the window after a restart"
  # Somebody closes it.
  model 'del(.runs, .workspaces[0], .panes[-1])'
  sync_well "after it was closed"
  assert_equals "nexus-base|nexus|└ probe-job · p:$MARK" "$(labels)" "the workspaces after the window was closed"
  # Something of somebody's runs in it.
  model '.runs = "vi notes"'
  : > "$WORLD/calls"
  sync_well "with something else in the window"
  assert_no_grep "pane run" "$WORLD/calls" "something was typed over what runs in the window"
  pass "the window of the Nexus is made once, stands first, comes back after a restart or a close, and is left alone while in use"
}

test_only_changes_are_reported() {
  local view
  world changes
  workspace nexus idle
  task main job-a "First" ''
  task main job-b "Second" ''
  sync_well "the first sync"
  assert_equals 4 "$(reports)" "the reports of the first sync"
  view='"agent.view.set", {"filter": {"field": {"token": "nexus_nobody"}, "op": "exists"}, "label": "\u2800", "source": "nexus"}'
  assert_contains "$(cat "$FAKE_SOCKET.log")" "$view" "the agents view"
  : > "$WORLD/calls"
  sync_well "the second sync"
  assert_equals "api snapshot --session default|pane process-info --pane base:p1 --session default|" "$(tr '\n' '|' < "$WORLD/calls")" "the calls when nothing changed"
  echo "blocked [at=1]: no access" > "$HOME_DIR/state/job-a.status"
  sync_well "after one change"
  assert_equals 1 "$(reports)" "the reports after one task changed"
  # herdr restarts: every token and the view are gone.
  model 'del(.workspaces[].tokens)'
  : > "$WORLD/calls"
  : > "$FAKE_SOCKET.log"
  : > "$FAKE_SOCKET.refuse"
  assert_contains "$(sidebar sync; echo "exit $?")" "exit 1" "a view that herdr refuses"
  assert_equals 0 "$(reports)" "the reports after a refused view"
  rm "$FAKE_SOCKET.refuse"
  sync_well "after the restart"
  assert_equals 4 "$(reports)" "the reports after a restart"
  assert_contains "$(cat "$FAKE_SOCKET.log")" "$view" "the agents view after a restart"
  pass "a sync reports only what changed, and everything again to a herdr that has forgotten it"
}

test_the_window_draws_and_answers_clicks() {
  local said
  world drawing
  cat > "$TMP_ROOT/window.py" <<'PY'
import fcntl, json, os, pty, re, select, struct, sys, termios, time
program, view, herdr, calls = sys.argv[1:]
def write(state):
    homes = [{"name": "nexus", "state": "working", "workspace": "w1", "tasks": []},
             {"name": "search", "state": state, "workspace": "w2", "tasks": [{"name": "Faster rows", "state": "stuck"}]},
             {"name": "guides", "state": "idle", "workspace": "w3", "tasks": []}]
    with open(view + ".new", "w") as handle:
        json.dump({"primary": "nexus", "homes": homes}, handle)
    os.replace(view + ".new", view)
write("idle")
pid, terminal = pty.fork()
if pid == 0:
    time.sleep(0.2)
    os.execv(sys.executable, [sys.executable, "-B", program, view, herdr, "default"])
fcntl.ioctl(terminal, termios.TIOCSWINSZ, struct.pack("HHHH", 55, 118, 0, 0))
def until(done):
    text, end = "", time.time() + 10
    while time.time() < end and not done(text):
        if select.select([terminal], [], [], 0.1)[0]:
            try:
                text += os.read(terminal, 65536).decode("utf-8", "replace")
            except OSError:
                break
    return text
color = {"working": "255;215;95", "idle": "109;179;255", "stuck": "255;107;107"}
def has(state, name):
    return lambda text: re.search("38;2;%s;49m%s" % (color[state], name), text)
text = until(lambda t: has("idle", "guides")(t) and t.count("\r\n") >= 54)
for state, name in (("working", "nexus"), ("idle", "search"), ("stuck", "- Faster rows")):
    print("drawn" if has(state, name)(text) else "missing", state, name)
rows = [re.sub(r"\x1b\[[0-9;?]*[a-zA-Z]", "", row) for row in text.split("\x1b[H")[-1].split("\r\n")]
print("rows", len(rows), "columns", max(len(row.rstrip("\r")) for row in rows))
row = next(i for i, line in enumerate(rows) if "search" in line)
os.write(terminal, b"\x1b[<0;%d;%dM" % (rows[row].index("search") + 2, row + 1))
os.write(terminal, b"\x1b[<0;1;1M")
until(lambda t: os.path.getsize(calls) > 0)
write("stuck")
print("drawn again" if has("stuck", "search")(until(has("stuck", "search"))) else "not drawn again")
os.remove(view)
until(lambda t: False if os.waitpid(pid, os.WNOHANG) == (0, 0) else True)
print("ended")
PY
  said=$(FAKE_WORLD=$WORLD python3 "$TMP_ROOT/window.py" "$ROOT/nexus/bin/nexus_base.py" "$WORLD/view.json" "$TMP_ROOT/bin/herdr" "$WORLD/calls" 2>&1)
  assert_equals $'drawn working nexus\ndrawn idle search\ndrawn stuck - Faster rows\nrows 55 columns 118\ndrawn again\nended' "$said" "what the window did"
  assert_equals "workspace focus w2 --session default" "$(cat "$WORLD/calls")" "what a click on an archon and one beside everything asked of herdr"
  pass "the window fills its size with the homes in their colors, follows a change, answers a click on an archon, and ends with its file"
}

test_clear() {
  world clear
  workspace nexus idle
  task main job "First" ''
  sync_well "before clear"
  model '.workspaces[1].tokens.theirs = "kept"'
  rm "$HOME_DIR/config/nexus-sidebar"
  : > "$FAKE_SOCKET.log"
  sidebar clear || fail "clear failed"
  assert_equals "nexus|└ probe-job · p:$MARK" "$(labels)" "the workspaces after clear"
  assert_equals '[{"theirs":"kept"},{}]' "$(jq -c '[.workspaces[].tokens]' "$WORLD/model.json")" "the tokens after clear"
  assert_equals '["agent.view.clear", {"source": "nexus"}]' "$(cat "$FAKE_SOCKET.log")" "the view after clear"
  assert_equals '' "$(find "$HOME_DIR/state" -name 'nexus-sidebar*')" "the files in the home after clear"
  pass "clear closes the window and takes back every token and the view, with the switch gone, and leaves another tool's token"
}

test_settings() {
  local file=$TMP_ROOT/herdr.toml text said
  world settings
  assert_contains "$(sidebar settings)" '[ui.sidebar.spaces]' "the printed rows"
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
test_homes_have_the_same_states
test_a_card_needs_the_owner
test_names
test_every_workspace_keeps_a_name
test_the_window_is_kept
test_only_changes_are_reported
test_the_window_draws_and_answers_clicks
test_clear
test_settings
test_the_mod_passes_claude_code
