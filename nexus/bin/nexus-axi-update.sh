#!/usr/bin/env bash
# nexus-axi-update.sh - bring the five axi tools to their newest published version, each one checked and put back when it does not start.
#
# Usage: nexus-axi-update.sh [--dry-run]     (reached as `nexus axi-update`)
#        nexus-axi-update.sh -h | --help
#
#   --dry-run   say what would be installed, and install nothing
#
# The tools are NEXUS_DAILY_TOOLS in nexus-daily-updates-lib.sh. The daily
# updates run this script once a day; it can also be run by hand.
#
# For each tool, one after the other:
#   1. It must be the copy npm installed in its global folder, and the first one
#      on the PATH. Any other copy is left alone and named.
#   2. The newest version is chosen from what the public npm registry lists: a
#      plain x.y.z, not above the package's "latest" tag, published at least two
#      days ago. The two days are counted from the date GitHub answers with,
#      never from this machine's clock, and without that date nothing is
#      installed. A version is only ever replaced by a newer one.
#   3. npm installs exactly that version from the public registry, with
#      dependencies that are two days old as well, and runs no package script.
#   4. The tool must start: --version answers with that version and --help
#      succeeds. When it does not, the version before is installed again, and
#      the bad version is remembered and not tried again.
# A tool that npm's folder does not let this user write is named and left as it
# is. Nothing goes through Homebrew or sudo, and nothing but the five tools is
# installed, changed or removed.
#
# Output: one line per tool, "<tool>: <state>: <text>", where <state> is
#   current     nothing newer to install; the text says when a newer version
#               is still too young, or was tried and did not start
#   updated     the newer version is installed and starts
#   would-update   the same, under --dry-run
#   unchecked   the registry, or GitHub's date, could not be read, or npm could
#               not install; the tool still works, and the next run tries again
#   failed      a person or an agent has to look; the text says at what
#
# Records, in the home: data/nexus-tool-updates.log gets one line for each
# version installed or put back. state/.nexus-axi-update.json holds the versions
# that did not start and, while an install is under way, what it replaces, so a
# run that was cut off is finished or undone by the next one.
#
# Exit status: 0 nothing failed; 1 at least one tool failed; 3 at least one
# tool was not checked and none failed, or another run holds the lock; 2 for a
# usage error. Needs npm, jq and gh. Starts no model and no agent.
#
# Regression tests: nexus/tests/axi-update.test.sh.
set -u
export LC_ALL=C

SCRIPT_PATH=${BASH_SOURCE[0]}
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_HOME="${FM_HOME:-$CODE_ROOT}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"

AX_REGISTRY=https://registry.npmjs.org/
AX_MIN_AGE=172800      # seconds a version must have been published
AX_READ_SECS=60        # bound of one read from the registry or GitHub
AX_INSTALL_SECS=600    # bound of one npm install
AX_START_SECS=30       # bound of one start of a tool
AX_LOG=$DATA/nexus-tool-updates.log
AX_RECORD=$STATE/.nexus-axi-update.json
AX_LOCK=$STATE/.nexus-axi-update.lock

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$SCRIPT_PATH"
}

AX_DRY=no
while [ $# -gt 0 ]; do
  case $1 in
    -h | --help)
      usage
      exit 0
      ;;
    --dry-run) AX_DRY=yes ;;
    *)
      echo "nexus axi-update: unknown argument '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

for need in npm jq gh; do
  command -v "$need" >/dev/null 2>&1 || {
    echo "nexus axi-update: $need is not installed" >&2
    exit 1
  }
done

# shellcheck source=nexus/bin/nexus-daily-updates-lib.sh
. "$SCRIPT_DIR/nexus-daily-updates-lib.sh"
# The bounded runner and the lock, which a run that died does not leave held.
# shellcheck source=bin/fm-timeout-lib.sh
. "$CODE_ROOT/bin/fm-timeout-lib.sh"
# shellcheck source=bin/fm-wake-lib.sh
. "$CODE_ROOT/bin/fm-wake-lib.sh"

AX_FAILED=0
AX_UNCHECKED=0
AX_LOCKED=no
AX_TMP=

# shellcheck disable=SC2329 # Called by the EXIT trap.
ax_cleanup() {
  [ "$AX_LOCKED" = no ] || fm_lock_release "$AX_LOCK"
  [ -z "$AX_TMP" ] || rm -rf "${AX_TMP:?}"
}

ax_say() {  # <tool> <state> <text>
  printf '%s: %s: %s\n' "$1" "$2" "$(printf '%s' "$3" | tr '\t\r\n' '   ')"
  case $2 in
    failed) AX_FAILED=1 ;;
    unchecked) AX_UNCHECKED=1 ;;
  esac
}

ax_log() {  # <text>: one line in the home's log
  mkdir -p "$DATA" && printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >>"$AX_LOG"
}

ax_record() {  # <jq-filter> [<jq-arg>...]: rewrites the record through the filter
  local filter=$1 now='{}'
  shift
  [ ! -s "$AX_RECORD" ] || now=$(jq -c 'select(type == "object")' "$AX_RECORD" 2>/dev/null) || now=
  printf '%s' "${now:-"{}"}" | jq -c "$@" "$filter" >"$AX_TMP/record" && mv -f -- "$AX_TMP/record" "$AX_RECORD"
}

ax_recorded() {  # <jq-path>: a value of the record, or nothing
  jq -r "$1 // empty | strings" "$AX_RECORD" 2>/dev/null || true
}

# npm, run from an empty folder so no project's settings apply, without a
# question, and with its answer in $AX_TMP/npm.out.
ax_npm() {  # <seconds> <npm-args...>
  local seconds=$1
  shift
  (
    cd "$AX_TMP/empty" || exit 1
    export npm_config_update_notifier=false
    fm_run_timed "$seconds" npm "$@" </dev/null
  ) >"$AX_TMP/npm.out" 2>"$AX_TMP/npm.err"
}

ax_npm_reason() {  # why the last npm call failed, in one line
  local line
  line=$(sed -n 's/^npm error //p' "$AX_TMP/npm.err" | grep -v '^code ' | head -n 1)
  printf '%s' "${line:-npm gave no reason}"
}

# The version the tool's own --version names, when --version and --help both
# succeed; otherwise returns 1 with the reason in AX_WHY.
ax_starts() {  # <tool> <version>
  local out rc=0 found
  AX_WHY=
  out=$(fm_run_timed "$AX_START_SECS" "$AX_BIN/$1" --version </dev/null 2>&1) || rc=$?
  found=$(printf '%s' "$out" | grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1)
  if [ "$rc" -ne 0 ]; then
    AX_WHY="--version ended with status $rc"
  elif [ "$found" != "$2" ]; then
    AX_WHY="--version says '${found:-nothing}'"
  else
    fm_run_timed "$AX_START_SECS" "$AX_BIN/$1" --help </dev/null >/dev/null 2>&1 || rc=$?
    [ "$rc" -eq 0 ] || AX_WHY="--help ended with status $rc"
  fi
  [ -z "$AX_WHY" ]
}

ax_install() {  # <tool> <version> [<date no installed package may be newer than>]
  ax_npm "$AX_INSTALL_SECS" install --global --registry "$AX_REGISTRY" ${3:+--before "$3"} \
    --ignore-scripts --no-audit --no-fund --loglevel error "$1@$2"
}

# Installs a version that was there before, whatever its age: with old enough
# dependencies when npm finds them, else with the ones it finds.
ax_put_back() {  # <tool> <version>
  { [ -n "$AX_BEFORE" ] && ax_install "$1" "$2" "$AX_BEFORE" && ax_starts "$1" "$2"; } ||
    { ax_install "$1" "$2" && ax_starts "$1" "$2"; }
}

# Installs <to> over <from> and judges the result. The record holds the change
# from before it starts until it is settled.
ax_replace() {  # <tool> <from> <to>
  local tool=$1 from=$2 to=$3 rc=0 why
  # The names in the filter are jq's.
  # shellcheck disable=SC2016
  ax_record '.open = {tool: $t, from: $f, to: $v}' --arg t "$tool" --arg f "$from" --arg v "$to" || {
    ax_say "$tool" failed "$from; $AX_RECORD cannot be written, so $to was not installed"
    return 0
  }
  ax_install "$tool" "$to" "$AX_BEFORE" || rc=$?
  why=$(ax_npm_reason)
  ax_settle "$tool" "$from" "$to" "$rc" "$why"
}

ax_settle() {  # <tool> <from> <to> <npm's status> <npm's reason>
  local tool=$1 from=$2 to=$3 rc=$4 npm_why=$5 why
  if ax_starts "$tool" "$to"; then
    ax_record 'del(.open)'
    ax_log "$tool $from -> $to"
    ax_say "$tool" updated "$from -> $to"
    return 0
  fi
  why=$AX_WHY
  if [ "$rc" -ne 0 ] && ax_starts "$tool" "$from"; then
    ax_record 'del(.open)'
    ax_say "$tool" unchecked "$from; npm could not install $to: $npm_why"
    return 0
  fi
  if ax_put_back "$tool" "$from"; then
    # shellcheck disable=SC2016
    ax_record 'del(.open) | .bad[$t] = $v' --arg t "$tool" --arg v "$to"
    ax_log "$tool $from -> $to did not start ($why); $from is back"
    ax_say "$tool" failed "$from; $to did not start ($why), so $from is back and $to is not tried again"
    return 0
  fi
  ax_log "$tool $from -> $to did not start ($why); $from could not be put back"
  ax_say "$tool" failed "does not start: neither $to ($why) nor $from after it (${AX_WHY:-$(ax_npm_reason)}); put it back with: npm install --global $tool@$from"
}

# The newest version to install, from $AX_TMP/npm.out: "<newest old enough>
# <newest>", each a plain x.y.z not above the latest tag, or "none". A version
# that did not start rules out itself and every older one.
ax_choose() {  # <version that did not start, or empty>
  jq -r --arg bad "$1" --argjson cutoff "$AX_CUTOFF" '
    def triple: split(".") | map(tonumber);
    def plain: type == "string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$");
    def epoch: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
    (."dist-tags".latest | select(plain)) as $latest
    | .time as $time
    | [(.versions | if type == "array" then .[] else . end)
        | select(plain and triple <= ($latest | triple) and ($time[.] | type) == "string")]
    | sort_by(triple) as $all
    | [($all | map(select(($bad == "" or triple > ($bad | triple)) and ($time[.] | epoch) <= $cutoff)) | last // "none"), ($all | last // "none")]
    | join(" ")' "$AX_TMP/npm.out" 2>/dev/null
}

ax_newer() {  # <a> <b>: version a is above version b
  jq -en --arg a "$1" --arg b "$2" '
    def triple: [scan("[0-9]+") | tonumber];
    ($a | triple) > ($b | triple)' >/dev/null 2>&1
}

ax_tool() {  # <tool>
  local tool=$1 package=$AX_ROOT/$1/package.json installed entry on_path bad old_enough newest text
  local open_from open_to
  # A run that was cut off between an install and its judgement.
  if [ "$AX_DRY" = no ] && [ "$(ax_recorded .open.tool)" = "$tool" ]; then
    open_from=$(ax_recorded .open.from) open_to=$(ax_recorded .open.to)
    if [ -n "$open_from" ] && [ -n "$open_to" ]; then
      ax_settle "$tool" "$open_from" "$open_to" 1 "the run before this one was cut off"
      return 0
    fi
    ax_record 'del(.open)'
  fi
  on_path=$(command -v "$tool" 2>/dev/null) || on_path=
  if [ -z "$on_path" ]; then
    ax_say "$tool" failed "not on the PATH; install it with: npm install --global $tool"
    return 0
  fi
  installed=$(jq -r '.version | strings' "$package" 2>/dev/null) || installed=
  # shellcheck disable=SC2016
  entry=$(jq -r --arg t "$tool" '.bin | if type == "object" then .[$t] else . end | strings' "$package" 2>/dev/null) || entry=
  if [ -z "$installed" ] || [ -z "$entry" ] || ! [ "$on_path" -ef "$AX_ROOT/$tool/$entry" ]; then
    ax_say "$tool" failed "left alone: $on_path is not the copy npm keeps in $AX_ROOT"
    return 0
  fi
  if [ -z "$AX_CUTOFF" ]; then
    ax_say "$tool" unchecked "$installed; GitHub gave no date to count a version's age from"
    return 0
  fi
  if ! ax_npm "$AX_READ_SECS" view "$tool" time versions dist-tags --json --registry "$AX_REGISTRY"; then
    ax_say "$tool" unchecked "$installed; the registry did not answer: $(ax_npm_reason)"
    return 0
  fi
  bad=$(ax_recorded ".bad[\"$tool\"]")
  read -r old_enough newest <<<"$(ax_choose "$bad")"
  if [ -z "$old_enough" ] || [ "$newest" = none ]; then
    ax_say "$tool" unchecked "$installed; the registry's answer names no version"
    return 0
  fi
  if [ "$old_enough" = none ] || ! ax_newer "$old_enough" "$installed"; then
    text=$installed
    if [ "$newest" = "$bad" ]; then
      text="$installed; $bad did not start and is not tried again"
    elif ax_newer "$newest" "$installed"; then
      text="$installed; $newest waits until it is two days old"
    fi
    ax_say "$tool" current "$text"
    return 0
  fi
  if [ ! -w "$AX_ROOT" ] || [ ! -w "$AX_ROOT/$tool" ] || [ ! -w "$AX_BIN" ]; then
    ax_say "$tool" failed "$installed; $old_enough is not installed, because $AX_ROOT is not this user's to write"
    return 0
  fi
  if [ "$AX_DRY" = yes ]; then
    ax_say "$tool" would-update "$installed -> $old_enough"
    return 0
  fi
  ax_replace "$tool" "$installed" "$old_enough"
}

[ -d "$STATE" ] || mkdir -p "$STATE" || exit 1
trap ax_cleanup EXIT
trap 'exit 1' HUP INT TERM
AX_TMP=$(mktemp -d "${TMPDIR:-/tmp}/nexus-axi-update.XXXXXX") || exit 1
mkdir "$AX_TMP/empty" || exit 1
if ! fm_lock_try_acquire "$AX_LOCK"; then
  echo "nexus axi-update: another run is under way in this home; nothing done" >&2
  exit 3
fi
AX_LOCKED=yes

if ! ax_npm "$AX_READ_SECS" prefix --global || ! AX_PREFIX=$(cat "$AX_TMP/npm.out") || [ ! -d "$AX_PREFIX" ]; then
  echo "nexus axi-update: npm names no global folder: $(ax_npm_reason)" >&2
  exit 1
fi
AX_ROOT=$AX_PREFIX/lib/node_modules
AX_BIN=$AX_PREFIX/bin

# The date GitHub answers with, less the age a version must have.
AX_CUTOFF=$(fm_run_timed "$AX_READ_SECS" gh api --include --method GET rate_limit </dev/null 2>/dev/null | tr -d '\r' |
  sed -n 's/^[Dd]ate: *//p' | head -n 1 |
  jq -Rr --argjson age "$AX_MIN_AGE" 'strptime("%a, %d %b %Y %H:%M:%S GMT") | mktime - $age | floor' 2>/dev/null) || AX_CUTOFF=
AX_BEFORE=
[ -z "$AX_CUTOFF" ] || AX_BEFORE=$(jq -rn --argjson t "$AX_CUTOFF" '$t | todate')

for tool in $NEXUS_DAILY_TOOLS; do
  ax_tool "$tool"
done

[ "$AX_FAILED" -eq 0 ] || exit 1
[ "$AX_UNCHECKED" -eq 0 ] || exit 3
exit 0
