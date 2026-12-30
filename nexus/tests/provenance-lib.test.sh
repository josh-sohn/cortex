#!/usr/bin/env bash
# cortex/tests/provenance-lib.test.sh - the doctor, the status command and the sync read the provenance records, the addresses and the sync pull requests alike.
#
# Run from the repository root: bash cortex/tests/provenance-lib.test.sh
# Offline. cortex/bin/cortex-provenance-lib.sh owns the readers, and its
# functions are called here directly: on this repository's two records, on
# every kind of malformed record, on each spelling of a GitHub address, and on
# GitHub answers listing pull requests. For each malformed record the scripts
# that read it then run against one disposable world, and each must give the
# reason the library gives:
#   Firstmate record  cortex-doctor.sh, cortex-status.sh --offline and
#                     cortex-sync.sh firstmate
#   pstack record     cortex-status.sh --offline and cortex-sync.sh pstack
# The world is a git repository with a remote named cortex, so the doctor
# treats it as adopted, and a copy of the sync script and the libraries it
# loads, so the sync runs from it. gh is a stand-in that fails every request
# and git may use local files only, so nothing is fetched or asked; every
# record here is refused before either would be needed. Prints one line per
# case and exits non-zero when any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
LIB=$ROOT/cortex/bin/cortex-provenance-lib.sh
DOCTOR=$ROOT/cortex/bin/cortex-doctor.sh
STATUS=$ROOT/cortex/bin/cortex-status.sh

# Nothing inherited may point a case at a real home or repository.
unset FM_HOME FM_ROOT FM_ROOT_OVERRIDE CORTEX_SYNC_FIRSTMATE_RECORD CORTEX_SYNC_REPORT \
  GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO
for v in $(compgen -v GIT_CONFIG_); do unset "$v"; done
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME='Cortex Tests' GIT_AUTHOR_EMAIL=tests@example.invalid
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL
export LC_ALL=C

T=$(mktemp -d "${TMPDIR:-/tmp}/cortex-provenance-lib-test.XXXXXX") || exit 1
T=$(CDPATH='' cd -P -- "$T" && pwd -P) || exit 1
# A record names a local repository by an address that holds no blank,
# whatever the path of this run's folder holds.
# shellcheck source=cortex/tests/address-lib.sh
. "$ROOT/cortex/tests/address-lib.sh"
test_address_root "$T" || exit 1
trap 'rm -rf "$T" ${TEST_ADDRESS_LINK:+"$TEST_ADDRESS_LINK"}' EXIT
export HOME=$T/user
mkdir -p "$HOME" "$T/bin"
printf '#!/bin/sh\necho "gh: refused by the test" >&2\nexit 1\n' >"$T/bin/gh"
chmod +x "$T/bin/gh"
PATH=$T/bin:$PATH

FAILURES=0
CASE_ERRORS=
pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s\n' "$1"; FAILURES=$((FAILURES + 1)); }
expect() {  # <what> <command>...
  "${@:2}" || CASE_ERRORS="$CASE_ERRORS; $1"
}
finish() {  # <case>
  if [ -z "$CASE_ERRORS" ]; then pass "$1"; else fail "$1:${CASE_ERRORS#;}"; fi
  CASE_ERRORS=
}
equal() { [ "$1" = "$2" ]; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

# shellcheck source=cortex/bin/cortex-provenance-lib.sh
. "$LIB"

# --- this repository's records -------------------------------------------------

record=$ROOT/cortex/provenance/firstmate.json
expect "the Firstmate record reads" cortex_provenance_firstmate "$record" firstmate.json
expect "the original's branch" equal "$CORTEX_PROVENANCE_ORIGINAL_BRANCH" "$(jq -r .original.branch "$record")"
expect "Cortex's branch" equal "$CORTEX_PROVENANCE_CORTEX_BRANCH" "$(jq -r .cortex.branch "$record")"
expect "the original's identity" equal "$CORTEX_PROVENANCE_ORIGINAL_ID" \
  "$(jq -r '.original.repository | ltrimstr("https://") | rtrimstr(".git") | ascii_downcase' "$record")"
expect "Cortex's identity" equal "$CORTEX_PROVENANCE_CORTEX_ID" \
  "$(jq -r '.cortex.repository | ltrimstr("https://") | rtrimstr(".git") | ascii_downcase' "$record")"
record=$ROOT/cortex/provenance/pstack.json
expect "the pstack record reads" cortex_provenance_pstack "$record" pstack.json
expect "its repository" equal "$CORTEX_PROVENANCE_PS_REPOSITORY" "$(jq -r .repository "$record")"
expect "its directory" equal "$CORTEX_PROVENANCE_PS_DIRECTORY" "$(jq -r .directory "$record")"
expect "its reviewed commit" equal "$CORTEX_PROVENANCE_PS_REVIEWED" "$(jq -r .last_reviewed.commit "$record")"
expect "its reviewed date" equal "$CORTEX_PROVENANCE_PS_REVIEWED_AT" "$(jq -r .last_reviewed.committed_at "$record")"
expect "its integrated commit" equal "$CORTEX_PROVENANCE_PS_INTEGRATED" "$(jq -r '.last_integrated.commit // ""' "$record")"
expect "its detected commit" equal "$CORTEX_PROVENANCE_PS_DETECTED" "$(jq -r .last_detected.commit "$record")"
expect "its detected tree" equal "$CORTEX_PROVENANCE_PS_DETECTED_TREE" "$(jq -r .last_detected.tree "$record")"
finish "automated: this repository's Firstmate and pstack records read, with the values they hold"

# --- the world the three scripts run in ---------------------------------------------

W=$T/world
mkdir -p "$W/cortex/bin" "$W/cortex/provenance" "$W/bin" "$W/home"
cp "$ROOT/cortex/bin/cortex-sync.sh" "$ROOT/cortex/bin/cortex-provenance-lib.sh" "$W/cortex/bin/"
cp "$ROOT/bin/fm-role-lib.sh" "$W/bin/"
jq -n '{schema: 1, original: {repository: "github.com/example/firstmate", branch: "main"},
        cortex: {repository: "github.com/example/cortex", branch: "main"}}' >"$T/firstmate.json"
cp "$T/firstmate.json" "$W/cortex/provenance/firstmate.json"
git init -q -b main "$W"
git -C "$W" remote add cortex https://github.com/example/cortex.git

firstmate_record() {  # <jq filter>: the world's Firstmate record, changed by the filter
  jq "$1" "$T/firstmate.json" >"$W/cortex/provenance/firstmate.json"
}

# firstmate_fault <case> <reason>: the world's Firstmate record is refused by
# the library with exactly that reason, and by each script with it.
firstmate_fault() {
  local out
  expect "the library refuses it" not cortex_provenance_firstmate "$W/cortex/provenance/firstmate.json" \
    cortex/provenance/firstmate.json
  expect "the library's reason" equal "$CORTEX_PROVENANCE_REASON" "$2"
  out=$(FM_ROOT_OVERRIDE=$W FM_HOME=$W/home bash "$DOCTOR" 2>&1)
  expect "the doctor gives that reason" has "$out" "fail provenance: $2"
  out=$(FM_ROOT_OVERRIDE=$W FM_HOME=$W/home bash "$STATUS" --offline 2>&1)
  expect "the status command gives that reason" has "$out" "$2"
  out=$(bash "$W/cortex/bin/cortex-sync.sh" firstmate 2>&1)
  expect "the sync gives that reason" has "$out" "$2"
  finish "automated: a Firstmate record that $1 is refused for the same reason by the library, the doctor, the status command and the sync"
}
not() { ! "$@"; }

rm "$W/cortex/provenance/firstmate.json"
firstmate_fault "is missing" "cortex/provenance/firstmate.json is missing"
printf '{"schema": 1, "original": ' >"$W/cortex/provenance/firstmate.json"
firstmate_fault "is not JSON" "cortex/provenance/firstmate.json is not valid JSON"
firstmate_record 'del(.cortex.branch)'
firstmate_fault "lacks a field" \
  "cortex/provenance/firstmate.json must name original.repository, original.branch, cortex.repository and cortex.branch, each a non-empty string without spaces"
firstmate_record '.original.branch = "ma in"'
firstmate_fault "holds a space in a field" \
  "cortex/provenance/firstmate.json must name original.repository, original.branch, cortex.repository and cortex.branch, each a non-empty string without spaces"
firstmate_record '.cortex.branch = "-main"'
firstmate_fault "names an option as a branch" "cortex/provenance/firstmate.json names '-main', which is not a branch name"
firstmate_record '.original.branch = "a..b"'
firstmate_fault "names an invalid branch" "cortex/provenance/firstmate.json names 'a..b', which is not a branch name"
firstmate_record '.cortex.repository = "https://github.com"'
firstmate_fault "names a repository that is no address" \
  "a repository in cortex/provenance/firstmate.json cannot be read as an address"
firstmate_record '.original.repository = "github.com/Example/Firstmate" | .cortex.repository = "https://github.com/example/firstmate.git/"'
firstmate_fault "names the original as Cortex in another spelling" \
  "cortex/provenance/firstmate.json records github.com/example/firstmate as both the original and Cortex"

# A local stand-in counts as the repository its origin names.
git init -q -b main "$T/local-copy"
git -C "$T/local-copy" remote add origin https://github.com/example/firstmate.git
firstmate_record ".cortex.repository = \"$TEST_ADDRESS_ROOT/local-copy\""
expect "the library refuses a local copy of the original as Cortex" not \
  cortex_provenance_firstmate "$W/cortex/provenance/firstmate.json" firstmate.json
expect "naming the original it copies" has "$CORTEX_PROVENANCE_REASON" "github.com/example/firstmate as both"
firstmate_record ".cortex.repository = \"$TEST_ADDRESS_ROOT/elsewhere.git\""
expect "a local path that is no copy of the original reads" \
  cortex_provenance_firstmate "$W/cortex/provenance/firstmate.json" firstmate.json
expect "as that path" equal "$CORTEX_PROVENANCE_CORTEX_ID" "path:$TEST_ADDRESS_ROOT/elsewhere.git"
finish "automated: a local repository is compared by its origin's identity, so a copy of the original counts as the original"
cp "$T/firstmate.json" "$W/cortex/provenance/firstmate.json"

# --- GitHub addresses ----------------------------------------------------------------

github_reads() {  # <spelling> <url> <id> <slug> <owner>
  cortex_provenance_github "$1" && [ "$CORTEX_PROVENANCE_URL" = "$2" ] && [ "$CORTEX_PROVENANCE_ID" = "$3" ] &&
    [ "$CORTEX_PROVENANCE_SLUG" = "$4" ] && [ "$CORTEX_PROVENANCE_OWNER" = "$5" ] &&
    [ "$CORTEX_PROVENANCE_HOST" = "${3%%/*}" ]
}
for spelling in github.com/Example/Cortex https://github.com/Example/Cortex https://github.com/Example/Cortex.git \
  github.com/Example/Cortex/; do
  expect "$spelling reads" github_reads "$spelling" https://github.com/Example/Cortex.git github.com/example/cortex \
    Example/Cortex Example
done
expect "another host keeps its name" github_reads git.example.org/team/tool https://git.example.org/team/tool.git \
  git.example.org/team/tool team/tool team
for spelling in /srv/git/cortex.git file:///srv/git/cortex git@github.com:example/cortex.git \
  ssh://github.com/example/cortex http://github.com/example/cortex github.com/example github.com/example/cortex/extra \
  github.com//cortex github.com/../cortex 'github.com/exa mple/cortex' $'github.com/example/c\xc3\xb6rtex' ''; do
  expect "'$spelling' is refused" not cortex_provenance_github "$spelling"
done
finish "automated: a GitHub address is host/owner/repo or https://host/owner/repo with an optional .git or slash, and nothing else"

# --- the pstack record ---------------------------------------------------------------------

hash_of() { printf "$1%.0s" $(seq 1 40); }  # <character>: a 40-character hash made of it
jq -n --arg a "$(hash_of a)" --arg b "$(hash_of b)" '{
  format: 1, repository: "https://github.com/example/plugins", directory: "pstack",
  license: {path: "LICENSE", blob: $a, copyright: "Copyright (c) 2026 Example Author", notice: "THIRD_PARTY_NOTICES.md"},
  last_reviewed: {commit: $a, committed_at: "2026-12-01T10:00:00Z"},
  last_integrated: null,
  last_detected: {commit: $a, tree: $b},
  selected: {skills: ["tdd"], principles: []},
  excluded: {skills: [{name: "other", class: "defer", reason: "Later."}], principles: []},
  adapted_behaviors: [],
  files: [{path: "skills/tdd/SKILL.md", blob: $b, local: ["cortex/quality/standard.md"]}]}' >"$T/pstack.json"
cp "$T/pstack.json" "$W/cortex/provenance/pstack.json"
git -C "$W" add -A
git -C "$W" commit -q -m "world"

expect "a record with last_integrated null reads" cortex_provenance_pstack "$T/pstack.json" pstack.json
expect "with no integrated commit" equal "$CORTEX_PROVENANCE_PS_INTEGRATED:$CORTEX_PROVENANCE_PS_INTEGRATED_AT" ":"
jq --arg c "$(hash_of c)" '.last_integrated = {commit: $c, committed_at: "2026-12-02T10:00:00Z"} | .directory = "a dir"' \
  "$T/pstack.json" >"$T/integrated.json"
expect "a record with an integrated commit reads" cortex_provenance_pstack "$T/integrated.json" pstack.json
expect "with that commit and date" equal "$CORTEX_PROVENANCE_PS_INTEGRATED $CORTEX_PROVENANCE_PS_INTEGRATED_AT" \
  "$(hash_of c) 2026-12-02T10:00:00Z"
expect "a directory with a space keeps it" equal "$CORTEX_PROVENANCE_PS_DIRECTORY" "a dir"
finish "automated: the pstack reader gives each value it reads as the record holds it"

# pstack_fault <case> <jq filter> <problem>: the world's pstack record, changed
# by the filter and committed, is refused by the library, the status command
# and the sync, each naming that problem.
pstack_fault() {
  local out
  jq "$2" "$T/pstack.json" >"$W/cortex/provenance/pstack.json"
  git -C "$W" commit -q -am "$1"
  expect "the library refuses it" not cortex_provenance_pstack "$W/cortex/provenance/pstack.json" \
    cortex/provenance/pstack.json
  expect "the library's reason" equal "$CORTEX_PROVENANCE_REASON" "cortex/provenance/pstack.json is unusable: $3"
  out=$(FM_ROOT_OVERRIDE=$W FM_HOME=$W/home bash "$STATUS" --offline 2>&1)
  expect "the status command names it" has "$out" "is unusable: $3"
  out=$(bash "$W/cortex/bin/cortex-sync.sh" pstack 2>&1)
  expect "the sync names it" has "$out" "is unusable: $3"
  finish "automated: a pstack record whose $1 is refused by the library, the status command and the sync, each naming it"
}
hash_field() {  # <field> <problem>
  pstack_fault "$1 is not a full hash" ".$1 = \"$(hash_of A)\"" "$2"
}
pstack_fault "format is 2" '.format = 2' "format is not 1"
pstack_fault "repository is empty" '.repository = ""' "repository is not a text"
pstack_fault "directory holds a tab" '.directory = "a\tb"' "directory is not a text"
pstack_fault "license.path is missing" 'del(.license.path)' "license.path is not a string"
hash_field license.blob "license.blob is not a full blob hash"
hash_field last_reviewed.commit "last_reviewed.commit is not a full commit hash"
pstack_fault "last_reviewed.committed_at is missing" 'del(.last_reviewed.committed_at)' \
  "last_reviewed.committed_at is not a date"
pstack_fault "last_integrated has no date" '.last_integrated = {commit: .last_reviewed.commit}' \
  "last_integrated is neither null nor a commit with its date"
hash_field last_detected.commit "last_detected.commit is not a full commit hash"
hash_field last_detected.tree "last_detected.tree is not a full tree hash"
pstack_fault "selected.skills holds a number" '.selected.skills = [1]' "selected.skills is not a list of strings"
pstack_fault "selected.principles is missing" 'del(.selected.principles)' "selected.principles is not a list of strings"
pstack_fault "exclusion has no class" '.excluded.skills[0] |= del(.class)' \
  "excluded.skills and excluded.principles are not lists of a name and a class each"
pstack_fault "file has no blob" '.files[0] |= del(.blob)' "files is not a list of a path, a blob and local files each"
pstack_fault "two fields are wrong" '.format = 2 | .files = null' "format is not 1"
cp "$T/pstack.json" "$W/cortex/provenance/pstack.json"
printf '{' >"$T/broken.json"
expect "is refused" not cortex_provenance_pstack "$T/broken.json" pstack.json
expect "as not JSON" equal "$CORTEX_PROVENANCE_REASON" "pstack.json is not valid JSON"
printf '[]\n' >"$T/list.json"
expect "a list" not cortex_provenance_pstack "$T/list.json" pstack.json
expect "is not a JSON object" equal "$CORTEX_PROVENANCE_REASON" "pstack.json is unusable: is not a JSON object"
expect "a missing record" not cortex_provenance_pstack "$T/none.json" pstack.json
expect "is missing" equal "$CORTEX_PROVENANCE_REASON" "pstack.json is missing"
finish "automated: a pstack record that is missing, not JSON or not an object is refused, naming why"

# --- the sync pull requests ------------------------------------------------------------------

cortex_provenance_pulls_query example/cortex main example:main
expect "the query lists the open pull requests with that head and base" equal \
  "${CORTEX_PROVENANCE_PULLS_QUERY[*]}" "repos/example/cortex/pulls -f state=open -f base=main -f head=example:main -f per_page=100"

pr() {  # <number> <state> <head label> <base> <body>: one pull request as GitHub lists it
  jq -n --argjson n "$1" --arg s "$2" --arg h "$3" --arg b "$4" --arg body "$5" --arg sha "$(hash_of f)" \
    '{number: $n, state: $s, html_url: "https://github.com/example/cortex/pull/\($n)",
      head: {label: $h, sha: $sha}, base: {ref: $b}, body: $body}'
}
key=$(hash_of 9)
{
  pr 1 open example:main main "$(printf '<!-- cortex-sync firstmate %s -->\r\n## Report\r\n- Merge: clean.\r\n' "$key")"
  pr 2 closed example:main main ""
  pr 3 open example:other main ""
  pr 4 open example:main release ""
} | jq -s . >"$T/pulls.json"
expect "the answer reads" cortex_provenance_pulls "$T/pulls.json" example:main main firstmate "$T/body"
expect "one open pull request with that head and base" equal "$CORTEX_PROVENANCE_PR_N" 1
expect "its number" equal "$CORTEX_PROVENANCE_PR_NUMBER" 1
expect "its address" equal "$CORTEX_PROVENANCE_PR_URL" https://github.com/example/cortex/pull/1
expect "its head commit" equal "$CORTEX_PROVENANCE_PR_HEAD" "$(hash_of f)"
expect "the commit its marker names" equal "$CORTEX_PROVENANCE_PR_KEY" "$key"
expect "its body, without carriage returns" equal "$(cat "$T/body")" \
  "$(printf '<!-- cortex-sync firstmate %s -->\n## Report\n- Merge: clean.' "$key")"
expect "the answer reads for the other subcommand" cortex_provenance_pulls "$T/pulls.json" example:main main pstack "$T/body"
expect "where its marker names nothing" equal "$CORTEX_PROVENANCE_PR_KEY" ""

{
  pr 5 open example:main main ""
  pr 6 open example:main main "" | jq 'del(.html_url)'
} | jq -s . >"$T/two.json"
expect "two open ones read" cortex_provenance_pulls "$T/two.json" example:main main firstmate "$T/body2"
expect "and are counted" equal "$CORTEX_PROVENANCE_PR_N" 2
expect "and listed, a missing address as ?" equal "$CORTEX_PROVENANCE_PR_URLS" "https://github.com/example/cortex/pull/5, ?"
expect "with no single one chosen" equal "$CORTEX_PROVENANCE_PR_URL$CORTEX_PROVENANCE_PR_KEY" ""
expect "and no body written" test ! -e "$T/body2"
printf '[]\n' >"$T/none.json"
expect "none reads" cortex_provenance_pulls "$T/none.json" example:main main firstmate "$T/body3"
expect "as none" equal "$CORTEX_PROVENANCE_PR_N" 0
printf '{"message": "Not Found"}\n' >"$T/error.json"
expect "an answer that is no list is refused" not cortex_provenance_pulls "$T/error.json" example:main main firstmate "$T/body4"
finish "automated: the sync pull request lookup keeps only open pull requests with that exact head and base, and reads the one it finds"

# --- run on its own ---------------------------------------------------------------------------

out=$(bash "$LIB" 2>&1)
expect "run, it refuses with exit 2" equal "$?" 2
expect "saying it is sourced" has "$out" "not run"
expect "--help prints its header" has "$(bash "$LIB" --help)" "cortex_provenance_firstmate <file> <shown>"
finish "automated: the library refuses to run on its own and prints its header for --help"

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
