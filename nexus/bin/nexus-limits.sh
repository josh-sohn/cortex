#!/usr/bin/env bash
# nexus-limits.sh - keeps what is left of the plans' usage limits in one file of the home, for every screen that shows them.
#
# Usage: nexus-limits.sh [show]                   (reached as `nexus limits`)
#        nexus-limits.sh arm | disarm
#        nexus-limits.sh read
#        nexus-limits.sh tick
#        nexus-limits.sh -h | --help
#
#   show      prints the file's plans, one line for each: what is used of its
#             weekly and its five hour limit, and when that was read
#   arm       has the watcher of this home take a reading at each of its rounds
#             of checks, every 5 minutes
#   disarm    takes that off the watcher and deletes the file
#   read      one reading now
#   tick      what the watcher runs: starts a reading in the background and
#             returns at once, silent; does nothing in a home whose
#             config/nexus-theme does not hold `protoss`, because only the
#             Protoss screen reads the file
#
# The file is state/nexus-limits.json, replaced as a whole by each reading:
#   {"schema": 1, "providers": {"<plan>": {"at": "<time>",
#     "weekly": {"percentUsed": 38, "resetsAt": "<time>"}, "fiveHour": {...}}}}
# A plan is named as quota-axi names its provider: claude, codex or grok. `at`
# is when the vendor was asked, and a screen leaves out what is older than half
# an hour. A plan that could not be read, or is not set up here, is not in the
# file, and neither is a limit it does not have, so a screen shows no part for
# it. Where a plan is signed in more than once, the sign-in Pi uses counts, whose
# account quota-axi names as Pi names the provider.
#
# The numbers come from quota-axi, which asks each vendor with the sign-in that
# is there, or gives a reading it took less than four minutes ago. It is told to
# renew no sign-in, so an expired one is a plan that could not be read. It asks no model and spends nothing. Only the primary's home has the
# file. Needs quota-axi and jq.
#
# Exit status: 0 done; 1 refused, or quota-axi gave no answer that can be read,
# and then the file holds no plan; 2 usage error.
#
# Regression tests: nexus/tests/limits.test.sh.
set -u
export LC_ALL=C

PROG=nexus-limits.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
CODE=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_HOME=${FM_HOME:-$CODE}
CHECK=nexus-limits
READ_SECS=60
PLANS=claude,codex,grok

die() {
  echo "$PROG: $*" >&2
  exit 1
}

# shellcheck disable=SC2016 # jq's own variables.
PICK='
  def limit($kind): first(.windows[]? | select(.kind == $kind and (.percentUsed | type) == "number" and .shareOf == null
      and (.id | startswith("code_review") | not)) | {percentUsed} + (if .resetsAt then {resetsAt} else {} end)) // null;
  .generatedAt as $now
  | [.providers[] | select(.state.status == "fresh")
      | {plan: .provider, isPi: ([.accountKey, .accountKeys[]?] | any(. == "openai-codex" or . == "xai")),
         said: ({at: (.state.refreshedAt // $now), weekly: limit("weekly"), fiveHour: limit("session")} | with_entries(select(.value != null)))}
      | select(.said | has("weekly") or has("fiveHour"))]
  | sort_by(.isPi | not)
  | {schema: 1, providers: (reduce .[] as $each ({}; .[$each.plan] //= $each.said))}'

# Replaces the file with standard input, all at once.
write_file() {
  local draft
  draft=$(umask 077 && mktemp "$FILE.XXXXXX") || return 1
  if cat > "$draft" && mv -f -- "$draft" "$FILE"; then return 0; fi
  rm -f -- "$draft"
  return 1
}

take_reading() {
  local answer said
  # shellcheck source=bin/fm-timeout-lib.sh
  . "$CODE/bin/fm-timeout-lib.sh"
  # It ends with 1 when any plan could not be read, and answers for the others all the same.
  answer=$(fm_run_timed "$READ_SECS" quota-axi --provider "$PLANS" --json --max-age 4m --no-credential-refresh 2>/dev/null </dev/null)
  if said=$(jq -c "$PICK" <<< "$answer" 2>/dev/null) && [ -n "$said" ]; then
    write_file <<< "$said" || die "cannot write $FILE"
    return 0
  fi
  write_file <<< '{"schema":1,"providers":{}}' || die "cannot write $FILE"
  die "quota-axi gave no answer that can be read"
}

show() {
  [ -s "$FILE" ] || { echo "no reading yet; \`nexus limits read\` takes one, and \`nexus limits arm\` has the watcher take them"; return 0; }
  jq -r '
    def said($name; $limit): if $limit then "\($name) \($limit.percentUsed | round)% used" + (if $limit.resetsAt then ", resets \($limit.resetsAt)" else "" end) else empty end;
    if (.providers | length) == 0 then "the last reading found no plan" else
      .providers | to_entries | sort_by(.key)[] | "\(.key): \([said("weekly"; .value.weekly), said("five hour"; .value.fiveHour)] | join("; ")); read \(.value.at)"
    end' "$FILE" || die "$FILE cannot be read"
}

arm() {
  local draft
  draft=$(umask 077 && mktemp "$FM_HOME/state/.$CHECK.XXXXXX") || die "cannot write in $FM_HOME/state"
  if ! printf '%s\n' '#!/usr/bin/env bash' \
    "# Written by $PROG arm: takes a reading of the usage limits." \
    "export FM_HOME=$(printf '%q' "$FM_HOME")" \
    "exec bash $(printf '%q' "$SCRIPT_DIR/$PROG") tick" > "$draft" ||
    ! chmod 0700 "$draft" || ! mv -f -- "$draft" "$SHIM"; then
    rm -f -- "$draft"
    die "cannot write $SHIM"
  fi
  if ! FM_STATE_OVERRIDE=$FM_HOME/state "$CODE/bin/fm-check-register.sh" nexus-limits > /dev/null; then
    rm -f -- "$SHIM"
    die "the watcher's list of checks refused it"
  fi
  echo "armed: the home's watcher takes a reading every 5 minutes"
  is_on || echo "it does nothing until $FM_HOME/config/nexus-theme holds the word protoss"
}

disarm() {
  FM_STATE_OVERRIDE=$FM_HOME/state "$CODE/bin/fm-check-unregister.sh" nexus-limits > /dev/null || die "the check could not be taken off the watcher"
  rm -f -- "$FILE"
  echo "disarmed: no reading is taken, and the file is deleted"
}

is_on() { [ "$(cat "$FM_HOME/config/nexus-theme" 2>/dev/null | tr -d '[:space:]')" = protoss ]; }

# A process group of its own, because the watcher ends the group of a finished
# check, and no open stream, as nexus-daily-updates.sh starts its run.
tick() {
  is_on || return 0
  ( set -m 2>/dev/null || true
    nohup "$BASH" "$SCRIPT_DIR/$PROG" read </dev/null >/dev/null 2>&1 & )
}

case ${1:-} in
  -h | --help) sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
esac
COMMAND=${1:-show}
case $COMMAND:$# in
  show:0 | show:1 | arm:1 | disarm:1 | read:1 | tick:1) ;;
  *) echo "$PROG: say show, arm, disarm or read; see --help" >&2; exit 2 ;;
esac
[ -d "$FM_HOME/state" ] || die "$FM_HOME has no state folder, so it is not a home"
[ ! -e "$FM_HOME/.fm-secondmate-home" ] || die "$FM_HOME is a second mate's home, and only the primary's has a screen to show limits on"
FM_HOME=$(CDPATH='' cd -P -- "$FM_HOME" && pwd -P)
FILE=$FM_HOME/state/nexus-limits.json
SHIM=$FM_HOME/state/$CHECK.check.sh
case $COMMAND in
  read) take_reading ;;
  *) "$COMMAND" ;;
esac
