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
#   sorted <words in it> <needs|know|out> [<what>]
#                             how the stand-in sorts the messages with these words
#   sessions                  how many sessions ran
#   forget_sessions           starts that count again
#
# The stand-in is a `claude` that is first on the PATH. It makes the calls it is
# told to, answers them from world.json in the form the connections have, and
# ends with the sorting or the background the world holds. `mode` in the world
# makes it misbehave in one way. No model runs and nothing leaves the computer.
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
        return {"threads": [{"id": each["thread"], "viewUrl": each.get("link", "https://mail.google.com/mail/#all/" + each["thread"]),
                             "messages": [{"id": each["id"], "internalDate": str(int(each["at"] * 1000)), "sender": each["sender"],
                                           "subject": each["subject"], "snippet": each["text"], "labelIds": ["SENT"] if is_own else ["INBOX"],
                                           "addressDisplayNames": [{"emailAddress": each["sender"], "displayName": "Ben Example"}]}]}
                            for each in world["gmail"].get("own" if is_own else "inbox", [])]}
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
everything = [each for lists in (world["slack"], world["gmail"], world["linear"]) for found in lists.values() for each in found]
calls = re.findall(r"^(?:\d+\. )?(\w+) (\{.*?\})(?: \(the next page.*\))?$", question, re.M) if kind != "answered" else []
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
for tool, given in calls:
    given = json.loads(given)
    found = call(tool, given)
    for _ in range(4 if mode != "no pages" else 0):
        cursor = re.search(r"cursor `(\d+)`", found.get("pagination_info", ""))
        if not cursor:
            break
        found = call(tool, {**given, "cursor": cursor[1]})
if kind == "messages":
    shown = "\n".join(results)
    entries = []
    refs = [(f"{each['channel']}/{each['at']:.6f}", each) for name, found in world["slack"].items() if name != "own" for each in found]
    refs += [(each["thread"], each) for each in world["gmail"].get("inbox", [])] + [(each["id"], each) for each in world["linear"].get("inbox", [])]
    for ref, each in dict(refs).items():
        if ref.split("/")[-1] in shown:
            rule = next((rule for rule in world["sorted"] if rule["words"] in each["text"]), {"sort": "know", "what": "Somebody said something"})
            if rule["sort"] != "forgotten":
                entries.append({"ref": ref, "sort": rule["sort"], "what": rule["what"]})
    answer = {"messages": entries + world.get("more_entries", [])}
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
    linear: {inbox: [], comments: []}, sorted: [], background: {answered: false, kind: "reply", title: "A customer asks when the files show up",
    who_asks: "Ana, who runs the pilot.", today: "The sync runs at night.", before: "Nothing found.", what_it_takes: "One sentence.",
    if_we_wait: "She asks again.", my_pick: "Tell her it is tonight.", pick: "reply", draft: "They show up tonight."}}' > "$WORLD"
}

slack() {  # <list> <channel> <author> <minutes ago> <words> [<jq change>]
  local id=U2
  [ "$3" != Owner ] || id=U1
  # shellcheck disable=SC2016 # Variables of jq.
  world --arg list "$1" --arg channel "$2" --arg author "$3 Example" --arg id "$id" --argjson ago "$4" --arg text "$5" \
    '.slack[$list] += [{channel: $channel, author: $author, id: $id, ago: $ago, at: ((now - 60 * $ago) | floor + 0.0001), text: $text} | '"${6:-.}]"
}

sorted() {  # <words in it> <needs|know|out> [<what>]
  # shellcheck disable=SC2016 # Variables of jq.
  world --arg words "$1" --arg sort "$2" --arg what "${3:-A colleague asks something}" '.sorted += [{words: $words, sort: $sort, what: $what}]'
}
sessions() { find "$SEEN" -type f | wc -l | tr -d ' '; }
forget_sessions() { rm -rf -- "${SEEN:?}" && mkdir -p "$SEEN"; }
