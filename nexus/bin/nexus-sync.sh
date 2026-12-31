#!/usr/bin/env bash
# nexus-sync.sh - detect what changed upstream and report it on the Nexus repository.
#
# One subcommand per upstream, and the two share no state.
#
# Usage: nexus-sync.sh firstmate [--fresh] [--report]     (reached as `nexus sync firstmate`)
#        nexus-sync.sh pstack [--fresh] [--report]
#        nexus-sync.sh -h | --help
#
#   --fresh    compares with Nexus's branch as its repository holds it now,
#              fetched by address into a temporary ref, instead of this
#              clone's local branch, which in a home is only as new as the
#              home's last update
#   --report   stops once the report is computed: asks GitHub nothing, opens
#              and changes no pull request and pushes nothing. The two sync
#              workflows run it so, because no workflow may open one
#
#   firstmate  compares the original Firstmate branch with Nexus's branch and
#              keeps one sync pull request on the Nexus repository, head the
#              original's branch, whose body is the report: the new commits,
#              whether they merge cleanly, and for each conflicting file the
#              integration point it carries, the Nexus behavior at stake and
#              a recommended resolution. It pushes nothing and merges nothing.
#   pstack     compares upstream's pstack directory with the last detected
#              one; when it changed, it commits the change inventory and the
#              new "last detected" fields onto the branch sync/pstack, pushes
#              that branch to the Nexus repository and keeps one proposal
#              pull request for it. No other field of the record and no
#              adapted text is ever changed.
#
# Both take the Nexus repository's address and branch from
# nexus/provenance/firstmate.json, never from a git remote name, and refuse a
# record under which they would address an upstream. Every git command that
# reaches another repository goes through cs_net, and every GitHub request
# through cs_gh (gh api, always with an explicit repos/<owner>/<repo> path).
# Upstream is read by hash only. The clone this script belongs to keeps its
# working tree, index, branches and configuration: only new objects and
# temporary refs under refs/nexus-sync/, removed on exit, are written there.
#
# Output: one result line on stdout. A failure prints one line on stderr,
# "nexus-sync <subcommand>: <what failed>", and changes nothing. A run that
# computes a report (the pull request body) also writes it to the file
# NEXUS_SYNC_REPORT names, before any GitHub request or push, so a refused
# pull request still leaves the report for its caller.
#
# Exit status: 0 done, including "nothing new" and a reported conflict;
# 1 a fetch, push or GitHub request failed or was refused, or an input is not
# usable; 2 usage error.
#
# Environment:
#   NEXUS_SYNC_FIRSTMATE_RECORD   the Firstmate provenance record to read
#                                 instead of nexus/provenance/firstmate.json
#                                 in this clone
#   NEXUS_SYNC_REPORT             a file the computed report is written to,
#                                 replacing what it held; unset or empty
#                                 writes none, and a run that computes no
#                                 report leaves the file as it was
#
# nexus/docs/sync.md owns what each subcommand reads, writes and guarantees,
# the report's stable lines, the inventory format, and how a person reviews an
# update. Both records are checked, and the addresses in them and the pull
# requests read, by nexus-provenance-lib.sh, which the doctor and the status
# command share; this script reads a pstack record itself only to compare a
# proposal's repository and directory with main's, to build the inventory, and
# to write last_detected and see that no other field changed.
# Needs git 2.38 or newer, jq, and gh for the GitHub part. Starts no model, no
# agent and no background job.
set -eu
export LC_ALL=C

CS_SCRIPT=${BASH_SOURCE[0]}
CS_ROOT=$(CDPATH='' cd -P -- "$(dirname -- "$CS_SCRIPT")/../.." && pwd -P)
# shellcheck source=nexus/bin/nexus-provenance-lib.sh
. "$(dirname -- "$CS_SCRIPT")/nexus-provenance-lib.sh"
CS_FIRSTMATE_RECORD=${NEXUS_SYNC_FIRSTMATE_RECORD:-$CS_ROOT/$NEXUS_PROVENANCE_FIRSTMATE}
CS_SUB=
CS_FRESH=no
CS_REPORT_ONLY=no
CS_TMP=
CS_REFS=refs/nexus-sync/$$

PS_BRANCH=$NEXUS_PROVENANCE_PSTACK_BRANCH
PS_RECORD=$NEXUS_PROVENANCE_PSTACK
PS_INVENTORY=$NEXUS_PROVENANCE_INVENTORY

# Base names of the files whose change the pstack inventory lists as a
# changed dependency, wherever they sit in the directory; requirements*.txt
# counts too.
PS_DEPENDENCY_FILES='[
  ".mise.toml", ".node-version", ".nvmrc", ".python-version", ".tool-versions",
  "Cargo.lock", "Cargo.toml", "Gemfile", "Gemfile.lock", "Pipfile", "Pipfile.lock",
  "bun.lock", "bun.lockb", "deno.json", "deno.jsonc", "deno.lock", "go.mod", "go.sum",
  "marketplace.json", "mise.toml", "npm-shrinkwrap.json", "package-lock.json",
  "package.json", "plugin.json", "pnpm-lock.yaml", "pnpm-workspace.yaml",
  "poetry.lock", "pyproject.toml", "setup.cfg", "setup.py", "uv.lock", "yarn.lock"
]'

usage() {
  sed -n '2,${/^#/!q;p;}' "$CS_SCRIPT" | sed 's/^# \{0,1\}//'
}

die() {  # <message>: print it as one line on stderr and exit 1
  printf 'nexus-sync%s: %s\n' "${CS_SUB:+ $CS_SUB}" "$(printf '%s' "$1" | tr '\r\n' '  ')" >&2
  exit 1
}

die_usage() {  # <message>
  printf 'nexus-sync: %s\n' "$1" >&2
  echo "usage: nexus-sync.sh firstmate|pstack [--fresh] [--report] (see --help)" >&2
  exit 2
}

cs_cleanup() {
  local ref
  [ -n "$CS_TMP" ] || return 0
  git -C "$CS_ROOT" for-each-ref --format='%(refname)' "$CS_REFS" 2>/dev/null |
    while IFS= read -r ref; do
      git -C "$CS_ROOT" update-ref -d "$ref" 2>/dev/null || true
    done
  rm -rf "${CS_TMP:?}"
}

cs_short() {  # <hash>
  printf '%s' "${1:0:12}"
}

cs_code() {  # <text>: the text as a Markdown code span
  # shellcheck disable=SC2016 # The backticks are Markdown, not command substitution.
  case $1 in
    *'`'*) printf '`` %s ``' "$1" ;;
    *) printf '`%s`' "$1" ;;
  esac
}

cs_plural() {  # <count> <noun>
  if [ "$1" -eq 1 ]; then printf '1 %s' "$2"; else printf '%s %ss' "$1" "$2"; fi
}

cs_sentence() {  # <text> [<fallback>]: the text, or the fallback, ending in a full stop
  local text=${1:-${2:-}}
  case $text in
    *. | *'!' | *'?') printf '%s' "$text" ;;
    *) printf '%s.' "$text" ;;
  esac
}

cs_last_line() {  # <file>: its last non-blank line, without git's "fatal: " or "error: "
  local line
  line=$(tr -d '\r' <"$1" | grep -v '^[[:space:]]*$' | tail -n 1 || true)
  line=${line#fatal: }
  line=${line#error: }
  printf '%s' "${line:-no error message}"
}

# --- the two calls that leave this machine ----------------------------------

# cs_net <git-args...>: every git command that reaches another repository
# (clone, fetch, ls-remote, push). On failure CS_NET_ERROR holds git's last
# line.
cs_net() {
  CS_NET_ERROR=
  if git "$@" 2>"$CS_TMP/net.err"; then
    return 0
  fi
  CS_NET_ERROR=$(cs_last_line "$CS_TMP/net.err")
  return 1
}

# cs_gh <gh-api-args...>: every GitHub request. On failure CS_GH_ERROR holds
# gh's last line and the reasons GitHub's answer lists.
cs_gh() {
  local details
  CS_GH_ERROR=
  if gh api ${CS_GH_HOSTNAME:+--hostname "$CS_GH_HOSTNAME"} "$@" >"$CS_TMP/gh.out" 2>"$CS_TMP/gh.err"; then
    cat "$CS_TMP/gh.out"
    return 0
  fi
  CS_GH_ERROR=$(cs_last_line "$CS_TMP/gh.err")
  # gh's line names only the kind of refusal, such as "Validation Failed"; the
  # reasons are in the answer's list of errors.
  details=$(jq -r '[.errors[]? | if type == "string" then .
      else .message // ([.resource, .field, .code] | map(strings) | join(" ")) end] | join("; ")' \
    "$CS_TMP/gh.out" 2>/dev/null || true)
  [ -z "$details" ] || CS_GH_ERROR="$CS_GH_ERROR: $details"
  return 1
}

# --- addresses ---------------------------------------------------------------

# cs_address <value> <field>: reads a recorded repository with
# nexus_provenance_github into CS_A_URL (the address git uses), CS_A_OWNER,
# CS_A_SLUG (owner/repo) and CS_A_ID (lowercase host/owner/repo); any other
# form stops the run.
cs_address() {
  nexus_provenance_github "$1" ||
    die "$2 must be host/owner/repo or https://host/owner/repo, not '$1'"
  CS_A_URL=$NEXUS_PROVENANCE_URL
  CS_A_OWNER=$NEXUS_PROVENANCE_OWNER
  CS_A_SLUG=$NEXUS_PROVENANCE_SLUG
  CS_A_ID=$NEXUS_PROVENANCE_ID
}

cs_show_path() {  # <path>: relative to the clone when inside it
  case $1 in
    "$CS_ROOT"/*) printf '%s' "${1#"$CS_ROOT"/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# Reads both repositories from the Firstmate provenance record and finds
# Nexus's branch, in this clone or, with --fresh, in its repository. Sets
# CS_ORIG_URL, CS_ORIG_OWNER, CS_ORIG_ID, CS_ORIG_BRANCH, CS_NEXUS_URL,
# CS_NEXUS_SLUG, CS_NEXUS_OWNER, CS_NEXUS_ID, CS_NEXUS_BRANCH,
# CS_GH_HOSTNAME and CS_MAIN.
cs_read_addresses() {
  local shown
  shown=$(cs_show_path "$CS_FIRSTMATE_RECORD")
  nexus_provenance_firstmate "$CS_FIRSTMATE_RECORD" "$shown" || die "$NEXUS_PROVENANCE_REASON"
  CS_ORIG_BRANCH=$NEXUS_PROVENANCE_ORIGINAL_BRANCH CS_NEXUS_BRANCH=$NEXUS_PROVENANCE_NEXUS_BRANCH
  cs_address "$NEXUS_PROVENANCE_ORIGINAL_REPO" original.repository
  CS_ORIG_URL=$CS_A_URL CS_ORIG_OWNER=$CS_A_OWNER CS_ORIG_ID=$CS_A_ID
  cs_address "$NEXUS_PROVENANCE_NEXUS_REPO" nexus.repository
  CS_NEXUS_URL=$CS_A_URL CS_NEXUS_SLUG=$CS_A_SLUG CS_NEXUS_OWNER=$CS_A_OWNER CS_NEXUS_ID=$CS_A_ID
  # GitHub requests go to the Nexus repository's host; gh's default is github.com.
  CS_GH_HOSTNAME=
  [ "${CS_NEXUS_ID%%/*}" = github.com ] || CS_GH_HOSTNAME=${CS_NEXUS_ID%%/*}
  if [ "$CS_FRESH" = yes ]; then
    cs_net -C "$CS_ROOT" fetch --quiet --no-tags --no-write-fetch-head "$CS_NEXUS_URL" \
      "+refs/heads/$CS_NEXUS_BRANCH:$CS_REFS/nexus" ||
      die "cannot fetch branch $CS_NEXUS_BRANCH of $CS_NEXUS_ID: $CS_NET_ERROR"
    CS_MAIN=$(git -C "$CS_ROOT" rev-parse --verify "$CS_REFS/nexus^{commit}")
    return 0
  fi
  CS_MAIN=$(git -C "$CS_ROOT" rev-parse -q --verify "refs/heads/$CS_NEXUS_BRANCH^{commit}") ||
    die "this clone has no local branch $CS_NEXUS_BRANCH, the Nexus branch $shown names"
}

# cs_deliver_report <body-file>: writes the computed report to the file
# NEXUS_SYNC_REPORT names, when it names one. Called before any GitHub
# request or push, so a report that cannot be written stops the run before it
# has changed anything, and one that was written survives a refused request.
cs_deliver_report() {
  [ -n "${NEXUS_SYNC_REPORT:-}" ] || return 0
  cat "$1" 2>/dev/null >"$NEXUS_SYNC_REPORT" ||
    die "cannot write the report to $NEXUS_SYNC_REPORT, the file NEXUS_SYNC_REPORT names"
}

# What a run with --report says where another names its pull request.
CS_REPORTED="report only, no pull request opened or changed"

# --- GitHub: one pull request per subcommand ----------------------------------

# cs_pr_lookup <head-label>: finds the open pull request on the Nexus
# repository with that head and Nexus's branch as base. Sets CS_PR_NUMBER
# (empty when there is none), CS_PR_URL and CS_PR_KEY, the commit its report
# marker names. More than one is refused: a person decides which to keep.
cs_pr_lookup() {
  local label=$1
  command -v gh >/dev/null 2>&1 || die "gh is not installed; it is needed to keep the pull request on $CS_NEXUS_ID"
  nexus_provenance_pulls_query "$CS_NEXUS_SLUG" "$CS_NEXUS_BRANCH" "$label"
  cs_gh --method GET "${NEXUS_PROVENANCE_PULLS_QUERY[@]}" >"$CS_TMP/pulls.json" ||
    die "cannot list the pull requests of $CS_NEXUS_ID: $CS_GH_ERROR"
  nexus_provenance_pulls "$CS_TMP/pulls.json" "$label" "$CS_NEXUS_BRANCH" "$CS_SUB" "$CS_TMP/pull.body" ||
    die "GitHub did not answer with a list of pull requests of $CS_NEXUS_ID"
  CS_PR_NUMBER='' CS_PR_URL='' CS_PR_KEY=''
  case $NEXUS_PROVENANCE_PR_N in
    0) ;;
    1)
      CS_PR_NUMBER=$NEXUS_PROVENANCE_PR_NUMBER
      [ -n "$CS_PR_NUMBER" ] || die "GitHub listed a pull request of $CS_NEXUS_ID without a number"
      CS_PR_URL=$NEXUS_PROVENANCE_PR_URL
      CS_PR_KEY=$NEXUS_PROVENANCE_PR_KEY
      ;;
    *)
      die "$NEXUS_PROVENANCE_PR_N open pull requests of $CS_NEXUS_ID have head $label and base $CS_NEXUS_BRANCH ($NEXUS_PROVENANCE_PR_URLS); close all but one and run again"
      ;;
  esac
}

# cs_pr_write <head-label> <title> <key> <body-file>: opens the pull request
# when cs_pr_lookup found none, rewrites its body when its marker names a
# commit other than <key>, and otherwise leaves it alone. Sets CS_PR_URL and
# CS_PR_ACTION (opened, updated or unchanged); returns 1 with CS_PR_ERROR set
# when the request fails.
# maintainer_can_modify is sent as false because GitHub takes a missing value as
# true, and refuses to let someone grant edits to a head they cannot push to:
# the original's branch.
cs_pr_write() {
  local request=$CS_TMP/request.json response=$CS_TMP/response.json
  CS_PR_ERROR=
  if [ -z "$CS_PR_NUMBER" ]; then
    jq -n --arg title "$2" --arg head "$1" --arg base "$CS_NEXUS_BRANCH" --rawfile body "$4" \
      '{title: $title, head: $head, base: $base, body: $body, maintainer_can_modify: false}' >"$request"
    if ! cs_gh --method POST "repos/$CS_NEXUS_SLUG/pulls" --input "$request" >"$response"; then
      CS_PR_ERROR="cannot open a pull request on $CS_NEXUS_ID: $CS_GH_ERROR"
      return 1
    fi
    CS_PR_URL=$(jq -r '.html_url // ""' "$response" 2>/dev/null || true)
    CS_PR_ACTION=opened
  elif [ "$CS_PR_KEY" != "$3" ]; then
    jq -n --rawfile body "$4" '{body: $body}' >"$request"
    if ! cs_gh --method PATCH "repos/$CS_NEXUS_SLUG/pulls/$CS_PR_NUMBER" --input "$request" >"$response"; then
      CS_PR_ERROR="cannot update ${CS_PR_URL:-pull request $CS_PR_NUMBER of $CS_NEXUS_ID}: $CS_GH_ERROR"
      return 1
    fi
    CS_PR_ACTION=updated
  else
    CS_PR_ACTION=unchanged
  fi
  [ -n "$CS_PR_URL" ] || CS_PR_URL="pull request of $CS_NEXUS_ID (GitHub gave no address)"
}

# --- firstmate ---------------------------------------------------------------

# cs_merge <tip>: merges Nexus's branch with <tip> in memory only. Sets
# CS_MERGED (the merged tree, with conflict markers in conflicting files) and,
# for each conflicting path i < CF_N, CF_PATH[i] and CF_KIND[i] (the
# conflict types git names, such as contents or modify/delete).
cs_merge() {
  local out=$CS_TMP/merge.out status=0 field section=tree remaining=0 kind i j n_group
  local -a group
  git -C "$CS_ROOT" merge-tree --write-tree -z --name-only "$CS_MAIN" "$1" >"$out" 2>"$CS_TMP/merge.err" ||
    status=$?
  case $status in
    0 | 1) ;;
    *) die "git merge-tree failed: $(cs_last_line "$CS_TMP/merge.err")" ;;
  esac
  CS_MERGED='' CF_N=0 n_group=0 kind=''
  while IFS= read -r -d '' field; do
    case $section in
      tree) CS_MERGED=$field section=paths ;;
      paths)
        if [ -z "$field" ]; then
          section=count
        else
          CF_PATH[CF_N]=$field CF_KIND[CF_N]=
          CF_N=$((CF_N + 1))
        fi
        ;;
      count)
        # Each message: a path count, that many paths, a type and a text.
        [ -n "$field" ] || continue
        remaining=$field n_group=0 section=group
        ;;
      group)
        if [ "$remaining" -gt 0 ]; then
          group[n_group]=$field
          n_group=$((n_group + 1))
          remaining=$((remaining - 1))
          continue
        fi
        section=text
        case $field in
          'CONFLICT ('*')')
            kind=${field#"CONFLICT ("}
            kind=${kind%")"}
            ;;
          *) kind= ;;
        esac
        ;;
      text)
        section=count
        [ -n "$kind" ] || continue
        j=0
        while [ "$j" -lt "$n_group" ]; do
          i=0
          while [ "$i" -lt "$CF_N" ]; do
            if [ "${CF_PATH[i]}" = "${group[j]}" ]; then
              case ", ${CF_KIND[i]}, " in
                *", $kind, "*) ;;
                ", , ") CF_KIND[i]=$kind ;;
                *) CF_KIND[i]="${CF_KIND[i]}, $kind" ;;
              esac
            fi
            i=$((i + 1))
          done
          j=$((j + 1))
        done
        ;;
    esac
  done <"$out"
  [ -n "$CS_MERGED" ] || die "git merge-tree printed no merged tree"
  [ "$status" -eq 0 ] || [ "$CF_N" -gt 0 ] || die "git merge-tree reported a conflict without naming a file"
}

# cs_integration_points: reads nexus/integration-points/ in Nexus's branch.
# For each point i < IP_N sets IP_ID, IP_FILE, IP_MARKER, IP_PURPOSE,
# IP_TEST, and IP_ERROR (empty when the point could be read).
cs_integration_points() {
  local dir="$CS_MAIN:nexus/integration-points" entry meta type oid content lines line rest
  local file marker purpose owning_test error
  IP_N=0
  [ "$(git -C "$CS_ROOT" cat-file -t "$dir" 2>/dev/null || true)" = tree ] || return 0
  git -C "$CS_ROOT" ls-tree -z "$dir" >"$CS_TMP/points"
  while IFS= read -r -d '' entry; do
    meta=${entry%%$'\t'*}
    type=${meta#* }
    type=${type%% *}
    oid=${meta##* }
    file='' marker='' purpose='' owning_test='' error=''
    if [ "$type" != blob ]; then
      error="it is not a file"
    else
      content=$(git -C "$CS_ROOT" cat-file blob "$oid" | tr -d '\r')
      lines=$(printf '%s\n' "$content" | grep -c . || true)
      line=$(printf '%s\n' "$content" | grep . | head -n 1 || true)
      file=${line%%$'\t'*}
      rest=${line#*$'\t'}
      marker=${rest%%$'\t'*}
      if [ "$lines" != 1 ]; then
        error="it does not hold exactly one line"
      elif [ "$rest" = "$line" ] || [ -z "$file" ] || [ -z "$marker" ]; then
        error="it does not start with an upstream file and its marker text, separated by a tab"
      else
        case "/$file/" in
          //* | */../* | */./*) error="its upstream file '$file' is not a path inside the repository" ;;
        esac
        if [ "$rest" != "$marker" ]; then
          rest=${rest#*$'\t'}
          purpose=${rest%%$'\t'*}
          if [ "$rest" != "$purpose" ]; then
            owning_test=${rest#*$'\t'}
            owning_test=${owning_test%%$'\t'*}
          fi
        fi
      fi
    fi
    IP_ID[IP_N]=${entry#*$'\t'} IP_FILE[IP_N]=$file IP_MARKER[IP_N]=$marker
    IP_PURPOSE[IP_N]=$purpose IP_TEST[IP_N]=$owning_test IP_ERROR[IP_N]=$error
    IP_N=$((IP_N + 1))
  done <"$CS_TMP/points"
}

# cs_check_points: sets IP_STATE[i] for each point: kept (its file in the
# merged tree carries its marker), conflicted, lost (the file is there
# without the marker), gone (no such file in the merged tree) or unreadable.
# CS_POINTS_OK is the number kept.
cs_check_points() {
  local i j state
  CS_POINTS_OK=0
  i=0
  while [ "$i" -lt "$IP_N" ]; do
    state=
    if [ -n "${IP_ERROR[i]}" ]; then
      state=unreadable
    else
      j=0
      while [ "$j" -lt "$CF_N" ]; do
        [ "${CF_PATH[j]}" != "${IP_FILE[i]}" ] || state=conflicted
        j=$((j + 1))
      done
    fi
    if [ -z "$state" ]; then
      if [ "$(git -C "$CS_ROOT" cat-file -t "$CS_MERGED:${IP_FILE[i]}" 2>/dev/null || true)" != blob ]; then
        state=gone
      elif git -C "$CS_ROOT" cat-file blob "$CS_MERGED:${IP_FILE[i]}" | grep -qF -- "${IP_MARKER[i]}"; then
        state=kept
        CS_POINTS_OK=$((CS_POINTS_OK + 1))
      else
        state=lost
      fi
    fi
    IP_STATE[i]=$state
    i=$((i + 1))
  done
}

cs_exists() {  # <commit> <path>
  git -C "$CS_ROOT" cat-file -e "$1:$2" 2>/dev/null
}

# cs_conflict_entry <index> <base> <tip>: the report's entry for one
# conflicting file: what happened, the integration points it carries, the
# Nexus behavior at stake and a recommended resolution.
cs_conflict_entry() {
  local i=$1 base=$2 tip=$3 path=${CF_PATH[$1]} what change j points=0 resolution
  if ! cs_exists "$base" "$path" && cs_exists "$CS_MAIN" "$path" && cs_exists "$tip" "$path"; then
    change=added what="Nexus and upstream both added it."
  elif cs_exists "$base" "$path" && cs_exists "$CS_MAIN" "$path" && ! cs_exists "$tip" "$path"; then
    change=upstream-removed what="Upstream removed or moved it; Nexus changed it."
  elif cs_exists "$base" "$path" && ! cs_exists "$CS_MAIN" "$path" && cs_exists "$tip" "$path"; then
    change=nexus-removed what="Nexus removed or moved it; upstream changed it."
  elif cs_exists "$base" "$path" && cs_exists "$CS_MAIN" "$path" && cs_exists "$tip" "$path"; then
    change=changed what="Nexus and upstream both changed it."
  else
    change=other what="Nexus and upstream changed it in ways git cannot combine."
  fi
  printf '\n#### %s\n\n' "$(cs_code "$path")"
  printf -- '- What happened: %s Git calls it a %s conflict.\n' "$what" "${CF_KIND[i]:-content}"
  j=0
  while [ "$j" -lt "$IP_N" ]; do
    if [ -z "${IP_ERROR[j]}" ] && [ "${IP_FILE[j]}" = "$path" ]; then
      points=$((points + 1))
      printf -- '- Integration point %s: the hook marked %s.\n' "${IP_ID[j]}" "$(cs_code "${IP_MARKER[j]}")"
      printf -- '- Nexus behavior at stake: %s\n' "$(cs_sentence "${IP_PURPOSE[j]}" "no purpose is recorded for ${IP_ID[j]}")"
      case $change in
        changed | added | other)
          resolution="Take upstream's version of $(cs_code "$path") and add back the Nexus lines that carry $(cs_code "${IP_MARKER[j]}"), where upstream's code now does that work, so the merged file contains that marker again."
          ;;
        upstream-removed)
          resolution="Find where upstream now does the work $(cs_code "$path") did, move the Nexus hook there, and point $(cs_code "nexus/integration-points/${IP_ID[j]}") at the new file; if upstream dropped that work, decide whether Nexus still needs the behavior above."
          ;;
        nexus-removed)
          resolution="Nexus no longer has $(cs_code "$path") but still records ${IP_ID[j]} for it: restore the file with its hook, or remove the point if the behavior moved elsewhere."
          ;;
      esac
      printf -- '- Recommended resolution: %s' "$resolution"
      if [ -n "${IP_TEST[j]}" ]; then
        printf ' Then run %s.\n' "$(cs_code "bash ${IP_TEST[j]}")"
      else
        printf '\n'
      fi
    fi
    j=$((j + 1))
  done
  if [ "$points" -eq 0 ]; then
    printf -- '- Integration point: none records this file.\n'
    case $path in
      nexus/*)
        printf -- '- Nexus behavior at stake: whatever Nexus keeps in its own folder at this path.\n'
        resolution="Keep Nexus's version: $(cs_code nexus/) belongs to Nexus. Move upstream's file elsewhere if upstream's change needs it."
        ;;
      *)
        printf -- '- Nexus behavior at stake: unknown, since no integration point records what Nexus does with this file.\n'
        case $change in
          added) resolution="Keep both contents in one file, or move Nexus's file to a path of its own." ;;
          upstream-removed) resolution="Accept upstream's removal unless Nexus's change is still needed; if it is, carry it to where upstream moved the work and record an integration point for it." ;;
          nexus-removed) resolution="Keep the file removed unless upstream's change is needed in Nexus." ;;
          *) resolution="Take upstream's version unless Nexus's change is still needed; if it is, keep it and record an integration point for it." ;;
        esac
        ;;
    esac
    printf -- '- Recommended resolution: %s\n' "$resolution"
  fi
  printf -- '- Compare: %s shows the Nexus side and %s the upstream side.\n' \
    "$(cs_code "git diff $(cs_short "$base") $(cs_short "$CS_MAIN") -- $path")" \
    "$(cs_code "git diff $(cs_short "$base") $(cs_short "$tip") -- $path")"
}

cs_point_text() {  # <index>
  case ${IP_STATE[$1]} in
    kept) printf 'kept in the merged result.' ;;
    conflicted) printf 'its file conflicts; resolve it as described above.' ;;
    lost) printf 'the merged file no longer contains its marker %s.' "$(cs_code "${IP_MARKER[$1]}")" ;;
    gone) printf 'its file is not in the merged result: upstream removed or moved it.' ;;
    unreadable) printf 'cannot be read: %s.' "${IP_ERROR[$1]}" ;;
  esac
}

# cs_firstmate_report <tip> <base> <count>: the pull request body. Sets
# CS_READY to yes when the merge is clean and keeps every integration point.
cs_firstmate_report() {
  local tip=$1 base=$2 count=$3 i merge points verdict moved
  CS_READY=no
  if [ "$CF_N" -eq 0 ]; then merge="clean."; else merge="$(cs_plural "$CF_N" "conflicting file")."; fi
  if [ "$IP_N" -eq 0 ]; then
    points="none recorded."
  elif [ "$CS_POINTS_OK" -eq "$IP_N" ]; then
    points="$IP_N of $IP_N kept in the merged result."
  else
    points="$((IP_N - CS_POINTS_OK)) of $IP_N at risk; see below."
  fi
  if [ "$CF_N" -eq 0 ] && [ "$CS_POINTS_OK" -eq "$IP_N" ]; then
    CS_READY=yes
    verdict="**ready to merge once this pull request's checks pass.**"
  elif [ "$CF_N" -gt 0 ]; then
    verdict="**not ready**: the merge conflicts."
  else
    verdict="**not ready**: the merge is clean but would not keep every integration point."
  fi
  printf '<!-- nexus-sync firstmate %s -->\n' "$tip"
  printf '## Firstmate upstream changes\n\n'
  printf 'Upstream %s branch %s is at %s, %s ahead of Nexus %s at %s.\n' \
    "$(cs_code "$CS_ORIG_ID")" "$(cs_code "$CS_ORIG_BRANCH")" "$(cs_code "$(cs_short "$tip")")" \
    "$(cs_plural "$count" commit)" "$(cs_code "$CS_NEXUS_BRANCH")" "$(cs_code "$(cs_short "$CS_MAIN")")"
  printf 'The new commits are %s.\n\n' "$(cs_code "$(cs_short "$base")..$(cs_short "$tip")")"
  printf -- '- Merge: %s\n- Integration points: %s\n- Verdict: %s\n\n' "$merge" "$points" "$verdict"
  if [ "$CS_READY" = yes ]; then
    printf '%s\n' "Merge with a merge commit, never a squash or a rebase, so Nexus keeps upstream's history."
  else
    printf 'Nexus %s is unchanged. To take these commits in:\n\n' "$(cs_code "$CS_NEXUS_BRANCH")"
    printf '1. On a new branch from %s, run %s and merge %s with a merge commit.\n' "$(cs_code "$CS_NEXUS_BRANCH")" \
      "$(cs_code "git fetch $CS_ORIG_URL $CS_ORIG_BRANCH")" "$(cs_code "$(cs_short "$tip")")"
    if [ "$CF_N" -gt 0 ]; then
      printf '2. Resolve each conflicting file as recommended below.\n'
    else
      printf '2. Git merges the files without a conflict; the work is in the integration points below.\n'
    fi
    printf '3. Make sure every integration point below is kept: its file carries its marker again.\n'
    printf '4. Run each named test and the Nexus tests in %s.\n' "$(cs_code nexus/tests/)"
    printf '5. Deliver that branch as its own pull request that names this one; once it is merged, this one has nothing left to merge.\n'
  fi
  if [ "$CF_N" -gt 0 ]; then
    printf '\n### Conflicts\n'
    i=0
    while [ "$i" -lt "$CF_N" ]; do
      cs_conflict_entry "$i" "$base" "$tip"
      i=$((i + 1))
    done
  fi
  if [ "$IP_N" -gt 0 ]; then
    printf '\n### Integration points\n\n'
    i=0
    while [ "$i" -lt "$IP_N" ]; do
      printf -- '- %s %s: ' "${IP_ID[i]}" "$(cs_code "${IP_FILE[i]:-?}")"
      cs_point_text "$i"
      if [ "${IP_STATE[i]}" = lost ] || [ "${IP_STATE[i]}" = gone ]; then
        printf ' At stake: %s' "$(cs_sentence "${IP_PURPOSE[i]}" "no purpose is recorded")"
        moved=$(git -C "$CS_ROOT" grep -l -F -e "${IP_MARKER[i]}" "$CS_MERGED" -- . ':(exclude)nexus/' 2>/dev/null |
          sed "s|^$CS_MERGED:||" | head -n 3 | while IFS= read -r path; do printf '%s, ' "$(cs_code "$path")"; done)
        if [ -n "$moved" ]; then
          printf ' The marker is now in %s: if the hook still does its work there, point %s at that file.' \
            "${moved%, }" "$(cs_code "nexus/integration-points/${IP_ID[i]}")"
        else
          printf ' Carry the hook to where upstream now does this work and update %s.' \
            "$(cs_code "nexus/integration-points/${IP_ID[i]}")"
        fi
      fi
      printf '\n'
      i=$((i + 1))
    done
  fi
  printf '\n---\n\n'
  printf "This report was computed against Nexus %s at %s and is rewritten only when upstream's branch moves.\n" \
    "$(cs_code "$CS_NEXUS_BRANCH")" "$(cs_code "$(cs_short "$CS_MAIN")")"
  printf '%s explains how to review it.\n' "$(cs_code nexus/docs/sync.md)"
}

cs_firstmate() {
  local ref=$CS_REFS/firstmate tip base count merge readiness request
  cs_read_addresses
  cs_net -C "$CS_ROOT" fetch --quiet --no-tags --no-write-fetch-head "$CS_ORIG_URL" \
    "+refs/heads/$CS_ORIG_BRANCH:$ref" ||
    die "cannot fetch branch $CS_ORIG_BRANCH of $CS_ORIG_ID: $CS_NET_ERROR"
  tip=$(git -C "$CS_ROOT" rev-parse --verify "$ref^{commit}")
  if git -C "$CS_ROOT" merge-base --is-ancestor "$tip" "$CS_MAIN"; then
    echo "nexus-sync firstmate: nothing new: $CS_ORIG_ID $CS_ORIG_BRANCH at $(cs_short "$tip") is already in Nexus $CS_NEXUS_BRANCH"
    return 0
  fi
  base=$(git -C "$CS_ROOT" merge-base "$CS_MAIN" "$tip") ||
    die "Nexus $CS_NEXUS_BRANCH and $CS_ORIG_ID $CS_ORIG_BRANCH share no history"
  count=$(git -C "$CS_ROOT" rev-list --count "$CS_MAIN..$tip")
  cs_merge "$tip"
  cs_integration_points
  cs_check_points
  cs_firstmate_report "$tip" "$base" "$count" >"$CS_TMP/body.md"
  cs_deliver_report "$CS_TMP/body.md"
  request=$CS_REPORTED
  if [ "$CS_REPORT_ONLY" = no ]; then
    cs_pr_lookup "$CS_ORIG_OWNER:$CS_ORIG_BRANCH"
    cs_pr_write "$CS_ORIG_OWNER:$CS_ORIG_BRANCH" "Nexus sync: Firstmate upstream changes" "$tip" "$CS_TMP/body.md" ||
      die "$CS_PR_ERROR"
    request="sync pull request $CS_PR_URL $CS_PR_ACTION"
  fi
  if [ "$CF_N" -eq 0 ]; then merge="merges cleanly"; else merge=$(cs_plural "$CF_N" "conflicting file"); fi
  if [ "$CS_READY" = yes ]; then readiness="ready once its checks pass"; else readiness="not ready"; fi
  echo "nexus-sync firstmate: $(cs_plural "$count" "new upstream commit") $(cs_short "$base")..$(cs_short "$tip"), $merge, $readiness; $request"
}

# --- pstack --------------------------------------------------------------------

ps_git() {  # <git-args...>: git in the scratch copy of upstream, which holds no file contents
  GIT_NO_LAZY_FETCH=1 git -C "$PS_SCRATCH" "$@"
}

ps_tree() {  # <commit>:<path>: prints the tree there; fails when there is no tree at that path
  local oid
  oid=$(ps_git rev-parse -q --verify "$1") && [ "$(ps_git cat-file -t "$oid")" = tree ] && printf '%s\n' "$oid"
}

# ps_record_check <file> <where>: the record fields this script reads have their
# documented types, as nexus_provenance_pstack checks them.
ps_record_check() {
  nexus_provenance_pstack "$1" "$PS_RECORD in $2" ||
    die "$NEXUS_PROVENANCE_REASON; bash nexus/tests/provenance.test.sh names what is wrong"
}

ps_listing() {  # <tree-ish> [-r]: the tree's entries as a JSON array of {type, oid, path}
  # shellcheck disable=SC2086 # $2 is one optional flag.
  ps_git ls-tree $2 -z "$1" | jq -Rs '
    split("\u0000") | map(select(length > 0) | . as $e | ($e | index("\t")) as $i
      | ($e[:$i] | split(" ")) as $m | {type: $m[1], oid: $m[2], path: $e[$i + 1:]})'
}

ps_skills() {  # <commit>: the skill folders directly under <directory>/skills at <commit>
  if ps_tree "$1:$PS_DIR/skills" >/dev/null; then
    ps_listing "$1:$PS_DIR/skills" '' | jq 'map(select(.type == "tree"))'
  else
    echo '[]'
  fi
}

# ps_inventory <record> <from-commit> <from-tree> <to-commit> <to-tree>: the
# change inventory, in the format nexus/docs/sync.md owns.
ps_inventory() {
  local t=$CS_TMP
  ps_listing "$2:$PS_DIR" -r >"$t/old-files.json"
  ps_listing "$4:$PS_DIR" -r >"$t/new-files.json"
  ps_skills "$2" >"$t/old-skills.json"
  ps_skills "$4" >"$t/new-skills.json"
  jq -n --slurpfile rec "$1" --slurpfile oldf "$t/old-files.json" --slurpfile newf "$t/new-files.json" \
    --slurpfile olds "$t/old-skills.json" --slurpfile news "$t/new-skills.json" \
    --argjson deps "$PS_DEPENDENCY_FILES" \
    --arg fc "$2" --arg ft "$3" --arg tc "$4" --arg tt "$5" '
    def entries: map({key: .path, value: .oid}) | from_entries;
    def unused($list): . as $k | $list | index([$k]) == null;
    # Changes from one key -> oid map to another. A key that disappears and one
    # that appears with the same oid are a rename; pairs are taken in key order.
    def changes($old; $new):
      ([$old | keys[] | select(. as $k | $new | has($k) | not)]) as $gone
      | ([$new | keys[] | select(. as $k | $old | has($k) | not)]) as $came
      | (reduce $gone[] as $g ([];
          . as $pairs
          | (first($came[] | select($new[.] == $old[$g]) | select(unused($pairs | map(.[1]))))
              // null) as $c
          | if $c == null then . else . + [[$g, $c]] end)) as $pairs
      | [($pairs[] | {key: .[1], change: "renamed", previous: .[0]}),
         ($gone[] | select(unused($pairs | map(.[0]))) | {key: ., change: "removed", previous: null}),
         ($came[] | select(unused($pairs | map(.[1]))) | {key: ., change: "added", previous: null}),
         ($old | keys[] | select(. as $k | ($new | has($k)) and $new[$k] != $old[$k])
           | {key: ., change: "changed", previous: null})]
      | sort_by(.key);
    def dependency: (split("/") | last) as $b | ($deps | index([$b]) != null) or ($b | test("^requirements.*[.]txt$"));
    $rec[0] as $r
    | def other: (startswith("skills/") | not) and (dependency | not) and . != $r.license.path;
      ($oldf[0] | map(select(.type != "tree")) | entries) as $OF
    | ($newf[0] | map(select(.type != "tree")) | entries) as $NF
    | ($olds[0] | entries) as $OS
    | ($news[0] | entries) as $NS
    | ($r.selected.skills + $r.selected.principles) as $sel
    | ($r.excluded.skills + $r.excluded.principles) as $exc
    | def mark($name):
        if ($sel | index([$name])) != null then {status: "adopted", class: null}
        else ([$exc[] | select(.name == $name)][0]) as $e
          | if $e == null then {status: "new", class: null} else {status: "excluded", class: $e.class} end
        end;
      ($OF | with_entries(select(.key | dependency))) as $OD
    | ($NF | with_entries(select(.key | dependency))) as $ND
    | {
        format: 1,
        repository: $r.repository,
        directory: $r.directory,
        from: {commit: $fc, tree: $ft},
        to: {commit: $tc, tree: $tt},
        license: ($NF[$r.license.path] as $b
          | if $b == $r.license.blob then "unchanged" elif $b == null then "removed" else "changed" end),
        skills: [changes($OS; $NS)[]
          | {name: .key, kind: (if (.key | startswith("principle-")) then "principle" else "skill" end),
             change, previous_name: .previous} + mark(.previous // .key)],
        adopted_files: [$r.files[] | . as $f | $NF[$f.path] as $b
          | if $b == $f.blob then empty
            elif $b != null then {path: $f.path, change: "changed", new_path: null, blob: $b, local: $f.local}
            else ([$NF | to_entries[] | select(.value == $f.blob) | .key] | sort | .[0]) as $moved
              | if $moved == null then {path: $f.path, change: "removed", new_path: null, blob: null, local: $f.local}
                else {path: $f.path, change: "moved", new_path: $moved, blob: $f.blob, local: $f.local} end
            end] | sort_by(.path),
        dependencies: [
          ($OD | keys[] | select(. as $k | $ND | has($k) | not) | {path: ., change: "removed"}),
          ($ND | keys[] | select(. as $k | $OD | has($k) | not) | {path: ., change: "added"}),
          ($OD | keys[] | select(. as $k | ($ND | has($k)) and $ND[$k] != $OD[$k]) | {path: ., change: "changed"})
        ] | sort_by(.path),
        other_files: [changes($OF | with_entries(select(.key | other)); $NF | with_entries(select(.key | other)))[]
          | {path: .key, change, previous_path: .previous}]
      }'
}

# ps_render <inventory> body|message: the proposal's pull request body or commit message.
ps_render() {
  jq -r --arg what "$2" '
    def code: if test("`") then "`` " + . + " ``" else "`" + . + "`" end;
    def short: .[0:12];
    def capped: if length > 100
      then .[:100] + ["- ... and \(length - 100) more, listed in the inventory file."] else . end;
    def count($c): [.skills[] | select(.change == $c)] | length;
    def counts: "\(count("added")) added, \(count("removed")) removed, \(count("renamed")) renamed, \(count("changed")) changed";
    def mark: if .status == "adopted" then "adopted"
      elif .status == "excluded" then "previously excluded, class \(.class)"
      else "new, not in the record" end;
    def how: if .change == "renamed" then "renamed from " + (.previous_name // .previous_path | code)
      elif .change == "moved" then "moved to " + (.new_path | code)
      elif .change == "removed" then "removed upstream"
      else .change end;
    def section($title; $lines): if $lines == [] then [] else ["", "### " + $title, ""] + ($lines | capped) end;
    if $what == "message" then
      "chore(nexus): detect pstack change at \(.to.commit | short)",
      "",
      "The \(.directory) directory changed between the last reviewed commit",
      "\(.from.commit | short) and \(.to.commit | short).",
      "",
      "Skills and principles: \(counts).",
      "Adopted files affected: \(.adopted_files | length).",
      "Dependency files changed: \(.dependencies | length).",
      "Other files changed: \(.other_files | length). License: \(.license).",
      "",
      "Only last_detected and the change inventory are recorded."
    else
      ([
        "<!-- nexus-sync pstack \(.to.commit) -->",
        "## pstack changes to review",
        "",
        "Upstream \(.repository | code) changed its \(.directory | code) directory.",
        "This pull request records the detection only: it changes no adapted text, enables nothing, and marks nothing reviewed or integrated.",
        "",
        "- Last reviewed: \(.from.commit | short | code).",
        "- Detected: \(.to.commit | short | code), directory tree \(.to.tree | short | code).",
        "- Skills and principles: \(counts).",
        "- Adopted files affected: \(.adopted_files | length).",
        "- Dependency files changed: \(.dependencies | length).",
        "- Other files changed: \(.other_files | length).",
        "- License: \(.license)."
      ]
      + section("Skills and principles";
          [.skills[] | "- " + (.name | code) + " (" + .kind + "; " + mark + "): " + how + "."])
      + section("Adopted files";
          [.adopted_files[] | "- " + (.path | code) + ": " + how + "; adapted in "
            + (.local | map(code) | join(", ")) + "."])
      + section("Dependency files"; [.dependencies[] | "- " + (.path | code) + ": " + how + "."])
      + section("Other files"; [.other_files[] | "- " + (.path | code) + ": " + how + "."])
      + ["", "### How to review", "",
         "1. Read the changes upstream: " + ("git diff \(.from.commit | short) \(.to.commit | short) -- \(.directory)" | code) + " in a clone of " + (.repository | code) + ".",
         "2. On this branch, follow \"Recording a review\" in " + ("nexus/docs/provenance.md" | code) + ": classify every new or renamed folder, update the blobs and move " + ("last_reviewed" | code) + ".",
         "3. Change an adapted text only where the review calls for it, in this pull request, and set " + ("last_integrated" | code) + " only once those changes are made and reviewed.",
         "4. Merge with a merge commit; " + ("nexus/docs/sync.md" | code) + " explains the rest."])[]
    end' "$1"
}

# ps_commit <base> <record> <inventory> <message>: a commit on <base> that
# changes only the record and the inventory; prints its hash.
ps_commit() {
  local index=$CS_TMP/index record_blob inventory_blob tree commit
  record_blob=$(git -C "$CS_ROOT" hash-object -w --no-filters -- "$2")
  inventory_blob=$(git -C "$CS_ROOT" hash-object -w --no-filters -- "$3")
  GIT_INDEX_FILE=$index git -C "$CS_ROOT" read-tree "$1"
  GIT_INDEX_FILE=$index git -C "$CS_ROOT" update-index --add \
    --cacheinfo "100644,$record_blob,$PS_RECORD" --cacheinfo "100644,$inventory_blob,$PS_INVENTORY"
  tree=$(GIT_INDEX_FILE=$index git -C "$CS_ROOT" write-tree)
  if ! git -C "$CS_ROOT" config user.name >/dev/null 2>&1 || ! git -C "$CS_ROOT" config user.email >/dev/null 2>&1; then
    : "${GIT_AUTHOR_NAME:=Nexus sync}" "${GIT_AUTHOR_EMAIL:=noreply@nexus-sync.invalid}"
    : "${GIT_COMMITTER_NAME:=Nexus sync}" "${GIT_COMMITTER_EMAIL:=noreply@nexus-sync.invalid}"
    export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
  fi
  commit=$(git -C "$CS_ROOT" commit-tree "$tree" -p "$1" -F "$4")
  [ "$(git -C "$CS_ROOT" diff-tree --no-commit-id --name-only -r "$1" "$commit" | grep -vxF -e "$PS_RECORD" -e "$PS_INVENTORY" || true)" = "" ] ||
    die "the proposal commit would change more than the record and the inventory"
  printf '%s\n' "$commit"
}

# ps_rollback <pushed> <previous>: puts the proposal branch back to <previous>
# (empty: no branch), only if it still holds <pushed>, the commit this run
# pushed.
ps_rollback() {
  cs_net -C "$CS_ROOT" push --quiet "--force-with-lease=refs/heads/$PS_BRANCH:$1" "$CS_NEXUS_URL" \
    "${2}:refs/heads/$PS_BRANCH"
}

cs_pstack() {
  local main_record=$CS_TMP/main-record.json record=$CS_TMP/record.json new_record=$CS_TMP/new-record.json
  local inventory=$CS_TMP/inventory.json ps_repo tip tree detected remote base where last reviewed reviewed_tree
  local commit label changes request
  cs_read_addresses
  git -C "$CS_ROOT" show "$CS_MAIN:$PS_RECORD" >"$main_record" 2>/dev/null ||
    die "Nexus $CS_NEXUS_BRANCH has no $PS_RECORD"
  ps_record_check "$main_record" "Nexus $CS_NEXUS_BRANCH"
  ps_repo=$NEXUS_PROVENANCE_PS_REPOSITORY
  PS_DIR=$NEXUS_PROVENANCE_PS_DIRECTORY
  case "/$PS_DIR/" in
    //* | */../* | */./* | *//*) die "directory '$PS_DIR' in $PS_RECORD is not a relative path" ;;
  esac
  cs_address "$ps_repo" "repository in $PS_RECORD"
  [ "$CS_A_ID" != "$CS_NEXUS_ID" ] ||
    die "$PS_RECORD names the Nexus repository $CS_A_ID as pstack's upstream; refusing"
  PS_URL=$CS_A_URL PS_ID=$CS_A_ID

  PS_SCRATCH=$CS_TMP/pstack.git
  cs_net clone --bare --quiet --filter=blob:none --no-tags --single-branch "$PS_URL" "$PS_SCRATCH" ||
    die "cannot fetch $PS_ID: $CS_NET_ERROR"
  tip=$(ps_git rev-parse -q --verify 'HEAD^{commit}') || die "$PS_ID has no default branch"
  tree=$(ps_tree "$tip:$PS_DIR") ||
    die "$PS_ID has no directory $PS_DIR at $(cs_short "$tip"); a person decides what that means for Nexus"
  detected=$(ps_git log -1 --first-parent --format=%H "$tip" -- "$PS_DIR")
  [ -n "$detected" ] || die "no commit of $PS_ID changed $PS_DIR"

  # The proposal branch: build on it while it holds commits Nexus's branch
  # lacks; otherwise start again from Nexus's branch.
  label=$CS_NEXUS_OWNER:$PS_BRANCH
  cs_net ls-remote "$CS_NEXUS_URL" "refs/heads/$PS_BRANCH" >"$CS_TMP/remote" ||
    die "cannot read branch $PS_BRANCH of $CS_NEXUS_ID: $CS_NET_ERROR"
  remote=$(awk -v ref="refs/heads/$PS_BRANCH" '$2 == ref { print $1 }' "$CS_TMP/remote")
  base=$CS_MAIN where="Nexus $CS_NEXUS_BRANCH"
  if [ -n "$remote" ]; then
    cs_net -C "$CS_ROOT" fetch --quiet --no-tags --no-write-fetch-head "$CS_NEXUS_URL" \
      "+refs/heads/$PS_BRANCH:$CS_REFS/proposal" ||
      die "cannot fetch branch $PS_BRANCH of $CS_NEXUS_ID: $CS_NET_ERROR"
    remote=$(git -C "$CS_ROOT" rev-parse --verify "$CS_REFS/proposal^{commit}")
    if ! git -C "$CS_ROOT" merge-base --is-ancestor "$remote" "$CS_MAIN"; then
      base=$remote where="branch $PS_BRANCH"
    fi
  fi
  if [ "$base" = "$CS_MAIN" ]; then
    cp "$main_record" "$record"
  else
    git -C "$CS_ROOT" show "$base:$PS_RECORD" >"$record" 2>/dev/null || die "$where has no $PS_RECORD"
    ps_record_check "$record" "$where"
    [ "$(jq -c '[.repository, .directory]' "$record")" = "$(jq -c '[.repository, .directory]' "$main_record")" ] ||
      die "$where tracks another repository or directory than Nexus $CS_NEXUS_BRANCH; a person reconciles the two"
  fi

  # $record is the record the library checked last, main's or the proposal
  # branch's, so its values are this record's.
  last=$NEXUS_PROVENANCE_PS_DETECTED_TREE reviewed=$NEXUS_PROVENANCE_PS_REVIEWED
  if [ "$tree" = "$last" ]; then
    if [ "$base" = "$CS_MAIN" ]; then
      echo "nexus-sync pstack: nothing new: $PS_ID $PS_DIR at tree $(cs_short "$tree") is the last detected one"
      return 0
    fi
    # Already proposed: make sure its pull request exists and shows this inventory.
    git -C "$CS_ROOT" show "$base:$PS_INVENTORY" >"$inventory" 2>/dev/null || die "$where has no $PS_INVENTORY"
    ps_render "$inventory" body >"$CS_TMP/body.md" || die "$PS_INVENTORY in $where cannot be read"
    cs_deliver_report "$CS_TMP/body.md"
    request=$CS_REPORTED
    if [ "$CS_REPORT_ONLY" = no ]; then
      cs_pr_lookup "$label"
      cs_pr_write "$label" "Nexus sync: pstack changes to review" "$(jq -r .to.commit "$inventory")" "$CS_TMP/body.md" ||
        die "$CS_PR_ERROR"
      request="proposal pull request $CS_PR_URL $CS_PR_ACTION"
    fi
    echo "nexus-sync pstack: nothing new since the proposal at $(cs_short "$(jq -r .to.commit "$inventory")"); $request"
    return 0
  fi

  ps_git rev-parse -q --verify "$reviewed^{commit}" >/dev/null ||
    die "the last reviewed commit $(cs_short "$reviewed") is not in the history of $PS_ID"
  reviewed_tree=$(ps_tree "$reviewed:$PS_DIR") ||
    die "$PS_ID has no directory $PS_DIR at the last reviewed commit $(cs_short "$reviewed")"
  ps_inventory "$record" "$reviewed" "$reviewed_tree" "$detected" "$tree" >"$inventory"
  jq --arg commit "$detected" --arg tree "$tree" '.last_detected = {commit: $commit, tree: $tree}' \
    "$record" >"$new_record"
  [ "$(jq -cS 'del(.last_detected)' "$record")" = "$(jq -cS 'del(.last_detected)' "$new_record")" ] ||
    die "updating last_detected would change another field of $PS_RECORD"
  changes="change detected at $(cs_short "$detected"): skills and principles $(jq -r '[.skills[] | .change] | "\(map(select(. == "added")) | length) added, \(map(select(. == "removed")) | length) removed, \(map(select(. == "renamed")) | length) renamed, \(map(select(. == "changed")) | length) changed"' "$inventory")"
  ps_render "$inventory" body >"$CS_TMP/body.md"
  if [ "$CS_REPORT_ONLY" = yes ]; then
    cs_deliver_report "$CS_TMP/body.md"
    echo "nexus-sync pstack: $changes; $CS_REPORTED"
    return 0
  fi
  ps_render "$inventory" message >"$CS_TMP/message"
  commit=$(ps_commit "$base" "$new_record" "$inventory" "$CS_TMP/message")
  cs_deliver_report "$CS_TMP/body.md"

  cs_pr_lookup "$label"
  cs_net -C "$CS_ROOT" push --quiet "$CS_NEXUS_URL" "$commit:refs/heads/$PS_BRANCH" ||
    die "cannot push branch $PS_BRANCH to $CS_NEXUS_ID: $CS_NET_ERROR"
  if ! cs_pr_write "$label" "Nexus sync: pstack changes to review" "$detected" "$CS_TMP/body.md"; then
    if ps_rollback "$commit" "${remote:-}"; then
      die "$CS_PR_ERROR; branch $PS_BRANCH is back as it was"
    fi
    die "$CS_PR_ERROR; putting branch $PS_BRANCH back also failed ($CS_NET_ERROR), so it holds $(cs_short "$commit") without a pull request until the next run opens one"
  fi
  echo "nexus-sync pstack: $changes; branch $PS_BRANCH at $(cs_short "$commit"); proposal pull request $CS_PR_URL $CS_PR_ACTION"
}

# --- main ----------------------------------------------------------------------

case ${1:-} in
  -h | --help | help)
    usage
    exit 0
    ;;
  firstmate | pstack) CS_SUB=$1 ;;
  '') die_usage "name a subcommand: firstmate or pstack" ;;
  *) die_usage "unknown subcommand '$1'" ;;
esac
shift
while [ "$#" -gt 0 ]; do
  case $1 in
    --fresh) CS_FRESH=yes ;;
    --report) CS_REPORT_ONLY=yes ;;
    *) die_usage "$CS_SUB takes no argument but --fresh and --report" ;;
  esac
  shift
done

command -v jq >/dev/null 2>&1 || die "jq is not installed"
git -C "$CS_ROOT" rev-parse --git-dir >/dev/null 2>&1 || die "$CS_ROOT is not a git repository"
[ "$(git -C "$CS_ROOT" rev-parse --is-shallow-repository)" = false ] ||
  die "this clone is shallow; the comparison needs its full history"
trap cs_cleanup EXIT
trap 'exit 1' HUP INT TERM
CS_TMP=$(mktemp -d "${TMPDIR:-/tmp}/nexus-sync.XXXXXX") || die "cannot create a temporary folder"

case $CS_SUB in
  firstmate) cs_firstmate ;;
  pstack) cs_pstack ;;
esac
