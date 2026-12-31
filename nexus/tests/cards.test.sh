#!/usr/bin/env bash
# nexus/tests/cards.test.sh - `nexus cards`: the cards of what waits for the owner, and the four columns read from every home's records.
#
# Run from the repository root: bash nexus/tests/cards.test.sh
# Offline. Prints one line per case and stops at the first that fails. The
# homes are temporary, and the only herdr that runs is a stand-in that lists
# the panes a case gives it, in the form of herdr 0.9.5's `agent list`.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-cards)
MAIN=$TMP_ROOT/main
MATE=$TMP_ROOT/mate
PANES=$TMP_ROOT/panes
mkdir -p "$TMP_ROOT/bin"
cat > "$TMP_ROOT/bin/herdr" <<SH
#!/usr/bin/env bash
cat "$PANES" 2>/dev/null
SH
chmod +x "$TMP_ROOT/bin/herdr"

# The stand-in gets half a minute: on a busy machine one second, what a real
# herdr gets, is not always enough to start it.
cards() { NEXUS_HERDR_SECONDS=30 PATH=$TMP_ROOT/bin:$PATH FM_HOME=${HOME_DIR:-$MAIN} "$BASH" "$ROOT/nexus/bin/nexus" cards "$@"; }

# column <jq program>: what the program makes of `list --json`.
column() { cards list --json --parked | jq -r "$1"; }

# settles <expected> <jq program> <what>: herdr has one second to answer, and
# on a busy machine the stand-in can take longer, so a call or two may do
# without it.
settles() {
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ "$(column "$2")" != "$1" ] || return 0
    sleep 0.5
  done
  assert_equals "$1" "$(column "$2")" "$3"
}

fresh() {
  HOME_DIR=
  rm -rf "$MAIN" "$MATE" "$PANES"
  mkdir -p "$MAIN/state" "$MAIN/data" "$MATE/state" "$MATE/data"
  printf 'bugs\n' > "$MATE/.fm-secondmate-home"
  printf -- '- bugs - Bugs (home: %s; scope: bugs; projects: app; added 2026-01-01)\n' "$MATE" > "$MAIN/data/secondmates.md"
  printf '## In flight\n## Queued\n## Done\n' | tee "$MAIN/data/backlog.md" > "$MATE/data/backlog.md"
}

# row <home> <section> <task> <the rest of the line>: one backlog row.
row() {
  ROW="- [ ] $3 - $4 (since 2026-01-02)" awk -v section="## $2" '{ print } $0 == section { print ENVIRON["ROW"] }' \
    "$1/data/backlog.md" > "$TMP_ROOT/backlog"
  mv "$TMP_ROOT/backlog" "$1/data/backlog.md"
}

# task <home> <task> <turn: busy or idle> <status line or nothing> [<record line>...]: one worker's records.
task() {
  local home=$1 id=$2 turn=$3 said=$4
  shift 4
  {
    printf 'harness=claude\nkind=ship\nbackend=herdr\nherdr_session=lab\nherdr_pane_id=%s\nspawn_gen=s1767225600.1.1\n' "$id"
    [ "$#" -eq 0 ] || printf '%s\n' "$@"
  } > "$home/state/$id.meta"
  printf 'g1\n' > "$home/state/$id.busy-gen"
  printf 'v1 gen=g1 seq=1 state=%s source=claude-hook event=turn ts=1\n' "$turn" > "$home/state/$id.busy-state"
  [ -z "$said" ] || printf '%s\n' "$said" > "$home/state/$id.status"
}

# reading <home> <task> <number> <jq object>: the saved reading of a pull
# request that is open, green and can be merged, but for what the object says.
# `checked_at` in it is the reading's own time.
reading() {
  mkdir -p "$1/data/$2"
  jq -n --arg task "$2" --arg url "https://github.com/example/app/pull/$3" --argjson change "$4" '
    {name: "tests", id: 1, status: "completed", conclusion: "success", started_at: "2026-01-02T00:00:00Z"} as $check
    | {state: "open", head: ("a" * 40), draft: false, mergeable: "mergeable", can_merge: true, review_decision: "",
       checks: [$check + ($change.check // {})], reviews: [], events: [], absent_checks: []} as $observation
    | {schema: "fm-contributions.v1", task: $task, records: [
        {url: $url, kind: "pr", checked_at: ($change.checked_at // (now | todate)), error: null, verdict: null,
         observation: ($observation + ($change | del(.check, .checked_at))), seen: [], pending: [], notified: []}]}' \
    > "$1/data/$2/contributions.json"
}

# card <key> [<jq change>]: a good card, changed.
card() {
  jq -n --arg key "$1" '{key: $key, kind: "approval", title: "Leave the chat out?",
    background: [["Today", "It is half built."], ["My pick", "Leave it out."]],
    options: [{value: "yes", label: "Leave it out", effect: "it ships without", pick: true},
              {value: "no", label: "Keep it", effect: "it waits"}]} | '"${2:-.}"
}

# refused <why> <argument>...: the command, given standard input, exits 1 and says why.
refused() {
  local why=$1 out status=0
  shift
  out=$(cards "$@" 2>&1) || status=$?
  assert_equals 1 "$status" "the exit status of: $*"
  assert_contains "$out" "$why" "the refusal of: $*"
}

test_a_card_lives_and_goes() {
  fresh
  card second '.asked_at = "2026-01-03T00:00:00Z"' | cards add || fail "a good card was refused"
  card first '.asked_at = "2026-01-02T00:00:00Z" | .title = "First?"' > "$TMP_ROOT/card.json"
  HOME_DIR=$MATE cards add "$TMP_ROOT/card.json" || fail "a good card from a file was refused"
  assert_equals 'bugs/bugs first,nexus/nexus second' \
    "$(column '[.needs[] | "\(.home)/\(.from) \(.key)"] | join(",")')" "the open cards of both homes, oldest first"
  case $(uname -s) in Darwin) set -- stat -f %Lp ;; *) set -- stat -c %a ;; esac
  assert_equals 600 "$("$@" "$MAIN/state/nexus-cards/second.json")" "the mode of a card"
  printf '{"title": "Leave it?", "draft": "Hi"}' | cards update second || fail "an update was refused"
  assert_equals 'Leave it? Hi 2' "$(cards show second | jq -r '"\(.title) \(.draft) \(.options | length)"')" "the card after an update"
  assert_equals 'First?' "$(cards show first | jq -r .title)" "a card of another home"
  card second | refused 'already' add
  cards close second || fail "a card could not be closed"
  assert_absent "$MAIN/state/nexus-cards/second.json" "the closed card's file"
  refused 'no card second' close second
  refused 'no home has' show second
  assert_equals 'first' "$(column '[.needs[].key] | join(",")')" "the cards after one closed"
  pass "a card is added, shown, changed and closed in its own home, and the open ones of all homes are listed oldest first"
}

test_what_a_card_must_have() {
  fresh
  card bad 'del(.background)' | refused 'no background' add
  card bad '.background = [["Today", "x"]]' | refused 'must be My pick' add
  card bad '.options[1].pick = true' | refused 'exactly one option' add
  card bad '.options[0].pick = false' | refused 'exactly one option' add
  card bad '.options = []' | refused 'no options' add
  card bad '.title = "x" * 61' | refused 'at most 60' add
  card bad '.title = "two\nlines"' | refused 'one line' add
  card bad '.title = "press esc to interrupt"' | refused 'running turn' add
  card bad '.draft = "\u001b[31mred"' | refused 'control character' add
  card bad '.link = "file:///etc/hosts"' | refused 'http' add
  card bad '.kind = "other"' | refused 'kind' add
  card bad '.colour = "red"' | refused 'no field colour' add
  card '../bad' | refused 'a key is' add
  printf 'no json' | refused 'not JSON' add
  assert_absent "$MAIN/state/nexus-cards" "a refused card's folder"
  card good '.title = "x" * 60' | cards add || fail "a title of 60 characters was refused"
  printf '{"options": []}' | refused 'no options' update good
  printf '{"key": "other"}' | refused 'keeps its key' update good
  assert_equals 2 "$(cards show good | jq '.options | length')" "the options after a refused update"
  printf '{' > "$MAIN/state/nexus-cards/torn.json"
  assert_equals '1 the card torn cannot be used: it is not readable JSON' \
    "$(column '"\(.needs | length) \(.homes[0].notes[0])"')" "a broken card's file"
  pass "a card without background, with no or two picks, a long title or a field that is wrong is refused, and a broken file is named"
}

test_a_hold_and_its_card() {
  fresh
  row "$MAIN" Queued chat-call 'AB-12: Leave the chat out (kind: captain) (hold: Leave it out?) (hold-kind: captain)'
  row "$MAIN" Queued tone-call 'Pick the tone (kind: captain) (hold: Which?) (hold-kind: captain)'
  card chat '.hold = "chat-call"' | cards add || fail "a card for a hold was refused"
  card old '.hold = "gone-call"' | cards add || fail "a second card was refused"
  assert_equals '1 Pick the tone' "$(column '"\(.parked.count) \(.parked.items[0].name)"')" "a held question with a card is not parked too"
  local out status=0
  out=$(cards check) || status=$?
  assert_equals 1 "$status" "the exit status with something to tidy"
  assert_equals $'nexus: the hold tone-call has no card (aged)\nnexus: the card old stands for the hold gone-call, which is closed' "$out" "what check says"
  assert_contains "$(cards close chat)" 'its hold chat-call is still open' "closing a card whose hold is open"
  assert_contains "$(cat "$MAIN/data/backlog.md")" 'chat-call - AB-12: Leave the chat out (kind: captain) (hold: Leave it out?)' "the hold after its card closed"
  assert_contains "$(cards close old)" 'its hold gone-call is closed too' "closing a card whose hold is closed"
  fresh
  assert_equals '' "$(cards check)" "a tidy home"
  pass "closing a card leaves its hold alone and says so, and check names holds without a card and cards whose hold is closed"
}

test_what_is_next() {
  fresh
  row "$MAIN" Queued free 'AB-7: tidy the report (kind: ship)'
  row "$MAIN" Queued urgent 'Fix the login (kind: ship) (priority: 1)'
  row "$MAIN" Queued after 'Write the guide blocked-by: free blocked-by: archived (kind: ship)'
  row "$MAIN" Queued dated 'Send the letter (kind: ship) (hold: wait) (hold-kind: captain) (hold-until: 2099-01-04)'
  row "$MAIN" Queued passed 'Read the log (kind: ship) (hold: wait) (hold-kind: external) (hold-until: 2026-01-03)'
  row "$MAIN" Queued held 'Old idea (kind: ship) (hold: later) (hold-kind: future)'
  row "$MAIN" Queued asked-later 'Ask about the price (kind: captain) (hold: which) (hold-kind: captain) (hold-until: 2099-01-04)'
  cards name urgent 'Login works again' || fail "a name was refused"
  assert_equals 'Login works again:-|Read the log:-|Tidy the report:-|Send the letter:date Jan 4|Write the guide:task Tidy the report' \
    "$(column '[.next[] | "\(.name):\(if .waits_for then "\(.waits_for.on) \(.waits_for.text)" else "-" end)"] | join("|")')" "the queue"
  assert_equals '2 0' "$(cards list --json | jq -r '"\(.parked.count) \(.parked.items | length)"')" "parked ones are counted"
  assert_equals 'Ask about the price|Old idea' "$(column '[.parked.items[].name] | join("|")')" "parked ones on request"
  pass "the queue holds what is free, then what waits for a task or a date, and what is held is only counted"
}

test_who_is_working() {
  fresh
  local id
  for id in busy job paused asks answered gone parked failed; do row "$MAIN" 'In flight' "$id" "Do $id (kind: ship)"; done
  task "$MAIN" busy busy 'paused [at=1]: waiting for an answer'
  task "$MAIN" job idle 'paused [wait=job] [at=1]: my tests'
  task "$MAIN" paused idle 'paused [at=1]: the other team'
  task "$MAIN" asks idle 'needs-decision [key=a] [at=1]: which one'
  task "$MAIN" answered idle $'paused [wait=job] [at=1]: my tests\nresolved [at=2]: they ended'
  task "$MAIN" gone idle 'working [at=1]: on it'
  task "$MAIN" parked idle 'paused [at=1]: a review'
  task "$MAIN" failed idle 'failed [at=1]: no way'
  row "$MATE" 'In flight' look 'Look into it (kind: scout)'
  task "$MATE" look busy '' kind=scout
  printf '%s\n' busy job paused asks answered failed look | jq -R '{pane_id: ., agent_status: "idle"}' |
    jq -s '{result: {agents: .}}' > "$PANES"
  settles 'Do answered:-|Do asks:answer|Do busy:-|Do job:job|Do paused:paused|Look into it:-' \
    '[.working[] | "\(.name):\(.waits_for.on // "-")"] | join("|")' "who is working"
  assert_equals 'scout 2026-01-01T00:00:00Z' "$(column '.working[-1] | "\(.kind) \(.since)"')" "a scout and its start"
  settles 'Do parked' '[.parked.items[].name] | join("|")' "a pause nobody is at"
  settles 'Do failed: its worker stopped with a failure|Do gone: its worker is gone, and it is not finished' \
    '.homes[0].notes | join("|")' "what is in no column"
  rm "$PANES"
  assert_equals 7 "$(column '[.working[] | select(.home == "nexus")] | length')" "without herdr the records alone decide"
  pass "a worker waiting for its own job is working, one that paused and is gone is parked, and one that failed or is gone is named"
}

test_what_awaits_merge() {
  fresh
  local id n=0
  for id in owner ours mate running failing conflict old none held draft merged fixing; do
    n=$((n + 1))
    row "$MAIN" 'In flight' "$id" "The $id one (kind: ship)"
    task "$MAIN" "$id" idle "done [at=1]: PR https://github.com/example/app/pull/$n" "pr=https://github.com/example/app/pull/$n"
    [ "$id" = none ] || reading "$MAIN" "$id" "$n" '{}'
  done
  echo yolo=on >> "$MAIN/state/ours.meta"
  reading "$MAIN" mate 3 '{"review_decision": "REVIEW_REQUIRED"}'
  reading "$MAIN" running 4 '{"check": {"status": "in_progress", "conclusion": null}}'
  reading "$MAIN" failing 5 '{"check": {"conclusion": "failure"}}'
  reading "$MAIN" conflict 6 '{"mergeable": "conflicting"}'
  reading "$MAIN" old 7 '{"checked_at": "2026-01-02T00:00:00Z"}'
  sed 's/^\(.*The held one.*\) (since/\1 (hold: merge it?) (hold-kind: captain) (since/' "$MAIN/data/backlog.md" > "$TMP_ROOT/backlog"
  mv "$TMP_ROOT/backlog" "$MAIN/data/backlog.md"
  reading "$MAIN" held 9 '{"check": {"status": "in_progress", "conclusion": null}}'
  reading "$MAIN" draft 10 '{"draft": true}'
  echo 'paused [at=2]: PR held as a draft' >> "$MAIN/state/draft.status"
  reading "$MAIN" merged 11 '{"state": "merged"}'
  echo 'working [at=2]: on the review' >> "$MAIN/state/fixing.status"
  assert_equals 'conflict:worker failing:checks held:owner mate:teammate none:- old:- ours:nexus owner:owner running:checks' \
    "$(column '[.merge[] | "\(.task):\(.waits_for.on // "-")"] | join(" ")')" "what each finished pull request waits for"
  assert_equals 'https://github.com/example/app/pull/7 its last saved reading is from 2026-01-02T00:00:00Z|no reading of it is saved yet' \
    "$(column '[(.merge[] | select(.task == "old") | "\(.link) \(.missing)"), (.merge[] | select(.task == "none") | .missing)] | join("|")')" \
    "what is missing where the records do not say"
  assert_equals 'draft:paused fixing:-' "$(column '[.working[] | "\(.task):\(.waits_for.on // "-")"] | join(" ")')" "a draft, and one being worked on again"
  assert_equals '[] []' "$(column '"\(.homes[0].notes) \([.next[], .parked.items[]] | map(.task))"')" "one that is merged and not cleaned up is nowhere"
  pass "a finished pull request awaits merge with what it waits for, and one that is a draft, worked on again or merged does not"
}

test_homes_that_do_not_read_well() {
  fresh
  printf -- '- far - Far (host: box; root: /r; home: /h; scope: far; projects: app; added 2026-01-01)\n' >> "$MAIN/data/secondmates.md"
  printf -- '- lost - Lost (home: %s; scope: lost; projects: app; added 2026-01-01)\n- torn line\n' "$TMP_ROOT/lost" >> "$MAIN/data/secondmates.md"
  rm "$MATE/data/backlog.md"
  assert_equals 'nexus:ok bugs:partly far:unread lost:unread torn:unread' \
    "$(column '[.homes[] | "\(.id):\(.read)"] | join(" ")')" "how each home was read"
  assert_equals 0 "$(column '[.homes[1:][] | select(.why == "")] | length')" "homes with no reason given"
  row "$MAIN" 'In flight' alone 'Under way (kind: ship)'
  row "$MAIN" Queued early 'Started early (kind: ship)'
  row "$MAIN" Done over 'Already over (kind: ship)'
  row "$MAIN" Queued soon 'Some day (kind: ship) (hold: wait) (hold-kind: external) (hold-until: soon)'
  task "$MAIN" early busy ''
  task "$MAIN" over busy ''
  task "$MAIN" stray busy ''
  assert_equals 'Started early|Already over|A task without a name' "$(column '[.working[].name] | join("|")')" "who is working"
  assert_equals 'Already over: the backlog says done, and its worker is still at work|Started early: the backlog says queued, and it has a worker|Under way: the backlog says it is under way, and it has no worker|stray has a worker and no backlog item|the backlog gives soon a hold until soon, which is no date' \
    "$(column '.homes[0].notes | sort | join("|")')" "what the records disagree on"
  assert_equals 0 "$(column '.next | length')" "a task that has a worker is not next"
  card theirs | HOME_DIR=$MATE cards add || fail "a second mate's card was refused"
  touch "$MATE/data/backlog.md"
  chmod 000 "$MATE/data/backlog.md"
  assert_equals 'unread theirs' "$(column '"\(.homes[1].read) \(.needs[0].key)"')" "a home with a backlog that cannot be read, and its card"
  pass "an unread home is named with the reason, and records that contradict each other are said"
}

test_names() {
  fresh
  row "$MAIN" Queued long 'AB-1: Make the monthly spend report open as a file for finance (kind: ship)'
  assert_equals 'Make the monthly spend report open as a…' "$(column '.next[0].name')" "a title cut to a name"
  assert_contains "$(cards check)" 'the name of long has 56 characters' "check on a title that is cut"
  cards name long "$(printf 'x%.0s' {1..41})" 2>/dev/null && fail "a name of 41 characters was taken"
  cards name long 'Report  as a file' || fail "a name was refused"
  assert_equals 'Report as a file' "$(column '.next[0].name')" "a name that was set"
  assert_equals '' "$(cards check)" "check once the name is short"
  cards name long '' || fail "a name could not be taken away"
  assert_equals 'Make the monthly spend report open as a…' "$(column '.next[0].name')" "the title again"
  pass "a task has the name it was given, or its title without the ticket, cut at 40 characters"
}

test_a_closed_window_is_not_work() {
  fresh
  local id
  for id in ready draft; do
    row "$MAIN" 'In flight' "$id" "Do $id (kind: ship)"
    task "$MAIN" "$id" idle $'done [at=1]: it is up\npaused [at=2]: it waits; window closed, it opens again when there is something to do'
    touch "$MAIN/state/$id.review-park"
  done
  echo 'pr=https://github.com/example/app/pull/8' >> "$MAIN/state/ready.meta"
  mkdir -p "$MAIN/config"
  touch "$MAIN/config/nexus-close-finished"
  # No file of panes: herdr does not answer, and the records say it alone.
  assert_equals 'none|Do ready|Do draft' "$(column '[(.working | map(.name) | join(" ") | if . == "" then "none" else . end), .merge[0].name, .parked.items[0].name] | join("|")')" "with both windows closed"
  rm "$MAIN/state/ready.review-park"
  echo 'working [at=3]: window opened again: new comments' >> "$MAIN/state/ready.status"
  echo '{"result": {"agents": [{"pane_id": "ready", "agent_status": "working"}]}}' > "$PANES"
  assert_equals 'Do ready' "$(column '[.working[].name] | join("|")')" "with one open again"
  pass "a worker whose window was closed is not counted as working until it is open again, also when herdr does not answer"
}

test_changes_at_once_all_count() {
  fresh
  local n pids=() pid
  for n in 1 2 3 4 5 6; do
    card "card-$n" | cards add &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do wait "$pid" || fail "one of the changes failed"; done
  assert_equals 6 "$(cards list --json | jq '.needs | length')" "the open cards"
  pass "changes made at once all count"
}

test_a_card_lives_and_goes
test_what_a_card_must_have
test_a_hold_and_its_card
test_what_is_next
test_who_is_working
test_what_awaits_merge
test_homes_that_do_not_read_well
test_names
test_a_closed_window_is_not_work
test_changes_at_once_all_count
