#!/usr/bin/env bash
# cortex-status.sh - read-only report of how Cortex stands against its two upstreams, and of every home and live worker.
#
# Usage: cortex-status.sh [--offline]       (reached as `cortex status`)
#        cortex-status.sh -h | --help
#
#   --offline   ask GitHub nothing; every line that needs GitHub says so
#
# Read-only: it changes no file, no git reference and no setting in any
# repository or home, fetches nothing, and starts no model, agent or
# background job. Its only writes are scratch files in a temporary folder of
# its own, removed when it ends, and only when it asks GitHub anything.
# Every GitHub request goes through st_gh, which runs `gh api --method GET`
# with an explicit repos/<owner>/<repo> path of the Cortex repository: what
# GitHub knows about the originals is read through that repository (its
# comparison with the original's branch, its two sync pull requests and its
# two sync workflows), never by asking an original's repository.
#
# Output: a first line naming the home and the code root, then one
# "<label>: <value>" line per item, always in this order:
#   cortex revision, cortex repository
#   firstmate source, integrated, detected, pending, sync request,
#     conflicts, last check, failed checks, schedule
#   pstack source, integrated, reviewed, detected, pending, sync request,
#     conflicts, last check, failed checks, schedule
#   workers, then "  worker <id>: ..." for each task record in the home's
#     state/ folder
#   homes, then "  home <id>: ..." for the primary and each registered
#     second-mate home, a home on another commit than the primary flagged
#   summary
# A value this script could not find says "not checked: <reason>"; a value
# that shows the installation broken starts with "broken:".
# cortex/docs/status.md owns what each line means and where its value comes
# from.
#
# Root and home resolve as in cortex-doctor.sh: the code root is the
# repository two levels above this file (FM_ROOT_OVERRIDE replaces it), and
# the home is FM_HOME, which defaults to that root. The provenance records are
# read from the code root's working tree, the second-mate registry from the
# home's data/secondmates.md and the task records from the home's state/.
#
# Exit status: 0 when every line was read or marked not checked, offline and
# without any remote included; 1 when a line starts with "broken:"; 2 for a
# usage error. Needs git and jq, and gh for the GitHub lines.
set -eu
export LC_ALL=C

SCRIPT_PATH=${BASH_SOURCE[0]}
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_ROOT="${FM_ROOT_OVERRIDE:-$CODE_ROOT}"
FM_HOME="${FM_HOME:-$FM_ROOT}"

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$SCRIPT_PATH"
}

ST_OFFLINE=no
while [ $# -gt 0 ]; do
  case $1 in
    -h | --help)
      usage
      exit 0
      ;;
    --offline) ST_OFFLINE=yes ;;
    *)
      echo "cortex status: unknown argument '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if ! command -v jq >/dev/null 2>&1; then
  echo "cortex status: broken: jq is not installed, and Firstmate needs it"
  exit 1
fi
if ! git -C "$FM_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "cortex status: broken: $FM_ROOT is not a git working tree"
  exit 1
fi

# The doctor's readers: the default branch and its commit, paths, the
# second-mate registry, and addresses compared as git uses them; and
# upstream's reader of task records.
# shellcheck source=bin/fm-ff-lib.sh
. "$CODE_ROOT/bin/fm-ff-lib.sh"
# shellcheck source=bin/fm-role-lib.sh
. "$CODE_ROOT/bin/fm-role-lib.sh"
# shellcheck source=bin/fm-backend.sh
. "$CODE_ROOT/bin/fm-backend.sh"

FM_RECORD_REL=cortex/provenance/firstmate.json
PS_RECORD_REL=cortex/provenance/pstack.json
PS_BRANCH=sync/pstack
PS_INVENTORY_REL=cortex/provenance/pstack-inventory.json
REGISTRY=$FM_HOME/data/secondmates.md
STATE_DIR=$FM_HOME/state

ST_UNCHECKED=0
ST_BROKEN=0
ST_DIFFERENT=0

# --- output ------------------------------------------------------------------

st_say() {  # <label> <value>: one line of the report
  local value
  value=$(printf '%s' "$2" | tr '\t\r\n' '   ')
  printf '%s: %s\n' "$1" "$value"
  case $value in
    broken:*) ST_BROKEN=$((ST_BROKEN + 1)) ;;
    *'not checked'*) ST_UNCHECKED=$((ST_UNCHECKED + 1)) ;;
  esac
}

st_short() {  # <hash>
  printf '%s' "${1:0:12}"
}

st_plural() {  # <count> <noun>
  if [ "$1" -eq 1 ]; then printf '1 %s' "$2"; else printf '%s %ss' "$1" "$2"; fi
}

# --- the provenance records ----------------------------------------------------

# cortex-doctor.sh's identity of a recorded repository: host/owner/repo, a
# URL, or an absolute path.
st_record_identity() {  # <value>
  case "$1" in
    /* | *://* | *:*) fm_role_remote_identity "$1" ;;
    *) fm_role_remote_identity "https://$1" ;;
  esac
}

# st_github_address <value>: reads a recorded repository the way
# cortex-sync.sh addresses GitHub, host/owner/repo or
# https://host/owner/repo[.git]. Sets ST_A_HOST, ST_A_OWNER and ST_A_SLUG;
# returns 1 for any other form, such as a local path.
st_github_address() {
  local path host rest owner repo part
  path=${1#https://}
  path=${path%/}
  path=${path%.git}
  host=${path%%/*}
  rest=${path#*/}
  owner=${rest%%/*}
  repo=${rest#*/}
  for part in "$host" "$owner" "$repo"; do
    case $part in
      '' | . | .. | *[!A-Za-z0-9._-]*) return 1 ;;
    esac
  done
  [ "$host/$owner/$repo" = "$path" ] || return 1
  ST_A_HOST=$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]')
  ST_A_OWNER=$owner
  ST_A_SLUG=$owner/$repo
}

FM_ERR=
ORIGINAL_REPO='' ORIGINAL_BRANCH='' ORIGINAL_ID='' ORIGINAL_OWNER=''
CORTEX_REPO='' CORTEX_BRANCH='' CORTEX_ID='' CORTEX_OWNER='' CORTEX_SLUG=''
ST_GH_HOSTNAME=
GH_CORTEX_REASON=
GH_ORIGINAL_REASON=

# Reads cortex/provenance/firstmate.json under cortex-doctor.sh's rules. Sets
# FM_ERR when it cannot be used.
st_read_firstmate_record() {
  local file=$FM_ROOT/$FM_RECORD_REL values branch cortex_host
  if [ ! -f "$file" ]; then
    FM_ERR="$FM_RECORD_REL is missing"
    return 0
  fi
  if ! jq empty "$file" >/dev/null 2>&1; then
    FM_ERR="$FM_RECORD_REL is not valid JSON"
    return 0
  fi
  if ! values=$(jq -er '
      [.original.repository, .original.branch, .cortex.repository, .cortex.branch]
      | map(select(type == "string" and length > 0 and (explode | all(. > 32))))
      | if length == 4 then .[] else error("incomplete") end' "$file" 2>/dev/null); then
    FM_ERR="$FM_RECORD_REL must name original.repository, original.branch, cortex.repository and cortex.branch"
    return 0
  fi
  {
    read -r ORIGINAL_REPO
    read -r ORIGINAL_BRANCH
    read -r CORTEX_REPO
    read -r CORTEX_BRANCH
  } <<EOF
$values
EOF
  for branch in "$ORIGINAL_BRANCH" "$CORTEX_BRANCH"; do
    if [ "${branch#-}" != "$branch" ] || ! git check-ref-format --branch "$branch" >/dev/null 2>&1; then
      FM_ERR="$FM_RECORD_REL names '$branch', which is not a branch name"
      return 0
    fi
  done
  ORIGINAL_ID=$(st_record_identity "$ORIGINAL_REPO") || ORIGINAL_ID=
  CORTEX_ID=$(st_record_identity "$CORTEX_REPO") || CORTEX_ID=
  if [ -z "$ORIGINAL_ID" ] || [ -z "$CORTEX_ID" ]; then
    FM_ERR="a repository in $FM_RECORD_REL cannot be read as an address"
    return 0
  fi
  if [ "$ORIGINAL_ID" = "$CORTEX_ID" ]; then
    FM_ERR="$FM_RECORD_REL records $CORTEX_ID as both the original and Cortex"
    return 0
  fi
  if st_github_address "$CORTEX_REPO"; then
    CORTEX_OWNER=$ST_A_OWNER CORTEX_SLUG=$ST_A_SLUG cortex_host=$ST_A_HOST
    [ "$cortex_host" = github.com ] || ST_GH_HOSTNAME=$cortex_host
    if ! st_github_address "$ORIGINAL_REPO"; then
      GH_ORIGINAL_REASON="the original $ORIGINAL_REPO is not a GitHub address"
    elif [ "$ST_A_HOST" != "$cortex_host" ]; then
      GH_ORIGINAL_REASON="the original is not on $cortex_host, the Cortex repository's host"
    else
      ORIGINAL_OWNER=$ST_A_OWNER
    fi
  else
    GH_CORTEX_REASON="the Cortex repository $CORTEX_REPO is not a GitHub address"
  fi
}

PS_ERR=
PS_REPO='' PS_DIR='' PS_REVIEWED='' PS_REVIEWED_AT='' PS_INTEGRATED='' PS_INTEGRATED_AT='' PS_DETECTED='' PS_DETECTED_TREE=''

# Reads the fields of cortex/provenance/pstack.json this report shows, each of
# the type cortex/docs/provenance.md gives it. Sets PS_ERR, naming the first
# field that is wrong, when it cannot be used.
st_read_pstack_record() {
  local file=$FM_ROOT/$PS_RECORD_REL values state
  if [ ! -f "$file" ]; then
    PS_ERR="$PS_RECORD_REL is missing"
    return 0
  fi
  if ! jq empty "$file" >/dev/null 2>&1; then
    PS_ERR="$PS_RECORD_REL is not valid JSON"
    return 0
  fi
  values=$(jq -r '
    def hash: type == "string" and test("^[0-9a-f]{40}$");
    def text: type == "string" and length > 0 and (test("[\t\n\r]") | not);
    def check(f; $what): if (try f catch false) == true then empty else $what end;
    if type != "object" then "error\tis not a JSON object"
    else
      ([check(.format == 1; "format is not 1"),
        check(.repository | text; "repository is not a text"),
        check(.directory | text; "directory is not a text"),
        check(.last_reviewed.commit | hash; "last_reviewed.commit is not a full commit hash"),
        check(.last_reviewed.committed_at | text; "last_reviewed.committed_at is not a date"),
        check(.last_integrated == null
          or ((.last_integrated.commit | hash) and (.last_integrated.committed_at | text));
          "last_integrated is neither null nor a commit with its date"),
        check(.last_detected.commit | hash; "last_detected.commit is not a full commit hash"),
        check(.last_detected.tree | hash; "last_detected.tree is not a full tree hash")] | first) as $bad
      | if $bad then "error\t\($bad)"
        else ["ok", .repository, .directory, .last_reviewed.commit, .last_reviewed.committed_at,
              (.last_integrated.commit // "-"), (.last_integrated.committed_at // "-"),
              .last_detected.commit, .last_detected.tree] | @tsv
        end
    end' "$file" 2>/dev/null) || values="error	cannot be read"
  IFS=$'\t' read -r state PS_REPO PS_DIR PS_REVIEWED PS_REVIEWED_AT PS_INTEGRATED PS_INTEGRATED_AT \
    PS_DETECTED PS_DETECTED_TREE <<EOF
$values
EOF
  if [ "$state" != ok ]; then
    PS_ERR="$PS_RECORD_REL is unusable: $PS_REPO"
    return 0
  fi
  [ "$PS_INTEGRATED" != - ] || PS_INTEGRATED=
}

# --- local git -----------------------------------------------------------------

DEFAULT_BRANCH=$(default_branch "$FM_ROOT") || DEFAULT_BRANCH=
PRIMARY=$(primary_head_commit "$FM_ROOT") || PRIMARY=

# st_local_ref <identity> <branch>: finds a remote of the code root whose
# address is <identity>, compared as cortex-doctor.sh compares them, and that
# has fetched <branch>. Sets ST_REF (the full ref), ST_REF_NAME
# (<remote>/<branch>) and ST_REF_WHEN (" fetched at <time>" from the ref's
# reflog, or " last fetched" when it has none); otherwise returns 1 with ST_REF_REASON.
st_local_ref() {
  local want=$1 branch=$2 remote url id found='' any='' when
  ST_REF='' ST_REF_NAME='' ST_REF_WHEN='' ST_REF_REASON=''
  while IFS= read -r remote; do
    [ -n "$remote" ] || continue
    any=yes
    url=$(git -C "$FM_ROOT" remote get-url "$remote" 2>/dev/null) || continue
    id=$(fm_role_remote_identity "$url" "$FM_ROOT") || id=
    [ "$id" = "$want" ] || continue
    found=$remote
    if git -C "$FM_ROOT" rev-parse -q --verify "refs/remotes/$remote/$branch^{commit}" >/dev/null 2>&1; then
      ST_REF=refs/remotes/$remote/$branch
      ST_REF_NAME=$remote/$branch
      ST_REF_WHEN=" last fetched"
      when=$(TZ=UTC git -C "$FM_ROOT" log -g -n 1 --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=%gd \
        "$ST_REF" 2>/dev/null || true)
      case $when in
        *'@{'*'}')
          when=${when##*@\{}
          ST_REF_WHEN=" fetched at ${when%\}}"
          ;;
      esac
      return 0
    fi
  done <<EOF
$(git -C "$FM_ROOT" remote 2>/dev/null || true)
EOF
  if [ -n "$found" ]; then
    ST_REF_REASON="remote $found has never fetched $branch"
  elif [ -z "$any" ]; then
    ST_REF_REASON="this repository has no remote"
  else
    ST_REF_REASON="no remote of this repository is $want"
  fi
  return 1
}

# st_relation <commit>: how <commit> stands to this home's default-branch commit.
st_relation() {
  local count
  if [ -z "$PRIMARY" ]; then
    printf "this home's commit cannot be read"
  elif [ "$1" = "$PRIMARY" ]; then
    printf "the same commit as this home"
  elif ! git -C "$FM_ROOT" cat-file -e "$1^{commit}" 2>/dev/null; then
    printf 'not fetched into this home yet'
  elif git -C "$FM_ROOT" merge-base --is-ancestor "$PRIMARY" "$1" 2>/dev/null; then
    count=$(git -C "$FM_ROOT" rev-list --count "$PRIMARY..$1")
    printf '%s ahead of this home' "$(st_plural "$count" commit)"
  elif git -C "$FM_ROOT" merge-base --is-ancestor "$1" "$PRIMARY" 2>/dev/null; then
    count=$(git -C "$FM_ROOT" rev-list --count "$1..$PRIMARY")
    printf '%s behind this home' "$(st_plural "$count" commit)"
  else
    printf 'on another line of history than this home'
  fi
}

# --- GitHub ----------------------------------------------------------------------

ST_TMP=
ST_GH_REASON=  # set: no request is made, for this reason

st_cleanup() {
  [ -z "$ST_TMP" ] || rm -rf "${ST_TMP:?}"
}

# st_gh <name> <gh-api-args...>: every GitHub request, always a GET. The
# answer goes to $ST_TMP/<name>.json. On failure ST_GH_ERROR says why and
# ST_GH_HTTP holds the HTTP status; when GitHub answered nothing at all, the
# reason is kept and no later request is made.
st_gh() {
  local name=$1
  shift
  ST_GH_ERROR='' ST_GH_HTTP=''
  if [ -n "$ST_GH_REASON" ]; then
    ST_GH_ERROR=$ST_GH_REASON
    return 1
  fi
  if GH_NO_UPDATE_NOTIFIER=1 GH_PROMPT_DISABLED=1 \
    gh api ${ST_GH_HOSTNAME:+--hostname "$ST_GH_HOSTNAME"} --method GET "$@" \
    >"$ST_TMP/$name.json" 2>"$ST_TMP/$name.err"; then
    return 0
  fi
  ST_GH_ERROR=$(tr -d '\r' <"$ST_TMP/$name.err" | grep -v '^[[:space:]]*$' | head -n 1 || true)
  ST_GH_ERROR=${ST_GH_ERROR#gh: }
  : "${ST_GH_ERROR:=gh gave no reason}"
  case $ST_GH_ERROR in
    *'(HTTP '[0-9][0-9][0-9]')'*)
      ST_GH_HTTP=${ST_GH_ERROR##*'(HTTP '}
      ST_GH_HTTP=${ST_GH_HTTP%%')'*}
      ST_GH_ERROR="GitHub answered $ST_GH_ERROR"
      ;;
    *)
      ST_GH_ERROR="GitHub cannot be reached: $ST_GH_ERROR"
      ST_GH_REASON=$ST_GH_ERROR
      ;;
  esac
  return 1
}

# The comparison of Cortex's branch (base) with the original's (head) on the
# Cortex repository. Sets CMP_MERGE_BASE, CMP_CORTEX_TIP, CMP_NEW (the
# original's commits Cortex lacks), or CMP_REASON.
CMP_MERGE_BASE='' CMP_CORTEX_TIP='' CMP_NEW='' CMP_REASON=''
st_compare() {
  local values
  if [ -n "$GH_ORIGINAL_REASON" ]; then
    CMP_REASON=$GH_ORIGINAL_REASON
    return 0
  fi
  if ! st_gh compare "repos/$CORTEX_SLUG/compare/$CORTEX_BRANCH...$ORIGINAL_OWNER:$ORIGINAL_BRANCH" -f per_page=1; then
    CMP_REASON=$ST_GH_ERROR
    return 0
  fi
  values=$(jq -r '
    def hash: type == "string" and test("^[0-9a-f]{40}$");
    if (.merge_base_commit.sha | hash) and (.base_commit.sha | hash) and (.ahead_by | type) == "number"
    then [.merge_base_commit.sha, .base_commit.sha, (.ahead_by | tostring)] | @tsv
    else "invalid" end' "$ST_TMP/compare.json" 2>/dev/null) || values=invalid
  if [ "$values" = invalid ]; then
    CMP_REASON="GitHub's comparison of the two branches cannot be read"
    return 0
  fi
  IFS=$'\t' read -r CMP_MERGE_BASE CMP_CORTEX_TIP CMP_NEW <<EOF
$values
EOF
}

# st_pr <name> <head-label> <sub>: the open pull requests on the Cortex
# repository with that head and Cortex's branch as base, found as
# cortex-sync.sh finds its own. Sets PR_N (empty when not checked, with
# PR_REASON), PR_URL, PR_URLS, PR_HEAD, PR_KEY (the commit its report marker
# names) and leaves its body in $ST_TMP/<name>.body.
st_pr() {
  local name=$1 label=$2 sub=$3 found=$ST_TMP/$1.open.json
  PR_N='' PR_URL='' PR_URLS='' PR_HEAD='' PR_KEY='' PR_REASON=''
  if ! st_gh "$name" "repos/$CORTEX_SLUG/pulls" -f state=open -f "base=$CORTEX_BRANCH" -f "head=$label" \
    -f per_page=100; then
    PR_REASON=$ST_GH_ERROR
    return 0
  fi
  if ! jq --arg label "$label" --arg base "$CORTEX_BRANCH" \
    '[.[] | select(.state == "open" and .head.label == $label and .base.ref == $base)]' \
    "$ST_TMP/$name.json" >"$found" 2>/dev/null; then
    PR_REASON="GitHub's list of pull requests cannot be read"
    return 0
  fi
  PR_N=$(jq length "$found")
  PR_URLS=$(jq -r '[.[].html_url // "?"] | join(", ")' "$found")
  [ "$PR_N" -eq 1 ] || return 0
  PR_URL=$(jq -r '.[0].html_url // ""' "$found")
  PR_HEAD=$(jq -r '.[0].head.sha // ""' "$found")
  jq -r '.[0].body // ""' "$found" | tr -d '\r' >"$ST_TMP/$name.body"
  PR_KEY=$(sed -n "s/^<!-- cortex-sync $sub \([0-9a-f]\{40\}\) -->\$/\1/p" "$ST_TMP/$name.body" | head -n 1)
}

# st_workflow <sub> <file>: one sync workflow's state and its recent runs.
# Sets WF_STATE (active, a disabled_* state GitHub names, deleted, missing or
# unknown with WF_REASON), RUNS_LAST and RUNS_FAILED (the two report values),
# RUNS_SCHEDULE (none, recent <time> or late <time>: the newest scheduled
# run), RUNS_NEWEST (skipped, ran or none) or RUNS_REASON.
st_workflow() {
  local sub=$1 file=$2 out
  WF_STATE=unknown WF_REASON='' RUNS_LAST='' RUNS_FAILED='' RUNS_SCHEDULE='' RUNS_NEWEST='' RUNS_REASON=''
  if ! st_gh "workflow-$sub" "repos/$CORTEX_SLUG/actions/workflows/$file"; then
    if [ "$ST_GH_HTTP" = 404 ]; then
      WF_STATE=missing
      RUNS_REASON="$CORTEX_SLUG has no workflow $file"
    else
      WF_REASON=$ST_GH_ERROR
      RUNS_REASON=$ST_GH_ERROR
    fi
    return 0
  fi
  WF_STATE=$(jq -r '.state // "" | strings' "$ST_TMP/workflow-$sub.json" 2>/dev/null || true)
  if [ -z "$WF_STATE" ]; then
    WF_STATE=unknown
    WF_REASON="GitHub's answer about $file names no state"
  fi
  if ! st_gh "runs-$sub" "repos/$CORTEX_SLUG/actions/workflows/$file/runs" -f per_page=30; then
    RUNS_REASON=$ST_GH_ERROR
    return 0
  fi
  if ! out=$(jq -r '
      def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
      def started: .run_started_at // .created_at // "an unknown time";
      def link: if (.html_url // "") == "" then "" else ": \(.html_url)" end;
      def failed: .conclusion == "failure" or .conclusion == "timed_out" or .conclusion == "startup_failure";
      (.workflow_runs | if type == "array" then . else error("no runs") end) as $all
      | [$all[] | select(.status == "completed" and .conclusion != "skipped")] as $done
      | (first(range($done | length) as $i | select($done[$i].conclusion == "success") | $i) // null) as $ok
      | [$done[:($ok // ($done | length))][] | select(failed)] as $failed
      | ([$all[] | select(.status != "completed")] | first) as $running
      | ([$all[] | select(.event == "schedule")] | first) as $scheduled
      | (if $running == null then "" else "; a run is \($running.status) since \($running | started)" end) as $active
      | (if ($done | length) == 0 then
           (if ($all | length) == 0 then "none: the workflow has not run yet"
            elif any($all[]; .status == "completed") then "none: every finished run was skipped"
            else "none finished yet" end) + $active
         else
           ($done[0] | "\(.conclusion), started \(started)\(link)")
           + (if $done[0].conclusion == "success" then ""
              elif $ok == null then "; no success in the last \(plural($done | length; "finished run"))"
              else "; the last success started \($done[$ok] | started)" end)
           + $active
         end),
        (if ($done | length) == 0 then "none: no check has finished yet"
         elif ($failed | length) == 0 then
           (if $ok != null then "none since the last success"
            else "none in the last \(plural($done | length; "finished run")), though none succeeded" end)
         else
           "\($failed | length) \(if $ok != null then "since the last success" else "in the last \(plural($done | length; "finished run")), none of them a success" end)"
           + "; the newest, \($failed[0].conclusion), started \($failed[0] | started)\($failed[0] | link)"
         end),
        (if $scheduled == null then "none"
         else ($scheduled | started) as $t
           | (try ($t | fromdateiso8601) catch null) as $s
           | if $s != null and (now - $s) > 172800 then "late \($t)" else "recent \($t)" end
         end),
        (if ($all | length) == 0 then "none" elif $all[0].conclusion == "skipped" then "skipped" else "ran" end)
    ' "$ST_TMP/runs-$sub.json" 2>/dev/null); then
    RUNS_REASON="GitHub's list of runs of $file cannot be read"
    return 0
  fi
  {
    read -r RUNS_LAST
    read -r RUNS_FAILED
    read -r RUNS_SCHEDULE
    read -r RUNS_NEWEST
  } <<EOF
$out
EOF
}

# The repository variable that switches both sync workflows on. Sets VAR_ON
# (yes, no or unknown with VAR_REASON).
VAR_ON=unknown VAR_REASON=''
st_variable() {
  if st_gh variable "repos/$CORTEX_SLUG/actions/variables/CORTEX_SYNC"; then
    if [ "$(jq -r '.value // "" | strings' "$ST_TMP/variable.json" 2>/dev/null || true)" = on ]; then
      VAR_ON=yes
    else
      VAR_ON=no
    fi
  elif [ "$ST_GH_HTTP" = 404 ]; then
    VAR_ON=no
  else
    VAR_REASON=$ST_GH_ERROR
  fi
}

# st_schedule_line <file>: the schedule value from st_workflow and st_variable.
st_schedule_line() {
  local file=$1 enable when
  enable="gh workflow enable $file --repo $CORTEX_SLUG"
  case $WF_STATE in
    missing) printf 'off: %s has no workflow %s' "$CORTEX_SLUG" "$file" ;;
    disabled_fork) printf 'off: disabled, as GitHub does for the scheduled workflows of a new fork until someone enables them: %s' "$enable" ;;
    disabled_inactivity) printf 'off: GitHub disabled it after 60 days without activity in the repository: %s' "$enable" ;;
    disabled_manually) printf 'off: disabled by hand: %s' "$enable" ;;
    deleted) printf 'off: the workflow was deleted' ;;
    active)
      if [ "$VAR_ON" = no ] || { [ "$VAR_ON" = unknown ] && [ "$RUNS_NEWEST" = skipped ]; }; then
        printf 'off: the workflow is enabled, but the repository variable CORTEX_SYNC is not on, so every run is skipped: gh variable set CORTEX_SYNC --body on --repo %s' "$CORTEX_SLUG"
        [ "$VAR_ON" = no ] || printf ' (the variable itself is not checked: %s)' "$VAR_REASON"
        return 0
      fi
      if [ "$VAR_ON" = unknown ] && [ "$RUNS_NEWEST" != ran ]; then
        printf 'not checked: the workflow is enabled, but whether CORTEX_SYNC is on is not: %s' "$VAR_REASON"
        return 0
      fi
      when=${RUNS_SCHEDULE#* }
      case $RUNS_SCHEDULE in
        '') printf 'on: enabled and CORTEX_SYNC is on; its runs are not checked: %s' "$RUNS_REASON" ;;
        none) printf 'on: enabled and CORTEX_SYNC is on; no scheduled run yet' ;;
        recent*) printf 'on: enabled, CORTEX_SYNC is on, and the newest scheduled run started %s' "$when" ;;
        late*) printf 'late: enabled and CORTEX_SYNC is on, but the newest scheduled run started %s, more than two days ago' "$when" ;;
      esac
      ;;
    unknown) printf 'not checked: %s' "$WF_REASON" ;;
    *) printf "not checked: GitHub names the workflow's state '%s'" "$WF_STATE" ;;
  esac
}

st_runs_lines() {  # <upstream> <reason> <last check> <failed checks>
  if [ -n "$2" ]; then
    st_say "$1 last check" "not checked: $2"
    st_say "$1 failed checks" "not checked: $2"
  else
    st_say "$1 last check" "$3"
    st_say "$1 failed checks" "$4"
  fi
}

# --- read everything ---------------------------------------------------------------

st_read_firstmate_record
st_read_pstack_record

if [ "$ST_OFFLINE" = yes ]; then
  ST_GH_REASON="--offline asks GitHub nothing"
elif ! command -v gh >/dev/null 2>&1; then
  ST_GH_REASON="gh is not installed"
elif [ -n "$FM_ERR" ]; then
  ST_GH_REASON="the Firstmate provenance record, which holds the Cortex repository's address, is unusable"
elif [ -n "$GH_CORTEX_REASON" ]; then
  ST_GH_REASON=$GH_CORTEX_REASON
else
  trap st_cleanup EXIT
  trap 'exit 1' HUP INT TERM
  ST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/cortex-status.XXXXXX") || ST_GH_REASON="cannot create a temporary folder"
fi

# Each read below leaves its result or its reason; with ST_GH_REASON set,
# none of them asks GitHub anything.
st_compare
if [ -n "$GH_ORIGINAL_REASON" ]; then
  FM_PR_N='' FM_PR_REASON=$GH_ORIGINAL_REASON
else
  st_pr firstmate-pulls "$ORIGINAL_OWNER:$ORIGINAL_BRANCH" firstmate
  FM_PR_N=$PR_N FM_PR_URL=$PR_URL FM_PR_URLS=$PR_URLS FM_PR_HEAD=$PR_HEAD FM_PR_KEY=$PR_KEY FM_PR_REASON=$PR_REASON
fi
st_pr pstack-pulls "$CORTEX_OWNER:$PS_BRANCH" pstack
PS_PR_N=$PR_N PS_PR_URL=$PR_URL PS_PR_URLS=$PR_URLS PS_PR_HEAD=$PR_HEAD PS_PR_KEY=$PR_KEY PS_PR_REASON=$PR_REASON

INV_OK=no INV_REASON=''
if [ "$PS_PR_N" = 1 ]; then
  if [ -z "$PS_PR_HEAD" ]; then
    INV_REASON="GitHub names no head commit for $PS_PR_URL"
  elif ! st_gh inventory "repos/$CORTEX_SLUG/contents/$PS_INVENTORY_REL" \
    -H 'Accept: application/vnd.github.raw+json' -f "ref=$PS_PR_HEAD"; then
    INV_REASON="the proposal's $PS_INVENTORY_REL cannot be read: $ST_GH_ERROR"
  elif ! jq -e '.format == 1 and (.to.commit | type) == "string" and (.skills | type) == "array"
      and (.adopted_files | type) == "array" and (.dependencies | type) == "array"
      and (.other_files | type) == "array"' "$ST_TMP/inventory.json" >/dev/null 2>&1; then
    INV_REASON="the proposal's $PS_INVENTORY_REL is not a format 1 inventory"
  else
    INV_OK=yes
  fi
fi

st_variable
st_workflow firstmate cortex-sync-firstmate.yml
FM_SCHEDULE=$(st_schedule_line cortex-sync-firstmate.yml)
FM_WF_RUNS_LAST=$RUNS_LAST FM_WF_RUNS_FAILED=$RUNS_FAILED FM_WF_RUNS_REASON=$RUNS_REASON
st_workflow pstack cortex-sync-pstack.yml
PS_SCHEDULE=$(st_schedule_line cortex-sync-pstack.yml)
PS_WF_RUNS_LAST=$RUNS_LAST PS_WF_RUNS_FAILED=$RUNS_FAILED PS_WF_RUNS_REASON=$RUNS_REASON

# --- cortex ----------------------------------------------------------------------

echo "cortex status: home $FM_HOME, code root $FM_ROOT"

if [ -z "$PRIMARY" ]; then
  st_say "cortex revision" "broken: the default-branch commit of $FM_ROOT cannot be resolved"
else
  value="$(st_short "$PRIMARY"), $DEFAULT_BRANCH of this home"
  head=$(git -C "$FM_ROOT" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null || true)
  [ -z "$head" ] || [ "$head" = "$PRIMARY" ] || value="$value; the checkout is at $(st_short "$head")"
  st_say "cortex revision" "$value"
fi

if [ -n "$FM_ERR" ]; then
  st_say "cortex repository" "not checked: the Firstmate provenance record is unusable"
elif [ -n "$CMP_CORTEX_TIP" ]; then
  st_say "cortex repository" "$CORTEX_ID $CORTEX_BRANCH at $(st_short "$CMP_CORTEX_TIP"), from GitHub; $(st_relation "$CMP_CORTEX_TIP")"
elif st_local_ref "$CORTEX_ID" "$CORTEX_BRANCH"; then
  tip=$(git -C "$FM_ROOT" rev-parse "$ST_REF^{commit}")
  st_say "cortex repository" "$CORTEX_ID $CORTEX_BRANCH at $(st_short "$tip") in $ST_REF_NAME as$ST_REF_WHEN; $(st_relation "$tip"); GitHub is not checked: ${CMP_REASON:-$ST_GH_REASON}"
else
  st_say "cortex repository" "not checked: $ST_REF_REASON, and ${CMP_REASON:-$ST_GH_REASON}"
fi

# --- firstmate ---------------------------------------------------------------------

st_firstmate() {
  local reason local_reason local_ok=no tip base count merge points value item
  if [ -n "$FM_ERR" ]; then
    st_say "firstmate source" "broken: $FM_ERR"
    for item in integrated detected pending "sync request" conflicts "last check" "failed checks" schedule; do
      st_say "firstmate $item" "not checked: the Firstmate provenance record is unusable"
    done
    return 0
  fi
  st_say "firstmate source" "$ORIGINAL_ID $ORIGINAL_BRANCH"
  reason=${CMP_REASON:-$ST_GH_REASON}
  if st_local_ref "$ORIGINAL_ID" "$ORIGINAL_BRANCH"; then
    local_ok=yes
    tip=$(git -C "$FM_ROOT" rev-parse "$ST_REF^{commit}")
  fi
  local_reason=$ST_REF_REASON
  if [ -z "$PRIMARY" ]; then
    local_ok=no
    local_reason="this home's commit cannot be read"
  fi

  # integrated
  if [ -n "$CMP_MERGE_BASE" ]; then
    st_say "firstmate integrated" "$(st_short "$CMP_MERGE_BASE"), the newest commit of the original's $ORIGINAL_BRANCH in Cortex $CORTEX_BRANCH, from GitHub"
  elif [ "$local_ok" = yes ] && base=$(git -C "$FM_ROOT" merge-base "$PRIMARY" "$tip" 2>/dev/null); then
    st_say "firstmate integrated" "$(st_short "$base"), the merge base of this home's $DEFAULT_BRANCH and $ST_REF_NAME as$ST_REF_WHEN; GitHub is not checked: $reason"
  elif [ "$local_ok" = yes ]; then
    st_say "firstmate integrated" "none: this home's $DEFAULT_BRANCH shares no history with $ST_REF_NAME; GitHub is not checked: $reason"
  else
    st_say "firstmate integrated" "not checked: $local_reason, and $reason"
  fi

  # detected
  if [ -n "$FM_PR_N" ]; then
    if [ "$FM_PR_N" -eq 0 ]; then
      value="nothing new reported: no sync pull request is open"
      if [ "$CMP_NEW" = 0 ]; then
        value="$value, and Cortex $CORTEX_BRANCH holds the original's $ORIGINAL_BRANCH"
      elif [ -n "$CMP_NEW" ]; then
        value="$value, though the original has $(st_plural "$CMP_NEW" "commit") Cortex lacks; the next check reports them"
      fi
    elif [ "$FM_PR_N" -gt 1 ]; then
      value="not checked: $FM_PR_N sync pull requests are open ($FM_PR_URLS), which the sync check refuses until a person closes all but one"
    elif [ -z "$FM_PR_KEY" ]; then
      value="not checked: the sync pull request $FM_PR_URL carries no cortex-sync report"
    elif [ -z "$FM_PR_HEAD" ]; then
      value="$(st_short "$FM_PR_KEY"), reported by the last check"
    elif [ "$FM_PR_KEY" = "$FM_PR_HEAD" ]; then
      value="$(st_short "$FM_PR_KEY"), reported by the last check and still the head of the original's $ORIGINAL_BRANCH"
    else
      value="$(st_short "$FM_PR_KEY"), reported by the last check; the original's $ORIGINAL_BRANCH has moved to $(st_short "$FM_PR_HEAD") since"
    fi
    st_say "firstmate detected" "$value"
  elif [ "$local_ok" = yes ]; then
    st_say "firstmate detected" "not checked: $FM_PR_REASON; the original's $ORIGINAL_BRANCH was at $(st_short "$tip") in $ST_REF_NAME as$ST_REF_WHEN"
  else
    st_say "firstmate detected" "not checked: $FM_PR_REASON"
  fi

  # pending
  if [ -n "$CMP_NEW" ]; then
    if [ "$CMP_NEW" -eq 0 ]; then
      st_say "firstmate pending" "none: Cortex $CORTEX_BRANCH holds every commit of the original's $ORIGINAL_BRANCH, from GitHub"
    else
      st_say "firstmate pending" "$(st_plural "$CMP_NEW" "commit") of the original's $ORIGINAL_BRANCH not in Cortex $CORTEX_BRANCH, from GitHub"
    fi
  elif [ "$local_ok" = yes ]; then
    count=$(git -C "$FM_ROOT" rev-list --count "$PRIMARY..$tip")
    if [ "$count" -eq 0 ]; then
      st_say "firstmate pending" "none: this home's $DEFAULT_BRANCH holds $ST_REF_NAME as$ST_REF_WHEN; GitHub is not checked: $reason"
    else
      st_say "firstmate pending" "$(st_plural "$count" "commit") of $ST_REF_NAME, as$ST_REF_WHEN, not in this home's $DEFAULT_BRANCH; GitHub is not checked: $reason"
    fi
  else
    st_say "firstmate pending" "not checked: $local_reason, and $reason"
  fi

  # sync request
  if [ -z "$FM_PR_N" ]; then
    st_say "firstmate sync request" "not checked: $FM_PR_REASON"
  elif [ "$FM_PR_N" -eq 0 ]; then
    st_say "firstmate sync request" "none open"
  elif [ "$FM_PR_N" -eq 1 ]; then
    value="$FM_PR_URL, open"
    [ -z "$FM_PR_KEY" ] || value="$value, its report computed at upstream $(st_short "$FM_PR_KEY")"
    st_say "firstmate sync request" "$value"
  else
    st_say "firstmate sync request" "$FM_PR_N open, where the sync check keeps one: $FM_PR_URLS"
  fi

  # conflicts, from the report in the pull request's body
  if [ -z "$FM_PR_N" ]; then
    st_say "firstmate conflicts" "not checked: $FM_PR_REASON"
  elif [ "$FM_PR_N" -eq 0 ]; then
    st_say "firstmate conflicts" "none: no sync pull request is open"
  elif [ "$FM_PR_N" -gt 1 ]; then
    st_say "firstmate conflicts" "not checked: $FM_PR_N sync pull requests are open"
  elif [ -z "$FM_PR_KEY" ]; then
    st_say "firstmate conflicts" "not checked: the sync pull request carries no cortex-sync report"
  else
    merge=$(sed -n 's/^- Merge: //p' "$ST_TMP/firstmate-pulls.body" | head -n 1)
    points=$(sed -n 's/^- Integration points: //p' "$ST_TMP/firstmate-pulls.body" | head -n 1)
    merge=${merge%.}
    points=${points%; see below.}
    points=${points%.}
    if [ -z "$merge" ] || [ -z "$points" ]; then
      st_say "firstmate conflicts" "not checked: the report in $FM_PR_URL has no Merge or Integration points line"
    else
      case $points in
        'none recorded') points="no integration points recorded" ;;
        *) points="integration points $points" ;;
      esac
      case $merge in
        clean) value="merge clean, $points" ;;
        *) value="$merge, $points" ;;
      esac
      case "$merge|$points" in
        'clean|'*'at risk'*) ;;
        'clean|'*) value="none: $value" ;;
      esac
      st_say "firstmate conflicts" "$value (report at upstream $(st_short "$FM_PR_KEY"))"
    fi
  fi

  st_runs_lines firstmate "$FM_WF_RUNS_REASON" "$FM_WF_RUNS_LAST" "$FM_WF_RUNS_FAILED"
  st_say "firstmate schedule" "$FM_SCHEDULE"
}

# --- pstack ------------------------------------------------------------------------

st_pstack() {
  local value parts summary item
  if [ -n "$PS_ERR" ]; then
    st_say "pstack source" "broken: $PS_ERR"
    for item in integrated reviewed detected pending; do
      st_say "pstack $item" "not checked: the pstack provenance record is unusable"
    done
  else
    st_say "pstack source" "$PS_REPO, directory $PS_DIR"
    if [ -n "$PS_INTEGRATED" ]; then
      st_say "pstack integrated" "$(st_short "$PS_INTEGRATED"), committed $PS_INTEGRATED_AT"
    else
      st_say "pstack integrated" "none yet: the record names no integrated commit"
    fi
    st_say "pstack reviewed" "$(st_short "$PS_REVIEWED"), committed $PS_REVIEWED_AT"

    value="$(st_short "$PS_DETECTED"), directory tree $(st_short "$PS_DETECTED_TREE"), in this home's record"
    if [ "$INV_OK" = yes ]; then
      value="$value; the open proposal detects $(jq -r '"\(.to.commit[:12]), directory tree \(.to.tree // "" | .[:12])"' "$ST_TMP/inventory.json")"
    elif [ "$PS_PR_N" = 1 ] && [ -n "$PS_PR_KEY" ]; then
      value="$value; the open proposal detects $(st_short "$PS_PR_KEY")"
    elif [ "$PS_PR_N" = 0 ]; then
      value="$value; no newer change is proposed"
    elif [ -n "$PS_PR_N" ]; then
      value="$value; a newer proposal is not checked: $PS_PR_N proposals are open"
    else
      value="$value; a newer proposal is not checked: $PS_PR_REASON"
    fi
    st_say "pstack detected" "$value"

    parts=''
    if [ "$INV_OK" = yes ]; then
      summary=$(jq -r '
        def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
        def n($c): [.skills[] | select(.change == $c)] | length;
        "\(.skills | length | if . == 1 then "1 skill or principle" else "\(.) skills or principles" end) changed upstream (\(n("added")) added, \(n("removed")) removed, \(n("renamed")) renamed, \(n("changed")) changed, \([.skills[] | select(.status == "new")] | length) of them new to Cortex), \(plural(.adopted_files | length; "adopted file")), \(plural(.dependencies | length; "dependency file")) and \(plural(.other_files | length; "other file")) changed, from \(.from.commit // "" | .[:12]) to \(.to.commit[:12]), in the open proposal"' \
        "$ST_TMP/inventory.json")
      parts=$summary
    elif [ "$PS_PR_N" = 0 ]; then
      parts="no change proposed"
    elif [ "$PS_PR_N" = 1 ]; then
      parts="the open proposal is not checked: $INV_REASON"
    elif [ -n "$PS_PR_N" ]; then
      parts="proposals not checked: $PS_PR_N are open"
    else
      parts="proposals not checked: $PS_PR_REASON"
    fi
    [ "$PS_DETECTED" = "$PS_REVIEWED" ] ||
      parts="$parts; $(st_short "$PS_DETECTED") is detected in this home's record but not reviewed"
    if [ -z "$PS_INTEGRATED" ]; then
      parts="$parts; reviewed $(st_short "$PS_REVIEWED") is not recorded as integrated"
    elif [ "$PS_INTEGRATED" != "$PS_REVIEWED" ]; then
      parts="$parts; reviewed $(st_short "$PS_REVIEWED") is not integrated yet"
    fi
    [ "$parts" != "no change proposed" ] || parts="none: no change proposed, and the reviewed commit is integrated"
    st_say "pstack pending" "$parts"
  fi

  if [ -z "$PS_PR_N" ]; then
    st_say "pstack sync request" "not checked: $PS_PR_REASON"
  elif [ "$PS_PR_N" -eq 0 ]; then
    st_say "pstack sync request" "none open"
  elif [ "$PS_PR_N" -eq 1 ]; then
    value="$PS_PR_URL, open"
    [ -z "$PS_PR_KEY" ] || value="$value, proposing the change detected at $(st_short "$PS_PR_KEY")"
    st_say "pstack sync request" "$value"
  else
    st_say "pstack sync request" "$PS_PR_N open, where the sync check keeps one: $PS_PR_URLS"
  fi

  if [ "$INV_OK" = yes ]; then
    st_say "pstack conflicts" "$(jq -r '
      def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
      (.adopted_files | map("\(.path) (\(.change)\(if .new_path then " to \(.new_path)" else "" end), adapted in \(.local // [] | join(", ")))")) as $files
      | (if .license == "unchanged" or .license == null then "" else "; the license file \(.license)" end) as $license
      | if ($files | length) == 0 then "none: no adopted upstream file changed in the open proposal\($license)"
        else "\(plural($files | length; "adopted upstream file")) changed: \($files[:5] | join(", "))\(if ($files | length) > 5 then ", and \(($files | length) - 5) more" else "" end)\($license)"
        end' "$ST_TMP/inventory.json")"
  elif [ "$PS_PR_N" = 0 ]; then
    st_say "pstack conflicts" "none: no change proposed"
  elif [ "$PS_PR_N" = 1 ]; then
    st_say "pstack conflicts" "not checked: $INV_REASON"
  elif [ -n "$PS_PR_N" ]; then
    st_say "pstack conflicts" "not checked: $PS_PR_N proposals are open"
  else
    st_say "pstack conflicts" "not checked: $PS_PR_REASON"
  fi

  st_runs_lines pstack "$PS_WF_RUNS_REASON" "$PS_WF_RUNS_LAST" "$PS_WF_RUNS_FAILED"
  st_say "pstack schedule" "$PS_SCHEDULE"
}

st_firstmate
st_pstack

# --- workers -------------------------------------------------------------------

# One line per task record in the home's state/ folder: a record exists from a
# worker's launch until its cleanup. Whether its terminal session still runs
# is not asked, so no terminal backend is touched.
st_workers() {
  local meta id kind harness model effort n=0
  if [ ! -d "$STATE_DIR" ]; then
    st_say workers "none: this home has no state folder"
    return 0
  fi
  for meta in "$STATE_DIR"/*.meta; do
    [ -f "$meta" ] && n=$((n + 1))
  done
  if [ "$n" -eq 0 ]; then
    st_say workers "none live: this home has no task record"
    return 0
  fi
  st_say workers "$n live, from the task records in this home's state folder"
  for meta in "$STATE_DIR"/*.meta; do
    [ -f "$meta" ] || continue
    id=${meta##*/}
    id=${id%.meta}
    kind=$(fm_meta_get "$meta" kind)
    harness=$(fm_meta_get "$meta" harness)
    model=$(fm_meta_get "$meta" model)
    effort=$(fm_meta_get "$meta" effort)
    if [ -z "$model" ]; then
      if grep -q '^model=' "$meta" 2>/dev/null; then model=default; else model="not recorded"; fi
    fi
    st_say "  worker $id" "${kind:-kind not recorded}, ${harness:-harness not recorded}, model $model, effort ${effort:-not recorded}"
  done
}

# --- homes -----------------------------------------------------------------------

# The primary and every home in the registry, as cortex-doctor.sh reads them,
# each with the commit it runs.
st_homes() {
  local buffer='' line id home head root_key count=1 different=0 label value
  if [ -n "$PRIMARY" ]; then
    buffer="  home primary"$'\t'"$(st_short "$PRIMARY"), $DEFAULT_BRANCH of $FM_ROOT"$'\n'
  else
    buffer="  home primary"$'\t'"broken: the default-branch commit of $FM_ROOT cannot be resolved"$'\n'
  fi
  if [ -f "$REGISTRY" ]; then
    root_key=$(resolve_path "$FM_ROOT")
    while IFS= read -r line || [ -n "$line" ]; do
      case $line in
        "- "*) ;;
        *) continue ;;
      esac
      if ! secondmate_registry_parse_line "$line"; then
        buffer="$buffer  home registry"$'\t'"broken: malformed entry in data/secondmates.md: $(printf '%s' "$line" | tr '\t' ' ')"$'\n'
        continue
      fi
      id=$SECONDMATE_REGISTRY_ID
      home=$SECONDMATE_REGISTRY_HOME
      if [ "$SECONDMATE_REGISTRY_REMOTE" -eq 1 ]; then
        value="not checked: a remote home on $SECONDMATE_REGISTRY_HOST, readable only from that host"
      elif [ "$(resolve_path "$home")" = "$root_key" ]; then
        continue
      elif [ ! -d "$home" ]; then
        value="broken: its folder $home is missing"
      elif ! head=$(git -C "$home" rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null); then
        value="broken: the commit of $home cannot be read"
      elif [ -z "$PRIMARY" ]; then
        value="$(st_short "$head"), not compared: the primary's commit cannot be read"
      elif [ "$head" = "$PRIMARY" ]; then
        value="$(st_short "$head"), the primary's commit"
      else
        value="$(st_short "$head"), differs from the primary's $(st_short "$PRIMARY")"
        different=$((different + 1))
      fi
      count=$((count + 1))
      buffer="$buffer  home $id"$'\t'"$value"$'\n'
    done <"$REGISTRY"
  fi
  ST_DIFFERENT=$different
  if [ "$different" -eq 0 ]; then
    st_say homes "$(st_plural "$count" home), none on another commit than the primary"
  else
    st_say homes "$(st_plural "$count" home), $different on another commit than the primary"
  fi
  while IFS=$'\t' read -r label value; do
    [ -n "$label" ] || continue
    st_say "$label" "$value"
  done <<EOF2
$buffer
EOF2
}

st_workers
st_homes

echo "summary: $(st_plural "$ST_UNCHECKED" line) not fully checked, $ST_BROKEN broken, $(st_plural "$ST_DIFFERENT" home) on another commit than the primary"
[ "$ST_BROKEN" -eq 0 ]
