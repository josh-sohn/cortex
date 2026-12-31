#!/usr/bin/env bash
# nexus/tests/sidebar.test.sh - herdr's sidebar: the command nexus sidebar, the window of the Nexus and the mod that runs the command, .agents/skills/nexus-sidebar.
#
# Run from the repository root: bash nexus/tests/sidebar.test.sh
# Offline. Prints one line per case and stops at the first that fails.
#
# The real command runs against a stand-in for herdr that keeps the tokens it
# is told, as herdr does, and forgets them when a case says so. Its socket,
# which alone moves workspaces and takes the agents view, is a small server of
# this test. The window's program runs for real, in a terminal of the test's.
# Every home is temporary, every name is made up, the files of Claude Code are
# too, and no herdr and no agent runs. The mod's own suite needs Claude Code
# itself, submits no turn, and is skipped where it is not installed.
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
        if method == "workspace.move_block":
            path = open(sys.argv[1] + ".world").read() + "/model.json"
            model = json.load(open(path))
            order = params["workspace_ids"]
            assert params["before_workspace_id"] is None and len(order) == len(model["workspaces"])
            model["workspaces"].sort(key=lambda w: order.index(w["workspace_id"]))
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
    # A shell that has just started can lose what is typed.
    if model.pop("deaf", 0) == 0:
        model["runs"] = words[3]
    save()
elif words[:2] == ["pane", "process-info"] and model.pop("unready", 0):
    # A pane that was only just made.
    save()
    print(json.dumps({"result": {"process_info": {"shell_pid": None, "foreground_processes": [{"pid": 7, "argv": None}]}}}))
elif words[:2] == ["pane", "process-info"]:
    argv = shlex.split(model.get("runs", "exec -sh"))
    # `exec` puts the program in the shell's place.
    front = {"pid": 7, "argv": argv[1:]} if argv[0] == "exec" else {"pid": 8, "argv": argv}
    print(json.dumps({"result": {"process_info": {"shell_pid": 7, "foreground_processes": [front]}}}))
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
    if len(entry["tokens"]) > 32:
        sys.exit("too many tokens for one " + words[0])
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
  printf '{"workspaces":[],"tabs":[],"panes":[],"agents":[]}' > "$WORLD/model.json"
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
# record <home> <id> <kind>: the record of the agent in PANE of ID.
record() { printf 'kind=%s\nbackend=herdr\nherdr_session=default\nherdr_workspace_id=%s\nherdr_pane_id=%s\n' "$3" "$ID" "$PANE" > "$WORLD/$1/state/$2.meta"; }
model() { jq "$@" "$WORLD/model.json" > "$WORLD/model.new" && mv "$WORLD/model.new" "$WORLD/model.json"; }
# workspace <label> [<agent>]: sets ID and PANE. <agent> is herdr's word for the
# agent in it, or none.
workspace() {
  ID=w$NEXT
  # shellcheck disable=SC2016 # The program is jq's.
  model --arg id "$ID" --arg label "$1" '.workspaces += [{workspace_id: $id, label: $label}]'
  tab 1 "${2:-none}"
}
# tab <label> <agent>: a tab with a pane in the workspace ID; sets PANE.
tab() {
  PANE=$ID:p$NEXT
  NEXT=$((NEXT + 1))
  # shellcheck disable=SC2016 # The program is jq's.
  model --arg id "$ID" --arg pane "$PANE" --arg tab "$PANE-tab" --arg label "$1" --arg agent "$2" '
    .tabs += [{tab_id: $tab, workspace_id: $id, label: $label}]
    | .panes += [{pane_id: $pane, workspace_id: $id, tab_id: $tab}]
    | if $agent == "none" then . else .agents += [{pane_id: $pane, workspace_id: $id, tab_id: $tab, agent_status: $agent}] end'
}
# task <home> <id> <title and fields> <status line> [<agent>] [<kind>]: in a tab
# of its home's workspace, or, with OWN_WINDOW set, in a workspace of its own.
task() {
  local label=nexus
  [ "$1" = main ] || label=archon-$1
  if [ -n "${OWN_WINDOW:-}" ]; then
    workspace "└ probe-$2 · p:$MARK" "${5:-idle}"
  else
    ID=$(jq -r --arg label "$label" '.workspaces[] | select(.label == $label) | .workspace_id' "$WORLD/model.json")
    tab "fm-$2" "${5:-idle}"
  fi
  record "$1" "$2" "${6:-ship}"
  [ -z "$3" ] || printf -- '- [ ] %s - %s (repo: app) (kind: ship)\n' "$2" "$3" >> "$WORLD/$1/data/backlog.md"
  [ -z "$4" ] || printf '%s\n' "$4" > "$WORLD/$1/state/$2.status"
}
sidebar() { env FM_HOME="$HOME_DIR" CLAUDE_CONFIG_DIR="$WORLD/claude" FAKE_WORLD="$WORLD" PATH="$TMP_ROOT/bin:$PATH" "$BASH" "$COMMAND" "$@" 2>&1; }
sync_well() { local said; said=$(sidebar sync) || fail "$1: the sync failed: $said"; [ -z "$said" ] || fail "$1: the sync said: $said"; }
reports() { grep -c 'report-metadata' "$WORLD/calls" || true; }

cat > "$TMP_ROOT/lists.py" <<'PY'
import json, sys
model, which = json.load(open(sys.argv[1])), sys.argv[2]
def named(tokens):
    return next(("%s=%s" % (state, tokens["nexus_" + state].strip("\u2800")) for state in ("working", "idle", "stuck") if "nexus_" + state in tokens), None)
if which == "upper":
    for entry in model["workspaces"]:
        tokens = entry.get("tokens") or {}
        if named(tokens):
            print("%s, %s" % (named(tokens), tokens["nexus_counts"]))
else:
    listed = [pane for pane in model["panes"] if "nexus_order" in pane.get("tokens", {})]
    for pane in sorted(listed, key=lambda pane: pane["tokens"]["nexus_order"]):
        tokens = pane["tokens"]
        for number in range(1, 9):
            for part, state in (("a", "stuck"), ("b", "idle")):
                name = tokens.get("nexus_gone_%d%s" % (number, part))
                if name:
                    print("%s=%s, %s, at %s" % (state, name.strip("\u2800"), tokens["nexus_gone_%dc" % number], pane["pane_id"]))
        if named(tokens):
            print("%s, %s" % (named(tokens), tokens["nexus_home"]))
        for number in range(1, 5):
            if "nexus_own_%d" % number in tokens:
                print("  " + tokens["nexus_own_%d" % number])
PY
# upper and lower: what the two lists say, a line each, as "<state>=<name>, <rest>".
upper() { python3 "$TMP_ROOT/lists.py" "$WORLD/model.json" upper; }
lower() { python3 "$TMP_ROOT/lists.py" "$WORLD/model.json" lower; }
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
  local want title status agent said
  world states
  workspace nexus idle
  mate search
  # Each row: the state wanted, what the case is, the status, herdr's word.
  while IFS='~' read -r want title status agent; do
    task search "job-$NEXT" "$title" "$status" "$agent"
    printf '%s=%s, search\n' "$want" "$title" >> "$WORLD/want"
  done <<EOF
working~In a turn~~working
working~In a turn with an open request~paused [at=1]: $PR/9 waits for a review~working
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
  said=$(lower | sed 's/, at .*//')
  assert_equals "$(sort "$WORLD/want")" "$(sort <<< "$said")" "the lines of the lower list"
  assert_equals "stuck working idle" "$(cut -d= -f1 <<< "$said" | uniq | paste -s -d ' ' -)" "the order of the states"
  pass "a task's state follows from its records and herdr's word for its agent ($(wc -l < "$WORLD/want" | tr -d ' ') cases), and the stuck ones stand first"
}

test_homes_and_their_counts() {
  world homes
  workspace nexus working
  task main mine "My own" ''
  mate turn working
  task turn one "One" ''
  task turn two "Two" '' none
  task turn look "Look" '' idle scout
  mate form blocked
  mate gone none
  mate card
  task card job "A job" "working [at=1]: on it"
  mkdir "$WORLD/card/state/nexus-cards"
  echo '{"key": "a-question", "hold": ""}' > "$WORLD/card/state/nexus-cards/a-question.json"
  sync_well "the homes"
  assert_equals "working=nexus, probes 1, observers 0
working=archon-turn, probes 2, observers 1
stuck=archon-form, probes 0, observers 0
stuck=archon-gone, probes 0, observers 0
stuck=archon-card, probes 1, observers 0" "$(upper)" "the upper list"
  assert_contains "$(lower)" "idle=A job, card" "a task that the card does not name"
  pass "the upper list holds the primary and the second mates, each with its state and its open probes and observers"
}

test_a_card_needs_the_owner() {
  world cards
  workspace nexus idle
  task main job-a "Live tickets" "done [at=1]: $PR/1"
  task main job-b "Watch the channel" ''
  mkdir "$HOME_DIR/state/nexus-cards"
  echo '{"key": "which-tickets", "hold": "job-a"}' > "$HOME_DIR/state/nexus-cards/which-tickets.json"
  echo '{"key": "job-b", "hold": "", "again_at": "2999-01-01T00:00:00Z"}' > "$HOME_DIR/state/nexus-cards/job-b.json"
  sync_well "with cards"
  assert_equals $'stuck=Live tickets, nexus\nidle=Watch the channel, nexus' "$(lower)" "a task whose hold has a card, and one whose card is put off"
  echo '{"key": "job-b", "hold": "", "again_at": "2000-01-01T00:00:00Z"}' > "$HOME_DIR/state/nexus-cards/job-b.json"
  rm "$HOME_DIR/state/nexus-cards/which-tickets.json"
  sync_well "with one closed and one due"
  assert_equals $'stuck=Watch the channel, nexus\nidle=Live tickets, nexus' "$(lower)" "a task whose card is due again, and one whose card was closed"
  echo '{"key"' > "$HOME_DIR/state/nexus-cards/half.json"
  assert_contains "$(sidebar sync)" "half.json cannot be read" "a card that is not JSON"
  pass "an open card makes its task red, one put off or closed does not"
}

test_names() {
  world names
  mkdir "$HOME_DIR/state/nexus-names"
  workspace nexus idle
  task main given "APP-3: The backlog's title" ''
  echo "The given name" > "$HOME_DIR/state/nexus-names/given"
  task main long "APP-4: A title that goes on for a good while longer than that https://example.com/x" ''
  task main no-title-here '' ''
  sync_well "the names"
  assert_equals "idle=The given name, nexus
idle=A title that goes on for a good…, nexus
idle=no title here, nexus" "$(lower)" "the names"
  assert_equals 32 "$(jq '[.panes[].tokens.nexus_idle // empty | length] | unique | .[]' "$WORLD/model.json")" "the width of every name, so that the homes stand in one column"
  pass "a task is named by its given name, else by its title without the ticket id, and the names fill one column"
}

# At the end of each line of a task without an agent stands the pane it is shown at.
test_a_task_without_an_agent_is_still_shown() {
  local nexus search number
  world without-agents
  workspace nexus idle; nexus=$PANE
  task main mine "Mine" "working [at=1]: on it" none
  mate search; search=$PANE
  task search works "Works" '' working
  for number in 1 2 3 4 5 6 7 8 9; do task search "shelved-$number" "Shelved $number" "paused [at=1]: later" none; done
  mate away none
  task away lost "Lost" "working [at=1]: on it" none
  # The tab of a task that is gone, whose place another task's agent has now.
  task search reused "Reused" "working [at=1]: on it"
  # shellcheck disable=SC2016 # The program is jq's.
  model --arg tab "$PANE-tab" '(.tabs[] | select(.tab_id == $tab) | .label) = "fm-another"'
  sync_well "without agents"
  assert_equals "stuck=Mine, nexus, at $nexus
stuck=Lost, away, at $nexus
stuck=Reused, search, at $search
idle=Shelved 1, search, at $search
idle=Shelved 2, search, at $search
idle=Shelved 3, search, at $search
idle=Shelved 4, search, at $search
idle=Shelved 5, search, at $search
idle=Shelved 6, search, at $search
idle=+3 more, no agent, at $search
working=Works, search" "$(lower)" "the lower list"
  pass "a task whose agent is gone is shown at its second mate's pane, or at the primary's, and more than eight as a number"
}

# own_agent <session> <id> <description> [<fields>]: the two files of an agent
# that a session started, a minute after the one before.
own_agent() {
  local folder=$WORLD/claude/projects/${FOLDER:--app}/$1/subagents more=${4:-}
  [ -n "$more" ] || more='{}'
  mkdir -p "$folder"
  : > "$folder/../../$1.jsonl"
  jq -n --arg name "$3" --argjson more "$more" '{description: $name, spawnDepth: 1} + $more' > "$folder/agent-$2.meta.json"
  echo '{"type":"assistant","message":{"content":[{"type":"tool_use"}]}}' > "$folder/agent-$2.jsonl"
  MINUTE=$((MINUTE + 1))
  touch -t "20300101$(printf '%02d%02d' $((MINUTE / 60)) $((MINUTE % 60)))" "$folder/agent-$2.meta.json"
}
# session <id> <process>: PANE runs Claude Code with that session.
session() {
  mkdir -p "$WORLD/claude/sessions"
  jq -n --arg id "$1" --argjson pid "$2" --argjson began "$(($(date +%s) * 1000 - 60000))" '{sessionId: $id, pid: $pid, startedAt: $began, cwd: "/app"}' > "$WORLD/claude/sessions/$1.json"
  # shellcheck disable=SC2016 # The program is jq's.
  model --arg pane "$PANE" --arg id "$1" '(.agents[] | select(.pane_id == $pane)) += {agent_session: {agent: "claude", value: $id}}'
}

test_the_agents_a_task_runs_itself() {
  local folder dead MINUTE=0
  world own-agents
  folder=$WORLD/claude/projects/-app
  sleep 0 & dead=$!
  wait "$dead"
  workspace nexus idle
  task main few "Few" '' working; session few "$$"
  own_agent few b "Second"
  own_agent few a "Third, with a name far longer than the line it has"
  own_agent few c "Ended" '{"finished": true}'
  own_agent few d "Of another agent" '{"spawnDepth": 2}'
  own_agent few e "Stopped"
  echo '{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}' >> "$folder/few/subagents/agent-e.jsonl"
  own_agent few f "From before a restart"
  touch -t 202001010000 "$folder/few/subagents/agent-f.jsonl"
  own_agent few g "Unreadable"
  echo '{"descr' > "$folder/few/subagents/agent-g.meta.json"
  task main four "Four" '' working; session four "$$"
  task main many "Many" '' working; session many "$$"
  for MINUTE in 11 12 13 14; do own_agent four "$MINUTE" "Part $MINUTE"; done
  # A session that was started in another folder than it is in now.
  for MINUTE in 21 22 23 24 25; do FOLDER=-elsewhere own_agent many "$MINUTE" "Part $MINUTE"; done
  task main died "Died" '' working; session died "$dead"
  own_agent died a "Died with it"
  task main none "None" '' working; session none "$$"
  sync_well "with agents of their own"
  assert_equals "working=Died, nexus
working=Few, nexus
  - Second
  - Third, with a name far longer than…
working=Four, nexus
  - Part 11
  - Part 12
  - Part 13
  - Part 14
working=Many, nexus
  - Part 21
  - Part 22
  - Part 23
  +2 more
working=None, nexus" "$(lower)" "the lines under the tasks"
  jq '.finished = true' "$folder/few/subagents/agent-b.meta.json" > "$WORLD/meta" && mv "$WORLD/meta" "$folder/few/subagents/agent-b.meta.json"
  sync_well "after one ended"
  assert_not_contains "$(lower)" Second "an agent that ended"
  pass "under a task stand the agents it runs itself, by their description, and none that ended, was stopped or died"
}

test_every_workspace_keeps_a_name() {
  local own
  world others
  OWN_WINDOW=1 workspace "└ probe-left-over · p:$MARK"
  workspace "my notes" idle; own=$ID
  workspace nexus idle
  OWN_WINDOW=1 task main job "The job" ''
  mate gone
  rm -r "$WORLD/gone"
  assert_contains "$(sidebar sync; echo "exit $?")" "$WORLD/gone cannot be read"$'\n'"exit 0" "a home that is not there"
  assert_equals "nexus-base|nexus|archon-gone|my notes|└ probe-left-over · p:$MARK|└ probe-job · p:$MARK" "$(labels)" "the order of the workspaces"
  assert_equals $'idle=nexus, probes 1, observers 0\nidle=archon-gone, probes 0, observers 0' "$(upper)" "the upper list"
  assert_equals "idle=The job, nexus" "$(lower)" "a task in a workspace of its own"
  assert_no_grep "report-metadata $own" "$WORLD/calls" "somebody's own workspace was told something"
  pass "the homes stand first, somebody's own workspace next and is left alone, and the workspaces of tasks last"
}

test_the_window_is_kept() {
  world window
  workspace nexus idle
  task main job "First" ''
  workspace "my notes"
  sync_well "the first sync"
  assert_equals "nexus-base|nexus|my notes" "$(labels)" "the workspaces after the first sync"
  assert_equals 12 "$(jq '[.workspaces[0].tokens | keys[] | select(endswith("a"))] | length' "$WORLD/model.json")" "the lines of the picture"
  assert_contains "$(jq -r .runs "$WORLD/model.json")" "nexus_base.py $HOME_DIR/state/nexus-sidebar.json $TMP_ROOT/bin/herdr default" "what runs in the window"
  assert_equals '[{"name":"nexus","state":"idle","workspace":"w1","tasks":[{"name":"First","state":"idle"}]}]' "$(jq -c .homes "$HOME_DIR/state/nexus-sidebar.json")" "what the window draws"
  # herdr restarts: the window is there, with a shell in it. Somebody put
  # another first.
  model 'del(.runs) | .workspaces |= [.[1], .[0], .[2]]'
  sync_well "after a restart"
  assert_equals "nexus-base|nexus|my notes" "$(labels)" "the workspaces after a restart"
  assert_contains "$(jq -r .runs "$WORLD/model.json")" nexus_base.py "what runs in the window after a restart"
  # Somebody closes it.
  model 'del(.runs, .workspaces[0]) | .panes |= map(select(.workspace_id != "base"))'
  model '.deaf = 1 | .unready = 1'
  sync_well "after it was closed"
  assert_contains "$(jq -r .runs "$WORLD/model.json")" nexus_base.py "what runs in the window when its shell was not ready and then lost the command"
  assert_equals "nexus-base|nexus|my notes" "$(labels)" "the workspaces after the window was closed"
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
  # Two for the picture, which has more tokens than one report takes.
  assert_equals 5 "$(reports)" "the reports of the first sync"
  view='"agent.view.set", {"filter": {"field": {"token": "nexus_order"}, "op": "exists"}, "label": "probes", "sort": [{"field": {"token": "nexus_order"}}], "source": "nexus"}'
  assert_contains "$(cat "$FAKE_SOCKET.log")" "$view" "the agents view"
  : > "$WORLD/calls"
  sync_well "the second sync"
  assert_equals "api snapshot --session default|pane process-info --pane base:p1 --session default|" "$(tr '\n' '|' < "$WORLD/calls")" "the calls when nothing changed"
  echo "blocked [at=1]: no access" > "$HOME_DIR/state/job-a.status"
  sync_well "after one change"
  assert_equals 1 "$(reports)" "the reports after one task changed"
  # herdr restarts: every token and the view are gone.
  model 'del(.workspaces[].tokens, .panes[].tokens)'
  : > "$WORLD/calls"
  : > "$FAKE_SOCKET.log"
  : > "$FAKE_SOCKET.refuse"
  assert_contains "$(sidebar sync; echo "exit $?")" "exit 1" "a view that herdr refuses"
  assert_equals 0 "$(reports)" "the reports after a refused view"
  rm "$FAKE_SOCKET.refuse"
  sync_well "after the restart"
  assert_equals 5 "$(reports)" "the reports after a restart"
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

test_the_window_holds_any_number_of_homes() {
  local said
  cat > "$TMP_ROOT/layouts.py" <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import nexus_base
wrong, pictures = set(), 0
class Canvas(nexus_base.Canvas):
    def text(self, column, row, text, color, bold=False):
        for x in range(column, column + len(text)):
            if not (0 <= x < self.columns and 0 <= row < self.rows):
                wrong.add("%s: %r runs off the window" % (case, text))
            elif (x, row) in self.cells or self.points[2 * row][x] or self.points[2 * row + 1][x]:
                wrong.add("%s: %r lies on something" % (case, text))
        super().text(column, row, text, color, bold)
nexus_base.Canvas = Canvas
def home(name, tasks):
    return {"name": name, "state": "idle", "workspace": name, "tasks": [{"name": "Task %d with a name of some length" % n, "state": "stuck" if n == 9 else "idle"} for n in range(tasks)]}
for columns, rows in ((176, 59), (220, 70), (120, 40), (100, 56), (80, 24)):
    for archons in range(13):
        for tasks in (0, 3, 10):
            case = "%d by %d, %d archons, one with %d tasks" % (columns, rows, archons, tasks)
            homes = [home("nexus", 3)] + [home("a%d" % n, tasks if n == 1 else n % 3) for n in range(archons)]
            canvas, places = nexus_base.draw({"homes": homes}, columns, rows, "nexus")
            pictures += 1
            if sorted(place[-1] for place in places) != sorted(h["name"] for h in homes):
                wrong.add(case + ": not every home can be clicked")
            shown = "".join(canvas.cells.get((x, y), " ")[0] for y in range(rows) for x in range(columns))
            if any(h["name"] not in shown for h in homes):
                wrong.add(case + ": a home is missing")
lines = nexus_base.lines_of(home("a", 10), 3, 20)
print([line[0] for line in lines][-1], lines[-1][1], max(len(line[0]) for line in lines))
print(pictures, "pictures", *sorted(wrong)[:5], sep="\n")
PY
  said=$(python3 "$TMP_ROOT/layouts.py" "$ROOT/nexus/bin" 2>&1)
  assert_equals $'+7 more stuck 20\n195\npictures' "$said" "the pictures"
  pass "with 0 to 12 archons and up to ten tasks, in windows of five sizes, nothing lies on anything or runs off, and a long list ends in a number"
}

test_clear() {
  world clear
  workspace nexus idle
  task main job "First" ''
  sync_well "before clear"
  model '.workspaces[1].tokens.theirs = "kept" | .panes[1].tokens.theirs = "kept"'
  rm "$HOME_DIR/config/nexus-sidebar"
  : > "$FAKE_SOCKET.log"
  sidebar clear || fail "clear failed"
  assert_equals nexus "$(labels)" "the workspaces after clear"
  assert_equals '[{"theirs":"kept"},{"theirs":"kept"}]' "$(jq -c '[.workspaces[].tokens, .panes[1].tokens]' "$WORLD/model.json")" "the tokens after clear"
  assert_equals '["agent.view.clear", {"source": "nexus"}]' "$(cat "$FAKE_SOCKET.log")" "the view after clear"
  assert_equals '' "$(find "$HOME_DIR/state" -name 'nexus-sidebar*')" "the files in the home after clear"
  pass "clear closes the window and takes back every token and the view, with the switch gone, and leaves another tool's token"
}

test_settings() {
  local file=$TMP_ROOT/herdr.toml text said
  world settings
  assert_contains "$(sidebar settings)" '[ui.sidebar.spaces]' "the rows of the upper list"
  assert_contains "$(sidebar settings)" '[ui.sidebar.agents]' "the rows of the lower list"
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
test_homes_and_their_counts
test_a_card_needs_the_owner
test_names
test_a_task_without_an_agent_is_still_shown
test_the_agents_a_task_runs_itself
test_every_workspace_keeps_a_name
test_the_window_is_kept
test_only_changes_are_reported
test_the_window_draws_and_answers_clicks
test_the_window_holds_any_number_of_homes
test_clear
test_settings
test_the_mod_passes_claude_code
