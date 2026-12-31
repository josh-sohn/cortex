# shellcheck shell=bash
# nexus/tests/sidebar-lib.sh - a stand-in for herdr that answers all that `nexus sidebar` asks of it.
#
# Usage: . nexus/tests/sidebar-lib.sh
#        sidebar_stand_in <folder>
#          makes <folder>/bin/herdr, for the front of a PATH, and starts the
#          small server that stands in for herdr's socket; exports FAKE_SOCKET.
#          Fails when the server does not start
#        sidebar_world <world folder>
#          makes an empty herdr in that folder and has the socket answer for it
#        sidebar_stand_in_stop
#          ends the server and removes its folder
#
# Every call of herdr needs FAKE_WORLD, the world folder: <world>/model.json has
# its workspaces, tabs, panes and agents as herdr's snapshot has them, with the
# tokens it was told, and <world>/calls every call it got. What the socket was
# asked is in $FAKE_SOCKET.log, and while $FAKE_SOCKET.refuse exists it refuses.
# In the model, `runs` is what was typed into the window of the Nexus and
# `probes_run` into the first tab of the window of the probes, `deaf` the number
# of times that is lost, and `unready` that a new pane's first answer is
# incomplete. No herdr runs, and nothing that is typed.

sidebar_stand_in() {  # <folder>
  mkdir -p "$1/bin"
  cat > "$1/view-server.py" <<'PY'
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
  cat > "$1/bin/herdr" <<'PY'
#!/usr/bin/env python3
import json, os, shlex, sys
world, words = os.environ["FAKE_WORLD"], sys.argv[1:]
with open(world + "/calls", "a") as log:
    log.write(" ".join(words) + "\n")
with open(world + "/model.json") as handle:
    model = json.load(handle)
def runs(window):
    return "runs" if window.startswith("base") else "probes_run"
def save():
    with open(world + "/model.json", "w") as handle:
        json.dump(model, handle)
if words == ["server", "reload-config"]:
    sys.exit()
if words[-2:] != ["--session", "default"]:
    sys.exit("another session")
if words[:2] == ["api", "snapshot"]:
    print(json.dumps({"result": {"snapshot": model}}))
elif words[:2] == ["status", "--json"]:
    print(json.dumps({"server": {"socket": os.environ["FAKE_SOCKET"]}}))
elif words[:2] == ["workspace", "create"]:
    label = words[words.index("--label") + 1]
    made = {"workspace_id": "base" if label == "nexus-base" else label, "label": label}
    tab = {"tab_id": made["workspace_id"] + ":t1", "workspace_id": made["workspace_id"], "label": "1"}
    pane = {"pane_id": made["workspace_id"] + ":p1", "workspace_id": made["workspace_id"], "tab_id": tab["tab_id"]}
    model["workspaces"].append(made)
    model["tabs"].append(tab)
    model["panes"].append(pane)
    save()
    print(json.dumps({"result": {"workspace": made, "tab": tab, "root_pane": pane}}))
elif words[1] == "rename":
    next(e for e in model[words[0] + "s"] if e[words[0] + "_id"] == words[2])["label"] = words[3]
    save()
elif words[:2] == ["tab", "close"]:
    for kind in ("tabs", "panes"):
        model[kind] = [e for e in model[kind] if e["tab_id"] != words[2]]
    save()
elif words[:2] == ["workspace", "close"]:
    for kind in ("workspaces", "tabs", "panes"):
        model[kind] = [e for e in model[kind] if e["workspace_id"] != words[2]]
    model.pop(runs(words[2]), None)
    save()
elif words[:2] == ["pane", "run"]:
    # A shell that has just started can lose what is typed.
    if model.pop("deaf", 0) == 0:
        model[runs(words[2])] = words[3]
    save()
elif words[:2] == ["pane", "process-info"] and model.pop("unready", 0):
    # A pane that was only just made.
    save()
    print(json.dumps({"result": {"process_info": {"shell_pid": None, "foreground_processes": [{"pid": 7, "argv": None}]}}}))
elif words[:2] == ["pane", "process-info"]:
    argv = shlex.split(model.get(runs(words[3]), "exec -sh"))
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
  chmod +x "$1/bin/herdr"
  # A socket's path has little room, so it is not under the folder.
  SIDEBAR_SOCKETS=$(mktemp -d /tmp/nexus-sb.XXXXXX) || return 1
  export FAKE_SOCKET=$SIDEBAR_SOCKETS/s
  python3 "$1/view-server.py" "$FAKE_SOCKET" &
  SIDEBAR_SERVER=$!
  for _ in {1..100}; do
    [ ! -S "$FAKE_SOCKET" ] || return 0
    sleep 0.05
  done
  return 1
}

sidebar_world() {  # <world folder>
  mkdir -p "$1"
  printf '{"workspaces":[],"tabs":[],"panes":[],"agents":[]}' > "$1/model.json"
  : > "$1/calls"
  : > "$FAKE_SOCKET.log"
  printf '%s' "$1" > "$FAKE_SOCKET.world"
}

sidebar_stand_in_stop() {
  [ -z "${SIDEBAR_SERVER:-}" ] || kill "$SIDEBAR_SERVER" 2>/dev/null
  [ -z "${SIDEBAR_SOCKETS:-}" ] || rm -rf "$SIDEBAR_SOCKETS"
  SIDEBAR_SERVER='' SIDEBAR_SOCKETS=''
}
