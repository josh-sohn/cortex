# shellcheck shell=bash
# nexus/tests/messages-lib.sh - a home whose messages come from a made-up world, and the stand-in for the session that reads them.
#
# Usage: . nexus/tests/messages-lib.sh, after tests/lib.sh and with TMP_ROOT set
#   messages_fresh            a home with the switch on, open at any hour, and an
#                             empty world
#   messages <argument>...    nexus messages in that home
#   messages_in_place ...     the same in place of this shell, for one that runs
#                             beside the test and is to get a signal
#   world <jq program>        changes the world
#   slack <list> <channel> <author> <minutes ago> <words> [<jq change>]
#                             a message one of the Slack searches finds: direct,
#                             tags, own, mine or read
#   sorted <words in it> <needs|know|out> [<what>] [<topic or kind>] [<state>]
#                             how the stand-in sorts the messages with these words
#   connected <title>=<there|sign-in|gone|words>...
#                             the connections the Claude account has from now on
#   sessions                  how many sessions ran
#   forget_sessions           starts that count again
#
# The stand-in is a `claude` that is first on the PATH. It makes the calls it is
# told to, answers them from world.json in the form the connections have, and
# ends with the sorting or the background the world holds. A topic it was shown
# it names by its number. `mode` in the world makes it misbehave in one way, and
# `claude mcp list` prints the world's connections. No model runs and nothing
# leaves the computer.
MAIN=$TMP_ROOT/main
WORLD=$TMP_ROOT/bin/world.json
SEEN=$TMP_ROOT/bin/seen
mkdir -p "$TMP_ROOT/bin" "$TMP_ROOT/user"

cat > "$TMP_ROOT/bin/claude" <<'PY'
#!/usr/bin/env python3
import datetime, json, os, re, sys, time, uuid
here = os.path.dirname(os.path.abspath(__file__))
world = json.load(open(os.path.join(here, "world.json")))
arguments = sys.argv[1:]
if arguments[:2] == ["mcp", "list"]:
    open(os.path.join(here, "looked"), "a").write("x")
    print("Checking MCP server health…\n\nlocal thing: node server.js - ✔ Connected\n" + "\n".join(world["connections"]))
    sys.exit(0)
if arguments[:2] == ["auth", "status"]:
    print(json.dumps({"loggedIn": world["is_signed_in"], "authMethod": "claude.ai"}))
    sys.exit(0)
question = sys.stdin.read()
value = lambda flag: arguments[arguments.index(flag) + 1]
agent = json.load(open(value("--agents")))[value("--agent")]
shape = json.loads(value("--json-schema"))
kind = next(name for name in ("messages", "answered", "is_read") if name in shape["properties"])
os.makedirs(os.path.join(here, "seen"), exist_ok=True)
with open(os.path.join(here, "seen", str(time.time_ns())), "w") as file:
    json.dump({"kind": kind, "arguments": arguments, "question": question, "agent": agent, "folder": os.getcwd(),
               "beside": os.listdir("."), "variables": sorted(os.environ), "model": value("--model")}, file)
mode = world.get("mode", "")
if mode.startswith("sleep") and (mode == "sleep" or mode == f"sleep {kind}"):
    time.sleep(30)

def say(**event):
    print(json.dumps(event), flush=True)

def ago(minutes):
    return time.time() - 60 * float(minutes)

def stamp(moment):
    return datetime.datetime.fromtimestamp(moment, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")

def slack_search(given):
    filters = given.get("filters", "")
    which = ("own" if "from:me" in filters else "tags" if "mentions:me" in filters else
             "direct" if given.get("channel_types") == "im,mpim" else "mine" if given.get("only_my_channels") else "read")
    found = [each for each in sorted(world["slack"].get(which, []), key=lambda each: -float(each["ago"]))
             if float(given["after"]) <= each["at"] <= float(given["before"])]
    first = int(given.get("cursor", 0))
    page, rest = found[first:first + 20], found[first + 20:]
    words = "# Search Results for: x\n\n" + (f"## Messages ({len(page)} results)\n" if page else "No results found.")
    for number, each in enumerate(page, 1):
        moment, thread = f"{each['at']:.6f}", each.get("thread")
        link = each.get("link") or f"https://example.slack.com/archives/{each['channel']}/p{moment.replace('.', '')}"
        link += f"?thread_ts={thread}&cid={each['channel']}" if thread else ""
        name = "DM" if each["channel"].startswith("D") else "#" + each.get("name", "app")
        words += (f"### Result {number} of {len(page)}\nChannel: {name} (ID: {each['channel']})\n"
                  f"From: {each['author']} <{each['author'].split()[0].lower()}@example.com> (ID: {each['id']}) {'[BOT]' if each.get('bot') else ''}\n"
                  f"Time: 2026-01-02 03:04:05 PST\nMessage_ts: {moment}\nPermalink: [link]({link})\nText: \n"
                  + "\n".join("> " + line for line in each["text"].split("\n")) + "\n\n---\n")
    more = f"For the next page of results use cursor `{first + 20}`\n" if rest else "End of results - No more pages available.\n"
    return {"results": words, "pagination_info": more}

def answer_to(tool, given):
    if tool in world.get("answers", {}):
        return world["answers"][tool]
    if tool == "slack_search_public_and_private":
        return slack_search(given)
    if tool == "slack_read_thread":
        return {"messages": "Channel: #app (C1)\n\n=== Thread Parent Message ===\nFrom: Ana Example <ana@example.com> (U2)\n"
                            "Time: x\nMessage TS: 1767322800.000100\n> When will it be ready?\n\n=== Thread Replies (1 of 1 replies) ===\n"
                            "--- Reply 1 of 1 ---\nFrom: Owner Example <owner@example.com> (U1)\nTime: x\nMessage TS: 1767322860.000100\n"
                            "> Soon. \x1b[31mRed\n", "pagination_info": ""}
    if tool == "slack_read_channel":
        return {"messages": "Channel: DM (D1)\n\n=== Message from Ana Example <ana@example.com> (U2) at x === \nMessage TS: 1767322800.000100\n"
                            "> Hello\n", "pagination_info": ""}
    if tool == "search_threads":
        is_own = "in:sent" in given["query"]
        mails = world["gmail"].get("own" if is_own else "inbox", [])
        first = int(given.get("pageToken", 0))
        rest = {"nextPageToken": str(first + 50)} if len(mails) > first + 50 else {}
        return {**rest, "threads": [{"id": each["thread"], "viewUrl": each.get("link", "https://mail.google.com/mail/#all/" + each["thread"]),
                             "messages": [{"id": each["id"], "internalDate": str(int(each["at"] * 1000)), "sender": each["sender"],
                                           "subject": each["subject"], "snippet": each["text"], "labelIds": ["SENT"] if is_own else ["INBOX"],
                                           "addressDisplayNames": [{"emailAddress": each["sender"], "displayName": "Ben Example"}]}]}
                            for each in mails[first:first + 50]]}
    if tool == "ListInboxNotifications":
        return {"page": {"offset": 0, "count": 1, "hasMore": False}, "notifications": [
            {"id": each["id"], "createdAt": stamp(each["at"]), "category": "mentions", "title": each["title"], "subtitle": "",
             "url": f"https://linear.app/example/issue/{each['issue']}/words#comment-1", "subject": {"id": "c", "type": "Comment", "body": each["text"]}}
            for each in world["linear"].get("inbox", [])]}
    if tool == "GetCurrentUser":
        return {"user": {"id": "me", "name": "Owner Example"}}
    if tool == "RetrieveEntities":
        return {"entities": [{"identifier": each["id"], "title": "An issue", "comments": [
            {"createdAt": stamp(comment["at"]), "author": {"id": comment["by"], "name": comment["by"]}, "body": comment["text"], "replies": []}
            for comment in world["linear"].get("comments", [])]} for each in given["entities"]]}
    return {}

allowed = value("--allowedTools").split(",")
say(type="system", subtype="init", tools=agent["tools"] + ["StructuredOutput"] + (["mcp__claude_ai_Slack__slack_send_message"] if mode == "more tools" else []),
    permissionMode="dontAsk", apiKeySource="ANTHROPIC_API_KEY" if mode == "api key" else "none", mcp_servers=[])
if mode == "limit":
    say(type="result", subtype="success", is_error=True, result="You've hit your session limit")
    sys.exit(1)
if mode == "signed out":
    say(type="result", subtype="success", is_error=True, result="Not logged in - Please run /login")
    sys.exit(1)
if mode == "cut off":
    sys.exit(1)
calls = re.findall(r"^(?:\d+\. )?(\w+) (\{.*?\})(?: \(the next page is asked for with (\w+)\))?$", question, re.M) if kind != "answered" else []
server = next(name.split("__")[1] for name in allowed)
if mode == "leaves one out":
    calls = calls[1:]
results = []
def call(tool, given):
    name = str(uuid.uuid4())
    say(type="assistant", message={"content": [{"type": "tool_use", "id": name, "name": f"mcp__{server}__{tool}", "input": given}]})
    found = answer_to(tool, given)
    if mode == "another form":
        found = {"results": "## Messages (2 results)\nsomething else"}
    results.append(json.dumps(found))
    say(type="user", message={"content": [{"type": "tool_result", "tool_use_id": name, "is_error": mode == "refused", "content": [{"type": "text", "text": results[-1]}]}]})
    return found
for tool, given, page in calls:
    given = json.loads(given)
    found = call(tool, given)
    while page and found.get("nextPageToken"):
        found = call(tool, {**given, page: found["nextPageToken"]})
if kind == "messages":
    shown = "\n".join(results)
    entries, states = [], {}
    shown_topics = [json.loads(line) for line in agent["prompt"].splitlines() if line.startswith('{"number"')]
    numbered = {topic["name"]: str(topic["number"]) for topic in shown_topics}
    refs = [(f"{each['channel']}/{each['at']:.6f}", each) for name, found in world["slack"].items() if name != "own" for each in found]
    refs += [(each["thread"], each) for each in world["gmail"].get("inbox", [])] + [(each["id"], each) for each in world["linear"].get("inbox", [])]
    for ref, each in dict(refs).items():
        if ref.split("/")[-1] in shown:
            rule = next((rule for rule in world["sorted"] if rule["words"] in each["text"]),
                        {"sort": "know", "what": "Somebody said something", "topic": "Something new", "state": "Somebody said something"})
            if rule["sort"] != "forgotten":
                entries.append({"ref": ref, "sort": rule["sort"], "what": rule["what"], "topic": numbered.get(rule["topic"], rule["topic"])})
                if rule["sort"] == "know":
                    states[entries[-1]["topic"]] = rule["state"]
    answer = {"messages": entries + world.get("more_entries", []),
              "topics": [{"topic": topic, "state": state} for topic, state in states.items()] + world.get("more_topics", [])}
elif kind == "answered":
    answer = world["background"]
else:
    answer = {"is_read": True}
if mode == "bad answer":
    answer = {"messages": "all sorted"}
say(type="result", subtype="success", is_error=False, structured_output=None if mode == "no answer" else answer,
    usage={"input_tokens": 10, "cache_creation_input_tokens": 90, "cache_read_input_tokens": 900, "output_tokens": 50})
PY
chmod +x "$TMP_ROOT/bin/claude"

messages_in_place() {
  exec env -u CLAUDE_CONFIG_DIR HOME="$TMP_ROOT/user" PATH="$TMP_ROOT/bin:$PATH" ANTHROPIC_API_KEY=not-a-key FM_HOME="$MAIN" \
    "$BASH" "$ROOT/nexus/bin/nexus" messages "$@"
}
messages() { (messages_in_place "$@"); }
world() { jq "$@" "$WORLD" > "$WORLD.new" && mv "$WORLD.new" "$WORLD"; }

messages_fresh() {
  rm -rf -- "${MAIN:?}" "${SEEN:?}"
  mkdir -p "$MAIN/state" "$MAIN/config" "$MAIN/data" "$SEEN"
  printf 'zone=UTC\ndays=mon,tue,wed,thu,fri,sat,sun\nhours=00:00-24:00\n' > "$MAIN/config/nexus-messages"
  cat > "$MAIN/config/nexus-messages-rules" <<'MD'
# Rules

## Watched channels

- #launch - the launch

## Ignore

- #random and #lunch, unless they name me
MD
  jq -n '{mode: "", slack: {direct: [], tags: [], own: [], mine: [], read: []}, gmail: {inbox: [], own: []},
    linear: {inbox: [], comments: []}, sorted: [], connections: [], is_signed_in: true, background: {answered: false, kind: "reply", title: "A customer asks when the files show up",
    who_asks: "Ana, who runs the pilot.", today: "The sync runs at night.", before: "Nothing found.", what_it_takes: "One sentence.",
    if_we_wait: "She asks again.", my_pick: "Tell her it is tonight.", pick: "reply", draft: "They show up tonight."}}' > "$WORLD"
  connected Slack=there Gmail=there Linear=there Notion=there Attio=sign-in
}

connected() {
  local each address words lines=()
  for each in "$@"; do
    case ${each%%=*} in Slack) address=mcp.slack.com/mcp ;; Gmail) address=gmailmcp.googleapis.com/mcp/v1 ;; Linear) address=mcp.linear.app/mcp ;;
      *) address=mcp.$(printf '%s' "${each%%=*}" | tr '[:upper:]' '[:lower:]').example/mcp ;; esac
    case ${each#*=} in there) words='✔ Connected' ;; sign-in) words='! Needs authentication' ;; gone) continue ;; *) words="✘ ${each#*=}" ;; esac
    lines+=("claude.ai ${each%%=*}: https://$address - $words")
  done
  # shellcheck disable=SC2016 # A variable of jq.
  world --arg lines "$(printf '%s\n' ${lines[@]+"${lines[@]}"})" '.connections = ($lines | split("\n"))'
}

slack() {  # <list> <channel> <author> <minutes ago> <words> [<jq change>]
  local id=U2
  [ "$3" != Owner ] || id=U1
  # shellcheck disable=SC2016 # Variables of jq.
  world --arg list "$1" --arg channel "$2" --arg author "$3 Example" --arg id "$id" --argjson ago "$4" --arg text "$5" \
    '.slack[$list] += [{channel: $channel, author: $author, id: $id, ago: $ago, at: ((now - 60 * $ago) | floor + 0.0001), text: $text} | '"${6:-.}]"
}

sorted() {  # <words in it> <needs|know|out> [<what>] [<topic or kind>] [<state>]
  local what=${3:-A colleague asks something}
  # shellcheck disable=SC2016 # Variables of jq.
  world --arg words "$1" --arg sort "$2" --arg what "$what" --arg topic "${4:-$what}" --arg state "${5:-$what}" \
    '.sorted += [{words: $words, sort: $sort, what: $what, topic: (if $sort == "needs" then "" else $topic end), state: $state}]'
}
sessions() { find "$SEEN" -type f | wc -l | tr -d ' '; }
forget_sessions() { rm -rf -- "${SEEN:?}" && mkdir -p "$SEEN"; }
