#!/usr/bin/env bash
# nexus/tests/status.test.sh - nexus status: every line of the report
# online and offline, homes on another commit, no remote, a home cloned from
# the Nexus repository, malformed provenance records, a run that changes nothing, and the sync's real report.
#
# Run from the repository root: bash nexus/tests/status.test.sh
#
# Every case builds a disposable world in a temporary folder: a bare
# repository standing in for the original Firstmate repository, a code root
# cloned from it that holds Nexus's two provenance records, a home folder
# with data/ and state/, and second-mate homes cloned from the code root. The
# code root's remotes origin (the original) and nexus (the Nexus
# repository) carry invented https addresses, so nothing can be fetched, and
# GIT_ALLOW_PROTOCOL=file refuses any transport but local files. gh is
# replaced by a stand-in that logs every request and answers from files in
# the case's folder, so nothing here talks to GitHub. The script runs from
# this repository with FM_ROOT_OVERRIDE and FM_HOME pointing at the world,
# under the bash that runs this file.
#
# Labels: "automated" when every assertion rests on real git and the script's
# own local reads; "simulated" when it rests on the stand-in's answers for
# GitHub. Prints one "ok" or "not ok" line per case and exits non-zero when
# any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
SCRIPT=$ROOT/nexus/bin/nexus-status.sh
LAUNCHER=$ROOT/nexus/bin/nexus

# Nothing from the shell that started the suite may point a case at a real home.
unset FM_HOME FM_ROOT FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE \
  FM_PROJECTS_OVERRIDE FM_TASK_ID FM_TASK_INBOX FM_BACKEND HERDR_ENV HERDR_PANE_ID \
  HERDR_SOCKET_PATH HERDR_SESSION TMUX TMUX_PANE
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO GH_ENTERPRISE_TOKEN

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-status-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

export HOME=$TMP_ROOT/user
mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0
export GIT_CONFIG_GLOBAL=$TMP_ROOT/gitconfig
git config --file "$GIT_CONFIG_GLOBAL" user.name nexus-test
git config --file "$GIT_CONFIG_GLOBAL" user.email nexus-test@example.invalid
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main
git config --file "$GIT_CONFIG_GLOBAL" advice.detachedHead false

# Terminal-session tools are stubs, so nothing here can reach a live session.
FAKEBIN=$TMP_ROOT/fakebin
mkdir -p "$FAKEBIN"
for tool in tmux herdr zellij; do
  printf '#!/bin/sh\nexit 1\n' >"$FAKEBIN/$tool"
  chmod +x "$FAKEBIN/$tool"
done

# --- the GitHub stand-in -------------------------------------------------------

cat >"$FAKEBIN/gh" <<'GH'
#!/usr/bin/env bash
# Stand-in for gh: logs each request in $FAKE_GH_DIR/calls as
# "<method> <path>[?<fields>]" and answers from files in that folder. A file
# "down" makes every request fail the way gh does with no network. An answer
# file is missing: GitHub's 404. A file <answer>.fail: the request fails with
# that file's text as gh's error.
set -u
dir=${FAKE_GH_DIR:?}
[ "${1:-}" = api ] || { echo "fake gh: only api is served" >&2; exit 2; }
shift
method='' path='' fields='' host=''
while [ "$#" -gt 0 ]; do
  case $1 in
    --method) method=$2; shift 2 ;;
    --hostname) host=$2; shift 2 ;;
    -H) shift 2 ;;
    -f) fields="$fields&$2"; shift 2 ;;
    -*) echo "fake gh: unexpected option $1" >&2; exit 2 ;;
    *) path=$1; shift ;;
  esac
done
# gh's own default: GET without fields, POST with them.
if [ -z "$method" ]; then
  if [ -n "$fields" ]; then method=POST; else method=GET; fi
fi
printf '%s %s%s%s\n' "$method" "${host:+$host:}" "$path" "${fields:+?${fields#&}}" >>"$dir/calls"
if [ -e "$dir/down" ]; then
  printf 'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com\n' >&2
  exit 1
fi
answer() {  # <file>
  if [ -e "$dir/$1.fail" ]; then
    echo '{"message": "refused by the test"}'
    cat "$dir/$1.fail" >&2
    exit 1
  fi
  if [ ! -f "$dir/$1" ]; then
    echo '{"message": "Not Found", "status": "404"}'
    echo "gh: Not Found (HTTP 404)" >&2
    exit 1
  fi
  cat "$dir/$1"
}
case $path in
  repos/*/pulls)
    head=$(printf '%s\n' "${fields#&}" | tr '&' '\n' | sed -n 's/^head=//p')
    jq --arg h "$head" '[.[] | select(.head.label == $h)]' "$dir/prs.json"
    ;;
  repos/*/compare/*) answer compare.json ;;
  repos/*/actions/workflows/*/runs) wf=${path%/runs}; answer "runs-${wf##*/}.json" ;;
  repos/*/actions/workflows/*) answer "workflow-${path##*/}.json" ;;
  repos/*/actions/variables/*) answer "variable-${path##*/}.json" ;;
  repos/*/contents/*) answer "contents-${path##*/}" ;;
  *) echo "fake gh: unexpected request $path" >&2; exit 1 ;;
esac
GH
chmod +x "$FAKEBIN/gh"
export PATH=$FAKEBIN:$PATH

# --- assertions ------------------------------------------------------------------

FAILURES=0
CASE_ERRORS=''

expect() {  # <what> <command>...: one assertion of the current case
  "${@:2}" || CASE_ERRORS="$CASE_ERRORS; $1"
}

finish() {  # <label> <case name>
  if [ -z "$CASE_ERRORS" ]; then
    printf 'ok - %s [%s]\n' "$2" "$1"
  else
    printf 'not ok - %s [%s]:%s\n' "$2" "$1" "${CASE_ERRORS#;}"
    printf '%s\n' "$OUT" | sed 's/^/#   /'
    FAILURES=$((FAILURES + 1))
  fi
  CASE_ERRORS=''
}

line() {  # <label>: the value of that line of the last run's output
  printf '%s\n' "$OUT" | awk -v p="$1: " 'index($0, p) == 1 { print substr($0, length(p) + 1); exit }'
}
has() { case $1 in *"$2"*) return 0 ;; esac; return 1; }
lacks() { ! has "$1" "$2"; }
starts() { case $1 in "$2"*) return 0 ;; esac; return 1; }
equal() { [ "$1" = "$2" ]; }
status_is() { [ "$RC" -eq "$1" ]; }
calls() { cat "$W/gh/calls"; }
n_calls() { wc -l <"$W/gh/calls" | tr -d ' '; }
only_gets() { ! grep -qv '^GET ' "$W/gh/calls"; }
all_on_nexus() { ! grep -qv '^GET repos/example/nexus/' "$W/gh/calls"; }
count_lines_with() { printf '%s\n' "$OUT" | grep -cF -- "$1"; }

# run [<arg>...]: the script on the current world; output in OUT, stderr in
# ERR, exit status in RC.
run() {
  RC=0
  OUT=$(FM_ROOT_OVERRIDE=$W/root FM_HOME=$W/home FAKE_GH_DIR=$W/gh TMPDIR=$W/tmp \
    "$BASH" "$SCRIPT" "$@" 2>"$W/stderr") || RC=$?
  ERR=$(cat "$W/stderr")
}

# --- worlds ------------------------------------------------------------------------

commit_all() {  # <repo> <message>
  git -C "$1" add -A
  git -C "$1" commit -qm "$2"
}

hash_of() {  # <character>: a 40-character hash made of it
  printf "$1%.0s" $(seq 1 40)
}

pstack_record() {  # [<jq filter applied to the record>]
  jq -n --arg reviewed "$(hash_of 1)" --arg tree "$(hash_of 2)" '{
    format: 1,
    repository: "https://github.com/example/plugins",
    directory: "pstack",
    license: {path: "LICENSE", blob: "'"$(hash_of 3)"'", copyright: "Copyright (c) 2026 Example Author",
              notice: "THIRD_PARTY_NOTICES.md"},
    last_reviewed: {commit: $reviewed, committed_at: "2026-12-01T10:00:00Z"},
    last_integrated: null,
    last_detected: {commit: $reviewed, tree: $tree},
    selected: {skills: ["tdd"], principles: []},
    excluded: {skills: [], principles: []},
    adapted_behaviors: [],
    files: []}' | jq "${1:-.}"
}

# new_world <name>: builds the world under $TMP_ROOT/<name> and sets W:
#   original.git  the original's stand-in, two commits past what Nexus holds
#   root          the code root: the original plus one Nexus commit; origin
#                 has fetched the original's two newer commits, nexus has
#                 fetched the Nexus repository's main (the same commit)
#   home          FM_HOME, with data/ and state/
new_world() {
  W=$TMP_ROOT/$1
  mkdir -p "$W/gh" "$W/tmp" "$W/home/data" "$W/home/state"
  : >"$W/gh/calls"
  echo '[]' >"$W/gh/prs.json"
  git init -q --bare "$W/original.git"
  git -C "$W/original.git" symbolic-ref HEAD refs/heads/main
  git clone -q "$W/original.git" "$W/seed" 2>/dev/null
  printf 'upstream\n' >"$W/seed/README.md"
  commit_all "$W/seed" "upstream c1"
  git -C "$W/seed" push -q origin main

  git clone -q "$W/original.git" "$W/root" 2>/dev/null
  mkdir -p "$W/root/nexus/provenance"
  jq -n '{schema: 1, original: {repository: "github.com/example/firstmate", branch: "main"},
          nexus: {repository: "github.com/example/nexus", branch: "main"}}' \
    >"$W/root/nexus/provenance/firstmate.json"
  pstack_record >"$W/root/nexus/provenance/pstack.json"
  commit_all "$W/root" "nexus c1"

  printf 'more\n' >>"$W/seed/README.md"
  commit_all "$W/seed" "upstream c2"
  printf 'more\n' >>"$W/seed/README.md"
  commit_all "$W/seed" "upstream c3"
  git -C "$W/seed" push -q origin main
  git -C "$W/root" fetch -q origin

  git init -q --bare "$W/nexus.git"
  git -C "$W/root" remote add nexus "$W/nexus.git"
  git -C "$W/root" push -q nexus main
  git -C "$W/root" fetch -q nexus
  git -C "$W/root" remote set-url origin https://github.com/example/firstmate.git
  git -C "$W/root" remote set-url nexus https://github.com/example/nexus.git

  PRIMARY=$(git -C "$W/root" rev-parse main)
  UPSTREAM_TIP=$(git -C "$W/root" rev-parse origin/main)
  MERGE_BASE=$(git -C "$W/root" merge-base main origin/main)
  REPORTED=$(git -C "$W/root" rev-parse origin/main~1)
}

add_mate() {  # <id> <commit-ish>: a home cloned from the code root at that commit, registered
  git clone -q "$W/root" "$W/$1" 2>/dev/null
  git -C "$W/$1" checkout -q --detach "$2"
  printf -- '- %s - Test mate (home: %s; scope: test work; projects: none; added 2026-12-22)\n' \
    "$1" "$W/$1" >>"$W/home/data/secondmates.md"
}

worker() {  # <id> <meta lines>...: a task record in the home's state folder
  local id=$1
  shift
  printf '%s\n' "$@" >"$W/home/state/$id.meta"
}

# --- GitHub answers ------------------------------------------------------------------

when() {  # <hours ago>: that moment as GitHub writes it
  jq -nr --argjson h "$1" 'now - $h * 3600 | floor | todate'
}

a_run() {  # <id> <status> <conclusion or null> <event> <hours ago>
  jq -n --argjson id "$1" --arg s "$2" --arg c "$3" --arg e "$4" --arg t "$(when "$5")" \
    '{id: $id, status: $s, conclusion: (if $c == "null" then null else $c end), event: $e,
      created_at: $t, run_started_at: $t, html_url: "https://github.com/example/nexus/actions/runs/\($id)"}'
}

runs() {  # <workflow file> <run>...: the runs GitHub lists for it, newest first
  local file=$1
  shift
  if [ "$#" -eq 0 ]; then
    echo '{"total_count": 0, "workflow_runs": []}' >"$W/gh/runs-$file.json"
  else
    printf '%s\n' "$@" | jq -s '{total_count: length, workflow_runs: .}' >"$W/gh/runs-$file.json"
  fi
}

workflow_state() {  # <workflow file> <state>
  jq -n --arg f "$1" --arg s "$2" '{id: 1, path: ".github/workflows/\($f)", state: $s}' >"$W/gh/workflow-$1.json"
}

variable() {  # <value>: the repository variable NEXUS_SYNC
  jq -n --arg v "$1" '{name: "NEXUS_SYNC", value: $v}' >"$W/gh/variable-NEXUS_SYNC.json"
}

open_pr() {  # <number> <head label> <head commit> <body file>
  jq --argjson n "$1" --arg label "$2" --arg sha "$3" --rawfile body "$4" \
    '. + [{number: $n, state: "open", html_url: "https://github.com/example/nexus/pull/\($n)",
           base: {ref: "main"}, head: {label: $label, sha: $sha}, body: $body}]' \
    "$W/gh/prs.json" >"$W/gh/prs.next" && mv "$W/gh/prs.next" "$W/gh/prs.json"
}

firstmate_report() {  # <upstream commit> <merge text> <points text>: a body in the format nexus/docs/sync.md states
  printf '<!-- nexus-sync firstmate %s -->\n## Firstmate upstream changes\n\n' "$1"
  # shellcheck disable=SC2016 # The backticks are Markdown, as in the sync report.
  printf 'Upstream `github.com/example/firstmate` branch `main` is at `%s`.\n\n' "${1:0:12}"
  printf -- '- Merge: %s\n- Integration points: %s\n- Verdict: **not ready**: see below.\n' "$2" "$3"
}

inventory() {  # the proposal's change inventory, in nexus-sync's format
  jq -n --arg from "$(hash_of 1)" --arg to "$(hash_of 4)" --arg tree "$(hash_of 5)" '{
    format: 1, repository: "https://github.com/example/plugins", directory: "pstack",
    from: {commit: $from, tree: "'"$(hash_of 2)"'"}, to: {commit: $to, tree: $tree},
    license: "unchanged",
    skills: [
      {name: "new-skill", kind: "skill", change: "added", previous_name: null, status: "new", class: null},
      {name: "tdd", kind: "skill", change: "changed", previous_name: null, status: "adopted", class: null}],
    adopted_files: [
      {path: "skills/tdd/SKILL.md", change: "changed", new_path: null, blob: "'"$(hash_of 6)"'",
       local: ["nexus/quality/standard.md"]}],
    dependencies: [],
    other_files: [{path: "docs/notes.md", change: "added", previous_path: null}]}'
}

# github_online: answers for a world where both upstreams have pending work.
github_online() {
  jq -n --arg mb "$MERGE_BASE" --arg tip "$PRIMARY" \
    '{status: "diverged", ahead_by: 2, behind_by: 1, merge_base_commit: {sha: $mb}, base_commit: {sha: $tip},
      commits: [], files: []}' >"$W/gh/compare.json"
  firstmate_report "$REPORTED" "2 conflicting files." "1 of 2 at risk; see below." \
    >"$W/gh/firstmate.body"
  open_pr 1 "example:main" "$UPSTREAM_TIP" "$W/gh/firstmate.body"
  printf '<!-- nexus-sync pstack %s -->\n## pstack changes to review\n' "$(hash_of 4)" >"$W/gh/pstack.body"
  open_pr 2 "example:sync/pstack" "$(hash_of 7)" "$W/gh/pstack.body"
  inventory >"$W/gh/contents-pstack-inventory.json"
  variable on
  workflow_state nexus-sync-firstmate.yml active
  workflow_state nexus-sync-pstack.yml active
  runs nexus-sync-firstmate.yml "$(a_run 11 completed success schedule 5)" "$(a_run 10 completed failure schedule 29)"
  runs nexus-sync-pstack.yml "$(a_run 23 completed failure schedule 4)" "$(a_run 22 completed timed_out workflow_dispatch 20)" \
    "$(a_run 21 completed success schedule 28)"
}

# The labels every report carries, in order.
LABELS='nexus revision
nexus repository
firstmate source
firstmate integrated
firstmate detected
firstmate pending
firstmate sync request
firstmate conflicts
firstmate last check
firstmate failed checks
firstmate schedule
pstack source
pstack integrated
pstack reviewed
pstack detected
pstack pending
pstack sync request
pstack conflicts
pstack last check
pstack failed checks
pstack schedule
workers'

labels_in_order() {  # the top-level labels of the last run, up to workers
  [ "$(printf '%s\n' "$OUT" | sed -n '2,$s/^\([a-z][a-z ]*\): .*/\1/p' | sed '/^workers$/q')" = "$LABELS" ]
}

# --- cases ---------------------------------------------------------------------------

# 1. Online: every item of 14 D, read through the stand-in.
new_world online
pstack_record '.last_integrated = {commit: .last_reviewed.commit, committed_at: .last_reviewed.committed_at}' \
  >"$W/root/nexus/provenance/pstack.json"
commit_all "$W/root" "nexus: integrate the reviewed pstack commit"
PRIMARY=$(git -C "$W/root" rev-parse main)
github_online
run
expect "exit 0" status_is 0
expect "nothing on stderr" equal "$ERR" ""
expect "every label, in order" labels_in_order
expect "current Nexus revision" starts "$(line 'nexus revision')" "${PRIMARY:0:12}, main of this home"
expect "Nexus repository from GitHub" equal "$(line 'nexus repository')" \
  "github.com/example/nexus main at ${PRIMARY:0:12}, from GitHub; the same commit as this home"
expect "integrated Firstmate revision" starts "$(line 'firstmate integrated')" \
  "${MERGE_BASE:0:12}, the newest commit of the original's main in Nexus main, from GitHub"
expect "detected Firstmate revision, and where the original is now" equal "$(line 'firstmate detected')" \
  "${REPORTED:0:12}, reported by the last check; the original's main has moved to ${UPSTREAM_TIP:0:12} since"
expect "pending Firstmate updates" equal "$(line 'firstmate pending')" \
  "2 commits of the original's main not in Nexus main, from GitHub"
expect "the open sync request" starts "$(line 'firstmate sync request')" "https://github.com/example/nexus/pull/1, open"
expect "pending Firstmate conflicts" starts "$(line 'firstmate conflicts')" \
  "2 conflicting files, integration points 1 of 2 at risk (report at upstream"
expect "last successful Firstmate check" starts "$(line 'firstmate last check')" "success, started "
expect "Firstmate check link" has "$(line 'firstmate last check')" "actions/runs/11"
expect "no failed Firstmate check since" equal "$(line 'firstmate failed checks')" "none since the last success"
expect "Firstmate schedule on" starts "$(line 'firstmate schedule')" \
  "on: enabled, NEXUS_SYNC is on, and the newest scheduled run started "
expect "pstack source" equal "$(line 'pstack source')" "https://github.com/example/plugins, directory pstack"
expect "integrated pstack revision" equal "$(line 'pstack integrated')" "111111111111, committed 2026-12-01T10:00:00Z"
expect "reviewed pstack revision" equal "$(line 'pstack reviewed')" "111111111111, committed 2026-12-01T10:00:00Z"
expect "detected pstack revisions, recorded and proposed" equal "$(line 'pstack detected')" \
  "111111111111, directory tree 222222222222, in this home's record; the open proposal detects 444444444444, directory tree 555555555555"
expect "pending pstack updates" starts "$(line 'pstack pending')" \
  "2 skills or principles changed upstream (1 added, 0 removed, 0 renamed, 1 changed, 1 of them new to Nexus), 1 adopted file, 0 dependency files and 1 other file changed, from 111111111111 to 444444444444, in the open proposal"
expect "the open proposal" equal "$(line 'pstack sync request')" \
  "https://github.com/example/nexus/pull/2, open, proposing the change detected at 444444444444"
expect "pending pstack conflicts" equal "$(line 'pstack conflicts')" \
  "1 adopted upstream file changed: skills/tdd/SKILL.md (changed, adapted in nexus/quality/standard.md)"
expect "last pstack check failed, with the last success" has "$(line 'pstack last check')" "failure, started "
expect "last pstack success named" has "$(line 'pstack last check')" "; the last success started "
expect "failed pstack checks" starts "$(line 'pstack failed checks')" "2 since the last success; the newest, failure, started "
expect "pstack schedule on" starts "$(line 'pstack schedule')" "on: enabled, NEXUS_SYNC is on"
expect "summary" equal "$(printf '%s\n' "$OUT" | tail -n 1)" "summary: 0 lines not fully checked, 0 broken, 0 homes on another commit than the primary"
expect "only GET requests" only_gets
expect "every request on the Nexus repository" all_on_nexus
expect "the inventory read at the proposal's head" has "$(calls)" "contents/nexus/provenance/pstack-inventory.json?ref=$(hash_of 7)"
expect "the sync pull request found by its head and base" has "$(calls)" "pulls?state=open&base=main&head=example:main"
finish simulated "online: every line of the report, a detected revision apart from the integrated one, all from GET requests on the Nexus repository"

# 2. Offline: GitHub unreachable. Every local line is read, every GitHub line says why not.
new_world offline
github_online
touch "$W/gh/down"
run
expect "exit 0" status_is 0
expect "every label, in order" labels_in_order
expect "one request, then no more" equal "$(n_calls)" 1
expect "revision" starts "$(line 'nexus revision')" "${PRIMARY:0:12}, main of this home"
expect "Nexus repository as last fetched" starts "$(line 'nexus repository')" \
  "github.com/example/nexus main at ${PRIMARY:0:12} in nexus/main as fetched at "
expect "integrated from this home" starts "$(line 'firstmate integrated')" \
  "${MERGE_BASE:0:12}, the merge base of this home's main and origin/main as fetched at "
expect "integrated says GitHub was not checked" has "$(line 'firstmate integrated')" \
  "GitHub is not checked: GitHub cannot be reached: error connecting to api.github.com"
expect "pending from this home" starts "$(line 'firstmate pending')" "2 commits of origin/main, as fetched at "
expect "detected not checked, with the last fetched tip" equal "$(line 'firstmate detected')" \
  "not checked: GitHub cannot be reached: error connecting to api.github.com; the original's main was at ${UPSTREAM_TIP:0:12} in origin/main as$(line 'firstmate integrated' | sed -n 's/.* as\( fetched at [^;]*\);.*/\1/p')"
for item in "firstmate sync request" "firstmate conflicts" "firstmate last check" "firstmate failed checks" \
  "firstmate schedule" "pstack sync request" "pstack conflicts" "pstack last check" "pstack failed checks" \
  "pstack schedule"; do
  expect "$item not checked" equal "$(line "$item")" "not checked: GitHub cannot be reached: error connecting to api.github.com"
done
expect "pstack record read" equal "$(line 'pstack reviewed')" "111111111111, committed 2026-12-01T10:00:00Z"
expect "pstack pending from the record" equal "$(line 'pstack pending')" \
  "proposals not checked: GitHub cannot be reached: error connecting to api.github.com; reviewed 111111111111 is not recorded as integrated"
expect "summary counts the unchecked lines" starts "$(printf '%s\n' "$OUT" | tail -n 1)" "summary: 16 lines not fully checked, 0 broken"
finish automated "offline: every local line read, every GitHub line not checked with the reason, one request only, exit 0"

# 2b. --offline asks GitHub nothing at all.
new_world asked-nothing
github_online
run --offline
expect "exit 0" status_is 0
expect "no request" equal "$(n_calls)" 0
expect "the reason" equal "$(line 'firstmate schedule')" "not checked: --offline asks GitHub nothing"
expect "local lines still read" starts "$(line 'firstmate pending')" "2 commits of origin/main"
finish automated "--offline makes no GitHub request and still reads every local line"

# 3. No remote at all, as in the development copy.
new_world no-remote
git -C "$W/root" remote remove origin
git -C "$W/root" remote remove nexus
touch "$W/gh/down"
run
expect "exit 0" status_is 0
expect "revision read" starts "$(line 'nexus revision')" "${PRIMARY:0:12}, main of this home"
expect "Nexus repository not checked" equal "$(line 'nexus repository')" \
  "not checked: this repository has no remote, and GitHub cannot be reached: error connecting to api.github.com"
expect "integrated not checked" equal "$(line 'firstmate integrated')" \
  "not checked: this repository has no remote, and GitHub cannot be reached: error connecting to api.github.com"
expect "pending not checked" equal "$(line 'firstmate pending')" \
  "not checked: this repository has no remote, and GitHub cannot be reached: error connecting to api.github.com"
expect "pstack record still read" starts "$(line 'pstack detected')" "111111111111, directory tree 222222222222"
finish automated "no remote and offline: what is local is read, the rest not checked with both reasons, exit 0"

rm -f "$W/gh/down"
github_online
: >"$W/gh/calls"
run
expect "exit 0" status_is 0
expect "integrated from GitHub without any remote" starts "$(line 'firstmate integrated')" "${MERGE_BASE:0:12}, the newest commit"
expect "Nexus repository from GitHub" starts "$(line 'nexus repository')" "github.com/example/nexus main at ${PRIMARY:0:12}, from GitHub"
expect "nothing not checked" starts "$(printf '%s\n' "$OUT" | tail -n 1)" "summary: 0 lines not fully checked, 0 broken"
finish simulated "no remote but GitHub reachable: the addresses come from the provenance record, not from a remote"

# 3a. A home cloned from the Nexus repository: Nexus is found under origin by
# its address, and there is no remote for the original.
new_world cloned
rm -rf "$W/root"
git clone -q "$W/nexus.git" "$W/root" 2>/dev/null
git -C "$W/root" remote set-url origin https://github.com/example/nexus.git
add_mate mate-a main
run --offline
expect "exit 0" status_is 0
expect "nothing on stderr" equal "$ERR" ""
expect "every label, in order" labels_in_order
expect "revision" equal "$(line 'nexus revision')" "${PRIMARY:0:12}, main of this home"
expect "Nexus found under origin" equal "$(line 'nexus repository')" \
  "github.com/example/nexus main at ${PRIMARY:0:12} in origin/main as last fetched; the same commit as this home; GitHub is not checked: --offline asks GitHub nothing"
expect "the original is still named from the record" equal "$(line 'firstmate source')" "github.com/example/firstmate main"
for item in integrated pending; do
  expect "$item not checked, for want of a remote for the original" equal "$(line "firstmate $item")" \
    "not checked: no remote of this repository is github.com/example/firstmate, and --offline asks GitHub nothing"
done
expect "detected not checked" equal "$(line 'firstmate detected')" "not checked: --offline asks GitHub nothing"
expect "homes" equal "$(line homes)" "2 homes, none on another commit than the primary"
expect "nothing broken" has "$(printf '%s\n' "$OUT" | tail -n 1)" ", 0 broken, "
finish automated "a home cloned from the Nexus repository, offline: Nexus is read under origin, and what needs a remote for the original is not checked with that reason"

github_online
run
expect "exit 0" status_is 0
expect "Nexus repository from GitHub" equal "$(line 'nexus repository')" \
  "github.com/example/nexus main at ${PRIMARY:0:12}, from GitHub; the same commit as this home"
expect "integrated from GitHub" starts "$(line 'firstmate integrated')" "${MERGE_BASE:0:12}, the newest commit"
expect "pending from GitHub" equal "$(line 'firstmate pending')" "2 commits of the original's main not in Nexus main, from GitHub"
expect "nothing not checked" starts "$(printf '%s\n' "$OUT" | tail -n 1)" "summary: 0 lines not fully checked, 0 broken"
finish simulated "a home cloned from the Nexus repository, online: every line of the report is read, the original's through the Nexus repository"

# 3b. gh not installed: a PATH holding only the tools the script needs.
NOGH=$TMP_ROOT/nogh-bin
mkdir -p "$NOGH"
for tool in bash env git jq sed awk tr grep head tail mktemp rm cat dirname basename sort wc cut ls mkdir uname readlink date find; do
  target=$(command -v "$tool" 2>/dev/null) && ln -sf "$target" "$NOGH/$tool"
done
RC=0
OUT=$(PATH=$NOGH FM_ROOT_OVERRIDE=$W/root FM_HOME=$W/home TMPDIR=$W/tmp "$BASH" "$SCRIPT" 2>"$W/stderr") || RC=$?
expect "gh is really absent" equal "$(PATH=$NOGH command -v gh || true)" ""
expect "exit 0" status_is 0
expect "the reason" equal "$(line 'pstack schedule')" "not checked: gh is not installed"
expect "local lines still read" starts "$(line 'pstack reviewed')" "111111111111"
finish automated "gh not installed: GitHub lines not checked with that reason, exit 0"

# 4. Homes: one on another commit is flagged, a remote one is not checked.
new_world homes
add_mate mate-a main
add_mate mate-b main~1
printf -- '- %s - Remote mate (host: build-box; root: /srv/fm; home: /srv/fm/mate-c; scope: test work; projects: none; added 2026-12-22)\n' \
  mate-c >>"$W/home/data/secondmates.md"
run --offline
expect "exit 0" status_is 0
expect "the count and the flag" equal "$(line homes)" "4 homes, 1 on another commit than the primary"
expect "primary" starts "$(line '  home primary')" "${PRIMARY:0:12}, main of "
expect "same commit" equal "$(line '  home mate-a')" "${PRIMARY:0:12}, the primary's commit"
expect "other commit flagged" equal "$(line '  home mate-b')" \
  "$(git -C "$W/root" rev-parse --short=12 main~1), differs from the primary's ${PRIMARY:0:12}"
expect "remote home not checked" equal "$(line '  home mate-c')" \
  "not checked: a remote home on build-box, readable only from that host"
expect "summary names the flagged home" has "$(printf '%s\n' "$OUT" | tail -n 1)" "1 home on another commit than the primary"
finish automated "homes: each with its commit, one on another commit flagged, a remote home not checked"

printf -- '- mate-d - Gone mate (home: %s; scope: test work; projects: none; added 2026-12-22)\n' "$W/mate-d" \
  >>"$W/home/data/secondmates.md"
run --offline
expect "exit 1" status_is 1
expect "missing home is broken" equal "$(line '  home mate-d')" "broken: its folder $W/mate-d is missing"
expect "summary counts it" has "$(printf '%s\n' "$OUT" | tail -n 1)" "1 broken"
finish automated "a registered home whose folder is missing is a broken installation: exit 1"

# 5. Malformed provenance records: one clear line each.
new_world bad-firstmate
printf '{"schema": 1, "original": ' >"$W/root/nexus/provenance/firstmate.json"
github_online
run
expect "exit 1" status_is 1
expect "nothing on stderr" equal "$ERR" ""
expect "every label, in order" labels_in_order
# The reason itself is nexus-provenance-lib.sh's; provenance-lib.test.sh pins it.
expect "the one clear line" starts "$(line 'firstmate source')" "broken: nexus/provenance/firstmate.json "
expect "saying why" has "$(line 'firstmate source')" "JSON"
expect "only that line names the record" equal "$(count_lines_with firstmate.json)" 1
expect "dependent lines only say so" equal "$(line 'firstmate pending')" \
  "not checked: the Firstmate provenance record is unusable"
expect "pstack's record still read" equal "$(line 'pstack reviewed')" "111111111111, committed 2026-12-01T10:00:00Z"
expect "no GitHub request without the Nexus address" equal "$(n_calls)" 0
expect "summary" has "$(printf '%s\n' "$OUT" | tail -n 1)" "1 broken"
finish automated "a Firstmate record that is not JSON: one clear line, the rest still read, exit 1"

new_world incomplete-firstmate
jq '.nexus = {repository: "github.com/example/nexus"}' "$W/root/nexus/provenance/firstmate.json" >"$W/record.json"
mv "$W/record.json" "$W/root/nexus/provenance/firstmate.json"
run --offline
expect "exit 1" status_is 1
expect "the one clear line" starts "$(line 'firstmate source')" "broken: nexus/provenance/firstmate.json "
expect "naming the missing field" has "$(line 'firstmate source')" "nexus.branch"
expect "only that line names the record" equal "$(count_lines_with firstmate.json)" 1
finish automated "a Firstmate record without Nexus's branch: one clear line naming the missing fields, exit 1"

new_world bad-pstack
pstack_record '.last_detected.tree = "not-a-hash"' >"$W/root/nexus/provenance/pstack.json"
github_online
run
expect "exit 1" status_is 1
expect "nothing on stderr" equal "$ERR" ""
expect "the one clear line" starts "$(line 'pstack source')" "broken: nexus/provenance/pstack.json "
expect "naming the field" has "$(line 'pstack source')" "last_detected.tree"
expect "only that line names the record" equal "$(count_lines_with pstack.json)" 1
expect "dependent lines only say so" equal "$(line 'pstack reviewed')" "not checked: the pstack provenance record is unusable"
expect "the proposal is still read from GitHub" starts "$(line 'pstack sync request')" "https://github.com/example/nexus/pull/2"
expect "Firstmate lines unaffected" starts "$(line 'firstmate integrated')" "${MERGE_BASE:0:12}"
finish simulated "a pstack record with a bad hash: one clear line naming the field, GitHub lines still read, exit 1"

# A home that makes the daily checks itself: its own record in the place of the
# two workflows, and three more lines.
new_world daily
mkdir -p "$W/home/config"
touch "$W/home/config/nexus-daily-updates"
github_online
run
expect "exit 0" status_is 0
expect "the switch without its check" equal "$(line 'firstmate schedule')" \
  "off: config/nexus-daily-updates is there, but the watcher's check is not: nexus daily-updates on; GitHub's workflow is on as well, and a pull request it opens has its checks held for approval: gh variable delete NEXUS_SYNC --repo example/nexus"
expect "nothing checked yet" equal "$(line 'firstmate last check')" "none: this home has not checked it yet"
expect "the workflows are not asked about" equal "$(grep -c actions/workflows "$W/gh/calls")" 0
touch "$W/home/state/nexus-daily.check.sh" "$W/home/state/nexus-daily.check-trust"
run --offline
expect "registered, waiting for the first run" equal "$(line 'pstack schedule')" "on: this home checks it at the next round of its watcher"
now=$(date +%s)
jq -n --argjson now "$now" '{schema: 1, parts: {
  firstmate: {at: ($now - 60), again: 86400, state: "news", key: "k", text: "the update is ready", since: ($now - 60)},
  pstack: {at: ($now - 200000), again: 3600, state: "error", key: "", text: "cannot fetch it", since: ($now - 300000)},
  tools: {at: $now, again: 86400, state: "quiet", key: "", text: "gh-axi 1.0.0 | tasks-axi 2.0.0", since: $now},
  plugins: {at: $now, again: 1800, state: "waiting", key: "", text: "soon", since: $now}}}' >"$W/home/state/.nexus-daily.json"
echo '{}' >"$W/home/config/watched-tools.json"
printf 'fm-tool-updates-v1\nepoch=1\nreported=herdr update available: installed 1.0.0, published 1.1.0\n' >"$W/home/state/.tool-updates"
at() { jq -rn --argjson t "$1" '$t | todate'; }
run --offline
expect "what the last check found, in the notification's words" equal "$(line 'firstmate last check')" \
  "needs attention, by this home at $(at $((now - 60))): the update is ready"
expect "no failure" equal "$(line 'firstmate failed checks')" "none since the last success"
expect "checked each day" equal "$(line 'firstmate schedule')" "on: this home checks it each day, last at $(at $((now - 60)))"
expect "a check that fails" equal "$(line 'pstack last check')" "not checked, by this home at $(at $((now - 200000))): cannot fetch it"
expect "since when" equal "$(line 'pstack failed checks')" "every check since $(at $((now - 300000)))"
expect "none for two days" starts "$(line 'pstack schedule')" "late: this home checked it last at $(at $((now - 200000)))"
expect "the axi tools" equal "$(line 'axi tools')" "nothing to do, by this home at $(at "$now"): gh-axi 1.0.0 | tasks-axi 2.0.0"
expect "the plugins" starts "$(line plugins)" "waiting, by this home at "
expect "the watched tools" equal "$(line 'watched tools')" "herdr update available: installed 1.0.0, published 1.1.0"
expect "the three lines follow pstack's" equal "$(printf '%s\n' "$OUT" | sed -n '/^pstack schedule: /,/^workers: /s/^\([a-z ]*\): .*/\1/p' | tr '\n' ',')" \
  "pstack schedule,axi tools,plugins,watched tools,workers,"
echo 'not json' >"$W/home/state/.nexus-daily.json"
run --offline
expect "a damaged record reads as none" equal "$(line 'axi tools')" "none: this home has not checked it yet"
rm "$W/home/config/nexus-daily-updates"
run --offline
expect "without the switch, every label and no more" labels_in_order
finish "automated, simulated GitHub" "a home with the daily updates on: its own checks in the place of the workflows, the axi tools, the plugins and the watched tools"

# 6. A run changes nothing: refs, HEAD, settings, every file, and its own scratch folder.
snapshot() {
  local d
  for d in "$W/root" "$W/mate-a"; do
    echo "== ${d##*/}"
    git -C "$d" for-each-ref
    git -C "$d" rev-parse HEAD
    git -C "$d" config --local --list
    GIT_OPTIONAL_LOCKS=0 git -C "$d" status --porcelain=v1 --untracked-files=all --ignored
  done
  (
    cd "$W" &&
      find root home mate-a -path '*/.git/index' -prune -o -type f -print | LC_ALL=C sort |
      while IFS= read -r f; do printf '%s %s\n' "$(git hash-object --no-filters -- "$f")" "$f"; done
  )
}
new_world unchanged
add_mate mate-a main
worker task-a kind=ship harness=claude model=opus effort=xhigh
github_online
before=$(snapshot)
touch "$W/marker"
sleep 1
run
online_rc=$RC
online_calls=$(n_calls)
run --offline
offline_rc=$RC
touch "$W/gh/down"
run
expect "the runs succeeded" equal "$online_rc:$offline_rc:$RC" "0:0:0"
expect "the online run asked GitHub" [ "$online_calls" -gt 0 ]
expect "no file written or touched" equal "$(find "$W/root" "$W/home" "$W/mate-a" -newer "$W/marker" -print)" ""
expect "refs, HEAD, settings and contents unchanged" equal "$(snapshot)" "$before"
expect "its scratch folder removed" equal "$(ls -A "$W/tmp")" ""
finish simulated "a run online, with --offline and with GitHub unreachable changes no ref, setting or file and leaves no scratch folder"

# 7. Schedules: each state GitHub can report.
new_world schedules
github_online
schedule_case() {  # <expected start of the firstmate schedule line> <what>
  : >"$W/gh/calls"
  run
  expect "$2" starts "$(line 'firstmate schedule')" "$1"
  expect "$2: exit 0" status_is 0
}
workflow_state nexus-sync-firstmate.yml disabled_inactivity
schedule_case "off: GitHub disabled it after 60 days without activity in the repository: gh workflow enable nexus-sync-firstmate.yml --repo example/nexus" "disabled for inactivity"
workflow_state nexus-sync-firstmate.yml disabled_fork
schedule_case "off: disabled, as GitHub does for the scheduled workflows of a new fork" "disabled in a fork"
workflow_state nexus-sync-firstmate.yml disabled_manually
schedule_case "off: disabled by hand: gh workflow enable" "disabled by hand"
rm "$W/gh/workflow-nexus-sync-firstmate.yml.json"
schedule_case "off: example/nexus has no workflow nexus-sync-firstmate.yml" "no such workflow"
expect "no such workflow: its runs not checked" equal "$(line 'firstmate last check')" \
  "not checked: example/nexus has no workflow nexus-sync-firstmate.yml"
workflow_state nexus-sync-firstmate.yml active
rm "$W/gh/variable-NEXUS_SYNC.json"
schedule_case "off: the workflow is enabled, but the repository variable NEXUS_SYNC is not on, so every run is skipped" "variable unset"
echo "gh: Resource not accessible by integration (HTTP 403)" >"$W/gh/variable-NEXUS_SYNC.json.fail"
runs nexus-sync-firstmate.yml "$(a_run 12 completed skipped schedule 2)" "$(a_run 11 completed success schedule 26)"
schedule_case "off: the workflow is enabled, but the repository variable NEXUS_SYNC is not on" "variable unreadable, newest run skipped"
expect "the unread variable is named" has "$(line 'firstmate schedule')" "(the variable itself is not checked: GitHub answered Resource not accessible by integration (HTTP 403))"
rm "$W/gh/variable-NEXUS_SYNC.json.fail"
variable on
runs nexus-sync-firstmate.yml "$(a_run 11 completed success schedule 60)"
schedule_case "late: enabled and NEXUS_SYNC is on, but the newest scheduled run started " "late"
for value in ON On; do
  variable "$value"
  schedule_case "late: enabled and NEXUS_SYNC is on, but the newest scheduled run started " \
    "the variable $value counts as on, as the workflows' comparison does"
done
variable onn
schedule_case "off: the workflow is enabled, but the repository variable NEXUS_SYNC is not on" "another value is off"
variable on
runs nexus-sync-firstmate.yml
schedule_case "on: enabled and NEXUS_SYNC is on; no scheduled run yet" "never ran"
expect "never ran: last check" equal "$(line 'firstmate last check')" "none: the workflow has not run yet"
finish simulated "schedules: enabled, disabled for inactivity, in a fork, by hand, missing, switched off, late, on in any letter case, and never run"

# 8. Runs: failed attempts counted from the last success, skipped runs ignored.
new_world runs
github_online
runs nexus-sync-pstack.yml "$(a_run 34 in_progress null schedule 1)" "$(a_run 33 completed failure schedule 3)" \
  "$(a_run 32 completed skipped schedule 4)" "$(a_run 31 completed startup_failure schedule 27)" \
  "$(a_run 30 completed cancelled workflow_dispatch 28)" "$(a_run 29 completed success schedule 50)"
run
expect "last check ended in failure, with the last success and the run under way" starts "$(line 'pstack last check')" "failure, started "
expect "the run under way" has "$(line 'pstack last check')" "; a run is in_progress since "
expect "two failures since the last success" starts "$(line 'pstack failed checks')" "2 since the last success; the newest, failure, started "
expect "the newest failure's link" has "$(line 'pstack failed checks')" "actions/runs/33"
runs nexus-sync-pstack.yml "$(a_run 41 completed failure schedule 3)" "$(a_run 40 completed timed_out schedule 27)"
run
expect "no success at all" starts "$(line 'pstack last check')" "failure, started "
expect "no success at all: named" has "$(line 'pstack last check')" "; no success in the last 2 finished runs"
expect "failures without a success" starts "$(line 'pstack failed checks')" "2 in the last 2 finished runs, none of them a success"
runs nexus-sync-pstack.yml "$(a_run 51 completed skipped schedule 3)" "$(a_run 50 completed skipped schedule 27)"
run
expect "only skipped runs" equal "$(line 'pstack last check')" "none: every finished run was skipped"
expect "only skipped runs: no failures" equal "$(line 'pstack failed checks')" "none: no check has finished yet"
finish simulated "failed checks counted since the last success; skipped runs are not checks; a run under way is named"

# 9. Sync requests: a clean report, none open, two open, a body without a report.
new_world requests
github_online
firstmate_report "$UPSTREAM_TIP" "clean." "2 of 2 kept in the merged result." >"$W/gh/firstmate.body"
echo '[]' >"$W/gh/prs.json"
open_pr 1 "example:main" "$UPSTREAM_TIP" "$W/gh/firstmate.body"
run
expect "clean report" equal "$(line 'firstmate conflicts')" \
  "none: merge clean, integration points 2 of 2 kept in the merged result (report at upstream ${UPSTREAM_TIP:0:12})"
expect "report at the original's head" equal "$(line 'firstmate detected')" \
  "${UPSTREAM_TIP:0:12}, reported by the last check and still the head of the original's main"
expect "no proposal" equal "$(line 'pstack sync request')" "none open"
expect "no proposal: nothing proposed" equal "$(line 'pstack conflicts')" "none: no change proposed"
echo '[]' >"$W/gh/prs.json"
jq '.ahead_by = 0 | .merge_base_commit.sha = $tip' --arg tip "$UPSTREAM_TIP" "$W/gh/compare.json" >"$W/gh/compare.next"
mv "$W/gh/compare.next" "$W/gh/compare.json"
run
expect "nothing new" equal "$(line 'firstmate detected')" \
  "nothing new reported: no sync pull request is open, and Nexus main holds the original's main"
expect "nothing pending" equal "$(line 'firstmate pending')" "none: Nexus main holds every commit of the original's main, from GitHub"
expect "no request open" equal "$(line 'firstmate sync request')" "none open"
expect "no conflicts" equal "$(line 'firstmate conflicts')" "none: no sync pull request is open"
open_pr 3 "example:main" "$UPSTREAM_TIP" "$W/gh/firstmate.body"
open_pr 4 "example:main" "$UPSTREAM_TIP" "$W/gh/firstmate.body"
run
expect "two open" equal "$(line 'firstmate sync request')" \
  "2 open, where the sync check keeps one: https://github.com/example/nexus/pull/3, https://github.com/example/nexus/pull/4"
expect "two open: exit 0" status_is 0
echo 'A pull request someone opened by hand.' >"$W/gh/hand.body"
echo '[]' >"$W/gh/prs.json"
open_pr 5 "example:main" "$UPSTREAM_TIP" "$W/gh/hand.body"
run
expect "no report in the body" equal "$(line 'firstmate conflicts')" "not checked: the sync pull request carries no nexus-sync report"
finish simulated "sync requests: a clean report, none open, two open, and a body that is not a report"

# 10. Workers: each task record with the model recorded for it.
new_world workers
worker task-b kind=scout harness=codex model=default effort=xhigh
worker task-a kind=ship harness=claude model=opus effort=xhigh
worker mate-x kind=secondmate harness=claude model= effort=high
worker old-task kind=ship harness=claude
run --offline
expect "exit 0" status_is 0
expect "count" equal "$(line workers)" "4 live, from the task records in this home's state folder"
expect "listed in name order" equal "$(printf '%s\n' "$OUT" | sed -n 's/^  worker \([^:]*\):.*/\1/p' | tr '\n' ' ')" \
  "mate-x old-task task-a task-b "
expect "ship with its model" equal "$(line '  worker task-a')" "ship, claude, model opus, effort xhigh"
expect "harness default" equal "$(line '  worker task-b')" "scout, codex, model default, effort xhigh"
expect "empty model is the harness default" equal "$(line '  worker mate-x')" "secondmate, claude, model default, effort high"
expect "no model recorded" equal "$(line '  worker old-task')" "ship, claude, model not recorded, effort not recorded"
rm -f "$W/home/state/"*.meta
run --offline
expect "none" equal "$(line workers)" "none live: this home has no task record"
rm -rf "$W/home/state"
run --offline
expect "no state folder" equal "$(line workers)" "none: this home has no state folder"
finish automated "workers: each live task record with its kind, harness, recorded model and effort"

# 11. Usage, help, and the launcher.
new_world usage
RC=0
"$BASH" "$SCRIPT" --help >"$W/help.out" 2>&1 || RC=$?
expect "--help: exit 0" status_is 0
expect "--help: usage" has "$(cat "$W/help.out")" "Usage: nexus-status.sh [--offline]"
run --verbose
expect "unknown argument: exit 2" status_is 2
expect "unknown argument: named" has "$ERR" "unknown argument '--verbose'"
RC=0
OUT=$(FM_ROOT_OVERRIDE=$W/root FM_HOME=$W/home TMPDIR=$W/tmp "$LAUNCHER" status --offline 2>&1) || RC=$?
expect "nexus status: exit 0" status_is 0
expect "nexus status: the report" starts "$(line 'nexus revision')" "${PRIMARY:0:12}"
expect "nexus --help lists it" grep -q -E '^ *status +read-only report of how Nexus stands against its two upstreams' <<<"$("$LAUNCHER" --help)"
finish automated "help, usage errors, and the launcher's nexus status"

# 12. The sync's real report: nexus/docs/sync.md states its Merge and
# Integration points lines, and the status command must read them as the real
# nexus/bin/nexus-sync.sh writes them. The script runs in a clone of this
# world's code root, holding it and the libraries it loads, against the
# original's stand-in, and leaves its report in NEXUS_SYNC_REPORT; its
# stand-in for GitHub is down, so it stops right after. That report is then
# the body of the sync pull request the status command reads.
real_report() {  # <name> <integration points: none, kept or conflicted>: prints the report's file
  local c=$W/sync-$1
  git clone -q "$W/root" "$c" 2>/dev/null
  mkdir -p "$c/nexus/bin" "$c/nexus/integration-points" "$c/bin" "$W/sync-gh"
  cp "$ROOT/nexus/bin/nexus-sync.sh" "$ROOT/nexus/bin/nexus-provenance-lib.sh" "$c/nexus/bin/"
  cp "$ROOT/bin/fm-role-lib.sh" "$c/bin/"
  touch "$W/sync-gh/down"
  case $2 in
    kept | conflicted)
      printf 'README.md\tupstream\tKeeps the first line\tnexus/tests/status.test.sh\n' \
        >"$c/nexus/integration-points/IP1"
      ;;
  esac
  [ "$2" != conflicted ] || printf 'nexus\n' >>"$c/README.md"
  commit_all "$c" "nexus: $1"
  NEXUS_SYNC_REPORT=$W/$1.report FAKE_GH_DIR=$W/sync-gh TMPDIR=$W/tmp GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0="url.file://$W/original.git.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/example/firstmate.git \
    "$BASH" "$c/nexus/bin/nexus-sync.sh" firstmate >/dev/null 2>&1
  printf '%s\n' "$W/$1.report"
}
new_world real-report
github_online
for points in none kept conflicted; do
  report=$(real_report "$points" "$points")
  echo '[]' >"$W/gh/prs.json"
  open_pr 1 "example:main" "$UPSTREAM_TIP" "$report"
  run
  case $points in
    none) want="none: merge clean, no integration points recorded" ;;
    kept) want="none: merge clean, integration points 1 of 1 kept in the merged result" ;;
    conflicted) want="1 conflicting file, integration points 1 of 1 at risk" ;;
  esac
  expect "$points: the sync wrote its report" test -s "$report"
  expect "$points: read from the real report" equal "$(line 'firstmate conflicts')" \
    "$want (report at upstream ${UPSTREAM_TIP:0:12})"
done
finish "simulated GitHub, the real sync script" \
  "the sync's real report, with no integration point, one kept and one at risk in a conflict, read as the status command reads it"

# 13. Machines: how many the private layer's list names, and the command that
# reads them. The line counts the list and contacts nothing: ssh is a guard
# stub here, and any use of it fails the case.
cat >"$FAKEBIN/ssh" <<GUARD
#!/bin/sh
echo "ssh \$*" >>"$TMP_ROOT/contacted"
exit 97
GUARD
chmod +x "$FAKEBIN/ssh"
before_summary() { printf '%s\n' "$OUT" | tail -n 2 | sed -n '1p'; }
new_world machines
run --offline
expect "no private layer: exit 0" status_is 0
expect "no private layer: the line, last before the summary" equal "$(before_summary)" \
  "machines: none listed, this home has no private layer; \`nexus fleet status\` reads the machines a list names"
mkdir -p "$W/home/config" "$W/private"
printf '%s\n' "$W/private" >"$W/home/config/nexus-private"
run --offline
expect "no list: exit 0" status_is 0
expect "no list: the line" equal "$(line machines)" \
  "none listed, $W/private/machines does not exist; \`nexus fleet status\` reads the machines a list names"
printf '# the machines of this fixture\n\n' >"$W/private/machines"
run --offline
expect "a list naming no machine: the line" equal "$(line machines)" \
  "none listed, $W/private/machines names no machine; \`nexus fleet status\` reads the machines a list names"
printf 'desk-1 local /srv/nexus\n' >>"$W/private/machines"
run --offline
expect "one machine: the line" equal "$(line machines)" \
  "1 machine listed in $W/private/machines; \`nexus fleet status\` reads them, this report contacts none"
printf 'lap-a ssh:lap-a /srv/nexus # the laptop\n' >>"$W/private/machines"
github_online
run
expect "two machines: exit 0" status_is 0
expect "two machines: the line, last before the summary" equal "$(before_summary)" \
  "machines: 2 machines listed in $W/private/machines; \`nexus fleet status\` reads them, this report contacts none"
expect "two machines: the line is neither unchecked nor broken" equal "$(printf '%s\n' "$OUT" | tail -n 1)" \
  "summary: 0 lines not fully checked, 0 broken, 0 homes on another commit than the primary"
expect "two machines: GitHub is still only read, on the Nexus repository" all_on_nexus
printf 'mini-b mini-b /srv/nexus\n' >>"$W/private/machines"
run --offline
expect "a malformed line: exit 1" status_is 1
expect "a malformed line: one broken line naming it" equal "$(line machines)" \
  "broken: $W/private/machines line 5: mini-b is reached by neither 'local' nor 'ssh:<alias>'"
expect "a malformed line: counted as broken" has "$(printf '%s\n' "$OUT" | tail -n 1)" ", 1 broken, "
printf '%s\n' "$W/gone" >"$W/home/config/nexus-private"
run --offline
expect "an unusable pointer: exit 1" status_is 1
expect "an unusable pointer: broken, naming the pointer" starts "$(line machines)" "broken: $W/home/config/nexus-private names $W/gone, which "
expect "no run contacted a machine" test ! -e "$TMP_ROOT/contacted"
finish automated "machines: none, one and two listed, a malformed list and an unusable pointer, each in one line before the summary, and nothing contacted"

[ "$FAILURES" -eq 0 ]
