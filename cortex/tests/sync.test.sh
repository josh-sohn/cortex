#!/usr/bin/env bash
# cortex/tests/sync.test.sh - the upstream sync cases E1 to E14 for
# cortex/bin/cortex-sync.sh, on disposable repositories.
#
# Usage: bash cortex/tests/sync.test.sh
#
# Each case builds its own world in a temporary folder: a bare stand-in for
# the original Firstmate repository, one for the Cortex repository on GitHub,
# one for the pstack parent repository, and a full clone of the Cortex
# stand-in that plays the workflow's checkout and holds the script under test
# with the libraries it loads.
# Git reaches the stand-ins through url.<base>.insteadOf rewrites of the
# addresses the records name; with GIT_ALLOW_PROTOCOL=file, any address left
# unmapped fails instead of reaching the network. gh is replaced by a recorder
# that logs every request and serves pull requests from a JSON file.
#
# Labels follow the work plan. "automated": every assertion is about real git
# behavior on real repositories, or about whether gh was run at all.
# "simulated": the outcome rests on the recorder's stand-in for GitHub, or on
# a failure the test stages (a refused transport, a refusing hook, a refused
# request). Mixed cases say which part is which. Nothing here talks to GitHub
# or to either upstream.
# Prints one "ok" or "not ok" line per case and exits non-zero on any failure.

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SCRIPT=$ROOT/cortex/bin/cortex-sync.sh
TMP=$(mktemp -d "${TMPDIR:-/tmp}/cortex-sync-test.XXXXXX")
trap 'rm -rf "${TMP:?}"' EXIT

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0
export HOME=$TMP/home
unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO GH_ENTERPRISE_TOKEN CORTEX_SYNC_FIRSTMATE_RECORD CORTEX_SYNC_REPORT
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
mkdir -p "$HOME" "$TMP/bin"
PATH=$TMP/bin:$PATH

# --- the GitHub recorder ------------------------------------------------------

cat >"$TMP/bin/gh" <<'GH'
#!/usr/bin/env bash
# Fake gh: records each request in $FAKE_GH_DIR/calls and serves pull requests
# from $FAKE_GH_DIR/prs.json. A file fail-<METHOD> makes requests of that
# method fail, with the file's text as gh's error line when it has one. An
# executable on-<METHOD> runs once, before the next request of that method.
set -u
dir=${FAKE_GH_DIR:?}
while ! mkdir "$dir/lock" 2>/dev/null; do sleep 0.02; done
trap 'rmdir "${dir:?}/lock"' EXIT
[ "${1:-}" = api ] || { echo "fake gh: only api is served" >&2; exit 2; }
shift
method=GET path='' input='' state='' base='' head=''
while [ "$#" -gt 0 ]; do
  case $1 in
    --method) method=$2; shift 2 ;;
    --hostname) echo "hostname $2" >>"$dir/calls"; shift 2 ;;
    --input) input=$2; shift 2 ;;
    -f)
      case $2 in
        state=*) state=${2#state=} ;;
        base=*) base=${2#base=} ;;
        head=*) head=${2#head=} ;;
      esac
      shift 2
      ;;
    -*) echo "fake gh: unexpected option $1" >&2; exit 2 ;;
    *) path=$1; shift ;;
  esac
done
printf '%s %s\n' "$method" "$path" >>"$dir/calls"
if [ -x "$dir/on-$method" ]; then
  "$dir/on-$method" >/dev/null 2>&1
  rm -f "${dir:?}/on-${method:?}"
fi
n_calls=$(wc -l <"$dir/calls" | tr -d ' ')
[ -z "$input" ] || cp "$input" "$dir/request-$n_calls.json"
if [ -e "$dir/fail-$method" ]; then
  echo '{"message":"refused by the test"}'
  if [ -s "$dir/fail-$method" ]; then cat "$dir/fail-$method" >&2
  else echo "gh: Resource not accessible by integration (HTTP 403)" >&2; fi
  exit 1
fi
case "$method $path" in
  "GET repos/"*/pulls)
    jq --arg s "$state" --arg b "$base" --arg h "$head" \
      '[.[] | select(($s == "" or .state == $s) and ($b == "" or .base.ref == $b) and ($h == "" or .head.label == $h))]' \
      "$dir/prs.json"
    ;;
  "POST repos/"*/pulls)
    repo=${path#repos/}
    repo=${repo%/pulls}
    jq --slurpfile req "$input" --arg repo "$repo" '. + [{
        number: (length + 1), state: "open", title: $req[0].title, body: $req[0].body,
        base: {ref: $req[0].base}, head: {label: $req[0].head},
        html_url: "https://github.com/\($repo)/pull/\(length + 1)"}]' "$dir/prs.json" >"$dir/prs.next" &&
      mv "$dir/prs.next" "$dir/prs.json"
    jq '.[-1]' "$dir/prs.json"
    ;;
  "PATCH repos/"*/pulls/*)
    number=${path##*/}
    jq --slurpfile req "$input" --argjson n "$number" \
      'map(if .number == $n then .body = $req[0].body else . end)' "$dir/prs.json" >"$dir/prs.next" &&
      mv "$dir/prs.next" "$dir/prs.json"
    jq --argjson n "$number" '.[] | select(.number == $n)' "$dir/prs.json"
    ;;
  *)
    echo "fake gh: unexpected request $method $path" >&2
    exit 1
    ;;
esac
GH
chmod +x "$TMP/bin/gh"

# --- worlds -------------------------------------------------------------------

gitc() {  # <dir> <git-args...>: git with a fixed test identity
  git -C "$1" -c user.name=Test -c user.email=test@example.invalid -c init.defaultBranch=main "${@:2}"
}

commit_all() {  # <work-dir> <message>: commit everything and push main to its bare origin
  gitc "$1" add -A && gitc "$1" commit -q -m "$2" && gitc "$1" push -q origin HEAD:main
}

map_addresses() {  # [<stand-in to leave unmapped>]: point the recorded addresses at the stand-ins
  local skip=${1:-} i=0 name
  for name in firstmate cortex plugins; do
    [ "$name" = "$skip" ] && continue
    export "GIT_CONFIG_KEY_$i=url.file://$W/$name.git.insteadOf"
    export "GIT_CONFIG_VALUE_$i=https://github.com/example/$name.git"
    i=$((i + 1))
  done
  export GIT_CONFIG_COUNT=$i
}

# world <name>: builds the stand-ins and the checkout under $TMP/<name> and
# sets W to that folder.
world() {
  W=$TMP/$1
  mkdir -p "$W/gh"
  echo '[]' >"$W/gh/prs.json"
  : >"$W/gh/calls"
  map_addresses

  # The original Firstmate repository.
  git init -q --bare -b main "$W/firstmate.git"
  git clone -q "$W/firstmate.git" "$W/up-firstmate" 2>/dev/null
  mkdir -p "$W/up-firstmate/bin" "$W/up-firstmate/docs"
  cp "$ROOT/bin/fm-role-lib.sh" "$W/up-firstmate/bin/fm-role-lib.sh"
  printf '#!/bin/sh\necho start\nrun_tool\necho done\n' >"$W/up-firstmate/bin/tool.sh"
  printf '#!/bin/sh\necho other\n' >"$W/up-firstmate/bin/other.sh"
  printf '# Firstmate\n' >"$W/up-firstmate/README.md"
  printf 'Guide.\n' >"$W/up-firstmate/docs/guide.md"
  commit_all "$W/up-firstmate" "upstream: initial"

  # The pstack parent repository.
  git init -q --bare -b main "$W/plugins.git"
  git -C "$W/plugins.git" config uploadpack.allowFilter true
  git clone -q "$W/plugins.git" "$W/up-plugins" 2>/dev/null
  local p=$W/up-plugins/pstack skill
  for skill in architect tdd interrogate principle-prove-it-works principle-other; do
    mkdir -p "$p/skills/$skill"
    printf '# %s\n\nText of %s.\n' "$skill" "$skill" >"$p/skills/$skill/SKILL.md"
  done
  mkdir -p "$p/skills/poteto-mode/playbooks" "$p/docs" "$W/up-plugins/other-plugin"
  printf '# poteto-mode\n' >"$p/skills/poteto-mode/SKILL.md"
  printf 'Ship it.\n' >"$p/skills/poteto-mode/playbooks/shipping.md"
  printf 'MIT License\n\nCopyright (c) 2026 Example Author\n' >"$p/LICENSE"
  printf '{"name": "pstack", "version": "1.0.0"}\n' >"$p/package.json"
  printf 'Harness notes.\n' >"$p/docs/harness.md"
  printf 'Another plugin.\n' >"$W/up-plugins/other-plugin/README.md"
  commit_all "$W/up-plugins" "plugins: initial"

  # The Cortex repository: the original's history plus Cortex's own commit.
  git init -q --bare -b main "$W/cortex.git"
  git clone -q "$W/firstmate.git" "$W/up-cortex" 2>/dev/null
  gitc "$W/up-cortex" remote set-url origin "$W/cortex.git"
  local c=$W/up-cortex
  mkdir -p "$c/cortex/bin" "$c/cortex/provenance" "$c/cortex/integration-points"
  cp "$SCRIPT" "$c/cortex/bin/cortex-sync.sh"
  cp "$ROOT/cortex/bin/cortex-provenance-lib.sh" "$c/cortex/bin/cortex-provenance-lib.sh"
  printf 'cortex_hook # cortex:IP9\n' >>"$c/bin/tool.sh"
  printf 'bin/tool.sh\tcortex:IP9\tRuns the Cortex hook after the tool\tcortex/tests/hook.test.sh\n' \
    >"$c/cortex/integration-points/IP9"
  printf 'Cortex notices.\n' >"$c/THIRD_PARTY_NOTICES.md"
  jq -n '{schema: 1, original: {repository: "github.com/example/firstmate", branch: "main"},
          cortex: {repository: "github.com/example/cortex", branch: "main"}}' >"$c/cortex/provenance/firstmate.json"
  pstack_record >"$c/cortex/provenance/pstack.json"
  commit_all "$c" "feat(cortex): add Cortex"

  # The workflow's checkout: a full clone of the Cortex repository.
  git clone -q "$W/cortex.git" "$W/clone" 2>/dev/null
}

blob() {  # <path in pstack>: its blob at the pstack stand-in's head
  git -C "$W/up-plugins" rev-parse "HEAD:pstack/$1"
}

# pstack_record: a provenance record for the pstack stand-in at its head.
pstack_record() {
  local plugins=$W/up-plugins head
  head=$(git -C "$plugins" rev-parse HEAD)
  jq -n --arg head "$head" --arg tree "$(git -C "$plugins" rev-parse HEAD:pstack)" \
    --arg date "$(TZ=UTC git -C "$plugins" show -s --format=%cd --date=format-local:%Y-%m-%dT%H:%M:%SZ HEAD)" \
    --arg license "$(blob LICENSE)" --arg architect "$(blob skills/architect/SKILL.md)" \
    --arg shipping "$(blob skills/poteto-mode/playbooks/shipping.md)" \
    --arg prove "$(blob skills/principle-prove-it-works/SKILL.md)" --arg tdd "$(blob skills/tdd/SKILL.md)" '{
      format: 1,
      repository: "https://github.com/example/plugins",
      directory: "pstack",
      license: {path: "LICENSE", blob: $license, copyright: "Copyright (c) 2026 Example Author",
                notice: "THIRD_PARTY_NOTICES.md"},
      last_reviewed: {commit: $head, committed_at: $date},
      last_integrated: null,
      last_detected: {commit: $head, tree: $tree},
      selected: {skills: ["architect", "poteto-mode/playbooks/shipping.md", "tdd"],
                 principles: ["principle-prove-it-works"]},
      excluded: {
        skills: [{name: "interrogate", class: "defer", reason: "A review panel."},
                 {name: "poteto-mode", class: "exclude", reason: "A second orchestrator."}],
        principles: [{name: "principle-other", class: "reuse-existing", reason: "Already covered."}]},
      adapted_behaviors: [
        {id: "evidence", behavior: "Evidence covers a patch.", upstream: ["skills/poteto-mode/playbooks/shipping.md"],
         local: ["cortex/bin/cortex-quality.sh"]},
        {id: "failing-first", behavior: "A failing check first.", upstream: ["skills/tdd/SKILL.md"],
         local: ["cortex/quality/standard.md"]},
        {id: "prove", behavior: "Verify the real thing.", upstream: ["skills/principle-prove-it-works/SKILL.md"],
         local: ["cortex/quality/standard.md"]},
        {id: "two-shapes", behavior: "Sketch two shapes.", upstream: ["skills/architect/SKILL.md"],
         local: ["cortex/quality/high.md"]}],
      files: [
        {path: "skills/architect/SKILL.md", blob: $architect, local: ["cortex/quality/high.md"]},
        {path: "skills/poteto-mode/playbooks/shipping.md", blob: $shipping, local: ["cortex/bin/cortex-quality.sh"]},
        {path: "skills/principle-prove-it-works/SKILL.md", blob: $prove, local: ["cortex/quality/standard.md"]},
        {path: "skills/tdd/SKILL.md", blob: $tdd, local: ["cortex/quality/standard.md"]}]}'
}

# run_sync <subcommand>: runs the clone's copy of the script; leaves its
# output in $W/<subcommand>.out and .err and its exit status in STATUS.
run_sync() {
  FAKE_GH_DIR=$W/gh bash "$W/clone/cortex/bin/cortex-sync.sh" "$1" >"$W/$1.out" 2>"$W/$1.err"
  STATUS=$?
}

refresh_clone() {  # bring the checkout's main to the Cortex repository's main, as a new workflow run would see it
  gitc "$W/clone" fetch -q origin && gitc "$W/clone" merge -q --ff-only origin/main
}

upstream_tip() { git -C "$W/firstmate.git" rev-parse main; }
plugins_tip() { git -C "$W/plugins.git" rev-parse main; }

# state: everything a run could change, as one text: the checkout's refs,
# status, configuration and HEAD, the Cortex repository's refs, and the pull
# requests the recorder holds.
state() {
  git -C "$W/clone" for-each-ref
  git -C "$W/clone" status --porcelain=v1 --untracked-files=all
  git -C "$W/clone" config --local --list
  git -C "$W/clone" rev-parse HEAD
  echo ---
  git -C "$W/cortex.git" for-each-ref
  echo ---
  cat "$W/gh/prs.json"
}

calls_since() {  # <line count>: the requests recorded after that many
  tail -n "+$(($1 + 1))" "$W/gh/calls"
}

n_calls() { wc -l <"$W/gh/calls" | tr -d ' '; }

body_of() {  # <head label>: the body of the open pull request with that head
  jq -r --arg h "$1" '.[] | select(.head.label == $h) | .body' "$W/gh/prs.json"
}

inventory() {  # the inventory on the Cortex repository's sync/pstack branch
  git -C "$W/cortex.git" show sync/pstack:cortex/provenance/pstack-inventory.json
}

# --- cases --------------------------------------------------------------------

failures=0
CASE_OK=1
CASE_NOTES=''

expect() {  # <what> <command...>: one assertion of the current case
  local what=$1
  shift
  if ! "$@"; then
    CASE_OK=0
    CASE_NOTES="$CASE_NOTES#   failed: $what"$'\n'
  fi
}

finish() {  # <label> <case name>
  if [ "$CASE_OK" -eq 1 ]; then
    printf 'ok - %s [%s]\n' "$2" "$1"
  else
    printf 'not ok - %s [%s]\n' "$2" "$1"
    printf '%s' "$CASE_NOTES"
    for f in "$W"/*.out "$W"/*.err; do
      [ -s "$f" ] && sed "s|^|#   ${f##*/}: |" "$f"
    done
    failures=$((failures + 1))
  fi
  CASE_OK=1
  CASE_NOTES=''
}

status_is() { [ "$STATUS" -eq "$1" ]; }
contains() { grep -qF -- "$2" "$1"; }
not_contains() { ! grep -qF -- "$2" "$1"; }
equal() { [ "$1" = "$2" ]; }
empty() { [ -z "$1" ]; }
no_temp_refs() { [ -z "$(git -C "$W/clone" for-each-ref refs/cortex-sync)" ]; }
one_error_line() {  # <subcommand>: stderr is exactly one line naming the subcommand
  [ "$(wc -l <"$W/$1.err" | tr -d ' ')" = 1 ] && grep -q "^cortex-sync $1: " "$W/$1.err"
}
only_reads() {  # <calls text>: every request is a GET
  ! printf '%s\n' "$1" | grep -v -e '^GET ' -e '^$' | grep -q .
}
all_on_cortex() {  # every request recorded so far addresses the Cortex repository
  ! grep -qv ' repos/example/cortex/' "$W/gh/calls"
}
json() { printf '%s' "$1" | jq -e "$2" >/dev/null; }
no_branch() { ! git -C "$W/cortex.git" rev-parse -q --verify "refs/heads/$1" >/dev/null; }
open_prs() { jq length "$W/gh/prs.json"; }

# Upstream changes used by several cases.
firstmate_commits() {  # <n>: n commits upstream that touch nothing Cortex changed
  local i
  for i in $(seq 1 "$1"); do
    printf 'Change %s.\n' "$i" >>"$W/up-firstmate/docs/guide.md"
    commit_all "$W/up-firstmate" "upstream: change $i"
  done
}

firstmate_conflict() {  # upstream rewrites the line Cortex's hook follows, and adds a file Cortex added too
  gitc "$W/up-firstmate" pull -q origin main 2>/dev/null
  printf '#!/bin/sh\necho start\nrun_tool\necho finished\n' >"$W/up-firstmate/bin/tool.sh"
  printf 'Upstream notices.\n' >"$W/up-firstmate/THIRD_PARTY_NOTICES.md"
  commit_all "$W/up-firstmate" "upstream: reword and add notices"
}

pstack_change() {  # <message> <shell snippet run in the pstack stand-in's work copy>
  ( cd "$W/up-plugins" && eval "$2" ) && commit_all "$W/up-plugins" "$1"
}

# E1. No upstream change: both subcommands stop early, ask GitHub nothing and change nothing.
world e1
before=$(state)
run_sync firstmate
expect "firstmate exits 0" status_is 0
expect "firstmate says nothing new" contains "$W/firstmate.out" "firstmate: nothing new"
run_sync pstack
expect "pstack exits 0" status_is 0
expect "pstack says nothing new" contains "$W/pstack.out" "pstack: nothing new"
expect "no GitHub request" equal "$(n_calls)" 0
expect "nothing changed" equal "$(state)" "$before"
expect "no temporary ref left" no_temp_refs
finish automated "E1 no upstream change: both stop early, ask GitHub nothing and change nothing"

# E2. Several upstream commits: one range and one pull request on the Cortex
# repository, even with the checkout's remotes pointing elsewhere.
world e2
firstmate_commits 3
gitc "$W/clone" remote set-url origin "$W/firstmate.git"
gitc "$W/clone" remote add upstream "$W/firstmate.git"
cortex_before=$(git -C "$W/cortex.git" for-each-ref)
run_sync firstmate
tip=$(upstream_tip)
base=$(git -C "$W/clone" merge-base main "$tip")
expect "exits 0" status_is 0
expect "reports three commits as one range" contains "$W/firstmate.out" "3 new upstream commits ${base:0:12}..${tip:0:12}"
expect "one pull request" equal "$(open_prs)" 1
expect "its head is the original's branch and its base Cortex main" \
  json "$(cat "$W/gh/prs.json")" '.[0].head.label == "example:main" and .[0].base.ref == "main"'
expect "every request addresses the Cortex repository" all_on_cortex
expect "the body carries the range" contains <(body_of example:main) "${base:0:12}..${tip:0:12}"
expect "the body is keyed to the upstream commit" contains <(body_of example:main) "<!-- cortex-sync firstmate $tip -->"
expect "nothing pushed" equal "$(git -C "$W/cortex.git" for-each-ref)" "$cortex_before"
expect "no temporary ref left" no_temp_refs
finish simulated "E2 several upstream commits: one range, one pull request on Cortex whatever the remotes say"

# E3. Clean integration: the report says the merge is clean and keeps the
# integration point; the person's merge commit keeps both histories.
world e3
firstmate_commits 2
run_sync firstmate
tip=$(upstream_tip)
expect "exits 0" status_is 0
expect "result line: clean and ready once checks pass" contains "$W/firstmate.out" "merges cleanly, ready once its checks pass"
expect "body: clean merge" contains <(body_of example:main) "- Merge: clean."
expect "body: integration point kept" contains <(body_of example:main) "IP9 \`bin/tool.sh\`: kept in the merged result."
expect "body: ready verdict" contains <(body_of example:main) "**ready to merge once this pull request's checks pass.**"
expect "Cortex main untouched" equal "$(git -C "$W/cortex.git" rev-parse main)" "$(git -C "$W/clone" rev-parse main)"
old_main=$(git -C "$W/clone" rev-parse main)
gitc "$W/up-cortex" pull -q --no-rebase --no-edit "$W/firstmate.git" main 2>/dev/null
gitc "$W/up-cortex" push -q origin HEAD:main
refresh_clone
expect "the merge keeps upstream's commit as an ancestor" git -C "$W/clone" merge-base --is-ancestor "$tip" main
expect "the merge keeps Cortex's previous main as its first parent" \
  equal "$(git -C "$W/clone" rev-parse main^1)" "$old_main"
expect "the merge keeps the hook" contains <(git -C "$W/clone" show main:bin/tool.sh) "cortex:IP9"
finish "automated git, simulated GitHub" "E3 clean integration: reported clean and ready, and a merge commit keeps both histories"

# E4. Conflicting upstream changes: each conflicting file is named with its
# integration point, the behavior at stake and a resolution; main is untouched.
world e4
firstmate_conflict
cortex_before=$(git -C "$W/cortex.git" for-each-ref)
run_sync firstmate
body=$(body_of example:main)
expect "exits 0" status_is 0
expect "result line: two conflicting files, not ready" contains "$W/firstmate.out" "2 conflicting files, not ready"
expect "names the hooked file" contains <(printf '%s' "$body") "#### \`bin/tool.sh\`"
expect "names its integration point" contains <(printf '%s' "$body") "Integration point IP9: the hook marked \`cortex:IP9\`."
expect "names the behavior at stake" contains <(printf '%s' "$body") "Cortex behavior at stake: Runs the Cortex hook after the tool."
expect "recommends keeping the marker" contains <(printf '%s' "$body") "so the merged file contains that marker again. Then run \`bash cortex/tests/hook.test.sh\`."
expect "names the unrecorded conflict" contains <(printf '%s' "$body") "#### \`THIRD_PARTY_NOTICES.md\`"
expect "says both sides added it" contains <(printf '%s' "$body") "Cortex and upstream both added it."
expect "says how to compare the two sides" contains <(printf '%s' "$body") "shows the Cortex side and"
expect "says main is unchanged" contains <(printf '%s' "$body") "Cortex \`main\` is unchanged."
expect "verdict: not ready" contains <(printf '%s' "$body") "**not ready**: the merge conflicts."
expect "nothing pushed, main untouched" equal "$(git -C "$W/cortex.git" for-each-ref)" "$cortex_before"
expect "checkout clean" empty "$(git -C "$W/clone" status --porcelain)"
finish "automated git, simulated GitHub" "E4 conflicting changes: each file, its integration point, the behavior at stake and a resolution; main untouched"

# E5. Renamed pstack skill: the same content at a new path is one rename, with
# its old classification.
world e5
pstack_change "rename interrogate" "git mv pstack/skills/interrogate pstack/skills/interrogate-panel"
run_sync pstack
inv=$(inventory)
expect "exits 0" status_is 0
expect "one renamed skill and nothing added or removed" json "$inv" \
  '.skills == [{name: "interrogate-panel", kind: "skill", change: "renamed", previous_name: "interrogate", status: "excluded", class: "defer"}]'
expect "the proposal body says so" contains <(body_of example:sync/pstack) \
  "- \`interrogate-panel\` (skill; previously excluded, class defer): renamed from \`interrogate\`."
expect "one proposal pull request" equal "$(open_prs)" 1
finish "automated git, simulated GitHub" "E5 renamed pstack skill: one rename with its old classification"

# E6. New pstack skills: a new skill and a new principle are marked new, and
# the changed manifest is a changed dependency.
world e6
pstack_change "add two" '
  mkdir -p pstack/skills/verify-ui pstack/skills/principle-measure-twice
  echo "# verify-ui" >pstack/skills/verify-ui/SKILL.md
  echo "# measure twice" >pstack/skills/principle-measure-twice/SKILL.md
  echo "{\"name\": \"pstack\", \"version\": \"1.1.0\", \"dependencies\": {\"commander\": \"12\"}}" >pstack/package.json'
run_sync pstack
inv=$(inventory)
expect "exits 0" status_is 0
expect "a new principle and a new skill, marked new" json "$inv" \
  '.skills == [{name: "principle-measure-twice", kind: "principle", change: "added", previous_name: null, status: "new", class: null},
               {name: "verify-ui", kind: "skill", change: "added", previous_name: null, status: "new", class: null}]'
expect "package.json is a changed dependency, and only that" json "$inv" \
  '.dependencies == [{path: "package.json", change: "changed"}] and .other_files == []'
expect "the record's last detected fields move to the new commit" json \
  "$(git -C "$W/cortex.git" show sync/pstack:cortex/provenance/pstack.json)" \
  ".last_detected == {commit: \"$(plugins_tip)\", tree: \"$(git -C "$W/plugins.git" rev-parse main:pstack)\"}"
finish automated "E6 new pstack skills: a new skill and a new principle marked new, the manifest a changed dependency"

# E7. Removed pstack skill: an adopted skill removed, and a change inside an
# excluded skill to a file Cortex adopts; each adopted file names its local file.
world e7
pstack_change "remove tdd, edit the shipping playbook" '
  git rm -q -r pstack/skills/tdd
  echo "Ship it carefully." >pstack/skills/poteto-mode/playbooks/shipping.md'
run_sync pstack
inv=$(inventory)
expect "exits 0" status_is 0
expect "tdd removed and marked adopted; poteto-mode changed and marked excluded" json "$inv" \
  '.skills == [{name: "poteto-mode", kind: "skill", change: "changed", previous_name: null, status: "excluded", class: "exclude"},
               {name: "tdd", kind: "skill", change: "removed", previous_name: null, status: "adopted", class: null}]'
expect "the adopted files name the local files they affect" json "$inv" \
  '[.adopted_files[] | [.path, .change, .local]] == [["skills/poteto-mode/playbooks/shipping.md", "changed", ["cortex/bin/cortex-quality.sh"]],
                                                    ["skills/tdd/SKILL.md", "removed", ["cortex/quality/standard.md"]]]'
expect "the commit changes only the record and the inventory" equal \
  "$(git -C "$W/cortex.git" diff --name-only main sync/pstack | tr '\n' ' ')" \
  "cortex/provenance/pstack-inventory.json cortex/provenance/pstack.json "
expect "last reviewed and last integrated are unchanged" equal \
  "$(git -C "$W/cortex.git" show sync/pstack:cortex/provenance/pstack.json | jq -c '[.last_reviewed, .last_integrated]')" \
  "$(git -C "$W/cortex.git" show main:cortex/provenance/pstack.json | jq -c '[.last_reviewed, .last_integrated]')"
expect "Cortex main is untouched" equal "$(git -C "$W/cortex.git" rev-parse main)" "$(git -C "$W/clone" rev-parse main)"
finish automated "E7 removed pstack skill: adopted removal and excluded change, each adopted file with its local file"

# E8. A change in the parent repository outside pstack/ is not a change.
world e8
pstack_change "other plugin" 'echo more >>other-plugin/README.md'
before=$(state)
run_sync pstack
expect "exits 0" status_is 0
expect "nothing new" contains "$W/pstack.out" "pstack: nothing new"
expect "no GitHub request" equal "$(n_calls)" 0
expect "nothing changed or pushed" equal "$(state)" "$before"
finish automated "E8 unrelated change in the parent repository: no change, nothing pushed, nothing asked"

# E9. Both upstreams change at once: two runs side by side give two independent
# results, and a failure of either leaves the other's result whole.
world e9
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync firstmate & run_sync pstack & wait
expect "firstmate succeeded" contains "$W/firstmate.out" "sync pull request https://github.com/example/cortex/pull/"
expect "pstack succeeded" contains "$W/pstack.out" "proposal pull request https://github.com/example/cortex/pull/"
expect "two pull requests, one each" equal "$(jq -c '[.[].head.label] | sort' "$W/gh/prs.json")" '["example:main","example:sync/pstack"]'
finish simulated "E9a both upstreams at once: two side-by-side runs, two independent pull requests"

world e9b
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
map_addresses firstmate
run_sync firstmate
expect "firstmate fails" status_is 1
run_sync pstack
expect "pstack still succeeds" status_is 0
expect "only pstack's pull request" equal "$(jq -c '[.[].head.label]' "$W/gh/prs.json")" '["example:sync/pstack"]'
map_addresses plugins
pstack_change "add another" 'mkdir -p pstack/skills/new-two && echo "# new" >pstack/skills/new-two/SKILL.md'
run_sync pstack
expect "pstack fails" status_is 1
run_sync firstmate
expect "firstmate still succeeds" status_is 0
expect "both pull requests now" equal "$(open_prs)" 2
finish simulated "E9b one upstream failing does not stop the other, either way round"

# E10. Duplicate runs change nothing and open nothing; a later upstream change
# updates the same pull requests.
world e10
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync firstmate
run_sync pstack
before=$(state)
calls=$(n_calls)
run_sync firstmate
expect "second firstmate run: unchanged" contains "$W/firstmate.out" "sync pull request https://github.com/example/cortex/pull/1 unchanged"
run_sync pstack
expect "second pstack run: unchanged" contains "$W/pstack.out" "proposal pull request https://github.com/example/cortex/pull/2 unchanged"
expect "second runs only read" only_reads "$(calls_since "$calls")"
expect "second runs change nothing" equal "$(state)" "$before"
firstmate_commits 1
pstack_change "add another" 'mkdir -p pstack/skills/new-two && echo "# new" >pstack/skills/new-two/SKILL.md'
run_sync firstmate
expect "a new upstream commit updates the same pull request" contains "$W/firstmate.out" "pull/1 updated"
run_sync pstack
expect "a new pstack change updates the same proposal" contains "$W/pstack.out" "pull/2 updated"
expect "still exactly two pull requests" equal "$(open_prs)" 2
expect "the proposal now lists both new skills" json "$(inventory)" '[.skills[].name] == ["new-one", "new-two"]'
expect "the proposal branch grew by one commit" equal "$(git -C "$W/cortex.git" rev-list --count main..sync/pstack)" 2
finish simulated "E10 duplicate runs change nothing and open nothing; a new change updates the same pull requests"

# E11. Network failure: an unreachable upstream, Cortex repository or GitHub
# stops the run with one line and changes nothing.
world e11
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
before=$(state)
map_addresses firstmate
run_sync firstmate
expect "unreachable original: exit 1" status_is 1
expect "unreachable original: one line" one_error_line firstmate
expect "unreachable original: names the fetch" contains "$W/firstmate.err" "cannot fetch branch main of github.com/example/firstmate"
map_addresses plugins
run_sync pstack
expect "unreachable pstack: exit 1" status_is 1
expect "unreachable pstack: one line" one_error_line pstack
map_addresses cortex
run_sync pstack
expect "unreachable Cortex repository: exit 1" status_is 1
expect "unreachable Cortex repository: one line" one_error_line pstack
map_addresses
echo "error connecting to api.github.com" >"$W/gh/fail-GET"
run_sync firstmate
expect "unreachable GitHub: exit 1" status_is 1
expect "unreachable GitHub: one line naming it" contains "$W/firstmate.err" "error connecting to api.github.com"
run_sync pstack
expect "unreachable GitHub before the push: exit 1" status_is 1
expect "nothing changed by any of them" equal "$(state)" "$before"
expect "no temporary ref left" no_temp_refs
finish simulated "E11 network failure: one line, exit 1, nothing changed, for each address"

# E12. Permission failure: a refused request or push stops the run with one
# line and leaves nothing half done.
world e12
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
before=$(state)
: >"$W/gh/fail-POST"
run_sync firstmate
expect "refused pull request: exit 1" status_is 1
expect "refused pull request: one line" one_error_line firstmate
expect "refused pull request: names the request and GitHub's answer" contains "$W/firstmate.err" \
  "cannot open a pull request on github.com/example/cortex: gh: Resource not accessible by integration (HTTP 403)"
run_sync pstack
expect "pstack, refused pull request: exit 1" status_is 1
expect "pstack, refused pull request: the pushed branch is put back" contains "$W/pstack.err" "branch sync/pstack is back as it was"
expect "nothing left behind" equal "$(state)" "$before"
rm "${W:?}/gh/fail-POST"
printf '#!/bin/sh\necho "permission denied for this token" >&2\nexit 1\n' >"$W/cortex.git/hooks/pre-receive"
chmod +x "$W/cortex.git/hooks/pre-receive"
run_sync pstack
expect "refused push: exit 1" status_is 1
expect "refused push: one line" one_error_line pstack
expect "refused push: no branch, no pull request" equal "$(state)" "$before"
rm "${W:?}/cortex.git/hooks/pre-receive"
run_sync pstack
expect "with permission back: one proposal" equal "$(jq -c '[.[].head.label]' "$W/gh/prs.json")" '["example:sync/pstack"]'
proposal=$(git -C "$W/cortex.git" rev-parse sync/pstack)
pstack_change "add another" 'mkdir -p pstack/skills/new-two && echo "# new" >pstack/skills/new-two/SKILL.md'
: >"$W/gh/fail-PATCH"
run_sync pstack
expect "refused update: exit 1" status_is 1
expect "refused update: the branch is back at the previous proposal" \
  equal "$(git -C "$W/cortex.git" rev-parse sync/pstack)" "$proposal"
finish simulated "E12 permission failure: refused request or push, one line, nothing half done"

# E13. Failed validation: a clean merge that would lose an integration point
# (upstream renamed the hooked file) is reported as not ready, and nothing is
# merged.
world e13
gitc "$W/up-firstmate" mv bin/tool.sh bin/tool-main.sh
commit_all "$W/up-firstmate" "upstream: rename the tool"
run_sync firstmate
body=$(body_of example:main)
expect "exits 0: a report, not a failure" status_is 0
expect "result line: clean but not ready" contains "$W/firstmate.out" "merges cleanly, not ready"
expect "body: the point's file is gone from the merged result" \
  contains <(printf '%s' "$body") "IP9 \`bin/tool.sh\`: its file is not in the merged result: upstream removed or moved it."
expect "body: points at where the marker went" \
  contains <(printf '%s' "$body") "The marker is now in \`bin/tool-main.sh\`: if the hook still does its work there, point \`cortex/integration-points/IP9\` at that file."
expect "body: not ready" contains <(printf '%s' "$body") "**not ready**: the merge is clean but would not keep every integration point."
expect "nothing merged: no merge request was made" not_contains "$W/gh/calls" "/merge"
expect "Cortex main untouched" equal "$(git -C "$W/cortex.git" rev-parse main)" "$(git -C "$W/clone" rev-parse main)"
finish "automated git, simulated GitHub" "E13 failed validation: a clean merge that loses an integration point is not ready, and nothing is merged"

# E14. After a successful integration, the next run of each is a no-op.
world e14
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync firstmate
run_sync pstack
detected=$(plugins_tip)
gitc "$W/up-cortex" pull -q --no-rebase --no-edit "$W/firstmate.git" main 2>/dev/null
gitc "$W/up-cortex" fetch -q origin sync/pstack
gitc "$W/up-cortex" checkout -q -b review FETCH_HEAD
jq --arg c "$detected" '.last_reviewed.commit = $c | .last_integrated = .last_reviewed' \
  "$W/up-cortex/cortex/provenance/pstack.json" >"$W/record.json" && mv "$W/record.json" "$W/up-cortex/cortex/provenance/pstack.json"
gitc "$W/up-cortex" commit -q -am "chore(cortex): review pstack"
gitc "$W/up-cortex" checkout -q main
gitc "$W/up-cortex" merge -q --no-ff --no-edit review
gitc "$W/up-cortex" push -q origin main
refresh_clone
before=$(state)
calls=$(n_calls)
run_sync firstmate
expect "firstmate: nothing new" contains "$W/firstmate.out" "firstmate: nothing new"
run_sync pstack
expect "pstack: nothing new" contains "$W/pstack.out" "pstack: nothing new"
expect "no GitHub request" empty "$(calls_since "$calls")"
expect "nothing changed" equal "$(state)" "$before"
finish automated "E14 after a successful integration, the next run of each is a no-op"

# Beyond the fourteen: a reviewer's work on the proposal branch is built on,
# never overwritten, even when it lands while a run is under way.
review_commit() {  # <message>: a reviewer's commit on sync/pstack, pushed to the Cortex repository
  gitc "$W/up-cortex" fetch -q origin sync/pstack &&
    gitc "$W/up-cortex" checkout -q -B review FETCH_HEAD &&
    mkdir -p "$W/up-cortex/cortex/quality" &&
    printf 'Adapted text, edited by the reviewer.\n' >"$W/up-cortex/cortex/quality/high.md" &&
    jq '.excluded.skills = (.excluded.skills + [{name: "new-one", class: "defer", reason: "Later."}] | sort_by(.name))' \
      "$W/up-cortex/cortex/provenance/pstack.json" >"$W/record.json" &&
    mv "$W/record.json" "$W/up-cortex/cortex/provenance/pstack.json" &&
    gitc "$W/up-cortex" add -A && gitc "$W/up-cortex" commit -q -m "$1" &&
    gitc "$W/up-cortex" push -q origin review:sync/pstack &&
    gitc "$W/up-cortex" checkout -q main
}

world review
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync pstack
review_commit "chore(cortex): classify new-one"
reviewed=$(git -C "$W/cortex.git" rev-parse sync/pstack)
pstack_change "add another" 'mkdir -p pstack/skills/new-two && echo "# new" >pstack/skills/new-two/SKILL.md'
run_sync pstack
expect "exits 0" status_is 0
expect "the new proposal commit is on top of the reviewer's" \
  equal "$(git -C "$W/cortex.git" rev-parse sync/pstack^)" "$reviewed"
expect "the reviewer's classification is kept and read" json "$(inventory)" \
  '[.skills[] | [.name, .status]] == [["new-one", "excluded"], ["new-two", "new"]]'
expect "the reviewer's adapted text is untouched" equal \
  "$(git -C "$W/cortex.git" show sync/pstack:cortex/quality/high.md)" "Adapted text, edited by the reviewer."
expect "still one proposal" equal "$(open_prs)" 1
finish automated "a reviewer's commits on the proposal branch are built on and kept"

world race
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync pstack
pstack_change "add another" 'mkdir -p pstack/skills/new-two && echo "# new" >pstack/skills/new-two/SKILL.md'
cat >"$W/gh/on-GET" <<EOF
#!/usr/bin/env bash
W='$W'
$(declare -f gitc review_commit)
review_commit "chore(cortex): a review pushed during the run"
EOF
chmod +x "$W/gh/on-GET"
run_sync pstack
raced=$(git -C "$W/cortex.git" rev-parse sync/pstack)
expect "the run stops: exit 1" status_is 1
expect "with one line naming the push" one_error_line pstack
expect "the reviewer's commit is what the branch holds" equal \
  "$(git -C "$W/cortex.git" log -1 --format=%s sync/pstack)" "chore(cortex): a review pushed during the run"
run_sync pstack
expect "the next run builds on it" equal "$(git -C "$W/cortex.git" rev-parse sync/pstack^)" "$raced"
finish simulated "a push to the proposal branch during a run is never overwritten"

# Beyond the fourteen: an integration point whose marker is not in its file is
# reported lost, so a stale record cannot pass as kept.
world lost
printf 'bin/tool.sh\tcortex:IP9-renamed\tRuns the Cortex hook after the tool\n' >"$W/up-cortex/cortex/integration-points/IP9"
commit_all "$W/up-cortex" "chore(cortex): a stale marker"
refresh_clone
firstmate_commits 1
run_sync firstmate
expect "exits 0" status_is 0
expect "not ready" contains "$W/firstmate.out" "merges cleanly, not ready"
expect "the point is lost" contains <(body_of example:main) \
  "IP9 \`bin/tool.sh\`: the merged file no longer contains its marker \`cortex:IP9-renamed\`."
finish "automated git, simulated GitHub" "an integration point whose marker is missing is reported lost, not kept"

# Beyond the fourteen: the record can never point the script at an upstream.
world guard
firstmate_commits 1
jq '.cortex.repository = "https://github.com/Example/Firstmate.git"' "$W/clone/cortex/provenance/firstmate.json" >"$W/bad.json"
before=$(state)
CORTEX_SYNC_FIRSTMATE_RECORD=$W/bad.json run_sync firstmate
expect "refused: exit 1" status_is 1
expect "refused: one line" one_error_line firstmate
# The reason's wording is cortex-provenance-lib.sh's; provenance-lib.test.sh pins it.
expect "refused: names the record" contains "$W/firstmate.err" "$W/bad.json"
expect "refused: names the repository it gives twice" contains "$W/firstmate.err" "github.com/example/firstmate"
expect "nothing asked, nothing changed" equal "$(n_calls):$(state)" "0:$before"
finish automated "a record naming the original as Cortex is refused before anything is fetched or asked"

# Beyond the fourteen: the report file. With CORTEX_SYNC_REPORT set, each
# subcommand writes the report it computed there before any GitHub request or
# push. A refused pull request still leaves the whole report, which is the
# pull request's body once a request is accepted; a run with nothing new
# writes no report; and a report that cannot be written stops the run before
# it asks or pushes anything.
world report
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
tip=$(upstream_tip)
detected=$(plugins_tip)
before=$(state)
: >"$W/gh/fail-POST"
CORTEX_SYNC_REPORT=$W/firstmate-report.md run_sync firstmate
expect "refused pull request: exit 1" status_is 1
expect "refused pull request: one line" one_error_line firstmate
expect "refused pull request: the report is delivered" contains "$W/firstmate-report.md" "<!-- cortex-sync firstmate $tip -->"
expect "refused pull request: the whole report" contains "$W/firstmate-report.md" "explains how to review it."
CORTEX_SYNC_REPORT=$W/pstack-report.md run_sync pstack
expect "pstack, refused pull request: exit 1" status_is 1
expect "pstack, refused pull request: the report is delivered" contains "$W/pstack-report.md" "<!-- cortex-sync pstack $detected -->"
expect "nothing left behind" equal "$(state)" "$before"
rm "${W:?}/gh/fail-POST"
CORTEX_SYNC_REPORT=$W/firstmate-report.md run_sync firstmate
expect "accepted: exit 0" status_is 0
expect "accepted: the report is the pull request's body" equal "$(cat "$W/firstmate-report.md")" "$(body_of example:main)"
CORTEX_SYNC_REPORT=$W/pstack-report.md run_sync pstack
expect "pstack, accepted: exit 0" status_is 0
expect "pstack, accepted: the report is the proposal's body" \
  equal "$(cat "$W/pstack-report.md")" "$(body_of example:sync/pstack)"
finish simulated "a refused pull request still delivers the report to the file CORTEX_SYNC_REPORT names"

world report-none
CORTEX_SYNC_REPORT=$W/report.md run_sync firstmate
expect "firstmate, nothing new: exit 0" status_is 0
CORTEX_SYNC_REPORT=$W/report.md run_sync pstack
expect "pstack, nothing new: exit 0" status_is 0
expect "nothing new: no report written" test ! -e "$W/report.md"
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
before=$(state)
CORTEX_SYNC_REPORT=$W/no-such-folder/report.md run_sync firstmate
expect "unwritable report: exit 1" status_is 1
expect "unwritable report: one line naming it" one_error_line firstmate
expect "unwritable report: says why" contains "$W/firstmate.err" "cannot write the report to $W/no-such-folder/report.md"
CORTEX_SYNC_REPORT=$W/no-such-folder/report.md run_sync pstack
expect "pstack, unwritable report: exit 1" status_is 1
expect "pstack, unwritable report: one line" one_error_line pstack
expect "nothing asked, nothing pushed, nothing changed" equal "$(n_calls):$(state)" "0:$before"
finish automated "no report for nothing new, and a report that cannot be written stops the run first"

world usage
bash "$W/clone/cortex/bin/cortex-sync.sh" >/dev/null 2>&1
expect "no subcommand: exit 2" equal "$?" 2
bash "$W/clone/cortex/bin/cortex-sync.sh" --help >"$W/help.out" 2>&1
expect "--help: exit 0" equal "$?" 0
expect "--help: prints the usage" contains "$W/help.out" "Usage: cortex-sync.sh firstmate"
git clone -q --depth 1 "file://$W/cortex.git" "$W/shallow" 2>/dev/null
FAKE_GH_DIR=$W/gh bash "$W/shallow/cortex/bin/cortex-sync.sh" firstmate >"$W/firstmate.out" 2>"$W/firstmate.err"
STATUS=$?
expect "a shallow clone is refused" status_is 1
expect "with one line" one_error_line firstmate
finish automated "usage errors, help, and a shallow clone refused"

[ "$failures" -eq 0 ]
