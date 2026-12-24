#!/usr/bin/env bash
# cortex-spawn-hook.sh - adds the quality section to a ship worker's instructions when the worker is first launched.
#
# Owns: integration point IP1, the one line in bin/fm-spawn.sh that runs this
# script before the launch file is rendered; which launches get a quality
# section; the launch refusal under the strict mode; and the record
# <task-data>/quality.record. cortex/bin/cortex-quality.sh owns the mode, the
# level and the section text, and is called only through its documented
# commands; cortex/bin/cortex-private-lib.sh owns the home's id.
# cortex/docs/spawn-hook.md describes the behavior and how to turn it off;
# this header owns the arguments, the output and the record format.
#
# Usage: cortex-spawn-hook.sh --kind <kind> --relaunch <0|1> --task <id>
#          --instructions <file> --task-data <dir> --mode <delivery-mode>
#          --project <dir>
#        cortex-spawn-hook.sh -h | --help
#
#   --kind          the launch kind: ship, scout or secondmate
#   --relaunch      1 when a replacement agent is launched for an existing task
#   --task          the task id, used in messages
#   --instructions  the worker's instruction file, as it stands before the
#                   launch file is rendered from it
#   --task-data     the task's data folder, an absolute path; the record and
#                   the worker's evidence file live there
#   --mode          the task's delivery mode (may be empty); only no-mistakes
#                   runs the validation pipeline
#   --project       the project folder; its last component is the project
#                   name that quality.conf uses
#
# Every option is required. What a run does, in order:
#
#   1. Any kind but ship, and every relaunch: exits 0, having read no setting
#      and written nothing. A relaunch reuses the instruction file as the
#      first launch left it, so a section added then is still there.
#   2. `cortex-quality.sh resolve` for this home and project. Mode off, which
#      includes a home with no private layer: exits 0, silent, nothing written.
#   3. `cortex-quality.sh floor --text` on the instruction file. The task's
#      level is the one its task text declares in the line
#      `Quality: <low|standard|high> - <reason>`, raised to the minimum from
#      step 2 when that is higher. With no such line, or with one that gives
#      no reason, the launch stops and nothing is written: one line gives the
#      format, says what each level is for, and says to take the higher of
#      two when unsure. The words and the named paths the task text matches
#      are recorded in step 6 and decide nothing.
#   4. Strict mode, level high, and a delivery mode other than no-mistakes:
#      the launch is refused and nothing is written. So is a launch whose
#      <task-data>/quality.record is a folder: a record could not replace it.
#   5. `cortex-quality.sh render` copies the level's text and the files it
#      names into <task-data>/quality/, filled in, and appends the section
#      `# Quality: <level>`, which names those copies: a worker's file tools
#      are granted the task's data folder, not the code root's quality folder.
#      `cortex-quality.sh check` later reads the copy of the level's text.
#      When the file already holds a quality section, nothing is written and
#      that section's level stands; a high one is refused as in step 4.
#   6. When a section was added, writes <task-data>/quality.record.
#   7. Prints one line on standard output naming the level and why. Under the
#      auto mode a high-risk task in a delivery mode other than no-mistakes
#      also gets one `notice:` line on standard error.
#
# quality.record holds one `key=value` line per fact, the value being the rest
# of the line:
#
#   level=<low|standard|high>       the level of the section that was added
#   mode=<auto|strict>              the quality mode that applied
#   min=<low|standard|high>         the minimum from quality.conf
#   source=<where>                  the quality.conf line that set the mode
#   floor=<low|standard|high>       the level the task text's words and named
#                                   paths alone imply; recorded, not decisive
#   declared=<low|standard|high>    the level the task text declares
#   reason=<text>                   the reason that declaration gives
#   benchmark=<yes|no>              whether the task claims speed or size
#   delivery=<mode>                 the delivery mode the task launched in
#   home=<id>                       the home id used for quality.conf
#   project=<name>                  the project name used for quality.conf
#   match=<class> word <label>: <words>   one line per word rule that matched
#   match=<class> named-path <label>: <path>
#                                   one line per path rule and path the task
#                                   text names
#
# The match lines are the quality script's own, copied as it printed them.
#
# The record describes the section this script added. It is rewritten only
# when a section is added again, and never when one was already present.
#
# Exit status:
#   0  nothing to do, or the section is in place
#   1  the launch must stop: a task text without a reasoned `Quality:` line,
#      a refusal, a malformed setting, rule or level text, or a failed write;
#      one `error:` line on standard error says why
#   2  usage error
#
# Environment:
#   FM_HOME             the home being launched from (default: the repository
#                       root above cortex/)
#   FM_CONFIG_OVERRIDE  that home's config folder (default: $FM_HOME/config)
#   CORTEX_PRIVATE_DIR, CORTEX_PRIVATE_POINTER, CORTEX_QUALITY_DIR
#                       read by cortex-quality.sh, which owns them
#
# This script starts no model, no agent, no watcher and no network request.
set -eu
export LC_ALL=C

PROG=cortex-spawn-hook

usage() {
  # The whole leading comment block, ending at the first non-comment line.
  sed -n '2,${/^#/!q;p;}' "$0" | sed 's/^# \{0,1\}//'
}

die_usage() {  # <message>
  echo "$PROG: $1" >&2
  echo "usage: cortex-spawn-hook.sh --kind <kind> --relaunch <0|1> --task <id> --instructions <file> --task-data <dir> --mode <delivery-mode> --project <dir> (see --help)" >&2
  exit 2
}

HOOK_TMP=
hook_cleanup() {
  [ -z "$HOOK_TMP" ] || rm -rf "$HOOK_TMP"
}
trap hook_cleanup EXIT

# Stops the launch with one line.
stop() {  # <message>
  echo "error: $PROG: launch of $TASK stopped: $1" >&2
  exit 1
}

KIND='' RELAUNCH='' TASK='' INSTRUCTIONS='' TASK_DATA='' MODE='' PROJECT=''
SEEN=' '
while [ "$#" -gt 0 ]; do
  case $1 in
    -h|--help) usage; exit 0 ;;
    --kind|--relaunch|--task|--instructions|--task-data|--mode|--project)
      [ "$#" -ge 2 ] || die_usage "$1 requires a value"
      case $SEEN in
        *" $1 "*) die_usage "$1 was given twice" ;;
      esac
      SEEN="$SEEN$1 "
      case $1 in
        --kind) KIND=$2 ;;
        --relaunch) RELAUNCH=$2 ;;
        --task) TASK=$2 ;;
        --instructions) INSTRUCTIONS=$2 ;;
        --task-data) TASK_DATA=$2 ;;
        --mode) MODE=$2 ;;
        --project) PROJECT=$2 ;;
      esac
      shift 2 ;;
    *) die_usage "unexpected argument '$1'" ;;
  esac
done
for opt in --kind --relaunch --task --instructions --task-data --mode --project; do
  case $SEEN in
    *" $opt "*) ;;
    *) die_usage "$opt is required" ;;
  esac
done
[ -n "$KIND" ] || die_usage "--kind requires a value"
case $RELAUNCH in
  0|1) ;;
  *) die_usage "--relaunch must be 0 or 1, found '$RELAUNCH'" ;;
esac

# Only the first launch of a ship worker is this script's business. Nothing
# below this line runs for a scout, a secondmate or a relaunch.
[ "$KIND" = ship ] || exit 0
[ "$RELAUNCH" = 0 ] || exit 0

[ -n "$TASK" ] || die_usage "--task requires a value"
[ -n "$INSTRUCTIONS" ] || die_usage "--instructions requires a value"
[ -n "$PROJECT" ] || die_usage "--project requires a value"
case $TASK_DATA in
  /*) ;;
  *) die_usage "--task-data must be an absolute path, found '$TASK_DATA'" ;;
esac

HOOK_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CODE_ROOT=$(cd "$HOOK_DIR/../.." && pwd)
QUALITY=$HOOK_DIR/cortex-quality.sh
[ -f "$QUALITY" ] || stop "missing $QUALITY, which decides the quality mode and level"
PRIVATE_LIB=$HOOK_DIR/cortex-private-lib.sh
[ -f "$PRIVATE_LIB" ] || stop "missing $PRIVATE_LIB, which reads this home's id"
# shellcheck source=cortex/bin/cortex-private-lib.sh
. "$PRIVATE_LIB"

# The quality script finds the private layer through the home, so both must
# see the same one.
FM_HOME=${FM_HOME:-$CODE_ROOT}
export FM_HOME

HOOK_TMP=$(mktemp -d "${TMPDIR:-/tmp}/cortex-spawn-hook.XXXXXX") \
  || stop "cannot create a temporary folder"

# Runs one quality script command and sets Q_OUT to its output. A failure
# stops the launch with the script's own first message line.
quality() {  # <command> [args...]
  local rc=0 reason
  Q_OUT=$("$BASH" "$QUALITY" "$@" 2> "$HOOK_TMP/err") || rc=$?
  [ "$rc" -ne 0 ] || return 0
  reason=$(sed -n '1p' "$HOOK_TMP/err")
  reason=${reason#cortex-quality: }
  stop "${reason:-cortex-quality.sh $1 failed with status $rc}"
}

# The value of the first <key>= line of the last quality output.
q_value() {  # <key>
  printf '%s\n' "$Q_OUT" | sed -n "s/^$1=//p" | sed -n '1p'
}

level_rank() {  # <level>
  case $1 in
    low) echo 1 ;;
    standard) echo 2 ;;
    high) echo 3 ;;
    *) echo 0 ;;
  esac
}

# Refuses a high-risk task that would skip the validation pipeline under the
# strict mode. Called only while this run has written nothing.
strict_gate() {  # <level> <why>
  [ "$QMODE" = strict ] && [ "$1" = high ] && [ "$MODE" != no-mistakes ] || return 0
  stop "quality mode strict ($QSOURCE) refuses a high-risk task in delivery mode ${MODE:-none}, which does not run the validation pipeline; this task is high because $2. Launch it with --mode no-mistakes from a brief scaffolded for that mode, or correct the level as cortex/docs/spawn-hook.md describes"
}

# --- 2. the mode ------------------------------------------------------------

PROJECT_NAME=$(basename "$PROJECT")
# HOME_ID is empty, with HOME_ID_ERROR set, when the home's marker cannot be
# trusted. That stops the launch only once a quality.conf is known to exist.
HOME_ID_ERROR=''
cortex_private_home_id "$FM_HOME" \
  || HOME_ID_ERROR="$CORTEX_PRIVATE_LIB_REASON, so this home's id cannot be trusted"
HOME_ID=$CORTEX_PRIVATE_LIB_HOME_ID
if [ -n "$HOME_ID" ]; then
  quality resolve --home-id "$HOME_ID" --project "$PROJECT_NAME"
else
  quality resolve --project "$PROJECT_NAME"
fi
QMODE=$(q_value mode)
QMIN=$(q_value min)
QSOURCE=$(q_value source)
case $QSOURCE in
  'none (no private layer)'|'none (no quality.conf)') exit 0 ;;
esac
# With a quality.conf to read, a `home` line may apply, so the id must be known.
[ -z "$HOME_ID_ERROR" ] || stop "$HOME_ID_ERROR"
case $QMODE in
  off) exit 0 ;;
  auto|strict) ;;
  *) stop "cortex-quality.sh resolve printed no usable mode (found '${QMODE}')" ;;
esac

# --- 3. the level -----------------------------------------------------------

quality floor --text "$INSTRUCTIONS"
FLOOR_OUT=$Q_OUT
FLOOR=$(q_value floor)
SCOPE=$(q_value scope)
DECLARED=$(q_value declared)
REASON=$(q_value reason)
BENCHMARK=$(q_value benchmark)
[ "$(level_rank "$FLOOR")" -gt 0 ] \
  || stop "cortex-quality.sh floor printed no usable level (found '${FLOOR}')"
[ "$(level_rank "$QMIN")" -gt 0 ] \
  || stop "cortex-quality.sh resolve printed no usable minimum (found '${QMIN}')"

# The level is the one the task text declares, with its reason. Whoever wrote
# the task knows what it touches; the words and the named paths that the floor
# matched are recorded and decide nothing. Nothing has been written yet.
# A scaffolded brief keeps the supervising session's own instructions under
# one heading of the task text, which is where its judgment of the level goes.
PLACE=there
case $SCOPE in
  task-section)
    WHERE="the # Task section of $INSTRUCTIONS"
    ! grep -q -x -e '## Firstmate spec' "$INSTRUCTIONS" || PLACE='under its ## Firstmate spec heading' ;;
  *) WHERE=$INSTRUCTIONS ;;
esac
FOUND=''
if [ -z "$DECLARED" ]; then
  FOUND="$WHERE has none"
  FIX="Write the line $PLACE"
elif [ -z "$REASON" ]; then
  FOUND="the line 'Quality: $DECLARED' in $WHERE gives no reason"
  FIX='Give the line its reason'
fi
[ -z "$FOUND" ] || stop "quality mode $QMODE ($QSOURCE) takes a ship task's level from one line of its task text, 'Quality: <low|standard|high> - <reason>', and $FOUND. low: typographical changes, documentation, formatting, nonfunctional cleanup; standard: localized bug fixes, ordinary feature development, isolated business logic, routine refactoring, local UI behavior; high: authentication, authorization, financial calculations, payments, data migrations, schema changes, concurrency, distributed processing, retry behavior, idempotency, cache invalidation, public API contracts, shared infrastructure, production deployment, potential data loss. When unsure between two, take the higher. $FIX and launch again"
[ "$(level_rank "$DECLARED")" -gt 0 ] \
  || stop "cortex-quality.sh floor printed no usable declared level (found '${DECLARED}')"

# Why the level is what it is, for the output line and a refusal.
LEVEL=$DECLARED
WHY="its task text declares $DECLARED - $REASON"
if [ "$(level_rank "$QMIN")" -gt "$(level_rank "$LEVEL")" ]; then
  LEVEL=$QMIN
  WHY="the minimum for $QSOURCE is $QMIN"
fi

# --- 4 and 5. the gate and the section -------------------------------------

strict_gate "$LEVEL" "$WHY"

[ -d "$TASK_DATA" ] || stop "task data folder '$TASK_DATA' is not a folder"
RECORD=$TASK_DATA/quality.record
# A record is written by moving a finished file into its place, and a move
# onto a folder puts the file inside it and reports success. Nothing has been
# written yet, so stop here.
[ ! -d "$RECORD" ] || stop "'$RECORD', where the quality record belongs, is a folder; remove it and launch again"
quality render "$INSTRUCTIONS" "$LEVEL" --task-data "$TASK_DATA" --references "${TASK_DATA%/}/quality"
RENDER=$(q_value render)
case $RENDER in
  "added $LEVEL")
    EFFECTIVE=$LEVEL
    SUMMARY="quality level $LEVEL added to the instructions of $TASK (mode $QMODE from $QSOURCE): $WHY"
    ;;
  'present low'|'present standard'|'present high')
    EFFECTIVE=${RENDER#present }
    strict_gate "$EFFECTIVE" "its instructions already hold the section # Quality: $EFFECTIVE"
    SUMMARY="the instructions of $TASK already hold the section # Quality: $EFFECTIVE, which stands (mode $QMODE from $QSOURCE)"
    [ "$EFFECTIVE" = "$LEVEL" ] \
      || SUMMARY="$SUMMARY; this launch would choose $LEVEL because $WHY - remove that section from $INSTRUCTIONS to have it rendered again"
    ;;
  *) stop "cortex-quality.sh render reported '${RENDER}' for level $LEVEL" ;;
esac

# --- 6. the record ----------------------------------------------------------

if [ "$RENDER" = "added $LEVEL" ]; then
  RECORD_TMP=$TASK_DATA/.quality.record.$$
  if ! {
    printf 'level=%s\nmode=%s\nmin=%s\nsource=%s\nfloor=%s\n' \
      "$LEVEL" "$QMODE" "$QMIN" "$QSOURCE" "$FLOOR"
    printf 'declared=%s\nreason=%s\n' "$DECLARED" "$REASON"
    printf 'benchmark=%s\ndelivery=%s\nhome=%s\nproject=%s\n' \
      "$BENCHMARK" "$MODE" "$HOME_ID" "$PROJECT_NAME"
    printf '%s\n' "$FLOOR_OUT" | sed -n '/^match=/p'
  } 2>/dev/null > "$RECORD_TMP" || ! mv -f "$RECORD_TMP" "$RECORD" 2>/dev/null; then
    rm -f "$RECORD_TMP" 2>/dev/null
    stop "the section # Quality: $LEVEL was added to $INSTRUCTIONS, but $RECORD could not be written"
  fi
fi

# --- 7. the output ----------------------------------------------------------

if [ "$QMODE" = auto ] && [ "$EFFECTIVE" = high ] && [ "$MODE" != no-mistakes ]; then
  echo "notice: $PROG: $TASK is high risk and ships in delivery mode ${MODE:-none}, which does not run the validation pipeline; high-risk work belongs in --mode no-mistakes" >&2
fi
echo "$PROG: $SUMMARY"
