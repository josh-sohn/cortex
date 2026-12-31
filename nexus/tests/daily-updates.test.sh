#!/usr/bin/env bash
# nexus/tests/daily-updates.test.sh - nexus daily-updates: the switch, when a part is due, what is said once, and what is never held up.
#
# Run from the repository root: bash nexus/tests/daily-updates.test.sh
#
# Every case has a temporary home and a temporary code root that holds this
# checkout's scripts, with the sync and the axi updater replaced by stand-ins
# that answer from files; their own tests are sync.test.sh and
# axi-update.test.sh. One case runs the real sync against repositories in the
# temporary folder. gh is a stand-in that answers with pull requests and
# workflow runs from files, and date one that answers with the case's clock.
# The registration of the watcher check is upstream's own. Nothing here reaches
# GitHub, a registry, a watcher or a real home.
#
# Labels: "automated" when a case rests on the script and real files alone,
# "simulated" when it rests on a stand-in's answers.
# Prints one "ok" or "not ok" line per case and exits non-zero on any failure.
# shellcheck disable=SC2016 # The backticks are the report's, and the inner shells expand their own names.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
unset FM_HOME FM_ROOT FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_TASK_ID CLAUDE_CONFIG_DIR
unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-daily-updates-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT
export HOME=$TMP_ROOT/user GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0
mkdir -p "$HOME"

STAND=$TMP_ROOT/stand
mkdir -p "$STAND"
cat >"$STAND/gh" <<'GH'
#!/usr/bin/env bash
# Stand-in for gh, reads only: pull requests from pulls-<owner>-<branch>.json
# and workflow runs from runs.json, both in $W. A file gh-down: no answer.
set -u
printf '%s\n' "$*" >>"$W/gh-calls"
[ ! -e "$W/gh-down" ] || { echo "error connecting to api.github.com" >&2; exit 1; }
head='' path=''
while [ "$#" -gt 0 ]; do
  case $1 in
    api) shift ;;
    --method) [ "$2" = GET ] || exit 2; shift 2 ;;
    -f) case $2 in head=*) head=${2#head=} ;; esac; shift 2 ;;
    *) path=$1; shift ;;
  esac
done
case $path in
  repos/example/nexus/pulls) cat "$W/pulls-$(printf '%s' "$head" | tr ':/' '--').json" 2>/dev/null || echo '[]' ;;
  repos/example/nexus/actions/runs) cat "$W/runs.json" ;;
  *) echo "gh stand-in: unexpected $path" >&2; exit 2 ;;
esac
GH
cat >"$STAND/date" <<'DATE'
#!/bin/sh
[ "$*" = +%s ] && [ -s "$W/now" ] && exec cat "$W/now"
exec /bin/date "$@"
DATE
printf '#!/bin/sh\nexit 1\n' >"$STAND/npm"
# The stand-ins for the two scripts a run calls: each answers from
# $W/<name>.out, .err and .status, and waits while $W/hold exists.
cat >"$STAND/part" <<'PART'
#!/usr/bin/env bash
name=${0##*/nexus-}
name=${name%.sh}
[ "$name" != sync ] || name=sync-$1
printf '%s\n' "$name $*" >>"$W/part-calls"
i=0
while [ -e "$W/hold" ] && [ "$i" -lt 600 ]; do sleep 0.05; i=$((i + 1)); done
cat "$W/$name.out" 2>/dev/null
cat "$W/$name.err" >&2 2>/dev/null
exit "$(cat "$W/$name.status" 2>/dev/null || echo 0)"
PART
mkdir "$TMP_ROOT/no-start"
printf '#!/bin/sh\nexit 0\n' >"$TMP_ROOT/no-start/nohup"
chmod +x "$STAND"/* "$TMP_ROOT/no-start/nohup"

# The code root: this checkout's scripts, the two parts replaced.
CODE=$TMP_ROOT/code
mkdir -p "$CODE/nexus/bin" "$CODE/nexus/provenance"
ln -s "$ROOT/bin" "$CODE/bin"
for f in nexus-daily-updates.sh nexus-daily-updates-lib.sh nexus-provenance-lib.sh; do cp "$ROOT/nexus/bin/$f" "$CODE/nexus/bin/$f"; done
cp "$STAND/part" "$CODE/nexus/bin/nexus-sync.sh"
cp "$STAND/part" "$CODE/nexus/bin/nexus-axi-update.sh"
jq -n '{schema: 1, original: {repository: "github.com/example-up/firstmate", branch: "main"},
  nexus: {repository: "github.com/example/nexus", branch: "main"}}' >"$CODE/nexus/provenance/firstmate.json"
SCRIPT=$CODE/nexus/bin/nexus-daily-updates.sh
PATH=$STAND:$PATH

T0=1800000000
A=$(printf 'a%.0s' $(seq 40)) B=$(printf 'b%.0s' $(seq 40))
URL=https://github.com/example/nexus/pull/9

clock() { echo "$((T0 + $1))" >"$W/now"; }  # <seconds after the start of the case>

# world <name> [off]: a home with the daily updates on unless told otherwise,
# where nothing is new.
world() {
  export W=$TMP_ROOT/$1
  mkdir -p "$W/home/config" "$W/home/state" "$W/home/data"
  export FM_HOME=$W/home
  : >"$W/gh-calls"
  : >"$W/part-calls"
  echo '{"workflow_runs": []}' >"$W/runs.json"
  echo 'gh-axi: current: 1.0.0' >"$W/axi-update.out"
  clock 0
  [ "${2:-}" = off ] || touch "$FM_HOME/config/nexus-daily-updates"
}

# request <head-label> <head commit> <report's commit> <merge> <points> [<line>...]:
# the open sync pull request with that head, its report cut to what is read.
request() {
  local label=$1 head=$2 key=$3 merge=$4 points=$5
  shift 5
  { printf '<!-- nexus-sync %s %s -->\n- Merge: %s.\n- Integration points: %s\n' \
      "$([ "$label" = example-up:main ] && echo firstmate || echo pstack)" "$key" "$merge" "$points"
    [ $# -eq 0 ] || printf '%s\n' "$@"; } |
    jq -Rs --arg label "$label" --arg head "$head" --arg url "$URL" '[{number: 9, state: "open", html_url: $url,
      head: {label: $label, sha: $head}, base: {ref: "main"}, body: .}]' >"$W/pulls-$(printf '%s' "$label" | tr ':/' '--').json"
}
no_request() { rm -f "$W"/pulls-*.json; }

# runs <workflow>=<conclusion or status>...: GitHub's runs, oldest first, after
# a failed run of each that is older still, but for one that is skipped.
runs() {
  local pair n=10
  for pair in "$@"; do
    n=$((n + 1))
    printf '%s\t%s\t%s\n' "${pair%%=*}" "${pair#*=}" "$n"
  done | jq -Rn '{workflow_runs: ([inputs | split("\t") | . as [$name, $value, $n]
      | {name: $name, path: ".github/workflows/\($name).yml", run_number: ($n | tonumber),
         html_url: "https://github.com/example/nexus/actions/runs/\($n)",
         status: (if $value | IN("in_progress", "queued") then $value else "completed" end),
         conclusion: (if $value | IN("in_progress", "queued") then null else $value end)}]
      | . + map(select(.conclusion != "skipped") | .run_number = 1 | .status = "completed" | .conclusion = "failure"))}' >"$W/runs.json"
}

run() {  # [<arg>...]: a run in the foreground
  STATUS=0
  "$BASH" "$SCRIPT" run "$@" >"$W/run.out" 2>"$W/run.err" </dev/null || STATUS=$?
}
# told: what the watcher's check says now. The run it would start in the
# background is left out here; the cases about a part being due call check.
told() {
  OUT=$(PATH=$TMP_ROOT/no-start:$PATH "$BASH" "$SCRIPT" check 2>&1 </dev/null)
}
check() { "$BASH" "$SCRIPT" check >"$W/check.out" 2>&1 </dev/null; }

FAILURES=0
NOTES=
expect() {  # <what> <command>...
  "${@:2}" || NOTES="$NOTES#   failed: $1"$'\n'
}
finish() {  # <label> <case>
  if [ -z "$NOTES" ]; then
    printf 'ok - %s [%s]\n' "$2" "$1"
  else
    printf 'not ok - %s [%s]\n%s' "$2" "$1" "$NOTES"
    printf '#   said: %s\n' "${OUT:-}"
    sed 's/^/#   run: /' "$W/run.out" "$W/run.err" 2>/dev/null
    FAILURES=$((FAILURES + 1))
  fi
  NOTES=
  OUT=
}
is() { [ "$1" = "$2" ]; }
has() { case $1 in *"$2"*) return 0 ;; esac; return 1; }
silent() { [ -z "$OUT" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
status() { [ "$STATUS" -eq "$1" ]; }
state_of() { jq -r --arg p "$1" '.parts[$p].state' "$FM_HOME/state/.nexus-daily.json"; }
files() { ( cd "$FM_HOME" && find . | LC_ALL=C sort ); }
calls() { grep -c "^$1" "$W/part-calls" || true; }
# until_true <command>...: waits for a detached run, ten seconds at most.
until_true() {
  local i=0
  while [ "$i" -lt 200 ]; do
    "$@" && return 0
    sleep 0.05
    i=$((i + 1))
  done
  return 1
}
idle() { absent "$FM_HOME/state/.nexus-daily.lock"; }

# --- the switch -------------------------------------------------------------------

world off off
before=$(files)
check
expect "the check says nothing" is "$(cat "$W/check.out")" ''
expect "the check starts nothing" is "$(calls '')" 0
run
expect "a run refuses" status 1
expect "and says how to switch it on" grep -q "nexus daily-updates on" "$W/run.err"
expect "not a file more" is "$(files)" "$before"
expect "GitHub is not asked" is "$(cat "$W/gh-calls")" ''
finish automated "without the switch the check and a run do nothing at all"

world on-off off
before=$(files)
OUT=$("$BASH" "$SCRIPT" on 2>&1)
expect "the switch is there" test -f "$FM_HOME/config/nexus-daily-updates"
expect "the watcher accepts the check" "$BASH" -c '. "$1/bin/fm-pr-lib.sh"; . "$1/bin/fm-check-lib.sh"
  fm_custom_check_registered "$2" nexus-daily' _ "$ROOT" "$FM_HOME/state"
expect "the check names this home and this script" is "$(tail -n 2 "$FM_HOME/state/nexus-daily.check.sh")" \
  "export FM_HOME=$FM_HOME"$'\n'"exec $SCRIPT check"
expect "on again changes nothing" "$BASH" "$SCRIPT" on >/dev/null
run
told
OUT=$("$BASH" "$SCRIPT" off 2>&1)
until_true idle
expect "off leaves the home as it was" is "$(files)" "$before"
expect "off again is no error" "$BASH" "$SCRIPT" off >/dev/null
echo mate >"$FM_HOME/.fm-secondmate-home"
expect "a second mate's home is refused" is "$("$BASH" "$SCRIPT" on >/dev/null 2>&1; echo $?)" 1
expect "and nothing is created there" absent "$FM_HOME/config/nexus-daily-updates"
finish automated "on registers the check the watcher accepts, off leaves the home as it was, and a second mate's home is refused"

# --- when a part is due ------------------------------------------------------------

world held-up
touch "$W/hold"
# The check as the watcher runs it: in its own process group, which is ended
# as soon as the check returns.
set -m
( exec "$BASH" "$SCRIPT" check ) >"$W/check.out" 2>&1 </dev/null &
group=$!
set +m
wait "$group"
kill -KILL -- "-$group" 2>/dev/null
expect "the check returns while the run still works" absent "$FM_HOME/state/.nexus-daily.json"
expect "it says nothing" is "$(cat "$W/check.out")" ''
expect "the run has started" until_true test -s "$W/part-calls"
rm "$W/hold"
finished() { [ "$(jq '.parts | length' "$FM_HOME/state/.nexus-daily.json" 2>/dev/null)" = 4 ] && idle; }
expect "the run outlives the check's process group and finishes" until_true finished
expect "every part was checked" is "$(jq -r '.parts | keys | join(" ")' "$FM_HOME/state/.nexus-daily.json")" "firstmate plugins pstack tools"
finish automated "the check returns at once and the run it starts outlives it"

world due
run
expect "exit 0" status 0
n=$(calls '')
clock 86399
check
until_true idle
expect "not due a second before a day" is "$(calls '')" "$n"
clock 86400
check
more_calls() { [ "$(calls '')" -gt "$n" ]; }
expect "due after a day" until_true more_calls
until_true idle
finish automated "a part is due a day after its last check, whichever session comes then"

world clock
clock 10000000
run
n=$(calls '')
clock 100
run --due
expect "a check from the future counts as due" is "$(calls '')" $((n * 2))
expect "and is replaced by one from now" is "$(jq .parts.tools.at "$FM_HOME/state/.nexus-daily.json")" $((T0 + 100))
run --due
expect "which is not due again" is "$(calls '')" $((n * 2))
finish automated "a clock that jumps ahead and back costs one early check and never stops the checks"

world two-at-once
touch "$W/hold"
"$BASH" "$SCRIPT" run --due >/dev/null 2>&1 </dev/null &
first=$!
expect "the first run has started" until_true test -s "$W/part-calls"
"$BASH" "$SCRIPT" run --due >"$W/second" 2>&1 </dev/null
expect "a second one from the watcher ends silently" is "$?:$(cat "$W/second")" 0:
run
expect "a second one by hand is refused" status 1
expect "with the reason" grep -q "another run is under way" "$W/run.err"
rm "$W/hold"
wait "$first"
expect "each part ran once" is "$(cat "$W/part-calls")" $'sync-firstmate firstmate --fresh\nsync-pstack pstack --fresh\naxi-update '
finish automated "two runs at once: the second does nothing"

world damaged
run
echo '{"parts": ' >"$FM_HOME/state/.nexus-daily.json"
echo 'not json' >"$FM_HOME/state/.nexus-daily-told.json"
n=$(calls '')
run --due
expect "every part is checked again" is "$(calls '')" $((n * 2))
expect "the record is whole again" is "$(state_of firstmate)" quiet
finish automated "a damaged record is read as none"

# --- the original ------------------------------------------------------------------

world ready
request example-up:main "$A" "$A" clean "6 of 6 kept in the merged result."
runs ci=in_progress nexus-ci=success
run
told
expect "nothing is said while the checks run" silent
expect "the part waits" is "$(state_of firstmate)" waiting
runs ci=success nexus-ci=success no-mistakes-required=skipped
clock 1799
run --due
expect "not looked at again before half an hour" is "$(calls sync-firstmate)" 1
clock 1800
run --due
expect "then it is" is "$(calls sync-firstmate)" 2
told
expect "ready is said, with the command that merges exactly this commit" has "$OUT" \
  "Nexus daily updates: firstmate: the original's update is ready: $URL merges cleanly, keeps every integration point and its checks are green; merge it from the owner's sign-in with: gh pr merge $URL --merge --admin --match-head-commit $A, then run updatenexus"
told
expect "once" silent
clock 90000
run --due
told
expect "and not again the next day" silent
request example-up:main "$B" "$B" clean "6 of 6 kept in the merged result."
runs ci=queued nexus-ci=queued
run firstmate
told
expect "a newer commit is waited for in silence" silent
runs ci=success nexus-ci=success
run firstmate
told
expect "and said when it is ready" has "$OUT" "--match-head-commit $B"
finish simulated "an update that is clean, whole and green is said once, with its merge command, and never before its checks passed"

world blocked
request example-up:main "$A" "$A" "2 conflicting files" "1 of 6 at risk; see below." \
  '#### `bin/one.sh`' '#### `docs/two.md`' '- IP1 `bin/one.sh`: its file conflicts; resolve it as described above.' \
  '- IP2 `AGENTS.md`: kept in the merged result.'
run
told
expect "what is in the way" has "$OUT" "$URL, merge 2 conflicting files (bin/one.sh, docs/two.md), integration points at risk: IP1; start a worker on nexus/docs/upstream-review.md"
request example-up:main "$B" "$B" "2 conflicting files" "1 of 6 at risk; see below." \
  '#### `bin/one.sh`' '#### `docs/two.md`' '- IP1 `bin/one.sh`: its file conflicts; resolve it as described above.'
run firstmate
told
expect "a newer commit with the same conflict is not said again" silent
request example-up:main "$B" "$B" clean "1 of 6 at risk; see below." \
  '- IP1 `bin/one.sh`: the merged file no longer contains its marker `nexus:IP1`.'
run firstmate
told
expect "another state is" has "$OUT" "merge clean, integration points at risk: IP1"
expect "the checks of a blocked request are not asked for" is "$(grep -c actions/runs "$W/gh-calls")" 0
no_request
run firstmate
told
expect "nothing to say once it is gone" silent
request example-up:main "$A" "$A" clean "1 of 6 at risk; see below." \
  '- IP1 `bin/one.sh`: the merged file no longer contains its marker `nexus:IP1`.'
run firstmate
told
expect "the same state after a quiet one is new again" has "$OUT" "integration points at risk: IP1"
finish simulated "an update with a conflict or an integration point at risk is said once for each thing in the way"

world red
request example-up:main "$A" "$A" clean "6 of 6 kept in the merged result."
runs ci=failure nexus-ci=in_progress
run firstmate
told
expect "a failure waits for the other checks" silent
runs ci=failure nexus-ci=timed_out
run firstmate
told
expect "each failed one is named with its run" has "$OUT" \
  "checks failed on the original's update $URL: ci https://github.com/example/nexus/actions/runs/11, nexus-ci https://github.com/example/nexus/actions/runs/12"
request example-up:main "$B" "$B" clean "6 of 6 kept in the merged result."
run firstmate
told
expect "the same failure on a newer commit is not said again" silent
runs ci=failure nexus-ci=success ci=skipped
run firstmate
told
expect "a skipped run after a failed one, as a label leaves, does not hide it" has "$OUT" "checks failed on the original's update $URL: ci https"
runs ci=action_required nexus-ci=success
run firstmate
told
expect "checks that wait for approval are named" has "$OUT" "wait for approval"
finish simulated "failed checks, and checks that wait for approval, are said once each and only when nothing runs any more"

world never-started
request example-up:main "$A" "$A" clean "6 of 6 kept in the merged result."
runs nexus-ci=success
run firstmate
told
expect "one missing workflow is not green" silent
clock 7199
run firstmate
told
expect "it may take two hours" silent
clock 7200
run firstmate
told
expect "then it is said" has "$OUT" "have not started (.github/workflows/ci.yml)"
request example-up:main "$B" "$A" clean "6 of 6 kept in the merged result."
run firstmate
told
expect "a report older than the request's head decides nothing" is "$(state_of firstmate)" waiting
finish simulated "checks that never start are said after two hours, and a missing one never counts as green"

# --- failures ------------------------------------------------------------------------

world refused
echo 1 >"$W/sync-firstmate.status"
echo 'nexus-sync firstmate: cannot open a pull request on github.com/example/nexus: gh: Validation Failed (HTTP 422): a reason' >"$W/sync-firstmate.err"
run
told
expect "said at once, with GitHub's reason" has "$OUT" "firstmate: the sync failed: cannot open a pull request on github.com/example/nexus: gh: Validation Failed (HTTP 422): a reason"
expect "the other parts were checked" is "$(state_of pstack) $(state_of tools)" "quiet quiet"
run firstmate
told
expect "once" silent
finish simulated "a sync GitHub refuses is said at once, once, and stops no other part"

world offline
request example-up:main "$A" "$A" "1 conflicting file" "6 of 6 kept in the merged result." '#### `bin/one.sh`'
run
told
expect "the conflict is said" has "$OUT" "bin/one.sh"
echo 1 >"$W/sync-firstmate.status"
echo 'nexus-sync firstmate: cannot fetch branch main of github.com/example-up/firstmate: no route' >"$W/sync-firstmate.err"
run firstmate
told
expect "an unreachable repository is not news" silent
expect "and is tried again after an hour" is "$(jq .parts.firstmate.again "$FM_HOME/state/.nexus-daily.json")" 3600
clock 43200
run firstmate
clock 86400
run
told
expect "after a day it is" has "$OUT" "firstmate: not checked since 2027-01-15T08:00:00Z: cannot fetch branch main"
run firstmate
told
expect "once" silent
rm "$W/sync-firstmate.status"
run firstmate
told
expect "the conflict it hid is not said again" silent
touch "$W/gh-down"
run firstmate
told
expect "GitHub out of reach is the same kind of failure" is "$(state_of firstmate):$OUT" error:
finish simulated "what cannot be reached is tried again each hour and said once, after a day"

# --- pstack, the tools and the plugins --------------------------------------------------

world pstack
request example:sync/pstack "$A" "$A" clean none
run
told
expect "said with its address" has "$OUT" "pstack: pstack changed: $URL lists what"
request example:sync/pstack "$B" "$B" clean none
run pstack
told
expect "a further change to the open proposal is not" silent
finish simulated "a pstack proposal is said once while it is open"

world tools
printf 'gh-axi: updated: 1.0.0 -> 1.1.0\ntasks-axi: current: 2.0.0\n' >"$W/axi-update.out"
run tools
told
expect "an update that worked is not said" silent
expect "it is on record" is "$(jq -r .parts.tools.text "$FM_HOME/state/.nexus-daily.json")" "gh-axi 1.0.0 -> 1.1.0 | tasks-axi 2.0.0"
printf 'gh-axi: failed: 1.1.0; 1.2.0 did not start (why), so 1.1.0 is back\ntasks-axi: unchecked: 2.0.0; no answer\n' >"$W/axi-update.out"
echo 1 >"$W/axi-update.status"
run tools
told
expect "one that did not is" has "$OUT" "tools: gh-axi 1.1.0; 1.2.0 did not start (why), so 1.1.0 is back; nexus/docs/daily-updates.md says what to do"
printf 'gh-axi: unchecked: 1.1.0; no answer\n' >"$W/axi-update.out"
echo 3 >"$W/axi-update.status"
run tools
told
expect "a registry that does not answer is not news" is "$(state_of tools):$OUT" error:
finish simulated "an axi update is silent when it worked and said once when it did not"

world plugins
export CLAUDE_CONFIG_DIR=$W/claude
run plugins
expect "no list: nothing installed" is "$(cat "$W/run.out")" "plugins: quiet: none installed from a marketplace"
mkdir -p "$W/claude/plugins" "$W/market/.claude-plugin"
jq -n --arg w "$W/market" '{shop: {installLocation: $w}}' >"$W/claude/plugins/known_marketplaces.json"
jq -n '{version: 2, plugins: {
  "same@shop": [{version: "1.0.0"}], "older@shop": [{version: "1.0.0", scope: "user"}, {version: "1.0.0", scope: "project"}],
  "pinned@shop": [{version: "aaaaaaaaaaaa", gitCommitSha: "aaaaaaaaaaaaaaaa"}],
  "unlisted@shop": [{version: "1.0.0"}], "elsewhere@gone": [{version: "1.0.0"}]}}' >"$W/claude/plugins/installed_plugins.json"
jq -n '{plugins: [{name: "same", version: "1.0.0"}, {name: "older", version: "1.1.0"},
  {name: "pinned", source: {source: "url", sha: "bbbbbbbbbbbbbbbb"}}]}' >"$W/market/.claude-plugin/marketplace.json"
run plugins
told
expect "each older one, once" has "$OUT" "newer Claude Code plugins are listed: older@shop 1.0.0 -> 1.1.0, pinned@shop aaaaaaaaaaaa -> bbbbbbbbbbbb;"
echo '{"version": 3}' >"$W/claude/plugins/installed_plugins.json"
run plugins
told
expect "a format this check does not know is said" has "$OUT" "is not in the format this check reads"
unset CLAUDE_CONFIG_DIR
finish simulated "plugins: a newer version in Claude Code's own list of the marketplace is said, and an unknown format too"

# --- the real sync -----------------------------------------------------------------------

# The report's lines this script reads are the sync's own, so the two cannot
# drift apart unnoticed. The stand-in for GitHub keeps the request the real
# script opens.
world real-sync
gitc() { git -C "$1" -c user.name=Test -c user.email=test@example.invalid "${@:2}"; }
git init -q -b main "$W/up"
mkdir -p "$W/up/bin"
printf 'one\ntwo\nthree\n' >"$W/up/bin/tool.sh"
gitc "$W/up" add -A && gitc "$W/up" commit -qm "upstream: initial"
git clone -q "$W/up" "$W/clone"
mkdir -p "$W/clone/nexus/bin" "$W/clone/nexus/provenance" "$W/clone/nexus/integration-points"
cp "$ROOT/nexus/bin/nexus-sync.sh" "$ROOT/nexus/bin/nexus-daily-updates.sh" "$ROOT/nexus/bin/nexus-daily-updates-lib.sh" \
  "$ROOT/nexus/bin/nexus-provenance-lib.sh" "$W/clone/nexus/bin/"
cp "$CODE/nexus/provenance/firstmate.json" "$W/clone/nexus/provenance/"
cp -R "$ROOT/bin/." "$W/clone/bin/"
printf 'one\ntwo # nexus:IP3\nthree\n' >"$W/clone/bin/tool.sh"
printf 'bin/tool.sh\tnexus:IP3\tThe hook\tnexus/tests/hook.test.sh\n' >"$W/clone/nexus/integration-points/IP3"
gitc "$W/clone" add -A && gitc "$W/clone" commit -qm "nexus: initial"
printf 'one\n2\nthree\n' >"$W/up/bin/tool.sh"
gitc "$W/up" commit -qam "upstream: reword"
tip=$(git -C "$W/up" rev-parse HEAD)
mkdir "$W/bin"
cat >"$W/bin/gh" <<'GH'
#!/usr/bin/env bash
case " $* " in
  *" --method POST "*)
    jq --arg sha "$TIP" --arg url https://github.com/example/nexus/pull/9 '[{number: 9, state: "open", html_url: $url,
      head: {label: .head, sha: $sha}, base: {ref: .base}, body, maintainer_can_modify}]' "${!#}" >"$W/pulls-example-up-main.json"
    jq '.[0]' "$W/pulls-example-up-main.json" ;;
  *) exec "$STAND/gh" "$@" ;;
esac
GH
chmod +x "$W/bin/gh"
(
  export STAND TIP=$tip PATH=$W/bin:$PATH GIT_CONFIG_COUNT=2
  export GIT_CONFIG_KEY_0=url.file://$W/up.insteadOf GIT_CONFIG_VALUE_0=https://github.com/example-up/firstmate.git
  export GIT_CONFIG_KEY_1=url.file://$W/clone.insteadOf GIT_CONFIG_VALUE_1=https://github.com/example/nexus.git
  "$BASH" "$W/clone/nexus/bin/nexus-daily-updates.sh" run firstmate >"$W/run.out" 2>"$W/run.err" </dev/null
)
told
expect "the conflicting file and its integration point are named" has "$OUT" "$URL, merge 1 conflicting file (bin/tool.sh), integration points at risk: IP3;"
expect "the request does not ask to let others edit the original's branch" \
  is "$(jq '.[0].maintainer_can_modify' "$W/pulls-example-up-main.json")" false
finish "automated git, simulated GitHub" "the real sync's own report is read: the conflict and the integration point are named"

world usage
STATUS=0
OUT=$("$BASH" "$SCRIPT" --help) || STATUS=$?
expect "help" has "$OUT" "Usage: nexus-daily-updates.sh on | off"
for args in "" "nonsense" "run nonsense" "on now"; do
  STATUS=0
  # shellcheck disable=SC2086 # Each word is one argument.
  "$BASH" "$SCRIPT" $args >/dev/null 2>&1 || STATUS=$?
  expect "'$args' is a usage error" status 2
done
finish automated "help and usage errors"

[ "$FAILURES" -eq 0 ]
