#!/usr/bin/env bash
# nexus-doctor.sh - read-only check that this home updates from Nexus and from nothing else.
#
# Usage: nexus-doctor.sh [--help]          (reached as `nexus doctor`)
#
# It only reads: no fetch, no network, no git config write, no file write.
# Each check prints one line, `pass <check>: <detail>`, `fail <check>: <detail>`
# or `skip <check>: <detail>` for a check that cannot run from here, then one
# `summary:` line. A `warn <subject>: <detail>` line is about how the home
# starts its tools and not about its updates, so it never changes the exit
# status; the summary counts such lines only when there are any.
#
# Root and home resolve as in bin/fm-update.sh, so the doctor inspects exactly
# what the updater acts on: the code root is the repository two levels above
# this file (FM_ROOT_OVERRIDE replaces it), and the home is FM_HOME, which
# defaults to that root. Run it in the primary home: second-mate homes follow
# the primary and carry no update source of their own.
#
# A home updates from Nexus in one of two layouts, told apart by the remote
# the updater fetches, which the checks below call the update remote:
#   adopted   a Firstmate home that went through the cutover: the update
#             remote is nexus, named by config/self-update-source, and origin
#             stays the original.
#   cloned    a clone of the Nexus repository: there is no
#             config/self-update-source, so the updater follows origin, and
#             origin is Nexus's recorded repository. The update remote is
#             origin.
#
# Checks, in order:
#   provenance    nexus/provenance/firstmate.json in the code root names
#                 the original's and Nexus's repository and branch, each
#                 repository as host/owner/repo, a remote URL, or an absolute
#                 path (a local stand-in), under the rules of
#                 nexus-provenance-lib.sh, which the status command and the
#                 sync share.
#   source        config/self-update-source in the home is the one line
#                 "nexus <branch>", <branch> being Nexus's recorded branch,
#                 under the same parsing rules as bin/fm-update.sh. In a
#                 cloned home there is no such file, and the default branch,
#                 which the updater then follows, is Nexus's recorded branch.
#   address       the update remote resolves to Nexus's recorded repository.
#   not-original  the remote the updater would fetch (the one the settings
#                 file names, or origin when the file is absent) does not
#                 resolve to the original's recorded repository.
#   lineage       the primary's default-branch commit is the last fetched
#                 refs/remotes/<update remote>/<Nexus branch> or an ancestor
#                 of it, which is the fast-forward condition the updater
#                 moves on. It fails when the primary is ahead of that branch
#                 (the branch went backwards, for example by a forced sync) and,
#                 with its own message, when the two share no line of
#                 history (the branch was replaced by another history); in
#                 both the updater reports the home diverged and leaves it.
#                 A reference never fetched is an unknown skip, not a failure.
#   git           three local git settings of the code root:
#                 branch.<default>.remote = <update remote>,
#                 branch.<default>.merge = refs/heads/<Nexus branch>,
#                 pull.ff = only. The cutover sets pull.ff, so a cloned home
#                 where it is unset gets a skip that says so; any other value
#                 fails there too.
#   secondmate    every home registered in the home's data/secondmates.md is
#                 at the primary's default-branch commit; a remote home is
#                 skipped, since only its own host can read it.
#   integration   every file under nexus/integration-points/ in the code root
#                 holds one tab-separated line "<upstream file> <marker> ..."
#                 and that upstream file contains the marker text.
#
#   tools         every tool with a command in the home's
#                 config/watched-tools.json names where its newest version is
#                 published (published, version_url or announce_pattern).
#                 Without that, Firstmate's update check compares nothing for
#                 the tool and says nothing. No list, a tool without a source
#                 and a list that cannot be read are each a skip that says so:
#                 none of them stands in the way of an update.
#
# Before the checks, one `starts:` line shows the command `nexus` starts in
# this home, from config/nexus-primary and config/nexus-primary-args, whose
# format nexus-primary-lib.sh owns. When either cannot be used the line is a
# `warn primary:` with the reason, because `nexus` then starts nothing.
#
# After the checks come the lines about the tools the home's workers start on:
#   warn workers        nexus starts another tool than claude, and
#                       config/crew-harness names none, so a worker launched
#                       without a tool of its own copies the main one.
#   pass allowed-tools  config/nexus-allowed-tools can be read, with the number
#                       of projects it names; a warn when it cannot, because
#                       workers then start on Claude Code only. Without the
#                       file there is no line.
#                       nexus-allowed-tools-lib.sh owns the format.
#   warn secondmate     the list does not reach a registered local home: it has
#                       no list of its own and no parent record leading here.
#
# and, where Grok is installed or nexus starts it, one about the Nexus row:
#   pass grok-row       Grok's settings file has the section that shows the row
#                       of this home; a skip when it does not. nexus-grok.sh
#                       owns the section and the file.
#
# A remote's address is read as git uses it (url.<base>.insteadOf applied)
# and compared with a recorded repository in bin/fm-role-lib.sh's normalized
# form: lowercase host/owner/repo without .git, or for a local path the
# identity of that repository's own origin, so a local copy of the original
# still counts as the original.
#
# A home with neither config/self-update-source nor a remote named nexus,
# whose origin is not Nexus either, has not adopted Nexus: the doctor prints
# one `not adopted:` line instead of failing every check. When the provenance
# record is there but cannot be read, whether origin is Nexus is unknown, so
# the checks run and say so.
#
# Exit status: 0 when no check failed; 1 when at least one failed; 2 for a
# usage error; 3 when the home has not adopted Nexus.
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
    echo "nexus doctor: unknown argument '$1'" >&2
    usage >&2
    exit 2
    ;;
esac

# shellcheck source=bin/fm-ff-lib.sh
. "$CODE_ROOT/bin/fm-ff-lib.sh"
# shellcheck source=bin/fm-role-lib.sh
. "$CODE_ROOT/bin/fm-role-lib.sh"
# shellcheck source=nexus/bin/nexus-provenance-lib.sh
. "$SCRIPT_DIR/nexus-provenance-lib.sh"
# shellcheck source=nexus/bin/nexus-primary-lib.sh
. "$SCRIPT_DIR/nexus-primary-lib.sh"
# shellcheck source=nexus/bin/nexus-allowed-tools-lib.sh
. "$SCRIPT_DIR/nexus-allowed-tools-lib.sh"

SOURCE_FILE=$FM_HOME/config/self-update-source
PROVENANCE_FILE=$FM_ROOT/$NEXUS_PROVENANCE_FIRSTMATE
INTEGRATION_DIR=$FM_ROOT/nexus/integration-points
REGISTRY=$FM_HOME/data/secondmates.md

PASSED=0
FAILED=0
SKIPPED=0
WARNED=0

report() {  # <pass|fail|skip|warn> <check> <detail>
  printf '%s %s: %s\n' "$1" "$2" "$3"
  case "$1" in
    pass) PASSED=$((PASSED + 1)) ;;
    fail) FAILED=$((FAILED + 1)) ;;
    skip) SKIPPED=$((SKIPPED + 1)) ;;
    warn) WARNED=$((WARNED + 1)) ;;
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

echo "nexus doctor: home $FM_HOME, code root $FM_ROOT"

if ! git -C "$FM_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  report fail root "$FM_ROOT is not a git working tree"
  echo "summary: $PASSED passed, $FAILED failed, $SKIPPED skipped"
  exit 1
fi

# --- provenance ------------------------------------------------------------

PROVENANCE_OK=no
PROVENANCE_REASON=
ORIGINAL_ID=
ORIGINAL_BRANCH=
NEXUS_ID=
NEXUS_BRANCH=

read_provenance() {
  if ! command -v jq >/dev/null 2>&1; then
    PROVENANCE_REASON="jq is not installed, so $NEXUS_PROVENANCE_FIRSTMATE cannot be read"
    return 0
  fi
  if ! nexus_provenance_firstmate "$PROVENANCE_FILE" "$NEXUS_PROVENANCE_FIRSTMATE"; then
    PROVENANCE_REASON=$NEXUS_PROVENANCE_REASON
    return 0
  fi
  ORIGINAL_ID=$NEXUS_PROVENANCE_ORIGINAL_ID
  ORIGINAL_BRANCH=$NEXUS_PROVENANCE_ORIGINAL_BRANCH
  NEXUS_ID=$NEXUS_PROVENANCE_NEXUS_ID
  NEXUS_BRANCH=$NEXUS_PROVENANCE_NEXUS_BRANCH
  PROVENANCE_OK=yes
}

check_provenance() {
  if [ "$PROVENANCE_OK" = yes ]; then
    report pass provenance "original $ORIGINAL_ID $ORIGINAL_BRANCH, Nexus $NEXUS_ID $NEXUS_BRANCH"
  else
    report fail provenance "$PROVENANCE_REASON"
  fi
}

# --- layout ----------------------------------------------------------------

# The remote a home of this layout updates from; the header owns the two
# layouts. Exits when the home has neither.
UPDATE_REMOTE=nexus

source_file_absent() {
  [ ! -e "$SOURCE_FILE" ] && [ ! -L "$SOURCE_FILE" ]
}

choose_layout() {
  source_file_absent || return 0
  if [ "$PROVENANCE_OK" = yes ] && [ "$(remote_identity origin)" = "$NEXUS_ID" ]; then
    UPDATE_REMOTE=origin
    return 0
  fi
  ! has_remote nexus || return 0
  if [ "$PROVENANCE_OK" = yes ] || [ ! -e "$PROVENANCE_FILE" ]; then
    echo "not adopted: this home has no config/self-update-source and its repository has no remote named nexus, so its updates do not come from Nexus; nexus/docs/launcher.md describes what adoption adds"
    exit 3
  fi
  UPDATE_REMOTE=origin
}

# --- source ----------------------------------------------------------------

SOURCE_STATE=bad
SOURCE_REMOTE=

check_source() {
  local content lines remote branch extra
  if source_file_absent; then
    SOURCE_STATE=absent
    branch=$(default_branch "$FM_ROOT") || branch="(no default branch)"
    if [ "$UPDATE_REMOTE" != origin ]; then
      report fail source "config/self-update-source is absent, so the updater follows origin"
    elif [ "$PROVENANCE_OK" != yes ]; then
      report fail source "config/self-update-source is absent, so the updater follows origin; whether that is Nexus is not compared, the provenance record is unusable"
    elif [ "$branch" != "$NEXUS_BRANCH" ]; then
      report fail source "config/self-update-source is absent, so the updater follows origin $branch, but Nexus's recorded branch is $NEXUS_BRANCH"
    else
      report pass source "config/self-update-source is absent, so the updater follows origin $branch, and origin is Nexus"
    fi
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
  if [ "$remote" != nexus ]; then
    report fail source "config/self-update-source follows remote '$remote', not nexus"
  elif [ "$PROVENANCE_OK" != yes ]; then
    report fail source "config/self-update-source follows nexus $branch; the branch is not compared, the provenance record is unusable"
  elif [ "$branch" != "$NEXUS_BRANCH" ]; then
    report fail source "config/self-update-source follows nexus $branch, but Nexus's recorded branch is $NEXUS_BRANCH"
  else
    report pass source "config/self-update-source follows nexus $branch"
  fi
}

# --- address and not-original ----------------------------------------------

check_address() {
  local id
  if ! has_remote "$UPDATE_REMOTE"; then
    report fail address "the repository has no remote named $UPDATE_REMOTE"
    return 0
  fi
  id=$(remote_identity "$UPDATE_REMOTE") || id=
  if [ -z "$id" ]; then
    report fail address "the address of remote $UPDATE_REMOTE cannot be read as a repository"
  elif [ "$PROVENANCE_OK" != yes ]; then
    report fail address "remote $UPDATE_REMOTE is $id; not compared, the provenance record is unusable"
  elif [ "$id" = "$NEXUS_ID" ]; then
    report pass address "remote $UPDATE_REMOTE is $id, as recorded"
  else
    report fail address "remote $UPDATE_REMOTE is $id, but the provenance record names $NEXUS_ID"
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
  ref=refs/remotes/$UPDATE_REMOTE/$NEXUS_BRANCH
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
    report fail lineage "the primary is $(commits "$count") ahead of $ref: the Nexus branch went backwards, for example by a forced sync, or the primary holds commits Nexus lacks, so updates will not move this home"
  elif [ "$rc" -eq 1 ]; then
    report fail lineage "the primary (${primary:0:12}) and $ref (${tip:0:12}) share no line of history: the Nexus branch was replaced by another history, for example by a forced fork sync, so updates will not move this home"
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
  check_git_setting "branch.$default.remote" "$UPDATE_REMOTE"
  if [ "$PROVENANCE_OK" = yes ]; then
    check_git_setting "branch.$default.merge" "refs/heads/$NEXUS_BRANCH"
  else
    report fail "git branch.$default.merge" "not compared, the provenance record is unusable"
  fi
  if [ "$UPDATE_REMOTE" = origin ] && ! git -C "$FM_ROOT" config --local --get pull.ff >/dev/null; then
    report skip "git pull.ff" "unset, as git clone leaves it: the cutover sets it, which a clone of Nexus never goes through, and only a git pull typed by hand reads it, not the updater; \`git config pull.ff only\` sets it"
  else
    check_git_setting pull.ff only
  fi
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
  [ "$count" -gt 0 ] || report pass integration "no integration points recorded in nexus/integration-points/"
}

# --- watched tools ---------------------------------------------------------

check_tools() {
  local list=config/watched-tools.json without
  if [ ! -e "$FM_HOME/$list" ]; then
    report skip tools "there is no $list, so no tool is watched for a newer version; nexus/docs/daily-updates.md says what a new home starts from"
    return 0
  fi
  if ! without=$(jq -er '[.tools[] | select(has("command") and
      (has("published") or has("version_url") or has("announce_pattern") | not)) | .name] | join(", ")' \
    "$FM_HOME/$list" 2>/dev/null); then
    report skip tools "$list cannot be read as a list of tools, so none is watched"
  elif [ -n "$without" ]; then
    report skip tools "$list names no published source for $without, so a newer version is never reported; nexus/docs/watched-tools.example.json has the sources"
  else
    report pass tools "every tool in $list names where its newest version is published"
  fi
}

# --- what nexus starts -----------------------------------------------------

show_start() {
  if nexus_primary_read_harness "$FM_HOME/config" && nexus_primary_read_args "$FM_HOME/config"; then
    echo "starts: $NEXUS_PRIMARY_HARNESS${NEXUS_PRIMARY_ARGS[*]+ ${NEXUS_PRIMARY_ARGS[*]}}"
  else
    report warn primary "nexus starts nothing in this home: $NEXUS_PRIMARY_REASON"
  fi
}

# --- the workers' tools ----------------------------------------------------

check_crew_harness() {
  local crew=''
  nexus_primary_read_harness "$FM_HOME/config" || return 0
  [ "$NEXUS_PRIMARY_HARNESS" != claude ] || return 0
  # Read as bin/fm-harness.sh reads it, where an empty file and the word
  # default also mean the main session's own tool.
  [ ! -f "$FM_HOME/config/crew-harness" ] || crew=$(tr -d '[:space:]' < "$FM_HOME/config/crew-harness") || crew=''
  case $crew in
    '' | default)
      report warn workers "nexus starts $NEXUS_PRIMARY_HARNESS and config/crew-harness names no tool, so a worker launched without one copies the main tool; write claude into config/crew-harness to keep workers on Claude Code"
      ;;
  esac
}

check_allowed_tools() {
  local list=$FM_HOME/config/nexus-allowed-tools line home
  [ -e "$list" ] || [ -L "$list" ] || return 0
  if nexus_allowed_tools_read "$list"; then
    report pass allowed-tools "config/nexus-allowed-tools names $NEXUS_ALLOWED_TOOLS_COUNT project(s); every other one stays on Claude Code"
  else
    report warn allowed-tools "$NEXUS_ALLOWED_TOOLS_REASON, so workers start on Claude Code only"
  fi
  [ -f "$REGISTRY" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "- "*) ;; *) continue ;; esac
    # check_secondmates has already named a malformed entry and a missing home.
    secondmate_registry_parse_line "$line" || continue
    home=$SECONDMATE_REGISTRY_HOME
    [ "$SECONDMATE_REGISTRY_REMOTE" -eq 0 ] && [ -d "$home" ] || continue
    nexus_allowed_tools_find "$home"
    [ -n "$NEXUS_ALLOWED_TOOLS_FILE" ] \
      || report warn "secondmate $SECONDMATE_REGISTRY_ID" "config/nexus-allowed-tools does not reach this home, so its workers may start on any tool; copy the list into its config folder"
  done < "$REGISTRY"
}

# --- the row on Grok -------------------------------------------------------

check_grok_row() {
  if ! command -v grok >/dev/null 2>&1; then
    nexus_primary_read_harness "$FM_HOME/config" && [ "$NEXUS_PRIMARY_HARNESS" = grok ] || return 0
  fi
  if "$SCRIPT_DIR/nexus-grok.sh" settings --check 2>/dev/null; then
    report pass grok-row "Grok's settings have the section that shows the Nexus row of this home"
  else
    report skip grok-row "Grok's settings do not have the section that shows the Nexus row of this home; \`nexus grok settings --apply\` adds it"
  fi
}

read_provenance
choose_layout
show_start
check_provenance
check_source
check_address
check_not_original
check_lineage
check_git_settings
check_secondmates
check_integration_points
check_tools
check_crew_harness
check_allowed_tools
check_grok_row

SUMMARY="summary: $PASSED passed, $FAILED failed, $SKIPPED skipped"
[ "$WARNED" -eq 0 ] || SUMMARY="$SUMMARY, $WARNED warned"
echo "$SUMMARY"
[ "$FAILED" -eq 0 ]
