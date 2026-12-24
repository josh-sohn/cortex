#!/usr/bin/env bash
# cortex-provenance-lib.sh - the one reading of Cortex's provenance records, of a recorded GitHub address and of the sync pull requests.
#
# Sourced by cortex-doctor.sh, cortex-status.sh and cortex-sync.sh, never run
# on its own, so the three read a record by the same rules and give the same
# reason for the same fault. It loads bin/fm-role-lib.sh from the code root it
# belongs to, for fm_role_remote_identity. Needs git and jq.
# cortex/docs/provenance.md owns the pstack record's format, and
# cortex/docs/sync.md owns the sync pull requests and their report.
#
# Paths, relative to a code root: CORTEX_PROVENANCE_FIRSTMATE, the Firstmate
# record; CORTEX_PROVENANCE_PSTACK, the pstack record;
# CORTEX_PROVENANCE_INVENTORY, the pstack change inventory. The pstack
# proposal's branch is CORTEX_PROVENANCE_PSTACK_BRANCH.
#
# Functions, bash 3.2 compatible and safe under `set -eu` when called as a
# condition. A reader that fails returns 1 and sets CORTEX_PROVENANCE_REASON,
# one line that names the record as <shown> gives it and says what is wrong.
#   cortex_provenance_firstmate <file> <shown>
#       The Firstmate record: JSON naming original.repository,
#       original.branch, cortex.repository and cortex.branch, each a
#       non-empty string without spaces or control characters; each branch a
#       branch name; each repository readable as an address by
#       cortex_provenance_identity; and the two repositories not the same.
#       Sets CORTEX_PROVENANCE_ORIGINAL_REPO, CORTEX_PROVENANCE_ORIGINAL_BRANCH,
#       CORTEX_PROVENANCE_ORIGINAL_ID, CORTEX_PROVENANCE_CORTEX_REPO,
#       CORTEX_PROVENANCE_CORTEX_BRANCH and CORTEX_PROVENANCE_CORTEX_ID.
#   cortex_provenance_identity <repository>
#       Prints a recorded repository's identity, the form two repositories
#       are compared in. The repository is host/owner/repo, a URL or an
#       absolute path; fm_role_remote_identity normalizes it to lowercase
#       host/owner/repo without .git, or for a local path to the identity of
#       that repository's own origin, so a local copy of the original still
#       counts as the original. Prints nothing when it cannot be read.
#   cortex_provenance_github <repository>
#       Reads host/owner/repo or https://host/owner/repo, with an optional
#       .git or trailing slash: the only forms GitHub is addressed by. Sets
#       CORTEX_PROVENANCE_HOST (lowercase), CORTEX_PROVENANCE_OWNER,
#       CORTEX_PROVENANCE_SLUG (owner/repo), CORTEX_PROVENANCE_URL
#       (https://host/owner/repo.git, as git fetches it) and
#       CORTEX_PROVENANCE_ID (lowercase host/owner/repo); returns 1, setting
#       nothing, for any other form.
#   cortex_provenance_pstack <file> <shown>
#       The fields of the pstack record that Cortex's scripts read, each of
#       the type cortex/docs/provenance.md gives it, checked in the order of
#       that page's table; the reason names the first wrong one. Sets
#       CORTEX_PROVENANCE_PS_REPOSITORY, CORTEX_PROVENANCE_PS_DIRECTORY,
#       CORTEX_PROVENANCE_PS_REVIEWED, CORTEX_PROVENANCE_PS_REVIEWED_AT,
#       CORTEX_PROVENANCE_PS_INTEGRATED and CORTEX_PROVENANCE_PS_INTEGRATED_AT
#       (both empty while last_integrated is null),
#       CORTEX_PROVENANCE_PS_DETECTED and CORTEX_PROVENANCE_PS_DETECTED_TREE.
#   cortex_provenance_pulls_query <slug> <base> <head-label>
#       Sets the array CORTEX_PROVENANCE_PULLS_QUERY to the gh api arguments,
#       less the method, that list the open pull requests of <slug> with that
#       base and head: the one the sync keeps for each subcommand.
#   cortex_provenance_pulls <answer> <head-label> <base> <subcommand> <body-file>
#       From GitHub's answer to that query, the open pull requests whose head
#       label and base are exactly those. Sets CORTEX_PROVENANCE_PR_N and
#       CORTEX_PROVENANCE_PR_URLS (their addresses joined by ", ", "?" for a
#       missing one). When there is exactly one, also sets
#       CORTEX_PROVENANCE_PR_NUMBER, CORTEX_PROVENANCE_PR_URL,
#       CORTEX_PROVENANCE_PR_HEAD (its head commit) and CORTEX_PROVENANCE_PR_KEY
#       (the commit its report marker `<!-- cortex-sync <subcommand> <commit> -->`
#       names, or empty), and writes its body, carriage returns removed, to
#       <body-file>. Returns 1 when the answer is not a list of pull requests.
#
# Regression tests: cortex/tests/provenance-lib.test.sh.

# shellcheck disable=SC2034 # Every result is read by the scripts that source this file.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h | --help)
      sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p;}' "$0"
      exit 0
      ;;
  esac
  echo "cortex-provenance-lib.sh: sourced by cortex-doctor.sh, cortex-status.sh and cortex-sync.sh, not run" >&2
  exit 2
fi

# shellcheck source=bin/fm-role-lib.sh
. "$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)/bin/fm-role-lib.sh"

CORTEX_PROVENANCE_FIRSTMATE=cortex/provenance/firstmate.json
CORTEX_PROVENANCE_PSTACK=cortex/provenance/pstack.json
CORTEX_PROVENANCE_INVENTORY=cortex/provenance/pstack-inventory.json
CORTEX_PROVENANCE_PSTACK_BRANCH=sync/pstack

CORTEX_PROVENANCE_REASON=

cortex_provenance_identity() {  # <repository>
  case "$1" in
    /* | *://* | *:*) fm_role_remote_identity "$1" ;;
    *) fm_role_remote_identity "https://$1" ;;
  esac
}

cortex_provenance_github() {  # <repository>
  local path host rest owner repo part
  # Spelled out rather than as ranges, which some locales read otherwise.
  local allowed=abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-
  path=${1#https://}
  path=${path%/}
  path=${path%.git}
  host=${path%%/*}
  rest=${path#*/}
  owner=${rest%%/*}
  repo=${rest#*/}
  for part in "$host" "$owner" "$repo"; do
    case $part in
      '' | . | .. | *[!$allowed]*) return 1 ;;
    esac
  done
  [ "$host/$owner/$repo" = "$path" ] || return 1
  CORTEX_PROVENANCE_HOST=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')
  CORTEX_PROVENANCE_OWNER=$owner
  CORTEX_PROVENANCE_SLUG=$owner/$repo
  CORTEX_PROVENANCE_URL=https://$host/$owner/$repo.git
  CORTEX_PROVENANCE_ID=$(printf '%s' "$host/$owner/$repo" | tr '[:upper:]' '[:lower:]')
}

cortex_provenance_firstmate() {  # <file> <shown>
  local file=$1 shown=$2 values branch
  CORTEX_PROVENANCE_REASON=
  CORTEX_PROVENANCE_ORIGINAL_REPO='' CORTEX_PROVENANCE_ORIGINAL_BRANCH='' CORTEX_PROVENANCE_ORIGINAL_ID=''
  CORTEX_PROVENANCE_CORTEX_REPO='' CORTEX_PROVENANCE_CORTEX_BRANCH='' CORTEX_PROVENANCE_CORTEX_ID=''
  if [ ! -f "$file" ]; then
    CORTEX_PROVENANCE_REASON="$shown is missing"
    return 1
  fi
  if ! jq empty "$file" >/dev/null 2>&1; then
    CORTEX_PROVENANCE_REASON="$shown is not valid JSON"
    return 1
  fi
  if ! values=$(jq -er '
      [.original.repository, .original.branch, .cortex.repository, .cortex.branch]
      | map(select(type == "string" and length > 0 and (explode | all(. > 32))))
      | if length == 4 then .[] else error("incomplete") end' "$file" 2>/dev/null); then
    CORTEX_PROVENANCE_REASON="$shown must name original.repository, original.branch, cortex.repository and cortex.branch, each a non-empty string without spaces"
    return 1
  fi
  {
    IFS= read -r CORTEX_PROVENANCE_ORIGINAL_REPO
    IFS= read -r CORTEX_PROVENANCE_ORIGINAL_BRANCH
    IFS= read -r CORTEX_PROVENANCE_CORTEX_REPO
    IFS= read -r CORTEX_PROVENANCE_CORTEX_BRANCH
  } <<EOF
$values
EOF
  for branch in "$CORTEX_PROVENANCE_ORIGINAL_BRANCH" "$CORTEX_PROVENANCE_CORTEX_BRANCH"; do
    if [ "${branch#-}" != "$branch" ] || ! git check-ref-format --branch "$branch" >/dev/null 2>&1; then
      CORTEX_PROVENANCE_REASON="$shown names '$branch', which is not a branch name"
      return 1
    fi
  done
  CORTEX_PROVENANCE_ORIGINAL_ID=$(cortex_provenance_identity "$CORTEX_PROVENANCE_ORIGINAL_REPO") ||
    CORTEX_PROVENANCE_ORIGINAL_ID=
  CORTEX_PROVENANCE_CORTEX_ID=$(cortex_provenance_identity "$CORTEX_PROVENANCE_CORTEX_REPO") ||
    CORTEX_PROVENANCE_CORTEX_ID=
  if [ -z "$CORTEX_PROVENANCE_ORIGINAL_ID" ] || [ -z "$CORTEX_PROVENANCE_CORTEX_ID" ]; then
    CORTEX_PROVENANCE_REASON="a repository in $shown cannot be read as an address"
    return 1
  fi
  if [ "$CORTEX_PROVENANCE_ORIGINAL_ID" = "$CORTEX_PROVENANCE_CORTEX_ID" ]; then
    CORTEX_PROVENANCE_REASON="$shown records $CORTEX_PROVENANCE_CORTEX_ID as both the original and Cortex"
    return 1
  fi
}

cortex_provenance_pstack() {  # <file> <shown>
  local file=$1 shown=$2 values state
  CORTEX_PROVENANCE_REASON=
  CORTEX_PROVENANCE_PS_REPOSITORY='' CORTEX_PROVENANCE_PS_DIRECTORY=''
  CORTEX_PROVENANCE_PS_REVIEWED='' CORTEX_PROVENANCE_PS_REVIEWED_AT=''
  CORTEX_PROVENANCE_PS_INTEGRATED='' CORTEX_PROVENANCE_PS_INTEGRATED_AT=''
  CORTEX_PROVENANCE_PS_DETECTED='' CORTEX_PROVENANCE_PS_DETECTED_TREE=''
  if [ ! -f "$file" ]; then
    CORTEX_PROVENANCE_REASON="$shown is missing"
    return 1
  fi
  if ! jq empty "$file" >/dev/null 2>&1; then
    CORTEX_PROVENANCE_REASON="$shown is not valid JSON"
    return 1
  fi
  # The first line is "ok" or what is wrong; after "ok", one value per line.
  values=$(jq -r '
    def hash: type == "string" and test("^[0-9a-f]{40}$");
    def text: type == "string" and length > 0 and (test("[\t\n\r]") | not);
    def strings: type == "array" and all(.[]; type == "string");
    def check(f; $what): if (try f catch false) == true then empty else $what end;
    if type != "object" then "is not a JSON object"
    else
      ([check(.format == 1; "format is not 1"),
        check(.repository | text; "repository is not a text"),
        check(.directory | text; "directory is not a text"),
        check(.license.path | type == "string"; "license.path is not a string"),
        check(.license.blob | hash; "license.blob is not a full blob hash"),
        check(.last_reviewed.commit | hash; "last_reviewed.commit is not a full commit hash"),
        check(.last_reviewed.committed_at | text; "last_reviewed.committed_at is not a date"),
        check(.last_integrated == null
          or ((.last_integrated.commit | hash) and (.last_integrated.committed_at | text));
          "last_integrated is neither null nor a commit with its date"),
        check(.last_detected.commit | hash; "last_detected.commit is not a full commit hash"),
        check(.last_detected.tree | hash; "last_detected.tree is not a full tree hash"),
        check(.selected.skills | strings; "selected.skills is not a list of strings"),
        check(.selected.principles | strings; "selected.principles is not a list of strings"),
        check(.excluded.skills + .excluded.principles | type == "array"
          and all(.[]; (.name | type == "string") and (.class | type == "string"));
          "excluded.skills and excluded.principles are not lists of a name and a class each"),
        check(.files | type == "array"
          and all(.[]; (.path | type == "string") and (.blob | hash) and (.local | strings));
          "files is not a list of a path, a blob and local files each")] | first) as $bad
      | if $bad then $bad
        else "ok", .repository, .directory, .last_reviewed.commit, .last_reviewed.committed_at,
          (.last_integrated.commit // ""), (.last_integrated.committed_at // ""),
          .last_detected.commit, .last_detected.tree
        end
    end' "$file" 2>/dev/null) || values="cannot be read"
  {
    IFS= read -r state
    IFS= read -r CORTEX_PROVENANCE_PS_REPOSITORY
    IFS= read -r CORTEX_PROVENANCE_PS_DIRECTORY
    IFS= read -r CORTEX_PROVENANCE_PS_REVIEWED
    IFS= read -r CORTEX_PROVENANCE_PS_REVIEWED_AT
    IFS= read -r CORTEX_PROVENANCE_PS_INTEGRATED
    IFS= read -r CORTEX_PROVENANCE_PS_INTEGRATED_AT
    IFS= read -r CORTEX_PROVENANCE_PS_DETECTED
    IFS= read -r CORTEX_PROVENANCE_PS_DETECTED_TREE
  } <<EOF || true
$values
EOF
  if [ "$state" != ok ]; then
    CORTEX_PROVENANCE_REASON="$shown is unusable: $state"
    return 1
  fi
}

cortex_provenance_pulls_query() {  # <slug> <base> <head-label>
  CORTEX_PROVENANCE_PULLS_QUERY=("repos/$1/pulls" -f state=open -f "base=$2" -f "head=$3" -f per_page=100)
}

cortex_provenance_pulls() {  # <answer> <head-label> <base> <subcommand> <body-file>
  local list
  CORTEX_PROVENANCE_PR_N='' CORTEX_PROVENANCE_PR_URLS='' CORTEX_PROVENANCE_PR_NUMBER=''
  CORTEX_PROVENANCE_PR_URL='' CORTEX_PROVENANCE_PR_HEAD='' CORTEX_PROVENANCE_PR_KEY=''
  list=$(jq -c --arg label "$2" --arg base "$3" \
    '[.[] | select(.state == "open" and .head.label == $label and .base.ref == $base)]' "$1" 2>/dev/null) ||
    return 1
  CORTEX_PROVENANCE_PR_N=$(printf '%s\n' "$list" | jq length)
  CORTEX_PROVENANCE_PR_URLS=$(printf '%s\n' "$list" | jq -r '[.[] | .html_url // "?"] | join(", ")')
  [ "$CORTEX_PROVENANCE_PR_N" = 1 ] || return 0
  CORTEX_PROVENANCE_PR_NUMBER=$(printf '%s\n' "$list" | jq -r '.[0].number | numbers')
  CORTEX_PROVENANCE_PR_URL=$(printf '%s\n' "$list" | jq -r '.[0].html_url // ""')
  CORTEX_PROVENANCE_PR_HEAD=$(printf '%s\n' "$list" | jq -r '.[0].head.sha // ""')
  printf '%s\n' "$list" | jq -r '.[0].body // ""' | tr -d '\r' >"$5"
  CORTEX_PROVENANCE_PR_KEY=$(sed -n "s/^<!-- cortex-sync $4 \([0-9a-f]\{40\}\) -->\$/\1/p" "$5" | head -n 1)
}
