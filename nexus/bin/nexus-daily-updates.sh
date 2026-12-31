#!/usr/bin/env bash
# nexus-daily-updates.sh - learn once a day what is new in the original Firstmate, pstack, the axi tools and the plugins, and say each new thing once.
#
# Usage: nexus-daily-updates.sh on | off      (reached as `nexus daily-updates`)
#        nexus-daily-updates.sh run [<part>...]
#        nexus-daily-updates.sh check
#        nexus-daily-updates.sh -h | --help
#
#   on      creates the switch config/nexus-daily-updates in the primary home
#           and registers the watcher check state/nexus-daily.check.sh
#   off     removes the switch, the check and the two records below; a run that
#           is under way finishes its present part and records nothing
#   run     checks every part, or the named ones, now and in the foreground, and
#           prints one line for each
#   check   what the watcher runs every few minutes: starts a run in the
#           background when a part is due, prints one line when something is new,
#           and returns at once either way
#
# The switch is the only one: without it check prints and does nothing and run
# refuses. A second mate's home follows the primary and cannot be switched on.
# A registered check keeps the watcher needed, so the first turn of a session
# arms it, and a part that came due while no session ran is checked then.
#
# The parts, each due a day after its last check:
#   firstmate   runs `nexus-sync.sh firstmate --fresh`, which keeps the one sync
#               pull request on the Nexus repository under this person's own gh
#               sign-in, then reads that request's checks. While they run it
#               is due again after half an hour.
#   pstack      runs `nexus-sync.sh pstack --fresh`, which keeps the one
#               proposal pull request.
#   tools       runs nexus-axi-update.sh, which updates the axi tools.
#   plugins     compares each Claude Code plugin installed from a marketplace
#               with the copy of that marketplace's list Claude Code keeps.
# A part that could not be checked is due again after an hour, and that is news
# only once it has lasted a day. A time in the future, after the clock was set
# back, counts as due.
#
# Nothing here merges, approves or starts a worker: the primary does, and
# nexus/docs/daily-updates.md says what to do on each line. Starts no model.
#
# Records, in the home's state/: .nexus-daily.json, what each part last found
# (nexus-daily-updates-lib.sh owns its shape), and .nexus-daily-told.json,
# which news was already said. The same news is not said again until the part
# has been quiet in between.
#
# Exit status: 0 done; 1 it could not be done, or for run another run is under
# way; 2 for a usage error. Needs git, jq and gh, and npm for the axi tools.
#
# Regression tests: nexus/tests/daily-updates.test.sh.
set -u
export LC_ALL=C

SCRIPT_PATH=${BASH_SOURCE[0]}
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_HOME="${FM_HOME:-$CODE_ROOT}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"

# shellcheck source=nexus/bin/nexus-daily-updates-lib.sh
. "$SCRIPT_DIR/nexus-daily-updates-lib.sh"

DU_RECORD=$(nexus_daily_record "$STATE")
DU_TOLD=$STATE/.nexus-daily-told.json
DU_LOCK=$STATE/.nexus-daily.lock
DU_SHIM=$STATE/$NEXUS_DAILY_CHECK.check.sh
DU_PAGE=nexus/docs/daily-updates.md

DU_DAY=86400           # a part is due a day after its last check
DU_WATCHING=1800       # or this long, while a pull request's checks run
DU_RETRY=3600          # or this long, when it could not be checked
DU_SYNC_SECS=600       # bound of one sync
DU_TOOLS_SECS=3600     # bound of one update of the axi tools
DU_GH_SECS=60          # bound of one GitHub request
DU_START_GRACE=7200    # how long a pull request's checks may take to appear

# The workflows whose success makes the checks of a sync pull request green.
DU_WORKFLOWS='[".github/workflows/ci.yml", ".github/workflows/nexus-ci.yml"]'

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$SCRIPT_PATH"
}

die() {  # <message>
  printf 'nexus daily-updates: %s\n' "$1" >&2
  exit 1
}

die_usage() {  # <message>
  printf 'nexus daily-updates: %s\n' "$1" >&2
  echo "usage: nexus daily-updates on | off | run [<part>...] | check (see --help)" >&2
  exit 2
}

du_json() {  # <file>: the JSON object it holds, or {} when it holds none
  local text=
  [ ! -s "$1" ] || text=$(jq -c 'select(type == "object")' "$1" 2>/dev/null) || text=
  printf '%s' "${text:-"{}"}"
}

du_write() {  # <file>: replaces it with standard input, all at once
  local tmp
  tmp=$(mktemp "$1.XXXXXX") || return 1
  if cat >"$tmp" && [ -s "$tmp" ] && mv -f -- "$tmp" "$1"; then
    return 0
  fi
  rm -f -- "$tmp"
  return 1
}

# --- check: what the watcher runs ------------------------------------------------

# Whether any of the named parts is due, by the record.
du_due() {  # <part>...
  du_json "$DU_RECORD" | jq -e --argjson now "$(date +%s)" '
    .parts as $parts
    | any($ARGS.positional[]; $parts[.] as $p
        | ($p.at | type) != "number" or $now < $p.at or $now - $p.at >= ($p.again // 0))' \
    --args "$@" >/dev/null 2>&1
}

# Starts a run of what is due, detached as bin/fm-park.sh detaches an action:
# its own process group, because the watcher ends the group of a finished
# check, and no open stream. A run already under way makes it end at once.
du_start() {
  ( set -m 2>/dev/null || true
    nohup "$BASH" "$SCRIPT_DIR/nexus-daily-updates.sh" run --due </dev/null >/dev/null 2>&1 & )
}

# Prints the news not said yet, as one line, then records it as said. News and
# "could not be checked for a day" are kept apart, so a failure that comes and
# goes does not repeat the news it hid.
du_tell() {
  local out line
  out=$(jq -nc --argjson record "$(du_json "$DU_RECORD")" --argjson told "$(du_json "$DU_TOLD")" \
    --argjson now "$(date +%s)" --argjson day "$DU_DAY" '
    reduce ($record.parts // {} | to_entries[]) as $e ({lines: [], told: $told};
      $e.key as $part | $e.value as $p
      | ($told[$part] // {}) as $was
      | if $p.state == "news" then
          .told[$part] = {news: $p.key}
          | if $was.news == $p.key then . else .lines += ["\($part): \($p.text)"] end
        elif $p.state == "error" then
          if $now - ($p.since // $now) < $day then .told[$part] = ($was | del(.error))
          else .told[$part] = ($was + {error: true})
            | if $was.error then . else
                .lines += ["\($part): not checked since \($p.since | todate): \($p.text)"] end end
        elif $p.state == "waiting" then .told[$part] = ($was | del(.error))
        else del(.told[$part]) end)') || return 0
  line=$(printf '%s' "$out" | jq -r '.lines | join(" | ")')
  [ -z "$line" ] || printf 'Nexus daily updates: %s\n' "$line"
  if [ "$(printf '%s' "$out" | jq -c .told)" != "$(du_json "$DU_TOLD")" ]; then
    printf '%s' "$out" | jq -c .told | du_write "$DU_TOLD" || true
  fi
}

du_check() {
  local part
  nexus_daily_on "$CONFIG" || return 0
  du_tell
  for part in $NEXUS_DAILY_PARTS; do
    if du_due "$part"; then
      du_start
      return 0
    fi
  done
}

# --- run: one part after the other -------------------------------------------------

# Each part sets P_STATE, P_KEY, P_TEXT and P_AGAIN through one of these four.
P_STATE='' P_KEY='' P_TEXT='' P_AGAIN='' P_SEEN=''
du_quiet() { P_STATE=quiet P_KEY='' P_TEXT=$1 P_AGAIN=$DU_DAY; }
du_waiting() { P_STATE=waiting P_KEY='' P_TEXT=$1 P_AGAIN=$DU_WATCHING; }
du_news() { P_STATE=news P_KEY=$1 P_TEXT=$2 P_AGAIN=$DU_DAY; }  # <key> <text>
du_error() { P_STATE=error P_KEY='' P_TEXT=$1 P_AGAIN=$DU_RETRY; }

du_gh() {  # <gh-api-args...>: one read from GitHub, into $DU_TMP/gh.json
  fm_run_timed "$DU_GH_SECS" gh api ${DU_GH_HOSTNAME:+--hostname "$DU_GH_HOSTNAME"} --method GET "$@" \
    </dev/null >"$DU_TMP/gh.json" 2>"$DU_TMP/gh.err" && return 0
  DU_GH_WHY=$(grep -v '^[[:space:]]*$' "$DU_TMP/gh.err" | head -n 1)
  : "${DU_GH_WHY:=GitHub did not answer in $DU_GH_SECS seconds}"
  return 1
}

# Runs one sync. Returns 1 when it failed, with the part's state set: a
# repository that could not be reached is tried again, anything else is news.
du_sync() {  # <subcommand>
  local rc=0 why
  fm_run_timed "$DU_SYNC_SECS" "$BASH" "$SCRIPT_DIR/nexus-sync.sh" "$1" --fresh \
    </dev/null >"$DU_TMP/sync.out" 2>"$DU_TMP/sync.err" || rc=$?
  [ "$rc" -ne 0 ] || return 0
  why=$(grep -v '^[[:space:]]*$' "$DU_TMP/sync.err" | tail -n 1)
  why=${why#"nexus-sync $1: "}
  case $rc:$why in
    124:*) du_error "the sync did not end in $DU_SYNC_SECS seconds" ;;
    *:'cannot fetch '* | *:'cannot list '* | *:'cannot read branch '* | *'(HTTP 5'*) du_error "$why" ;;
    *) du_news "$why" "the sync failed: ${why:-status $rc}; $DU_PAGE says what to do" ;;
  esac
  return 1
}

# Finds the pull request a sync keeps, with the readers the sync itself uses.
# Returns 1 with the part's state set when there is none, or it cannot be read.
du_request() {  # <subcommand> <head-label> <what quiet means>
  nexus_provenance_pulls_query "$NEXUS_SLUG" "$NEXUS_BRANCH" "$2"
  if ! du_gh "${NEXUS_PROVENANCE_PULLS_QUERY[@]}"; then
    du_error "the pull request cannot be read: $DU_GH_WHY"
  elif ! nexus_provenance_pulls "$DU_TMP/gh.json" "$2" "$NEXUS_BRANCH" "$1" "$DU_TMP/body"; then
    du_error "GitHub's list of pull requests cannot be read"
  elif [ "$NEXUS_PROVENANCE_PR_N" -eq 0 ]; then
    du_quiet "$3"
  elif [ "$NEXUS_PROVENANCE_PR_N" -gt 1 ]; then
    du_news "several $NEXUS_PROVENANCE_PR_URLS" "several sync pull requests are open, close all but one: $NEXUS_PROVENANCE_PR_URLS"
  else
    return 0
  fi
  return 1
}

# Reads GitHub's newest run of each workflow for a commit. Sets DU_CHECKS to
# green, running, absent (a workflow that must pass has not started), held (a
# run waits for approval) or red, and DU_RUNS to the runs it is about, as
# "<workflow name> <address>, ...". A skipped run says nothing: upstream's CI
# leaves one behind for every label it does not know, after the run that counts.
du_checks() {  # <commit>
  du_gh "repos/$NEXUS_SLUG/actions/runs" -f "head_sha=$1" -f event=pull_request -f per_page=100 || return 1
  {
    IFS= read -r DU_CHECKS
    IFS= read -r DU_RUNS
  } < <(jq -r --argjson must "$DU_WORKFLOWS" '
    def named: map("\(.name) \(.html_url)") | join(", ");
    (.workflow_runs | map(select(.conclusion != "skipped")) | group_by(.path) | map(max_by(.run_number))) as $runs
    | ($runs | map(select(.conclusion == "action_required"))) as $held
    | ($runs | map(select(.status != "completed"))) as $running
    | ($runs | map(select(.status == "completed"
        and (.conclusion | IN("success", "neutral") | not)))) as $red
    | ($must - ($runs | map(.path))) as $absent
    | if $held != [] then "held", ($held | named)
      elif $running != [] then "running", ($running | named)
      elif $red != [] then "red", ($red | named)
      elif $absent != [] then "absent", ($absent | join(", "))
      else "green", "" end' "$DU_TMP/gh.json" 2>/dev/null)
  if [ -z "$DU_CHECKS" ]; then
    DU_GH_WHY="GitHub's list of runs cannot be read"
    return 1
  fi
}

du_firstmate() {
  local label=$ORIGINAL_OWNER:$ORIGINAL_BRANCH url head merge points files at_risk since
  du_sync firstmate || return 0
  du_request firstmate "$label" "Nexus holds everything the original has" || return 0
  url=$NEXUS_PROVENANCE_PR_URL head=$NEXUS_PROVENANCE_PR_HEAD
  if [ "$head" != "$NEXUS_PROVENANCE_PR_KEY" ]; then
    du_waiting "$url: the original moved during the check"
    return 0
  fi

  # The report's stable lines decide; the names below them, eight at most, are
  # for the reader.
  merge=$(sed -n 's/^- Merge: \(.*\)\.$/\1/p' "$DU_TMP/body" | head -n 1)
  points=$(sed -n 's/^- Integration points: //p' "$DU_TMP/body" | head -n 1)
  if [ "$merge" != clean ] || [ "${points#* at risk}" != "$points" ]; then
    # shellcheck disable=SC2016 # The backticks are Markdown's.
    files=$(sed -n 's/^#### `\(.*\)`$/\1/p' "$DU_TMP/body" | head -n 8 | paste -sd , - | sed 's/,/, /g')
    # shellcheck disable=SC2016
    at_risk=$(sed -n '/kept in the merged result\.$/d;s/^- \([A-Za-z0-9._-]*\) `[^`]*`: .*/\1/p' "$DU_TMP/body" |
      head -n 8 | paste -sd , - | sed 's/,/, /g')
    du_news "blocked $files / $at_risk" "the original's update cannot be merged as it is: $url, merge $merge${files:+ ($files)}${at_risk:+, integration points at risk: $at_risk}; start a worker on nexus/docs/upstream-review.md, \"A conflict\""
    return 0
  fi

  if ! du_checks "$head"; then
    du_error "the checks of $url cannot be read: $DU_GH_WHY"
    return 0
  fi
  P_SEEN=$head
  case $DU_CHECKS in
    green)
      du_news "ready $head" "the original's update is ready: $url merges cleanly, keeps every integration point and its checks are green; merge it from the owner's sign-in with: gh pr merge $url --merge --admin --match-head-commit $head, then run updatenexus"
      ;;
    red) du_news "red $(printf '%s' "$DU_RUNS" | sed 's| https://[^,]*||g')" "checks failed on the original's update $url: $DU_RUNS; start a worker on nexus/docs/upstream-review.md" ;;
    held) du_news "held $head" "the checks of the original's update $url wait for approval: read its changes under .github/workflows/, then approve the runs: $DU_RUNS" ;;
    running) du_waiting "$url: checks under way" ;;
    absent)
      # How long this head has been waited for, from the last record.
      since=$(du_json "$DU_RECORD" | jq -r --arg head "$head" --argjson now "$DU_NOW" '
        .parts.firstmate | if .seen == $head and (.since | type) == "number" and .since <= $now
        then .since else $now end')
      if [ $((DU_NOW - since)) -ge "$DU_START_GRACE" ]; then
        du_news "absent $head" "the checks of the original's update $url have not started ($DU_RUNS); close and reopen it, which starts them"
      else
        du_waiting "$url: its checks have not started yet"
      fi
      ;;
  esac
}

du_pstack() {
  du_sync pstack || return 0
  du_request pstack "$NEXUS_OWNER:$NEXUS_PROVENANCE_PSTACK_BRANCH" "no change since the last review" || return 0
  du_news "proposal $NEXUS_PROVENANCE_PR_URL" "pstack changed: $NEXUS_PROVENANCE_PR_URL lists what; start a worker on nexus/docs/upstream-review.md, \"A pstack proposal\""
}

du_tools() {
  local rc=0 all failed
  fm_run_timed "$DU_TOOLS_SECS" "$BASH" "$SCRIPT_DIR/nexus-axi-update.sh" \
    </dev/null >"$DU_TMP/tools.out" 2>"$DU_TMP/tools.err" || rc=$?
  # "<tool>: <state>: <text>" becomes "<tool> <text>".
  all=$(sed 's/^\([^:]*\): [a-z-]*: /\1 /' "$DU_TMP/tools.out" | paste -sd '|' - | sed 's/|/ | /g')
  failed=$(sed -n 's/^\([^:]*\): failed: /\1 /p' "$DU_TMP/tools.out" | paste -sd '|' - | sed 's/|/ | /g')
  if [ -n "$failed" ]; then
    du_news "$failed" "$failed; $DU_PAGE says what to do"
  elif [ "$rc" -eq 0 ]; then
    du_quiet "$all"
  else
    du_error "${all:-$(head -n 1 "$DU_TMP/tools.err")}"
  fi
  [ "$rc" -ne 124 ] || du_error "the update of the axi tools did not end in $DU_TOOLS_SECS seconds"
}

# Claude Code's own records: what is installed from a marketplace, and the
# list of each marketplace, which Claude Code refreshes when it starts.
du_plugins() {
  local dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins installed market where out
  installed=$dir/installed_plugins.json
  if [ ! -e "$installed" ]; then
    du_quiet "none installed from a marketplace"
    return 0
  fi
  if ! jq -e '.version == 2 and (.plugins | type) == "object"' "$installed" >/dev/null 2>&1; then
    du_news "format" "Claude Code's list of installed plugins, $installed, is not in the format this check reads"
    return 0
  fi
  : >"$DU_TMP/markets"
  while IFS=$'\t' read -r market where; do
    jq -c --arg market "$market" '{market: $market, plugins}' "$where/.claude-plugin/marketplace.json" \
      >>"$DU_TMP/markets" 2>/dev/null || true
  done < <(jq -r 'to_entries[] | [.key, .value.installLocation // ""] | @tsv' "$dir/known_marketplaces.json" 2>/dev/null)
  out=$(jq -r --slurpfile markets "$DU_TMP/markets" '
    [.plugins | to_entries[] | .key as $id | ($id | split("@")) as $n
      | ([$markets[] | select(.market == $n[-1]) | .plugins[]? | select(.name == ($n[:-1] | join("@")))] | first) as $listed
      | .value[] | . as $have
      | (if ($listed.version | type) == "string" then
           if $listed.version != $have.version then $listed.version else null end
         elif ($listed.source | type) == "object" and ($listed.source.sha | type) == "string"
           and ($have.gitCommitSha | type) == "string" and $listed.source.sha != $have.gitCommitSha
         then $listed.source.sha[:12] else null end) as $new
      | select($new != null) | "\($id) \($have.version) -> \($new)"] | unique | join(", ")' "$installed" 2>/dev/null)
  if [ -n "$out" ]; then
    du_news "$out" "newer Claude Code plugins are listed: $out; $DU_PAGE says how they are updated"
  else
    du_quiet "$(jq -r '.plugins | length' "$installed") installed from a marketplace, none with a newer version listed"
  fi
}

# Reads the Nexus and original addresses for the two syncs' pull requests.
du_addresses() {
  nexus_provenance_firstmate "$CODE_ROOT/$NEXUS_PROVENANCE_FIRSTMATE" "$NEXUS_PROVENANCE_FIRSTMATE" ||
    die "$NEXUS_PROVENANCE_REASON"
  NEXUS_BRANCH=$NEXUS_PROVENANCE_NEXUS_BRANCH ORIGINAL_BRANCH=$NEXUS_PROVENANCE_ORIGINAL_BRANCH
  nexus_provenance_github "$NEXUS_PROVENANCE_ORIGINAL_REPO" || die "the original $NEXUS_PROVENANCE_ORIGINAL_REPO is not a GitHub address"
  ORIGINAL_OWNER=$NEXUS_PROVENANCE_OWNER
  nexus_provenance_github "$NEXUS_PROVENANCE_NEXUS_REPO" || die "the Nexus repository $NEXUS_PROVENANCE_NEXUS_REPO is not a GitHub address"
  NEXUS_OWNER=$NEXUS_PROVENANCE_OWNER NEXUS_SLUG=$NEXUS_PROVENANCE_SLUG
  DU_GH_HOSTNAME=
  [ "$NEXUS_PROVENANCE_HOST" = github.com ] || DU_GH_HOSTNAME=$NEXUS_PROVENANCE_HOST
}

du_put() {  # <part>: writes what it found, unless the switch went off meanwhile
  nexus_daily_on "$CONFIG" || return 0
  du_json "$DU_RECORD" | jq -c --arg part "$1" --argjson now "$DU_NOW" --argjson again "$P_AGAIN" \
    --arg state "$P_STATE" --arg key "$P_KEY" --arg text "$P_TEXT" --arg seen "$P_SEEN" '
    (.parts[$part] // {}) as $was
    | .schema = 1
    | .parts[$part] = {at: $now, again: $again, state: $state, key: $key, text: $text, seen: $seen,
        since: (if ($was.since | type) == "number" and $was.since <= $now
                  and $was.state == $state and $was.seen == $seen
                then $was.since else $now end)}' | du_write "$DU_RECORD" ||
    die "$DU_RECORD cannot be written"
}

DU_TMP=
DU_LOCKED=no
# shellcheck disable=SC2329 # Called by the EXIT trap.
du_cleanup() {
  [ "$DU_LOCKED" = no ] || fm_lock_release "$DU_LOCK"
  [ -z "$DU_TMP" ] || rm -rf "${DU_TMP:?}"
}

du_run() {  # [--due] [<part>...]
  local due=no part parts
  if [ "${1:-}" = --due ]; then
    due=yes
    shift
  fi
  for part in "$@"; do
    case " $NEXUS_DAILY_PARTS " in
      *" $part "*) ;;
      *) die_usage "unknown part '$part'; the parts are $NEXUS_DAILY_PARTS" ;;
    esac
  done
  parts=${*:-$NEXUS_DAILY_PARTS}
  nexus_daily_on "$CONFIG" || die "the daily updates are off in $FM_HOME; nexus daily-updates on switches them on"
  # shellcheck source=bin/fm-timeout-lib.sh
  . "$CODE_ROOT/bin/fm-timeout-lib.sh"
  # shellcheck source=bin/fm-wake-lib.sh
  . "$CODE_ROOT/bin/fm-wake-lib.sh"
  # shellcheck source=nexus/bin/nexus-provenance-lib.sh
  . "$SCRIPT_DIR/nexus-provenance-lib.sh"
  trap du_cleanup EXIT
  trap 'exit 1' HUP INT TERM
  if ! fm_lock_try_acquire "$DU_LOCK"; then
    [ "$due" = no ] || return 0
    die "another run is under way in this home"
  fi
  DU_LOCKED=yes
  DU_TMP=$(mktemp -d "${TMPDIR:-/tmp}/nexus-daily-updates.XXXXXX") || die "cannot create a temporary folder"
  du_addresses
  for part in $parts; do
    [ "$due" = no ] || du_due "$part" || continue
    DU_NOW=$(date +%s)
    P_SEEN=
    "du_$part"
    du_put "$part"
    printf '%s: %s: %s\n' "$part" "$P_STATE" "$P_TEXT"
  done
}

# --- on and off ----------------------------------------------------------------------

du_on() {
  local tmp
  # shellcheck source=bin/fm-primary-scope-lib.sh
  . "$CODE_ROOT/bin/fm-primary-scope-lib.sh"
  ! fm_root_is_secondmate_home "$FM_HOME" ||
    die "$FM_HOME is a second mate's home; switch the daily updates on in the primary"
  for tmp in git jq gh npm; do
    command -v "$tmp" >/dev/null 2>&1 || die "$tmp is not installed"
  done
  [ -d "$CONFIG" ] && [ -d "$STATE" ] || die "$FM_HOME has no config and state folder yet; start a session in it first"
  if [ -L "$DU_SHIM" ] || { [ -e "$DU_SHIM" ] && [ ! -f "$DU_SHIM" ]; }; then
    die "$DU_SHIM is not a regular file"
  fi
  tmp=$(umask 077 && mktemp "$STATE/.nexus-daily-check.XXXXXX") || die "$STATE cannot be written"
  if ! {
    printf '%s\n' '#!/usr/bin/env bash' \
      '# Written by nexus-daily-updates.sh on - the watcher check of the daily updates.' \
      "export FM_HOME=$(printf '%q' "$FM_HOME")" \
      "exec $(printf '%q' "$SCRIPT_DIR/nexus-daily-updates.sh") check" >"$tmp" &&
      chmod 0700 "$tmp" && mv -f -- "$tmp" "$DU_SHIM"
  }; then
    rm -f -- "$tmp"
    die "$DU_SHIM cannot be written"
  fi
  if ! FM_HOME=$FM_HOME "$CODE_ROOT/bin/fm-check-register.sh" "$NEXUS_DAILY_CHECK" >/dev/null; then
    rm -f -- "$DU_SHIM"
    die "the watcher check could not be registered, so nothing is switched on"
  fi
  touch "$CONFIG/nexus-daily-updates" || die "$CONFIG/nexus-daily-updates cannot be created"
  echo "on: $CONFIG/nexus-daily-updates; the watcher starts the first run at its next round of checks"
}

du_off() {
  rm -f -- "$CONFIG/nexus-daily-updates" || die "$CONFIG/nexus-daily-updates cannot be removed"
  FM_HOME=$FM_HOME "$CODE_ROOT/bin/fm-check-unregister.sh" "$NEXUS_DAILY_CHECK" >/dev/null ||
    die "the switch is off, but the watcher check could not be removed: $DU_SHIM"
  rm -f -- "$DU_RECORD" "$DU_TOLD"
  echo "off: $CONFIG/nexus-daily-updates is gone, and so are the watcher check and the records; data/nexus-tool-updates.log is kept"
}

command -v jq >/dev/null 2>&1 || die "jq is not installed"
sub=${1:-}
[ $# -eq 0 ] || shift
case $sub in
  -h | --help | help) usage ;;
  run) du_run "$@" ;;
  check | on | off)
    [ $# -eq 0 ] || die_usage "$sub takes no argument"
    "du_$sub"
    ;;
  '') die_usage "name a subcommand" ;;
  *) die_usage "unknown subcommand '$sub'" ;;
esac
