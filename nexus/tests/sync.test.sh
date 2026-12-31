#!/usr/bin/env bash
# nexus/tests/sync.test.sh - the upstream sync cases for
# nexus/bin/nexus-sync.sh, on disposable repositories.
#
# Usage: bash nexus/tests/sync.test.sh
#
# Each case builds its own world in a temporary folder: a bare stand-in for
# the original Firstmate repository, one for the Nexus repository on GitHub,
# one for the pstack parent repository, and a full clone of the Nexus
# stand-in that plays the workflow's checkout and holds the script under test
# with the libraries it loads.
# Git reaches the stand-ins through url.<base>.insteadOf rewrites of the
# addresses the records name; with GIT_ALLOW_PROTOCOL=file, any address left
# unmapped fails instead of reaching the network. gh is replaced by a recorder
# that logs every request and serves pull requests from a JSON file.
#
# Each case carries a label. "automated": every assertion is about real git
# behavior on real repositories, or about whether gh was run at all.
# "simulated": the outcome rests on the recorder's stand-in for GitHub, or on
# a failure the test stages (a refused transport, a refusing hook, a refused
# request). Mixed cases say which part is which. Nothing here talks to GitHub
# or to either upstream.
# Prints one "ok" or "not ok" line per case and exits non-zero on any failure.

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SCRIPT=$ROOT/nexus/bin/nexus-sync.sh
TMP=$(mktemp -d "${TMPDIR:-/tmp}/nexus-sync-test.XXXXXX")
trap 'rm -rf "${TMP:?}"' EXIT

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0
export HOME=$TMP/home
unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO GH_ENTERPRISE_TOKEN NEXUS_SYNC_FIRSTMATE_RECORD NEXUS_SYNC_REPORT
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
# A pull request whose head is the original's branch is refused, as GitHub
# refuses it, unless it says that maintainers may not edit that branch.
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
  echo '{"message":"refused by the test","errors":[{"resource":"PullRequest","code":"custom","message":"a reason of its own"},"and another"]}'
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
    if jq -e '.head == "example:main" and .maintainer_can_modify != false' "$input" >/dev/null; then
      echo '{"message":"Validation Failed","errors":[{"resource":"PullRequest","field":"fork_collab","code":"invalid"}],"status":"422"}'
      echo "gh: Validation Failed (HTTP 422)" >&2
      exit 1
    fi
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
  for name in firstmate nexus plugins; do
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

  # The Nexus repository: the original's history plus Nexus's own commit.
  git init -q --bare -b main "$W/nexus.git"
  git clone -q "$W/firstmate.git" "$W/up-nexus" 2>/dev/null
  gitc "$W/up-nexus" remote set-url origin "$W/nexus.git"
  local c=$W/up-nexus
  mkdir -p "$c/nexus/bin" "$c/nexus/provenance" "$c/nexus/integration-points"
  cp "$SCRIPT" "$c/nexus/bin/nexus-sync.sh"
  cp "$ROOT/nexus/bin/nexus-provenance-lib.sh" "$c/nexus/bin/nexus-provenance-lib.sh"
  printf 'nexus_hook # nexus:IP9\n' >>"$c/bin/tool.sh"
  printf 'bin/tool.sh\tnexus:IP9\tRuns the Nexus hook after the tool\tnexus/tests/hook.test.sh\n' \
    >"$c/nexus/integration-points/IP9"
  printf 'Nexus notices.\n' >"$c/THIRD_PARTY_NOTICES.md"
  jq -n '{schema: 1, original: {repository: "github.com/example/firstmate", branch: "main"},
          nexus: {repository: "github.com/example/nexus", branch: "main"}}' >"$c/nexus/provenance/firstmate.json"
  pstack_record >"$c/nexus/provenance/pstack.json"
  commit_all "$c" "feat(nexus): add Nexus"

  # The workflow's checkout: a full clone of the Nexus repository.
  git clone -q "$W/nexus.git" "$W/clone" 2>/dev/null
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
         local: ["nexus/bin/nexus-quality.sh"]},
        {id: "failing-first", behavior: "A failing check first.", upstream: ["skills/tdd/SKILL.md"],
         local: ["nexus/quality/standard.md"]},
        {id: "prove", behavior: "Verify the real thing.", upstream: ["skills/principle-prove-it-works/SKILL.md"],
         local: ["nexus/quality/standard.md"]},
        {id: "two-shapes", behavior: "Sketch two shapes.", upstream: ["skills/architect/SKILL.md"],
         local: ["nexus/quality/high.md"]}],
      files: [
        {path: "skills/architect/SKILL.md", blob: $architect, local: ["nexus/quality/high.md"]},
        {path: "skills/poteto-mode/playbooks/shipping.md", blob: $shipping, local: ["nexus/bin/nexus-quality.sh"]},
        {path: "skills/principle-prove-it-works/SKILL.md", blob: $prove, local: ["nexus/quality/standard.md"]},
        {path: "skills/tdd/SKILL.md", blob: $tdd, local: ["nexus/quality/standard.md"]}]}'
}

# run_sync <subcommand> [--fresh] [--report]: runs the clone's copy of the script; leaves its
# output in $W/<subcommand>.out and .err and its exit status in STATUS.
run_sync() {
  FAKE_GH_DIR=$W/gh bash "$W/clone/nexus/bin/nexus-sync.sh" "$@" >"$W/$1.out" 2>"$W/$1.err"
  STATUS=$?
}

refresh_clone() {  # bring the checkout's main to the Nexus repository's main, as a new workflow run would see it
  gitc "$W/clone" fetch -q origin && gitc "$W/clone" merge -q --ff-only origin/main
}

upstream_tip() { git -C "$W/firstmate.git" rev-parse main; }
plugins_tip() { git -C "$W/plugins.git" rev-parse main; }

# state: everything a run could change, as one text: the checkout's refs,
# status, configuration and HEAD, the Nexus repository's refs, and the pull
# requests the recorder holds.
state() {
  git -C "$W/clone" for-each-ref
  git -C "$W/clone" status --porcelain=v1 --untracked-files=all
  git -C "$W/clone" config --local --list
  git -C "$W/clone" rev-parse HEAD
  echo ---
  git -C "$W/nexus.git" for-each-ref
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

inventory() {  # the inventory on the Nexus repository's sync/pstack branch
  git -C "$W/nexus.git" show sync/pstack:nexus/provenance/pstack-inventory.json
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
no_temp_refs() { [ -z "$(git -C "$W/clone" for-each-ref refs/nexus-sync)" ]; }
one_error_line() {  # <subcommand>: stderr is exactly one line naming the subcommand
  [ "$(wc -l <"$W/$1.err" | tr -d ' ')" = 1 ] && grep -q "^nexus-sync $1: " "$W/$1.err"
}
only_reads() {  # <calls text>: every request is a GET
  ! printf '%s\n' "$1" | grep -v -e '^GET ' -e '^$' | grep -q .
}
all_on_nexus() {  # every request recorded so far addresses the Nexus repository
  ! grep -qv ' repos/example/nexus/' "$W/gh/calls"
}
json() { printf '%s' "$1" | jq -e "$2" >/dev/null; }
no_branch() { ! git -C "$W/nexus.git" rev-parse -q --verify "refs/heads/$1" >/dev/null; }
open_prs() { jq length "$W/gh/prs.json"; }

# Upstream changes used by several cases.
firstmate_commits() {  # <n>: n commits upstream that touch nothing Nexus changed
  local i
  for i in $(seq 1 "$1"); do
    printf 'Change %s.\n' "$i" >>"$W/up-firstmate/docs/guide.md"
    commit_all "$W/up-firstmate" "upstream: change $i"
  done
}

firstmate_conflict() {  # upstream rewrites the line Nexus's hook follows, and adds a file Nexus added too
  gitc "$W/up-firstmate" pull -q origin main 2>/dev/null
  printf '#!/bin/sh\necho start\nrun_tool\necho finished\n' >"$W/up-firstmate/bin/tool.sh"
  printf 'Upstream notices.\n' >"$W/up-firstmate/THIRD_PARTY_NOTICES.md"
  commit_all "$W/up-firstmate" "upstream: reword and add notices"
}

pstack_change() {  # <message> <shell snippet run in the pstack stand-in's work copy>
  ( cd "$W/up-plugins" && eval "$2" ) && commit_all "$W/up-plugins" "$1"
}

# No upstream change: both subcommands stop early, ask GitHub nothing and change nothing.
world no-change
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
finish automated "no upstream change: both stop early, ask GitHub nothing and change nothing"

# Several upstream commits: one range and one pull request on the Nexus
# repository, even with the checkout's remotes pointing elsewhere.
world several-commits
firstmate_commits 3
gitc "$W/clone" remote set-url origin "$W/firstmate.git"
gitc "$W/clone" remote add upstream "$W/firstmate.git"
nexus_before=$(git -C "$W/nexus.git" for-each-ref)
run_sync firstmate
tip=$(upstream_tip)
base=$(git -C "$W/clone" merge-base main "$tip")
expect "exits 0" status_is 0
expect "reports three commits as one range" contains "$W/firstmate.out" "3 new upstream commits ${base:0:12}..${tip:0:12}"
expect "one pull request" equal "$(open_prs)" 1
expect "its head is the original's branch and its base Nexus main" \
  json "$(cat "$W/gh/prs.json")" '.[0].head.label == "example:main" and .[0].base.ref == "main"'
expect "every request addresses the Nexus repository" all_on_nexus
expect "the body carries the range" contains <(body_of example:main) "${base:0:12}..${tip:0:12}"
expect "the body is keyed to the upstream commit" contains <(body_of example:main) "<!-- nexus-sync firstmate $tip -->"
expect "nothing pushed" equal "$(git -C "$W/nexus.git" for-each-ref)" "$nexus_before"
expect "no temporary ref left" no_temp_refs
finish simulated "several upstream commits: one range, one pull request on Nexus whatever the remotes say"

# Clean integration: the report says the merge is clean and keeps the
# integration point; the person's merge commit keeps both histories.
world clean
firstmate_commits 2
run_sync firstmate
tip=$(upstream_tip)
expect "exits 0" status_is 0
expect "result line: clean and ready once checks pass" contains "$W/firstmate.out" "merges cleanly, ready once its checks pass"
expect "body: clean merge" contains <(body_of example:main) "- Merge: clean."
expect "body: integration point kept" contains <(body_of example:main) "IP9 \`bin/tool.sh\`: kept in the merged result."
expect "body: ready verdict" contains <(body_of example:main) "**ready to merge once this pull request's checks pass.**"
expect "Nexus main untouched" equal "$(git -C "$W/nexus.git" rev-parse main)" "$(git -C "$W/clone" rev-parse main)"
old_main=$(git -C "$W/clone" rev-parse main)
gitc "$W/up-nexus" pull -q --no-rebase --no-edit "$W/firstmate.git" main 2>/dev/null
gitc "$W/up-nexus" push -q origin HEAD:main
refresh_clone
expect "the merge keeps upstream's commit as an ancestor" git -C "$W/clone" merge-base --is-ancestor "$tip" main
expect "the merge keeps Nexus's previous main as its first parent" \
  equal "$(git -C "$W/clone" rev-parse main^1)" "$old_main"
expect "the merge keeps the hook" contains <(git -C "$W/clone" show main:bin/tool.sh) "nexus:IP9"
finish "automated git, simulated GitHub" "clean integration: reported clean and ready, and a merge commit keeps both histories"

# Conflicting upstream changes: each conflicting file is named with its
# integration point, the behavior at stake and a resolution; main is untouched.
world conflict
firstmate_conflict
nexus_before=$(git -C "$W/nexus.git" for-each-ref)
run_sync firstmate
body=$(body_of example:main)
expect "exits 0" status_is 0
expect "result line: two conflicting files, not ready" contains "$W/firstmate.out" "2 conflicting files, not ready"
expect "names the hooked file" contains <(printf '%s' "$body") "#### \`bin/tool.sh\`"
expect "names its integration point" contains <(printf '%s' "$body") "Integration point IP9: the hook marked \`nexus:IP9\`."
expect "names the behavior at stake" contains <(printf '%s' "$body") "Nexus behavior at stake: Runs the Nexus hook after the tool."
expect "recommends keeping the marker" contains <(printf '%s' "$body") "so the merged file contains that marker again. Then run \`bash nexus/tests/hook.test.sh\`."
expect "names the unrecorded conflict" contains <(printf '%s' "$body") "#### \`THIRD_PARTY_NOTICES.md\`"
expect "says both sides added it" contains <(printf '%s' "$body") "Nexus and upstream both added it."
expect "says how to compare the two sides" contains <(printf '%s' "$body") "shows the Nexus side and"
expect "says main is unchanged" contains <(printf '%s' "$body") "Nexus \`main\` is unchanged."
expect "verdict: not ready" contains <(printf '%s' "$body") "**not ready**: the merge conflicts."
expect "nothing pushed, main untouched" equal "$(git -C "$W/nexus.git" for-each-ref)" "$nexus_before"
expect "checkout clean" empty "$(git -C "$W/clone" status --porcelain)"
finish "automated git, simulated GitHub" "conflicting changes: each file, its integration point, the behavior at stake and a resolution; main untouched"

# Renamed pstack skill: the same content at a new path is one rename, with
# its old classification.
world renamed-skill
pstack_change "rename interrogate" "git mv pstack/skills/interrogate pstack/skills/interrogate-panel"
run_sync pstack
inv=$(inventory)
expect "exits 0" status_is 0
expect "one renamed skill and nothing added or removed" json "$inv" \
  '.skills == [{name: "interrogate-panel", kind: "skill", change: "renamed", previous_name: "interrogate", status: "excluded", class: "defer"}]'
expect "the proposal body says so" contains <(body_of example:sync/pstack) \
  "- \`interrogate-panel\` (skill; previously excluded, class defer): renamed from \`interrogate\`."
expect "one proposal pull request" equal "$(open_prs)" 1
finish "automated git, simulated GitHub" "renamed pstack skill: one rename with its old classification"

# New pstack skills: a new skill and a new principle are marked new, and
# the changed manifest is a changed dependency.
world new-skills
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
  "$(git -C "$W/nexus.git" show sync/pstack:nexus/provenance/pstack.json)" \
  ".last_detected == {commit: \"$(plugins_tip)\", tree: \"$(git -C "$W/plugins.git" rev-parse main:pstack)\"}"
finish automated "new pstack skills: a new skill and a new principle marked new, the manifest a changed dependency"

# Removed pstack skill: an adopted skill removed, and a change inside an
# excluded skill to a file Nexus adopts; each adopted file names its local file.
world removed-skill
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
  '[.adopted_files[] | [.path, .change, .local]] == [["skills/poteto-mode/playbooks/shipping.md", "changed", ["nexus/bin/nexus-quality.sh"]],
                                                    ["skills/tdd/SKILL.md", "removed", ["nexus/quality/standard.md"]]]'
expect "the commit changes only the record and the inventory" equal \
  "$(git -C "$W/nexus.git" diff --name-only main sync/pstack | tr '\n' ' ')" \
  "nexus/provenance/pstack-inventory.json nexus/provenance/pstack.json "
expect "last reviewed and last integrated are unchanged" equal \
  "$(git -C "$W/nexus.git" show sync/pstack:nexus/provenance/pstack.json | jq -c '[.last_reviewed, .last_integrated]')" \
  "$(git -C "$W/nexus.git" show main:nexus/provenance/pstack.json | jq -c '[.last_reviewed, .last_integrated]')"
expect "Nexus main is untouched" equal "$(git -C "$W/nexus.git" rev-parse main)" "$(git -C "$W/clone" rev-parse main)"
finish automated "removed pstack skill: adopted removal and excluded change, each adopted file with its local file"

# A change in the parent repository outside pstack/ is not a change.
world unrelated
pstack_change "other plugin" 'echo more >>other-plugin/README.md'
before=$(state)
run_sync pstack
expect "exits 0" status_is 0
expect "nothing new" contains "$W/pstack.out" "pstack: nothing new"
expect "no GitHub request" equal "$(n_calls)" 0
expect "nothing changed or pushed" equal "$(state)" "$before"
finish automated "unrelated change in the parent repository: no change, nothing pushed, nothing asked"

# Both upstreams change at once: two runs side by side give two independent
# results, and a failure of either leaves the other's result whole.
world both
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync firstmate & run_sync pstack & wait
expect "firstmate succeeded" contains "$W/firstmate.out" "sync pull request https://github.com/example/nexus/pull/"
expect "pstack succeeded" contains "$W/pstack.out" "proposal pull request https://github.com/example/nexus/pull/"
expect "two pull requests, one each" equal "$(jq -c '[.[].head.label] | sort' "$W/gh/prs.json")" '["example:main","example:sync/pstack"]'
finish simulated "both upstreams at once: two side-by-side runs, two independent pull requests"

world one-fails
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
finish simulated "one upstream failing does not stop the other, either way round"

# --fresh: a home's own branch is only as new as its last update, so the
# comparison is with the branch the Nexus repository has now.
world fresh
firstmate_commits 2
gitc "$W/up-nexus" pull -q --no-rebase --no-edit "$W/firstmate.git" main 2>/dev/null
gitc "$W/up-nexus" push -q origin HEAD:main
before=$(state)
run_sync firstmate --fresh
expect "exits 0" status_is 0
expect "what the Nexus repository already holds is nothing new" contains "$W/firstmate.out" "firstmate: nothing new"
expect "the clone's own branch and settings are as they were" equal "$(state)" "$before"
expect "no temporary ref left" no_temp_refs
run_sync pstack --fresh
expect "pstack takes it too" status_is 0
firstmate_commits 1
run_sync firstmate --fresh
expect "only the commit the Nexus repository lacks is counted" contains "$W/firstmate.out" "1 new upstream commit "
run_sync firstmate
expect "without it the older local branch is compared" contains "$W/firstmate.out" "3 new upstream commits "
finish "automated git, simulated GitHub" "--fresh compares with the Nexus repository's branch as it is now and leaves the clone's own branch alone"

# Duplicate runs change nothing and open nothing; a later upstream change
# updates the same pull requests.
world duplicate
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync firstmate
run_sync pstack
before=$(state)
calls=$(n_calls)
run_sync firstmate
expect "second firstmate run: unchanged" contains "$W/firstmate.out" "sync pull request https://github.com/example/nexus/pull/1 unchanged"
run_sync pstack
expect "second pstack run: unchanged" contains "$W/pstack.out" "proposal pull request https://github.com/example/nexus/pull/2 unchanged"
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
expect "the proposal branch grew by one commit" equal "$(git -C "$W/nexus.git" rev-list --count main..sync/pstack)" 2
finish simulated "duplicate runs change nothing and open nothing; a new change updates the same pull requests"

# Network failure: an unreachable upstream, Nexus repository or GitHub
# stops the run with one line and changes nothing.
world network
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
map_addresses nexus
run_sync pstack
expect "unreachable Nexus repository: exit 1" status_is 1
expect "unreachable Nexus repository: one line" one_error_line pstack
map_addresses
echo "error connecting to api.github.com" >"$W/gh/fail-GET"
run_sync firstmate
expect "unreachable GitHub: exit 1" status_is 1
expect "unreachable GitHub: one line naming it" contains "$W/firstmate.err" "error connecting to api.github.com"
run_sync pstack
expect "unreachable GitHub before the push: exit 1" status_is 1
expect "nothing changed by any of them" equal "$(state)" "$before"
expect "no temporary ref left" no_temp_refs
finish simulated "network failure: one line, exit 1, nothing changed, for each address"

# Permission failure: a refused request or push stops the run with one
# line and leaves nothing half done.
world permission
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
before=$(state)
: >"$W/gh/fail-POST"
run_sync firstmate
expect "refused pull request: exit 1" status_is 1
expect "refused pull request: one line" one_error_line firstmate
expect "refused pull request: names the request and GitHub's answer" contains "$W/firstmate.err" \
  "cannot open a pull request on github.com/example/nexus: gh: Resource not accessible by integration (HTTP 403): a reason of its own; and another"
run_sync pstack
expect "pstack, refused pull request: exit 1" status_is 1
expect "pstack, refused pull request: the pushed branch is put back" contains "$W/pstack.err" "branch sync/pstack is back as it was"
expect "nothing left behind" equal "$(state)" "$before"
rm "${W:?}/gh/fail-POST"
printf '#!/bin/sh\necho "permission denied for this token" >&2\nexit 1\n' >"$W/nexus.git/hooks/pre-receive"
chmod +x "$W/nexus.git/hooks/pre-receive"
run_sync pstack
expect "refused push: exit 1" status_is 1
expect "refused push: one line" one_error_line pstack
expect "refused push: no branch, no pull request" equal "$(state)" "$before"
rm "${W:?}/nexus.git/hooks/pre-receive"
run_sync pstack
expect "with permission back: one proposal" equal "$(jq -c '[.[].head.label]' "$W/gh/prs.json")" '["example:sync/pstack"]'
proposal=$(git -C "$W/nexus.git" rev-parse sync/pstack)
pstack_change "add another" 'mkdir -p pstack/skills/new-two && echo "# new" >pstack/skills/new-two/SKILL.md'
: >"$W/gh/fail-PATCH"
run_sync pstack
expect "refused update: exit 1" status_is 1
expect "refused update: the branch is back at the previous proposal" \
  equal "$(git -C "$W/nexus.git" rev-parse sync/pstack)" "$proposal"
finish simulated "permission failure: refused request or push, one line, nothing half done"

# Failed validation: a clean merge that would lose an integration point
# (upstream renamed the hooked file) is reported as not ready, and nothing is
# merged.
world lost-point
gitc "$W/up-firstmate" mv bin/tool.sh bin/tool-main.sh
commit_all "$W/up-firstmate" "upstream: rename the tool"
run_sync firstmate
body=$(body_of example:main)
expect "exits 0: a report, not a failure" status_is 0
expect "result line: clean but not ready" contains "$W/firstmate.out" "merges cleanly, not ready"
expect "body: the point's file is gone from the merged result" \
  contains <(printf '%s' "$body") "IP9 \`bin/tool.sh\`: its file is not in the merged result: upstream removed or moved it."
expect "body: points at where the marker went" \
  contains <(printf '%s' "$body") "The marker is now in \`bin/tool-main.sh\`: if the hook still does its work there, point \`nexus/integration-points/IP9\` at that file."
expect "body: not ready" contains <(printf '%s' "$body") "**not ready**: the merge is clean but would not keep every integration point."
expect "nothing merged: no merge request was made" not_contains "$W/gh/calls" "/merge"
expect "Nexus main untouched" equal "$(git -C "$W/nexus.git" rev-parse main)" "$(git -C "$W/clone" rev-parse main)"
finish "automated git, simulated GitHub" "failed validation: a clean merge that loses an integration point is not ready, and nothing is merged"

# After a successful integration, the next run of each is a no-op.
world after-integration
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync firstmate
run_sync pstack
detected=$(plugins_tip)
gitc "$W/up-nexus" pull -q --no-rebase --no-edit "$W/firstmate.git" main 2>/dev/null
gitc "$W/up-nexus" fetch -q origin sync/pstack
gitc "$W/up-nexus" checkout -q -b review FETCH_HEAD
jq --arg c "$detected" '.last_reviewed.commit = $c | .last_integrated = .last_reviewed' \
  "$W/up-nexus/nexus/provenance/pstack.json" >"$W/record.json" && mv "$W/record.json" "$W/up-nexus/nexus/provenance/pstack.json"
gitc "$W/up-nexus" commit -q -am "chore(nexus): review pstack"
gitc "$W/up-nexus" checkout -q main
gitc "$W/up-nexus" merge -q --no-ff --no-edit review
gitc "$W/up-nexus" push -q origin main
refresh_clone
before=$(state)
calls=$(n_calls)
run_sync firstmate
expect "firstmate: nothing new" contains "$W/firstmate.out" "firstmate: nothing new"
run_sync pstack
expect "pstack: nothing new" contains "$W/pstack.out" "pstack: nothing new"
expect "no GitHub request" empty "$(calls_since "$calls")"
expect "nothing changed" equal "$(state)" "$before"
finish automated "after a successful integration, the next run of each is a no-op"

# A reviewer's work on the proposal branch is built on,
# never overwritten, even when it lands while a run is under way.
review_commit() {  # <message>: a reviewer's commit on sync/pstack, pushed to the Nexus repository
  gitc "$W/up-nexus" fetch -q origin sync/pstack &&
    gitc "$W/up-nexus" checkout -q -B review FETCH_HEAD &&
    mkdir -p "$W/up-nexus/nexus/quality" &&
    printf 'Adapted text, edited by the reviewer.\n' >"$W/up-nexus/nexus/quality/high.md" &&
    jq '.excluded.skills = (.excluded.skills + [{name: "new-one", class: "defer", reason: "Later."}] | sort_by(.name))' \
      "$W/up-nexus/nexus/provenance/pstack.json" >"$W/record.json" &&
    mv "$W/record.json" "$W/up-nexus/nexus/provenance/pstack.json" &&
    gitc "$W/up-nexus" add -A && gitc "$W/up-nexus" commit -q -m "$1" &&
    gitc "$W/up-nexus" push -q origin review:sync/pstack &&
    gitc "$W/up-nexus" checkout -q main
}

world review
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
run_sync pstack
review_commit "chore(nexus): classify new-one"
reviewed=$(git -C "$W/nexus.git" rev-parse sync/pstack)
pstack_change "add another" 'mkdir -p pstack/skills/new-two && echo "# new" >pstack/skills/new-two/SKILL.md'
run_sync pstack
expect "exits 0" status_is 0
expect "the new proposal commit is on top of the reviewer's" \
  equal "$(git -C "$W/nexus.git" rev-parse sync/pstack^)" "$reviewed"
expect "the reviewer's classification is kept and read" json "$(inventory)" \
  '[.skills[] | [.name, .status]] == [["new-one", "excluded"], ["new-two", "new"]]'
expect "the reviewer's adapted text is untouched" equal \
  "$(git -C "$W/nexus.git" show sync/pstack:nexus/quality/high.md)" "Adapted text, edited by the reviewer."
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
review_commit "chore(nexus): a review pushed during the run"
EOF
chmod +x "$W/gh/on-GET"
run_sync pstack
raced=$(git -C "$W/nexus.git" rev-parse sync/pstack)
expect "the run stops: exit 1" status_is 1
expect "with one line naming the push" one_error_line pstack
expect "the reviewer's commit is what the branch holds" equal \
  "$(git -C "$W/nexus.git" log -1 --format=%s sync/pstack)" "chore(nexus): a review pushed during the run"
run_sync pstack
expect "the next run builds on it" equal "$(git -C "$W/nexus.git" rev-parse sync/pstack^)" "$raced"
finish simulated "a push to the proposal branch during a run is never overwritten"

# An integration point whose marker is not in its file is
# reported lost, so a stale record cannot pass as kept.
world lost
printf 'bin/tool.sh\tnexus:IP9-renamed\tRuns the Nexus hook after the tool\n' >"$W/up-nexus/nexus/integration-points/IP9"
commit_all "$W/up-nexus" "chore(nexus): a stale marker"
refresh_clone
firstmate_commits 1
run_sync firstmate
expect "exits 0" status_is 0
expect "not ready" contains "$W/firstmate.out" "merges cleanly, not ready"
expect "the point is lost" contains <(body_of example:main) \
  "IP9 \`bin/tool.sh\`: the merged file no longer contains its marker \`nexus:IP9-renamed\`."
finish "automated git, simulated GitHub" "an integration point whose marker is missing is reported lost, not kept"

# The record can never point the script at an upstream.
world guard
firstmate_commits 1
jq '.nexus.repository = "https://github.com/Example/Firstmate.git"' "$W/clone/nexus/provenance/firstmate.json" >"$W/bad.json"
before=$(state)
NEXUS_SYNC_FIRSTMATE_RECORD=$W/bad.json run_sync firstmate
expect "refused: exit 1" status_is 1
expect "refused: one line" one_error_line firstmate
# The reason's wording is nexus-provenance-lib.sh's; provenance-lib.test.sh pins it.
expect "refused: names the record" contains "$W/firstmate.err" "$W/bad.json"
expect "refused: names the repository it gives twice" contains "$W/firstmate.err" "github.com/example/firstmate"
expect "nothing asked, nothing changed" equal "$(n_calls):$(state)" "0:$before"
finish automated "a record naming the original as Nexus is refused before anything is fetched or asked"

# The report file. With NEXUS_SYNC_REPORT set, each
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
NEXUS_SYNC_REPORT=$W/firstmate-report.md run_sync firstmate
expect "refused pull request: exit 1" status_is 1
expect "refused pull request: one line" one_error_line firstmate
expect "refused pull request: the report is delivered" contains "$W/firstmate-report.md" "<!-- nexus-sync firstmate $tip -->"
expect "refused pull request: the whole report" contains "$W/firstmate-report.md" "explains how to review it."
NEXUS_SYNC_REPORT=$W/pstack-report.md run_sync pstack
expect "pstack, refused pull request: exit 1" status_is 1
expect "pstack, refused pull request: the report is delivered" contains "$W/pstack-report.md" "<!-- nexus-sync pstack $detected -->"
expect "nothing left behind" equal "$(state)" "$before"
rm "${W:?}/gh/fail-POST"
NEXUS_SYNC_REPORT=$W/firstmate-report.md run_sync firstmate
expect "accepted: exit 0" status_is 0
expect "accepted: the report is the pull request's body" equal "$(cat "$W/firstmate-report.md")" "$(body_of example:main)"
NEXUS_SYNC_REPORT=$W/pstack-report.md run_sync pstack
expect "pstack, accepted: exit 0" status_is 0
expect "pstack, accepted: the report is the proposal's body" \
  equal "$(cat "$W/pstack-report.md")" "$(body_of example:sync/pstack)"
finish simulated "a refused pull request still delivers the report to the file NEXUS_SYNC_REPORT names"

world report-none
NEXUS_SYNC_REPORT=$W/report.md run_sync firstmate
expect "firstmate, nothing new: exit 0" status_is 0
NEXUS_SYNC_REPORT=$W/report.md run_sync pstack
expect "pstack, nothing new: exit 0" status_is 0
expect "nothing new: no report written" test ! -e "$W/report.md"
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
before=$(state)
NEXUS_SYNC_REPORT=$W/no-such-folder/report.md run_sync firstmate
expect "unwritable report: exit 1" status_is 1
expect "unwritable report: one line naming it" one_error_line firstmate
expect "unwritable report: says why" contains "$W/firstmate.err" "cannot write the report to $W/no-such-folder/report.md"
NEXUS_SYNC_REPORT=$W/no-such-folder/report.md run_sync pstack
expect "pstack, unwritable report: exit 1" status_is 1
expect "pstack, unwritable report: one line" one_error_line pstack
expect "nothing asked, nothing pushed, nothing changed" equal "$(n_calls):$(state)" "0:$before"
finish automated "no report for nothing new, and a report that cannot be written stops the run first"

# With --report, as the two workflows run it: the same report as the pull
# request would carry, and nothing asked, pushed or changed, whether something
# is new, nothing is, or a proposal is already waiting.
world report-only
for sub in firstmate pstack; do
  NEXUS_SYNC_REPORT=$W/none.md run_sync "$sub" --report
  expect "$sub, nothing new: exit 0" status_is 0
  expect "$sub, nothing new: says so" contains "$W/$sub.out" "nothing new"
done
expect "nothing new: no report" test ! -e "$W/none.md"
firstmate_commits 1
pstack_change "add skill" 'mkdir -p pstack/skills/new-one && echo "# new" >pstack/skills/new-one/SKILL.md'
before=$(state)
for sub in firstmate pstack; do
  NEXUS_SYNC_REPORT=$W/$sub-only.md run_sync "$sub" --report
  expect "$sub: exit 0" status_is 0
  expect "$sub: its line says that it only reported" contains "$W/$sub.out" "; report only, no pull request opened or changed"
done
expect "the result is in the line as well" contains "$W/firstmate.out" "1 new upstream commit "
expect "and pstack's" contains "$W/pstack.out" "skills and principles 1 added, 0 removed, 0 renamed, 0 changed"
expect "nothing asked, nothing pushed, nothing changed" equal "$(n_calls):$(state)" "0:$before"
run_sync firstmate
run_sync pstack
expect "firstmate: the report is what the pull request then holds" \
  equal "$(cat "$W/firstmate-only.md")" "$(body_of example:main)"
expect "pstack: the report is what the proposal then holds" \
  equal "$(cat "$W/pstack-only.md")" "$(body_of example:sync/pstack)"
before=$(state)
asked=$(n_calls)
NEXUS_SYNC_REPORT=$W/pstack-again.md run_sync pstack --report --fresh
expect "a waiting proposal: exit 0" status_is 0
expect "a waiting proposal: named, and only reported" \
  grep -q 'nothing new since the proposal at .*; report only, no pull request opened or changed$' "$W/pstack.out"
expect "a waiting proposal: the same report" equal "$(cat "$W/pstack-again.md")" "$(cat "$W/pstack-only.md")"
expect "a waiting proposal: nothing asked, pushed or changed" equal "$(n_calls):$(state)" "$asked:$before"
finish "automated git, simulated GitHub" "--report delivers the report a pull request would hold, asks GitHub nothing and pushes nothing"

world usage
bash "$W/clone/nexus/bin/nexus-sync.sh" >/dev/null 2>&1
expect "no subcommand: exit 2" equal "$?" 2
bash "$W/clone/nexus/bin/nexus-sync.sh" --help >"$W/help.out" 2>&1
expect "--help: exit 0" equal "$?" 0
expect "--help: prints the usage" contains "$W/help.out" "Usage: nexus-sync.sh firstmate"
git clone -q --depth 1 "file://$W/nexus.git" "$W/shallow" 2>/dev/null
FAKE_GH_DIR=$W/gh bash "$W/shallow/nexus/bin/nexus-sync.sh" firstmate >"$W/firstmate.out" 2>"$W/firstmate.err"
STATUS=$?
expect "a shallow clone is refused" status_is 1
expect "with one line" one_error_line firstmate
finish automated "usage errors, help, and a shallow clone refused"

[ "$failures" -eq 0 ]
