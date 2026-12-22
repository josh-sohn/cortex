#!/usr/bin/env bash
# cortex-doctor.sh - read-only check that this home updates from Cortex and from nothing else.
#
# Usage: cortex-doctor.sh [--help]          (reached as `cortex doctor`)
#
# It only reads: no fetch, no network, no git config write, no file write.
# Each check prints one line, `pass <check>: <detail>`, `fail <check>: <detail>`
# or `skip <check>: <detail>` for a check that cannot run from here, then one
# `summary:` line.
#
# Root and home resolve as in bin/fm-update.sh, so the doctor inspects exactly
# what the updater acts on: the code root is the repository two levels above
# this file (FM_ROOT_OVERRIDE replaces it), and the home is FM_HOME, which
# defaults to that root. Run it in the primary home: second-mate homes follow
# the primary and carry no update source of their own.
#
# Checks, in order:
#   provenance    cortex/provenance/firstmate.json in the code root is JSON
#                 naming the original's and Cortex's repository and branch,
#                 each repository as host/owner/repo, a remote URL, or an
#                 absolute path (a local stand-in).
#   source        config/self-update-source in the home is the one line
#                 "cortex <branch>", <branch> being Cortex's recorded branch,
#                 under the same parsing rules as bin/fm-update.sh.
#   address       the remote cortex resolves to Cortex's recorded repository.
#   not-original  the remote the updater would fetch (the one the settings
#                 file names, or origin when the file is absent) does not
#                 resolve to the original's recorded repository.
#   lineage       the primary's default-branch commit is the last fetched
#                 refs/remotes/cortex/<Cortex branch> or an ancestor of it,
#                 which is the fast-forward condition the updater moves on.
#                 It fails when the primary is ahead of that branch (the
#                 branch went backwards, for example by a forced sync) and,
#                 with its own message, when the two share no line of
#                 history (the branch was replaced by another history); in
#                 both the updater reports the home diverged and leaves it.
#                 A reference never fetched is an unknown skip, not a failure.
#   git           three local git settings of the code root:
#                 branch.<default>.remote = cortex,
#                 branch.<default>.merge = refs/heads/<Cortex branch>,
#                 pull.ff = only.
#   secondmate    every home registered in the home's data/secondmates.md is
#                 at the primary's default-branch commit; a remote home is
#                 skipped, since only its own host can read it.
#   integration   every file under cortex/integration-points/ in the code root
#                 holds one tab-separated line "<upstream file> <marker> ..."
#                 and that upstream file contains the marker text.
#
# Addresses are read as git uses them (url.<base>.insteadOf applied) and
# compared in bin/fm-role-lib.sh's normalized form: lowercase host/owner/repo
# without .git, or for a local path the identity of that repository's own
# origin, so a local copy of the original still counts as the original.
#
# A home with neither config/self-update-source nor a remote named cortex has
# not adopted Cortex: the doctor prints one `not adopted:` line instead of
# failing every check.
#
# Exit status: 0 when no check failed; 1 when at least one failed; 2 for a
# usage error; 3 when the home has not adopted Cortex.
set -eu

SCRIPT_PATH=${BASH_SOURCE[0]}
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_ROOT="${FM_ROOT_OVERRIDE:-$CODE_ROOT}"
FM_HOME="${FM_HOME:-$FM_ROOT}"

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$SCRIPT_PATH"
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
  '') [ $# -eq 0 ] || { usage >&2; exit 2; } ;;
  *)
    echo "cortex doctor: unknown argument '$1'" >&2
    usage >&2
    exit 2
    ;;
esac

# shellcheck source=bin/fm-ff-lib.sh
. "$CODE_ROOT/bin/fm-ff-lib.sh"
# shellcheck source=bin/fm-role-lib.sh
. "$CODE_ROOT/bin/fm-role-lib.sh"

SOURCE_FILE=$FM_HOME/config/self-update-source
PROVENANCE_FILE=$FM_ROOT/cortex/provenance/firstmate.json
INTEGRATION_DIR=$FM_ROOT/cortex/integration-points
REGISTRY=$FM_HOME/data/secondmates.md

PASSED=0
FAILED=0
SKIPPED=0

report() {  # <pass|fail|skip> <check> <detail>
  printf '%s %s: %s\n' "$1" "$2" "$3"
  case "$1" in
    pass) PASSED=$((PASSED + 1)) ;;
    fail) FAILED=$((FAILED + 1)) ;;
    skip) SKIPPED=$((SKIPPED + 1)) ;;
  esac
}

# The normalized identity of a recorded repository: host/owner/repo, a URL,
# or an absolute path.
record_identity() {  # <value>
  case "$1" in
    /* | *://* | *:*) fm_role_remote_identity "$1" ;;
    *) fm_role_remote_identity "https://$1" ;;
  esac
}

# The normalized identity of a remote of the code root, as git would fetch it.
# Returns 1 when the remote does not exist.
remote_identity() {  # <remote>
  local url
  url=$(git -C "$FM_ROOT" remote get-url "$1" 2>/dev/null) || return 1
  fm_role_remote_identity "$url" "$FM_ROOT"
}

has_remote() {  # <remote>
  git -C "$FM_ROOT" remote get-url "$1" >/dev/null 2>&1
}

echo "cortex doctor: home $FM_HOME, code root $FM_ROOT"

if ! git -C "$FM_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  report fail root "$FM_ROOT is not a git working tree"
  echo "summary: $PASSED passed, $FAILED failed, $SKIPPED skipped"
  exit 1
fi

if [ ! -e "$SOURCE_FILE" ] && [ ! -L "$SOURCE_FILE" ] && ! has_remote cortex; then
  echo "not adopted: this home has no config/self-update-source and its repository has no remote named cortex, so its updates do not come from Cortex; cortex/docs/launcher.md describes what adoption adds"
  exit 3
fi

# --- provenance ------------------------------------------------------------

PROVENANCE_OK=no
ORIGINAL_ID=
ORIGINAL_BRANCH=
CORTEX_ID=
CORTEX_BRANCH=

check_provenance() {
  local values original_repo cortex_repo
  if ! command -v jq >/dev/null 2>&1; then
    report fail provenance "jq is not installed, so cortex/provenance/firstmate.json cannot be read"
    return 0
  fi
  if [ ! -f "$PROVENANCE_FILE" ]; then
    report fail provenance "cortex/provenance/firstmate.json is missing"
    return 0
  fi
  if ! values=$(jq -er '
      [.original.repository, .original.branch, .cortex.repository, .cortex.branch]
      | map(select(type == "string" and length > 0 and (explode | all(. > 32))))
      | if length == 4 then .[] else error("incomplete") end' "$PROVENANCE_FILE" 2>/dev/null); then
    report fail provenance "cortex/provenance/firstmate.json must name original.repository, original.branch, cortex.repository and cortex.branch"
    return 0
  fi
  {
    read -r original_repo
    read -r ORIGINAL_BRANCH
    read -r cortex_repo
    read -r CORTEX_BRANCH
  } <<EOF
$values
EOF
  ORIGINAL_ID=$(record_identity "$original_repo") || ORIGINAL_ID=
  CORTEX_ID=$(record_identity "$cortex_repo") || CORTEX_ID=
  if [ -z "$ORIGINAL_ID" ] || [ -z "$CORTEX_ID" ]; then
    report fail provenance "a repository in cortex/provenance/firstmate.json cannot be read as an address"
    return 0
  fi
  if [ "$ORIGINAL_ID" = "$CORTEX_ID" ]; then
    report fail provenance "cortex/provenance/firstmate.json records $CORTEX_ID as both the original and Cortex"
    return 0
  fi
  PROVENANCE_OK=yes
  report pass provenance "original $ORIGINAL_ID $ORIGINAL_BRANCH, Cortex $CORTEX_ID $CORTEX_BRANCH"
}

# --- source ----------------------------------------------------------------

SOURCE_STATE=bad
SOURCE_REMOTE=

check_source() {
  local content lines remote branch extra
  if [ ! -e "$SOURCE_FILE" ] && [ ! -L "$SOURCE_FILE" ]; then
    SOURCE_STATE=absent
    report fail source "config/self-update-source is absent, so the updater follows origin"
    return 0
  fi
  if [ -L "$SOURCE_FILE" ] || [ ! -f "$SOURCE_FILE" ] || [ ! -r "$SOURCE_FILE" ]; then
    report fail source "config/self-update-source is not a readable regular file, so the updater stops"
    return 0
  fi
  if ! content=$(cat -- "$SOURCE_FILE"); then
    report fail source "config/self-update-source cannot be read, so the updater stops"
    return 0
  fi
  lines=$(printf '%s\n' "$content" | grep -c '')
  case "$content" in
    *[[:cntrl:]]*) lines=0 ;;
  esac
  read -r remote branch extra <<EOF
$content
EOF
  if [ "$lines" -ne 1 ] || [ -z "$remote" ] || [ -z "$branch" ] || [ -n "$extra" ]; then
    report fail source "config/self-update-source must be exactly one line \"<remote> <branch>\", so the updater stops"
    return 0
  fi
  case "$remote" in
    -* | */*)
      report fail source "config/self-update-source names an invalid remote '$remote', so the updater stops"
      return 0
      ;;
  esac
  if [ "${branch#-}" != "$branch" ] \
    || ! git check-ref-format "refs/heads/$branch" >/dev/null 2>&1; then
    report fail source "config/self-update-source names an invalid branch, so the updater stops"
    return 0
  fi
  if ! has_remote "$remote"; then
    report fail source "config/self-update-source names remote '$remote', which does not exist, so the updater stops"
    return 0
  fi
  SOURCE_STATE=ok
  SOURCE_REMOTE=$remote
  if [ "$remote" != cortex ]; then
    report fail source "config/self-update-source follows remote '$remote', not cortex"
  elif [ "$PROVENANCE_OK" != yes ]; then
    report fail source "config/self-update-source follows cortex $branch; the branch is not compared, the provenance record is unusable"
  elif [ "$branch" != "$CORTEX_BRANCH" ]; then
    report fail source "config/self-update-source follows cortex $branch, but Cortex's recorded branch is $CORTEX_BRANCH"
  else
    report pass source "config/self-update-source follows cortex $branch"
  fi
}

# --- address and not-original ----------------------------------------------

check_address() {
  local id
  if ! has_remote cortex; then
    report fail address "the repository has no remote named cortex"
    return 0
  fi
  id=$(remote_identity cortex) || id=
  if [ -z "$id" ]; then
    report fail address "the address of remote cortex cannot be read as a repository"
  elif [ "$PROVENANCE_OK" != yes ]; then
    report fail address "remote cortex is $id; not compared, the provenance record is unusable"
  elif [ "$id" = "$CORTEX_ID" ]; then
    report pass address "remote cortex is $id, as recorded"
  else
    report fail address "remote cortex is $id, but the provenance record names $CORTEX_ID"
  fi
}

check_not_original() {
  local remote id
  case "$SOURCE_STATE" in
    ok) remote=$SOURCE_REMOTE ;;
    absent) remote=origin ;;
    *)
      report fail not-original "cannot tell: config/self-update-source is unusable"
      return 0
      ;;
  esac
  if ! has_remote "$remote"; then
    report fail not-original "the update source, remote $remote, does not exist"
    return 0
  fi
  id=$(remote_identity "$remote") || id=
  if [ -z "$id" ]; then
    report fail not-original "the address of the update source, remote $remote, cannot be read as a repository"
  elif [ "$PROVENANCE_OK" != yes ]; then
    report fail not-original "the update source is remote $remote at $id; not compared, the provenance record is unusable"
  elif [ "$id" = "$ORIGINAL_ID" ]; then
    report fail not-original "the update source, remote $remote, is the original $id"
  else
    report pass not-original "the update source, remote $remote, is $id, not the original"
  fi
}

# --- lineage ---------------------------------------------------------------

commits() {  # <count>
  if [ "$1" -eq 1 ]; then echo "1 commit"; else echo "$1 commits"; fi
}

# 0 when <older> is an ancestor of <newer>, 1 when it is not, 2 when git
# cannot answer.
is_ancestor() {  # <older> <newer>
  local rc=0
  git -C "$FM_ROOT" merge-base --is-ancestor "$1" "$2" 2>/dev/null || rc=$?
  case "$rc" in
    0 | 1) return "$rc" ;;
    *) return 2 ;;
  esac
}

check_lineage() {
  local ref primary tip rc count
  if [ "$PROVENANCE_OK" != yes ]; then
    report fail lineage "not compared, the provenance record is unusable"
    return 0
  fi
  ref=refs/remotes/cortex/$CORTEX_BRANCH
  if ! primary=$(primary_head_commit "$FM_ROOT"); then
    report fail lineage "the primary's default-branch commit cannot be resolved"
    return 0
  fi
  if ! tip=$(git -C "$FM_ROOT" rev-parse --verify --quiet "$ref^{commit}" 2>/dev/null); then
    report skip lineage "unknown: $ref has never been fetched"
    return 0
  fi
  if [ "$primary" = "$tip" ]; then
    report pass lineage "the primary is at $ref"
    return 0
  fi
  rc=0
  is_ancestor "$primary" "$tip" || rc=$?
  if [ "$rc" -eq 0 ]; then
    count=$(git -C "$FM_ROOT" rev-list --count "$primary..$tip" 2>/dev/null) || count=0
    report pass lineage "$ref is $(commits "$count") ahead of the primary, so the next update fast-forwards it"
    return 0
  fi
  if [ "$rc" -eq 1 ]; then
    rc=0
    is_ancestor "$tip" "$primary" || rc=$?
  fi
  if [ "$rc" -eq 0 ]; then
    count=$(git -C "$FM_ROOT" rev-list --count "$tip..$primary" 2>/dev/null) || count=0
    report fail lineage "the primary is $(commits "$count") ahead of $ref: the Cortex branch went backwards, for example by a forced sync, or the primary holds commits Cortex lacks, so updates will not move this home"
  elif [ "$rc" -eq 1 ]; then
    report fail lineage "the primary (${primary:0:12}) and $ref (${tip:0:12}) share no line of history: the Cortex branch was replaced by another history, for example by a forced fork sync, so updates will not move this home"
  else
    report fail lineage "cannot compare the primary (${primary:0:12}) with $ref (${tip:0:12})"
  fi
}

# --- git settings ----------------------------------------------------------

check_git_setting() {  # <key> <expected>
  local have
  have=$(git -C "$FM_ROOT" config --local --get "$1" 2>/dev/null) || have=
  if [ "$have" = "$2" ]; then
    report pass "git $1" "$have"
  else
    report fail "git $1" "is '${have:-unset}', expected '$2'"
  fi
}

check_git_settings() {
  local default
  if ! default=$(default_branch "$FM_ROOT"); then
    report fail git "the default branch of the code root cannot be determined"
    return 0
  fi
  check_git_setting "branch.$default.remote" cortex
  if [ "$PROVENANCE_OK" = yes ]; then
    check_git_setting "branch.$default.merge" "refs/heads/$CORTEX_BRANCH"
  else
    report fail "git branch.$default.merge" "not compared, the provenance record is unusable"
  fi
  check_git_setting pull.ff only
}

# --- second-mate homes -----------------------------------------------------

check_secondmates() {
  local primary root_key line id home head count=0
  if [ ! -f "$REGISTRY" ]; then
    report pass secondmates "none registered"
    return 0
  fi
  if ! primary=$(primary_head_commit "$FM_ROOT"); then
    report fail secondmates "the primary's default-branch commit cannot be resolved"
    return 0
  fi
  root_key=$(resolve_path "$FM_ROOT")
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "- "*) ;;
      *) continue ;;
    esac
    count=$((count + 1))
    if ! secondmate_registry_parse_line "$line"; then
      report fail "secondmate registry" "malformed entry: $line"
      continue
    fi
    id=$SECONDMATE_REGISTRY_ID
    home=$SECONDMATE_REGISTRY_HOME
    if [ "$SECONDMATE_REGISTRY_REMOTE" -eq 1 ]; then
      report skip "secondmate $id" "remote home on $SECONDMATE_REGISTRY_HOST, readable only from that host"
      continue
    fi
    [ "$(resolve_path "$home")" != "$root_key" ] || continue
    if [ ! -d "$home" ]; then
      report fail "secondmate $id" "home $home is missing"
      continue
    fi
    if ! head=$(git -C "$home" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null); then
      report fail "secondmate $id" "cannot read the commit of $home"
      continue
    fi
    if [ "$head" = "$primary" ]; then
      report pass "secondmate $id" "at the primary's commit ${primary:0:12}"
    else
      report fail "secondmate $id" "at ${head:0:12}, the primary is at ${primary:0:12}"
    fi
  done < "$REGISTRY"
  [ "$count" -gt 0 ] || report pass secondmates "none registered"
}

# --- integration points ----------------------------------------------------

check_integration_points() {
  local f id line rest file marker count=0
  for f in "$INTEGRATION_DIR"/*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    count=$((count + 1))
    id=${f##*/}
    if [ ! -f "$f" ] || [ "$(grep -c . "$f" 2>/dev/null || true)" != 1 ]; then
      report fail "integration $id" "must hold exactly one tab-separated line"
      continue
    fi
    line=$(grep . "$f")
    file=${line%%$'\t'*}
    rest=${line#*$'\t'}
    marker=${rest%%$'\t'*}
    if [ "$rest" = "$line" ] || [ -z "$file" ] || [ -z "$marker" ]; then
      report fail "integration $id" "must start with an upstream file and its marker text, separated by a tab"
      continue
    fi
    case "/$file/" in
      //* | */../*)
        report fail "integration $id" "upstream file '$file' must be a path inside the repository"
        continue
        ;;
    esac
    if [ ! -f "$FM_ROOT/$file" ]; then
      report fail "integration $id" "upstream file $file is missing"
    elif grep -qF -- "$marker" "$FM_ROOT/$file"; then
      report pass "integration $id" "$file carries its marker"
    else
      report fail "integration $id" "$file no longer contains its marker: $marker"
    fi
  done
  [ "$count" -gt 0 ] || report pass integration "no integration points recorded in cortex/integration-points/"
}

check_provenance
check_source
check_address
check_not_original
check_lineage
check_git_settings
check_secondmates
check_integration_points

echo "summary: $PASSED passed, $FAILED failed, $SKIPPED skipped"
[ "$FAILED" -eq 0 ]
