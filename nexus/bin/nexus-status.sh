#!/usr/bin/env bash
# nexus-status.sh - read-only report of how Nexus stands against its two upstreams, and of every home and live worker.
#
# Usage: nexus-status.sh [--offline]       (reached as `nexus status`)
#        nexus-status.sh -h | --help
#
#   --offline   ask GitHub nothing; every line that needs GitHub says so
#
# Read-only: it changes no file, no git reference and no setting in any
# repository or home, fetches nothing, contacts no other machine, and starts
# no model, agent or background job. Its only writes are scratch files in a
# temporary folder of its own, removed when it ends, and only when it asks
# GitHub anything.
# Every GitHub request goes through st_gh, which runs `gh api --method GET`
# with an explicit repos/<owner>/<repo> path of the Nexus repository: what
# GitHub knows about the originals is read through that repository (its
# comparison with the original's branch, its two sync pull requests and its
# two sync workflows), never by asking an original's repository.
#
# Output: a first line naming the home and the code root, then one
# "<label>: <value>" line per item, always in this order:
#   nexus revision, nexus repository
#   firstmate source, integrated, detected, pending, sync request,
#     conflicts, last check, failed checks, schedule
#   pstack source, integrated, reviewed, detected, pending, sync request,
#     conflicts, last check, failed checks, schedule
#   workers, then "  worker <id>: ..." for each task record in the home's
#     state/ folder
#   homes, then "  home <id>: ..." for the primary and each registered
#     second-mate home, a home on another commit than the primary flagged
#   machines: how many machines the private layer's list names for
#     `nexus fleet status`, the one command that reads them
#   summary
# In a home with config/nexus-daily-updates the last check, failed checks and
# schedule of both upstreams are that home's own daily check instead of
# GitHub's workflows, read from its record, and three lines follow pstack's:
#   axi tools, plugins, watched tools
# A value this script could not find says "not checked: <reason>"; a value
# that shows the installation broken starts with "broken:".
# nexus/docs/status.md owns what each line means and where its value comes
# from.
#
# Root and home resolve as in nexus-doctor.sh: the code root is the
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
      echo "nexus status: unknown argument '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if ! command -v jq >/dev/null 2>&1; then
  echo "nexus status: broken: jq is not installed, and Firstmate needs it"
  exit 1
fi
if ! git -C "$FM_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "nexus status: broken: $FM_ROOT is not a git working tree"
  exit 1
fi

# The doctor's readers: the default branch and its commit, paths, the
# second-mate registry, and addresses compared as git uses them; upstream's
# reader of task records; and the provenance records, the GitHub address and
# the sync pull requests read as the doctor and the sync read them.
# shellcheck source=bin/fm-ff-lib.sh
. "$CODE_ROOT/bin/fm-ff-lib.sh"
# shellcheck source=bin/fm-role-lib.sh
. "$CODE_ROOT/bin/fm-role-lib.sh"
# shellcheck source=bin/fm-backend.sh
. "$CODE_ROOT/bin/fm-backend.sh"
# shellcheck source=nexus/bin/nexus-provenance-lib.sh
. "$SCRIPT_DIR/nexus-provenance-lib.sh"
# The daily updates' switch and record.
# shellcheck source=nexus/bin/nexus-daily-updates-lib.sh
. "$SCRIPT_DIR/nexus-daily-updates-lib.sh"
# The machine list, read as `nexus fleet status` reads it.
# shellcheck source=nexus/bin/nexus-fleet-lib.sh
. "$SCRIPT_DIR/nexus-fleet-lib.sh"

FM_RECORD_REL=$NEXUS_PROVENANCE_FIRSTMATE
PS_RECORD_REL=$NEXUS_PROVENANCE_PSTACK
PS_BRANCH=$NEXUS_PROVENANCE_PSTACK_BRANCH
PS_INVENTORY_REL=$NEXUS_PROVENANCE_INVENTORY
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

FM_ERR=
ORIGINAL_REPO='' ORIGINAL_BRANCH='' ORIGINAL_ID='' ORIGINAL_OWNER=''
NEXUS_REPO='' NEXUS_BRANCH='' NEXUS_ID='' NEXUS_OWNER='' NEXUS_SLUG=''
ST_GH_HOSTNAME=
GH_NEXUS_REASON=
GH_ORIGINAL_REASON=

# Reads nexus/provenance/firstmate.json. Sets FM_ERR when it cannot be used.
st_read_firstmate_record() {
  local nexus_host
  if ! nexus_provenance_firstmate "$FM_ROOT/$FM_RECORD_REL" "$FM_RECORD_REL"; then
    FM_ERR=$NEXUS_PROVENANCE_REASON
    return 0
  fi
  ORIGINAL_REPO=$NEXUS_PROVENANCE_ORIGINAL_REPO ORIGINAL_BRANCH=$NEXUS_PROVENANCE_ORIGINAL_BRANCH
  ORIGINAL_ID=$NEXUS_PROVENANCE_ORIGINAL_ID
  NEXUS_REPO=$NEXUS_PROVENANCE_NEXUS_REPO NEXUS_BRANCH=$NEXUS_PROVENANCE_NEXUS_BRANCH
  NEXUS_ID=$NEXUS_PROVENANCE_NEXUS_ID
  if nexus_provenance_github "$NEXUS_REPO"; then
    NEXUS_OWNER=$NEXUS_PROVENANCE_OWNER NEXUS_SLUG=$NEXUS_PROVENANCE_SLUG nexus_host=$NEXUS_PROVENANCE_HOST
    [ "$nexus_host" = github.com ] || ST_GH_HOSTNAME=$nexus_host
    if ! nexus_provenance_github "$ORIGINAL_REPO"; then
      GH_ORIGINAL_REASON="the original $ORIGINAL_REPO is not a GitHub address"
    elif [ "$NEXUS_PROVENANCE_HOST" != "$nexus_host" ]; then
      GH_ORIGINAL_REASON="the original is not on $nexus_host, the Nexus repository's host"
    else
      ORIGINAL_OWNER=$NEXUS_PROVENANCE_OWNER
    fi
  else
    GH_NEXUS_REASON="the Nexus repository $NEXUS_REPO is not a GitHub address"
  fi
}

PS_ERR=
PS_REPO='' PS_DIR='' PS_REVIEWED='' PS_REVIEWED_AT='' PS_INTEGRATED='' PS_INTEGRATED_AT='' PS_DETECTED='' PS_DETECTED_TREE=''

# Reads the fields of nexus/provenance/pstack.json this report shows. Sets
# PS_ERR, naming the first field that is wrong, when it cannot be used.
st_read_pstack_record() {
  if ! nexus_provenance_pstack "$FM_ROOT/$PS_RECORD_REL" "$PS_RECORD_REL"; then
    PS_ERR=$NEXUS_PROVENANCE_REASON
    return 0
  fi
  PS_REPO=$NEXUS_PROVENANCE_PS_REPOSITORY PS_DIR=$NEXUS_PROVENANCE_PS_DIRECTORY
  PS_REVIEWED=$NEXUS_PROVENANCE_PS_REVIEWED PS_REVIEWED_AT=$NEXUS_PROVENANCE_PS_REVIEWED_AT
  PS_INTEGRATED=$NEXUS_PROVENANCE_PS_INTEGRATED PS_INTEGRATED_AT=$NEXUS_PROVENANCE_PS_INTEGRATED_AT
  PS_DETECTED=$NEXUS_PROVENANCE_PS_DETECTED PS_DETECTED_TREE=$NEXUS_PROVENANCE_PS_DETECTED_TREE
}

# --- local git -----------------------------------------------------------------

DEFAULT_BRANCH=$(default_branch "$FM_ROOT") || DEFAULT_BRANCH=
PRIMARY=$(primary_head_commit "$FM_ROOT") || PRIMARY=

# st_local_ref <identity> <branch>: finds a remote of the code root whose
# address is <identity>, compared as nexus-doctor.sh compares them, and that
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

# The comparison of Nexus's branch (base) with the original's (head) on the
# Nexus repository. Sets CMP_MERGE_BASE, CMP_NEXUS_TIP, CMP_NEW (the
# original's commits Nexus lacks), or CMP_REASON.
CMP_MERGE_BASE='' CMP_NEXUS_TIP='' CMP_NEW='' CMP_REASON=''
st_compare() {
  local values
  if [ -n "$GH_ORIGINAL_REASON" ]; then
    CMP_REASON=$GH_ORIGINAL_REASON
    return 0
  fi
  if ! st_gh compare "repos/$NEXUS_SLUG/compare/$NEXUS_BRANCH...$ORIGINAL_OWNER:$ORIGINAL_BRANCH" -f per_page=1; then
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
  IFS=$'\t' read -r CMP_MERGE_BASE CMP_NEXUS_TIP CMP_NEW <<EOF
$values
EOF
}

# st_pr <name> <head-label> <sub>: the open pull requests on the Nexus
# repository with that head and Nexus's branch as base, found as
# nexus-sync.sh finds its own. Sets PR_N (empty when not checked, with
# PR_REASON), PR_URL, PR_URLS, PR_HEAD, PR_KEY (the commit its report marker
# names) and leaves its body in $ST_TMP/<name>.body.
st_pr() {
  local name=$1 label=$2 sub=$3
  PR_N='' PR_URL='' PR_URLS='' PR_HEAD='' PR_KEY='' PR_REASON=''
  nexus_provenance_pulls_query "$NEXUS_SLUG" "$NEXUS_BRANCH" "$label"
  if ! st_gh "$name" "${NEXUS_PROVENANCE_PULLS_QUERY[@]}"; then
    PR_REASON=$ST_GH_ERROR
    return 0
  fi
  if ! nexus_provenance_pulls "$ST_TMP/$name.json" "$label" "$NEXUS_BRANCH" "$sub" "$ST_TMP/$name.body"; then
    PR_REASON="GitHub's list of pull requests cannot be read"
    return 0
  fi
  PR_N=$NEXUS_PROVENANCE_PR_N PR_URLS=$NEXUS_PROVENANCE_PR_URLS
  [ "$PR_N" -eq 1 ] || return 0
  PR_URL=$NEXUS_PROVENANCE_PR_URL PR_HEAD=$NEXUS_PROVENANCE_PR_HEAD PR_KEY=$NEXUS_PROVENANCE_PR_KEY
}

# st_workflow <sub> <file>: one sync workflow's state and its recent runs.
# Sets WF_STATE (active, a disabled_* state GitHub names, deleted, missing or
# unknown with WF_REASON), RUNS_LAST and RUNS_FAILED (the two report values),
# RUNS_SCHEDULE (none, recent <time> or late <time>: the newest scheduled
# run), RUNS_NEWEST (skipped, ran or none) or RUNS_REASON.
st_workflow() {
  local sub=$1 file=$2 out
  WF_STATE=unknown WF_REASON='' RUNS_LAST='' RUNS_FAILED='' RUNS_SCHEDULE='' RUNS_NEWEST='' RUNS_REASON=''
  if ! st_gh "workflow-$sub" "repos/$NEXUS_SLUG/actions/workflows/$file"; then
    if [ "$ST_GH_HTTP" = 404 ]; then
      WF_STATE=missing
      RUNS_REASON="$NEXUS_SLUG has no workflow $file"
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
  if ! st_gh "runs-$sub" "repos/$NEXUS_SLUG/actions/workflows/$file/runs" -f per_page=30; then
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
# (yes, no or unknown with VAR_REASON). The workflows compare it with 'on' as
# GitHub compares strings, without regard to letter case, and so does this.
VAR_ON=unknown VAR_REASON=''
st_variable() {
  local value
  if st_gh variable "repos/$NEXUS_SLUG/actions/variables/NEXUS_SYNC"; then
    value=$(jq -r '.value // "" | strings' "$ST_TMP/variable.json" 2>/dev/null || true)
    if [ "$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')" = on ]; then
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
  enable="gh workflow enable $file --repo $NEXUS_SLUG"
  case $WF_STATE in
    missing) printf 'off: %s has no workflow %s' "$NEXUS_SLUG" "$file" ;;
    disabled_fork) printf 'off: disabled, as GitHub does for the scheduled workflows of a new fork until someone enables them: %s' "$enable" ;;
    disabled_inactivity) printf 'off: GitHub disabled it after 60 days without activity in the repository: %s' "$enable" ;;
    disabled_manually) printf 'off: disabled by hand: %s' "$enable" ;;
    deleted) printf 'off: the workflow was deleted' ;;
    active)
      if [ "$VAR_ON" = no ] || { [ "$VAR_ON" = unknown ] && [ "$RUNS_NEWEST" = skipped ]; }; then
        printf 'off: the workflow is enabled, but the repository variable NEXUS_SYNC is not on, so every run is skipped: gh variable set NEXUS_SYNC --body on --repo %s' "$NEXUS_SLUG"
        [ "$VAR_ON" = no ] || printf ' (the variable itself is not checked: %s)' "$VAR_REASON"
        return 0
      fi
      if [ "$VAR_ON" = unknown ] && [ "$RUNS_NEWEST" != ran ]; then
        printf 'not checked: the workflow is enabled, but whether NEXUS_SYNC is on is not: %s' "$VAR_REASON"
        return 0
      fi
      when=${RUNS_SCHEDULE#* }
      case $RUNS_SCHEDULE in
        '') printf 'on: enabled and NEXUS_SYNC is on; its runs are not checked: %s' "$RUNS_REASON" ;;
        none) printf 'on: enabled and NEXUS_SYNC is on; no scheduled run yet' ;;
        recent*) printf 'on: enabled, NEXUS_SYNC is on, and the newest scheduled run started %s' "$when" ;;
        late*) printf 'late: enabled and NEXUS_SYNC is on, but the newest scheduled run started %s, more than two days ago' "$when" ;;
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

# --- the daily updates ---------------------------------------------------------------

ST_DAILY=no
ST_DAILY_NOW=
! nexus_daily_on "$FM_HOME/config" || { ST_DAILY=yes ST_DAILY_NOW=$(date +%s); }

# st_daily_part <part>: one part of the home's record. Sets DP_LAST, DP_FAILED
# and DP_SCHEDULE, the values of an upstream's last check, failed checks and
# schedule lines.
st_daily_part() {
  local out armed=no
  [ ! -f "$STATE_DIR/$NEXUS_DAILY_CHECK.check.sh" ] || [ ! -f "$STATE_DIR/$NEXUS_DAILY_CHECK.check-trust" ] || armed=yes
  DP_LAST='' DP_FAILED='' DP_SCHEDULE=''
  out=$(jq -r --arg part "$1" --argjson now "$ST_DAILY_NOW" --arg armed "$armed" '
    .parts[$part] as $p
    | if ($p.at | type) != "number" then "none: this home has not checked it yet", "none: no check has finished yet",
        (if $armed == "yes" then "on: this home checks it at the next round of its watcher" else "" end)
      else ($p.at | todate) as $at
        | "\({quiet: "nothing to do", waiting: "waiting", news: "needs attention", error: "not checked"}[$p.state] // "unreadable"), by this home at \($at): \($p.text)",
          (if $p.state == "error" then "every check since \($p.since | todate)" else "none since the last success" end),
          (if $armed != "yes" then ""
           elif $now - $p.at > 172800 then "late: this home checked it last at \($at), more than two days ago; its watcher runs only while a session does"
           else "on: this home checks it each day, last at \($at)" end)
      end' "$(nexus_daily_record "$STATE_DIR")" 2>/dev/null) || out=
  if [ -z "$out" ]; then
    out="none: this home has not checked it yet
none: no check has finished yet
$([ "$armed" = no ] || printf "on: this home checks it at the next round of its watcher")"
  fi
  {
    IFS= read -r DP_LAST
    IFS= read -r DP_FAILED
    IFS= read -r DP_SCHEDULE
  } <<EOF || true
$out
EOF
  [ -n "$DP_SCHEDULE" ] ||
    DP_SCHEDULE="off: config/nexus-daily-updates is there, but the watcher's check is not: nexus daily-updates on"
}

# The three lines beside the upstreams': what the daily updates keep, and what
# Firstmate's own check of the watched tools last reported.
st_daily_lines() {
  local record=$STATE_DIR/.tool-updates reported
  st_daily_part tools
  st_say "axi tools" "$DP_LAST"
  st_daily_part plugins
  st_say plugins "$DP_LAST"
  if [ ! -f "$FM_HOME/config/watched-tools.json" ]; then
    st_say "watched tools" "none: this home has no config/watched-tools.json"
  elif [ ! -f "$record" ]; then
    st_say "watched tools" "not checked: bin/fm-tool-update-check.sh has not run in this home; its arm subcommand has the watcher run it"
  else
    reported=$(sed -n 's/^reported=//p' "$record" | head -n 1)
    st_say "watched tools" "${reported:-none has a newer version}"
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
  ST_GH_REASON="the Firstmate provenance record, which holds the Nexus repository's address, is unusable"
elif [ -n "$GH_NEXUS_REASON" ]; then
  ST_GH_REASON=$GH_NEXUS_REASON
else
  trap st_cleanup EXIT
  trap 'exit 1' HUP INT TERM
  ST_TMP=$(mktemp -d "${TMPDIR:-/tmp}/nexus-status.XXXXXX") || ST_GH_REASON="cannot create a temporary folder"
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
st_pr pstack-pulls "$NEXUS_OWNER:$PS_BRANCH" pstack
PS_PR_N=$PR_N PS_PR_URL=$PR_URL PS_PR_URLS=$PR_URLS PS_PR_HEAD=$PR_HEAD PS_PR_KEY=$PR_KEY PS_PR_REASON=$PR_REASON

INV_OK=no INV_REASON=''
if [ "$PS_PR_N" = 1 ]; then
  if [ -z "$PS_PR_HEAD" ]; then
    INV_REASON="GitHub names no head commit for $PS_PR_URL"
  elif ! st_gh inventory "repos/$NEXUS_SLUG/contents/$PS_INVENTORY_REL" \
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
if [ "$ST_DAILY" = yes ]; then
  # The pull request a workflow opens has its checks held for approval, so
  # where this home checks, the workflows are meant to be off.
  st_daily_twice=
  [ "$VAR_ON" != yes ] ||
    st_daily_twice="; GitHub's workflow is on as well, and a pull request it opens has its checks held for approval: gh variable delete NEXUS_SYNC --repo $NEXUS_SLUG"
  st_daily_part firstmate
  FM_SCHEDULE=$DP_SCHEDULE$st_daily_twice
  FM_WF_RUNS_LAST=$DP_LAST FM_WF_RUNS_FAILED=$DP_FAILED FM_WF_RUNS_REASON=
  st_daily_part pstack
  PS_SCHEDULE=$DP_SCHEDULE$st_daily_twice
  PS_WF_RUNS_LAST=$DP_LAST PS_WF_RUNS_FAILED=$DP_FAILED PS_WF_RUNS_REASON=
else
  st_workflow firstmate nexus-sync-firstmate.yml
  FM_SCHEDULE=$(st_schedule_line nexus-sync-firstmate.yml)
  FM_WF_RUNS_LAST=$RUNS_LAST FM_WF_RUNS_FAILED=$RUNS_FAILED FM_WF_RUNS_REASON=$RUNS_REASON
  st_workflow pstack nexus-sync-pstack.yml
  PS_SCHEDULE=$(st_schedule_line nexus-sync-pstack.yml)
  PS_WF_RUNS_LAST=$RUNS_LAST PS_WF_RUNS_FAILED=$RUNS_FAILED PS_WF_RUNS_REASON=$RUNS_REASON
fi

# --- nexus ----------------------------------------------------------------------

echo "nexus status: home $FM_HOME, code root $FM_ROOT"

if [ -z "$PRIMARY" ]; then
  st_say "nexus revision" "broken: the default-branch commit of $FM_ROOT cannot be resolved"
else
  value="$(st_short "$PRIMARY"), $DEFAULT_BRANCH of this home"
  head=$(git -C "$FM_ROOT" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null || true)
  [ -z "$head" ] || [ "$head" = "$PRIMARY" ] || value="$value; the checkout is at $(st_short "$head")"
  st_say "nexus revision" "$value"
fi

if [ -n "$FM_ERR" ]; then
  st_say "nexus repository" "not checked: the Firstmate provenance record is unusable"
elif [ -n "$CMP_NEXUS_TIP" ]; then
  st_say "nexus repository" "$NEXUS_ID $NEXUS_BRANCH at $(st_short "$CMP_NEXUS_TIP"), from GitHub; $(st_relation "$CMP_NEXUS_TIP")"
elif st_local_ref "$NEXUS_ID" "$NEXUS_BRANCH"; then
  tip=$(git -C "$FM_ROOT" rev-parse "$ST_REF^{commit}")
  st_say "nexus repository" "$NEXUS_ID $NEXUS_BRANCH at $(st_short "$tip") in $ST_REF_NAME as$ST_REF_WHEN; $(st_relation "$tip"); GitHub is not checked: ${CMP_REASON:-$ST_GH_REASON}"
else
  st_say "nexus repository" "not checked: $ST_REF_REASON, and ${CMP_REASON:-$ST_GH_REASON}"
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
    st_say "firstmate integrated" "$(st_short "$CMP_MERGE_BASE"), the newest commit of the original's $ORIGINAL_BRANCH in Nexus $NEXUS_BRANCH, from GitHub"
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
        value="$value, and Nexus $NEXUS_BRANCH holds the original's $ORIGINAL_BRANCH"
      elif [ -n "$CMP_NEW" ]; then
        value="$value, though the original has $(st_plural "$CMP_NEW" "commit") Nexus lacks; the next check reports them"
      fi
    elif [ "$FM_PR_N" -gt 1 ]; then
      value="not checked: $FM_PR_N sync pull requests are open ($FM_PR_URLS), which the sync check refuses until a person closes all but one"
    elif [ -z "$FM_PR_KEY" ]; then
      value="not checked: the sync pull request $FM_PR_URL carries no nexus-sync report"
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
      st_say "firstmate pending" "none: Nexus $NEXUS_BRANCH holds every commit of the original's $ORIGINAL_BRANCH, from GitHub"
    else
      st_say "firstmate pending" "$(st_plural "$CMP_NEW" "commit") of the original's $ORIGINAL_BRANCH not in Nexus $NEXUS_BRANCH, from GitHub"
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

  # conflicts, from the report in the pull request's body: its Merge and
  # Integration points lines, in the format nexus/docs/sync.md states
  if [ -z "$FM_PR_N" ]; then
    st_say "firstmate conflicts" "not checked: $FM_PR_REASON"
  elif [ "$FM_PR_N" -eq 0 ]; then
    st_say "firstmate conflicts" "none: no sync pull request is open"
  elif [ "$FM_PR_N" -gt 1 ]; then
    st_say "firstmate conflicts" "not checked: $FM_PR_N sync pull requests are open"
  elif [ -z "$FM_PR_KEY" ]; then
    st_say "firstmate conflicts" "not checked: the sync pull request carries no nexus-sync report"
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
        "\(.skills | length | if . == 1 then "1 skill or principle" else "\(.) skills or principles" end) changed upstream (\(n("added")) added, \(n("removed")) removed, \(n("renamed")) renamed, \(n("changed")) changed, \([.skills[] | select(.status == "new")] | length) of them new to Nexus), \(plural(.adopted_files | length; "adopted file")), \(plural(.dependencies | length; "dependency file")) and \(plural(.other_files | length; "other file")) changed, from \(.from.commit // "" | .[:12]) to \(.to.commit[:12]), in the open proposal"' \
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
[ "$ST_DAILY" = no ] || st_daily_lines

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

# The primary and every home in the registry, as nexus-doctor.sh reads them,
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

# --- machines --------------------------------------------------------------------

# How many machines the private layer's list names. The list is only read
# here: `nexus fleet status` is the one command that contacts a machine.
st_machines() {
  local status=0
  nexus_fleet_list "$FM_HOME" || status=$?
  case $status in
    0) st_say machines "$(st_plural "$NEXUS_FLEET_COUNT" machine) listed in $NEXUS_FLEET_FILE; \`nexus fleet status\` reads them, this report contacts none" ;;
    3) st_say machines "none listed, $NEXUS_FLEET_REASON; \`nexus fleet status\` reads the machines a list names" ;;
    *) st_say machines "broken: $NEXUS_FLEET_REASON" ;;
  esac
}

st_workers
st_homes
st_machines

echo "summary: $(st_plural "$ST_UNCHECKED" line) not fully checked, $ST_BROKEN broken, $(st_plural "$ST_DIFFERENT" home) on another commit than the primary"
[ "$ST_BROKEN" -eq 0 ]
