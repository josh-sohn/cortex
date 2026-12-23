#!/usr/bin/env bash
# cortex-fleet.sh - read-only digest of every listed machine: what waits on the owner, its pull requests, its workers and whether its primary can take input.
#
# Usage: cortex-fleet.sh status         (reached as `cortex fleet status`)
#        cortex-fleet.sh -h | --help
#
# Owns: the calling side of the fleet view: how each listed machine is asked,
# how its answer is checked, the digest and the record of when each machine
# was last read. cortex-fleet-lib.sh owns the machine list's format,
# cortex-fleet-gate.sh the far side and what crosses, and cortex/docs/fleet.md
# the setup on each machine.
#
# Read-only, here and there. It starts no model, agent or session and sends
# nothing that wakes one. On the machine it runs on it writes one file, the
# record below, and a scratch folder of its own that it removes. On another
# machine it writes nothing: it sends one fixed request and reads the answer.
# The machine it runs on always asks; nothing is pushed to it. Machines are
# read one after another, each to its end, and nothing stays running.
#
# The machines come from the private layer's machines file. A home without a
# private layer, a folder without that file or a file that names no machine
# prints one line and ends with status 0, with nothing contacted. A pointer or
# a file that cannot be used, or one malformed line, prints one line that
# starts with `cortex fleet status: broken:` and ends with status 3, also with
# nothing contacted.
#
# How a machine is asked. A machine listed as `local` is asked by running
# cortex-fleet-gate.sh for its home, with no ssh. Any other is asked with one
# ssh call to its alias, with these options on the command line, where they
# take precedence over the user's SSH configuration:
#   -T, RequestTTY=no                              no terminal
#   BatchMode=yes                                  never a password or passphrase prompt
#   StrictHostKeyChecking=yes, UpdateHostKeys=no   an unknown or changed host key ends the call,
#                                                  and the known hosts file is left as it is
#   ForwardAgent=no, ForwardX11=no, ClearAllForwardings=yes, SendEnv=-*
#                                                  no agent, display, port or environment sent
#   PermitLocalCommand=no, ControlMaster=no, ControlPath=none
#                                                  no command of the configuration's own, and no
#                                                  shared connection left behind
#   ConnectTimeout, ServerAliveInterval=5, ServerAliveCountMax=3, LogLevel=ERROR
# The words sent are `cortex-fleet-status-1 <home>`, the home being the one the
# list gives for that machine, and standard input is closed. No word of any
# call comes from anything a machine answered. Each machine is bounded twice:
# CORTEX_FLEET_CONNECT_SECONDS for the connection (default 10) and
# CORTEX_FLEET_TOTAL_SECONDS for the whole read (default 90), after which the
# call is ended. Both are whole seconds from 1 to 3600.
#
# What a machine answers is untrusted. At most 2097152 bytes of it are read.
# It must be the reply cortex-fleet-gate.sh states, record for record, every
# value from that script's fixed lists or a number; anything else makes the
# whole answer unreadable, for that machine only. No part of it is run, used
# as an argument or read as an option. Text a machine sends at its text level
# is shown with control characters removed and every byte that is not
# printable ASCII shown as `?`.
#
# Output: a first line naming the home, then one "<label>: <value>" line per
# item, always in this order:
#   machines
#   machine <name>, once per listed machine, in the list's order:
#     reached at <time>, ...
#     not reachable since <time> (last reached <time>): <why>
#     refused since <time> (...): <the gate's reason>
#     not understood since <time> (...): <why>
#   and for a machine that was reached, indented and in this order:
#     <name> session        whether its primary session can take input now
#     <name> waiting        what waits on the owner, and holds that are not asking now
#     <name> pull requests  the links its task records hold, ready ones first
#     <name> workers        its task records by kind and by last reported state
#     <name> queue          notes waiting for its primary, rows in flight and queued
#     <name> text, <name> hold   only from a machine that sends text
#   summary
# A machine that does not answer is "not reachable", never stopped or dead:
# this command cannot tell a sleeping machine from a closed network. A value
# that could not be read says "not checked: <reason>". Times are UTC.
# cortex/docs/fleet.md owns what each line means.
#
# The record is <home>/state/cortex-fleet-reached: one line per listed machine,
# its name, when it was last read and since when it has not answered, tab
# separated, `-` for neither. It is rewritten at the end of every run. Deleting
# it loses only those times: the next run shows each machine as never reached
# from this home until it answers, and counts "since" from that run.
#
# Root and home resolve as in cortex-status.sh: the code root is the repository
# two levels above this file (FM_ROOT_OVERRIDE replaces it), and the home is
# FM_HOME, which defaults to that root.
#
# Exit status: 0 every listed machine was read, or none is listed; 1 at least
# one listed machine was not read; 2 usage error; 3 the list cannot be used.
set -u
export LC_ALL=C

SCRIPT_PATH=${BASH_SOURCE[0]}
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)
CODE_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_ROOT="${FM_ROOT_OVERRIDE:-$CODE_ROOT}"
FM_HOME="${FM_HOME:-$FM_ROOT}"
GATE=$SCRIPT_DIR/cortex-fleet-gate.sh
RECORD=$FM_HOME/state/cortex-fleet-reached

REQUEST_WORD=cortex-fleet-status-1
MAX_BYTES=2097152
ERR_BYTES=4096
MAX_RECORDS=400
TEXT_LINES=200
HOLD_LINES=50
LINE_WIDTH=240

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$SCRIPT_PATH"
}

case "$#:${1-}" in
  1:-h | 1:--help)
    usage
    exit 0
    ;;
  1:status) ;;
  *)
    if [ "$#" -eq 0 ]; then
      echo "cortex fleet: a command is required" >&2
    else
      echo "cortex fleet: 'status' and '--help' are the only words, and neither takes an argument" >&2
    fi
    echo "usage: cortex fleet status | cortex fleet --help" >&2
    exit 2
    ;;
esac

# fl_seconds <variable name> <its value> <default>: that bound, or a usage error.
fl_seconds() {
  local value=${2:-$3}
  case $value in
    *[!0-9]* | 0* | ?????*)
      echo "cortex fleet: $1 must be a whole number of seconds from 1 to 3600" >&2
      return 2
      ;;
  esac
  if [ "$value" -gt 3600 ]; then
    echo "cortex fleet: $1 must be a whole number of seconds from 1 to 3600" >&2
    return 2
  fi
  printf '%s' "$value"
}
CONNECT_SECONDS=$(fl_seconds CORTEX_FLEET_CONNECT_SECONDS "${CORTEX_FLEET_CONNECT_SECONDS-}" 10) || exit 2
TOTAL_SECONDS=$(fl_seconds CORTEX_FLEET_TOTAL_SECONDS "${CORTEX_FLEET_TOTAL_SECONDS-}" 90) || exit 2

# shellcheck source=cortex/bin/cortex-fleet-lib.sh
. "$SCRIPT_DIR/cortex-fleet-lib.sh"

LIST_STATUS=0
cortex_fleet_list "$FM_HOME" || LIST_STATUS=$?
case $LIST_STATUS in
  0) ;;
  3)
    echo "cortex fleet status: no machine is listed: $CORTEX_FLEET_REASON; nothing was contacted"
    exit 0
    ;;
  *)
    echo "cortex fleet status: broken: $CORTEX_FLEET_REASON; nothing was contacted"
    exit 3
    ;;
esac

if [ ! -f "$CODE_ROOT/bin/fm-timeout-lib.sh" ]; then
  echo "cortex fleet status: broken: $CODE_ROOT/bin/fm-timeout-lib.sh, which bounds every read, is missing; nothing was contacted"
  exit 3
fi
# Upstream's bounded runner: the one owner of "stop this command after N seconds".
# shellcheck source=bin/fm-timeout-lib.sh
. "$CODE_ROOT/bin/fm-timeout-lib.sh"

TMP=
fl_cleanup() {
  [ -z "$TMP" ] || rm -rf "${TMP:?}"
}
trap fl_cleanup EXIT
trap 'exit 1' HUP INT TERM
TMP=$(mktemp -d "${TMPDIR:-/tmp}/cortex-fleet.XXXXXX") || {
  echo "cortex fleet status: broken: cannot create a scratch folder; nothing was contacted"
  exit 3
}

# --- small helpers -----------------------------------------------------------------

fl_now() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

# fl_time <epoch>: that moment as UTC text. GNU date first: BSD date refuses its -d.
fl_time() {
  date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null ||
    date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2> /dev/null ||
    printf 'epoch %s' "$1"
}

fl_plural() {  # <count> <noun>
  if [ "$1" -eq 1 ]; then printf '1 %s' "$2"; else printf '%s %ss' "$1" "$2"; fi
}

# fl_clean: standard input as text that is safe to show. A tab becomes a
# blank, control characters are removed, every other byte that is not
# printable ASCII becomes `?`, and each line is cut at LINE_WIDTH.
fl_clean() {
  tr '\t' ' ' | tr -d '\000-\010\013-\037\177' | tr -c '\012\040-\176' '?' | cut -c "1-$LINE_WIDTH"
}

# fl_reason <file>: its last line that is not blank, safe to show, or nothing.
fl_reason() {
  fl_clean < "$1" | awk 'NF { last = $0 } END { if (last != "") print last }'
}

# --- the record ----------------------------------------------------------------------

TIME_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
OLD_NAME=()
OLD_REACHED=()
OLD_SINCE=()
OLD_COUNT=0

fl_record_load() {
  local name reached since
  [ -f "$RECORD" ] && [ ! -L "$RECORD" ] && [ -r "$RECORD" ] || return 0
  while IFS=$'\t' read -r name reached since || [ -n "$name" ]; do
    cortex_fleet_plain_word "$name" 32 || continue
    [[ $reached =~ $TIME_RE ]] || reached=-
    [[ $since =~ $TIME_RE ]] || since=-
    OLD_NAME[OLD_COUNT]=$name
    OLD_REACHED[OLD_COUNT]=$reached
    OLD_SINCE[OLD_COUNT]=$since
    OLD_COUNT=$((OLD_COUNT + 1))
  done < "$RECORD"
}

# fl_record_of <name>: sets WAS_REACHED and WAS_SINCE, `-` when not recorded.
fl_record_of() {
  local k=0
  WAS_REACHED=- WAS_SINCE=-
  while [ "$k" -lt "$OLD_COUNT" ]; do
    if [ "${OLD_NAME[k]}" = "$1" ]; then
      WAS_REACHED=${OLD_REACHED[k]} WAS_SINCE=${OLD_SINCE[k]}
      return 0
    fi
    k=$((k + 1))
  done
}

NEW_LINES=
RECORD_NOTE=

fl_record_save() {
  local dir=$FM_HOME/state staged
  if [ ! -d "$dir" ] || [ -L "$dir" ]; then
    RECORD_NOTE="the times are not kept: $dir is not a folder"
    return 0
  fi
  if [ -L "$RECORD" ] || { [ -e "$RECORD" ] && [ ! -f "$RECORD" ]; }; then
    RECORD_NOTE="the times are not kept: $RECORD is not a regular file"
    return 0
  fi
  staged=$(mktemp "$dir/.cortex-fleet-reached.XXXXXX" 2> /dev/null) || {
    RECORD_NOTE="the times are not kept: cannot write in $dir"
    return 0
  }
  if ! { printf '%s' "$NEW_LINES" > "$staged" && mv -f -- "$staged" "$RECORD"; }; then
    rm -f -- "$staged"
    RECORD_NOTE="the times are not kept: cannot write $RECORD"
  fi
}

# --- asking one machine ----------------------------------------------------------------

# fl_ask <alias or empty> <home>: one bounded read. The answer is in $TMP/out,
# cut off one byte past the limit, what the call printed on standard error in
# $TMP/err, cut off too, and ASK_RC is its exit status: 124 when the bound
# ended it. Descriptor 7 carries standard error past the answer's own pipe.
fl_ask() {
  local alias=$1 home=$2
  : > "$TMP/out"
  : > "$TMP/err"
  printf 'unfinished\n' > "$TMP/rc"
  if [ -z "$alias" ]; then
    {
      {
        fm_run_timed "$TOTAL_SECONDS" env -i "HOME=${HOME:-/}" "SSH_ORIGINAL_COMMAND=$REQUEST_WORD $home" \
          "$BASH" "$GATE" "$home" < /dev/null 2>&7
        printf '%s\n' "$?" > "$TMP/rc"
      } | head -c "$((MAX_BYTES + 1))" > "$TMP/out"
    } 7>&1 | head -c "$ERR_BYTES" > "$TMP/err"
  else
    {
      {
        fm_run_timed "$TOTAL_SECONDS" ssh -T \
          -o BatchMode=yes \
          -o StrictHostKeyChecking=yes \
          -o UpdateHostKeys=no \
          -o ForwardAgent=no \
          -o ForwardX11=no \
          -o ClearAllForwardings=yes \
          -o 'SendEnv=-*' \
          -o PermitLocalCommand=no \
          -o ControlMaster=no \
          -o ControlPath=none \
          -o RequestTTY=no \
          -o "ConnectTimeout=$CONNECT_SECONDS" \
          -o ServerAliveInterval=5 \
          -o ServerAliveCountMax=3 \
          -o LogLevel=ERROR \
          -- "$alias" "$REQUEST_WORD" "$home" < /dev/null 2>&7
        printf '%s\n' "$?" > "$TMP/rc"
      } | head -c "$((MAX_BYTES + 1))" > "$TMP/out"
    } 7>&1 | head -c "$ERR_BYTES" > "$TMP/err"
  fi
  ASK_RC=$(cat "$TMP/rc" 2> /dev/null)
  case $ASK_RC in
    '' | *[!0-9]*) ASK_RC=unfinished ;;
  esac
}

# --- reading one answer --------------------------------------------------------------------

STATES='working|done|blocked|paused|needs-decision|failed|resolved|other|none'
LINK='https://[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?(/[A-Za-z0-9._+-]+)+/[1-9][0-9]{0,9}'
R_LEVEL='^level (counts|text)$'
R_OBSERVED='^observed ([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)$'
R_VIEW='^view (status|ready|backlog) (ok|failed|timeout|unreadable)$'
R_INBOX='^inbox ([0-9]{1,9})$'
R_FLIGHT='^flight ([0-9]{1,9}|-)$'
R_WORKER="^worker (ship|scout|secondmate|other) ($STATES) ([0-9]{1,12}|-)\$"
R_COUNT='^(workers-more|prs-more|prs-withheld) ([0-9]{1,9})$'
R_SESSION='^session (yes|no|unknown) (held|free|stale|unreadable|unknown|other) (healthy|down|unknown|other) (present|away|quiet|unknown|other)$'
R_WAITING='^waiting ([0-9]{1,9}) ([0-9]{1,9}|-)$'
R_HELD='^held ([0-9]{1,9}) ([0-9]{1,9}) ([0-9]{1,9})$'
R_QUEUED='^queued ([0-9]{1,9})$'
R_PR="^pr ($LINK) ($STATES|-) ([0-9]{1,12}|-)\$"
R_OMITTED='^t-omitted (status|ready|backlog)$'

# fl_parse: reads $TMP/out. On success every P_ variable holds one validated
# value of the reply, the worker and pr records are in $TMP/workers and
# $TMP/prs, and each view's text, when sent, is in $TMP/t-<view>. A record
# that comes twice where one is allowed matches no branch below and so fails
# like any unknown record. On failure P_ERROR says what is wrong, without
# quoting the answer.
fl_parse() {
  local size line n=0 last=''
  P_ERROR=
  P_LEVEL='' P_OBSERVED='' P_JQ=present
  P_V_STATUS='' P_V_READY='' P_V_BACKLOG=''
  P_INBOX='' P_FLIGHT='' P_SESSION='' P_LOCK='' P_CONSUMER='' P_POSTURE=''
  P_WAITING='' P_OLDEST='' P_BLOCKED='' P_DATED='' P_AGED='' P_QUEUED=''
  P_WORKERS_MORE='' P_PRS_MORE='' P_PRS_WITHHELD=''
  P_OMITTED=' '
  rm -f "$TMP/records" "$TMP/workers" "$TMP/prs" "$TMP/t-status" "$TMP/t-ready" "$TMP/t-backlog"
  : > "$TMP/workers"
  : > "$TMP/prs"

  size=$(wc -c < "$TMP/out" | tr -d ' ')
  if [ "$size" -gt "$MAX_BYTES" ]; then
    P_ERROR="its answer is longer than $MAX_BYTES bytes"
    return 1
  fi
  if [ "$size" -eq 0 ]; then
    P_ERROR="it answered nothing"
    return 1
  fi
  # The text lines go to one file per view, as sent; every other line is a record.
  if ! awk -v dir="$TMP" '
      substr($0, 1, 9) == "t status " { print substr($0, 10) > (dir "/t-status"); next }
      substr($0, 1, 8) == "t ready " { print substr($0, 9) > (dir "/t-ready"); next }
      substr($0, 1, 10) == "t backlog " { print substr($0, 11) > (dir "/t-backlog"); next }
      { print > (dir "/records") }
    ' "$TMP/out" 2> /dev/null || [ ! -f "$TMP/records" ]; then
    P_ERROR="its answer holds no record this command knows"
    return 1
  fi
  if [ "$(wc -l < "$TMP/records" | tr -d ' ')" -gt "$MAX_RECORDS" ]; then
    P_ERROR="its answer holds more than $MAX_RECORDS records"
    return 1
  fi

  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    if [ "$last" = end ]; then
      P_ERROR="its answer goes on after its last record"
      return 1
    fi
    last=$line
    case $n in
      1)
        case $line in
          'cortex-fleet-reply 1') continue ;;
          'cortex-fleet-reply '[0-9]*)
            P_ERROR="it answers in a newer form than this command reads"
            return 1
            ;;
        esac
        P_ERROR="its answer does not start as a fleet gate's does; is the gate the forced command of that key, and does the account's shell print nothing before it?"
        return 1
        ;;
    esac
    if [ "$line" = end ]; then
      continue
    elif [[ $line =~ $R_LEVEL ]] && [ -z "$P_LEVEL" ]; then
      P_LEVEL=${BASH_REMATCH[1]}
    elif [[ $line =~ $R_OBSERVED ]] && [ -z "$P_OBSERVED" ]; then
      P_OBSERVED=${BASH_REMATCH[1]}
    elif [ "$line" = 'missing jq' ] && [ "$P_JQ" = present ]; then
      P_JQ=missing
    elif [[ $line =~ $R_VIEW ]]; then
      case ${BASH_REMATCH[1]} in
        status) [ -z "$P_V_STATUS" ] && P_V_STATUS=${BASH_REMATCH[2]} ;;
        ready) [ -z "$P_V_READY" ] && P_V_READY=${BASH_REMATCH[2]} ;;
        backlog) [ -z "$P_V_BACKLOG" ] && P_V_BACKLOG=${BASH_REMATCH[2]} ;;
      esac || {
        P_ERROR="record $n of its answer repeats an earlier one"
        return 1
      }
    elif [[ $line =~ $R_INBOX ]] && [ -z "$P_INBOX" ]; then
      P_INBOX=${BASH_REMATCH[1]}
    elif [[ $line =~ $R_FLIGHT ]] && [ -z "$P_FLIGHT" ]; then
      P_FLIGHT=${BASH_REMATCH[1]}
    elif [[ $line =~ $R_WORKER ]]; then
      printf '%s\n' "$line" >> "$TMP/workers"
    elif [[ $line =~ $R_COUNT ]]; then
      case ${BASH_REMATCH[1]} in
        workers-more) [ -z "$P_WORKERS_MORE" ] && P_WORKERS_MORE=${BASH_REMATCH[2]} ;;
        prs-more) [ -z "$P_PRS_MORE" ] && P_PRS_MORE=${BASH_REMATCH[2]} ;;
        prs-withheld) [ -z "$P_PRS_WITHHELD" ] && P_PRS_WITHHELD=${BASH_REMATCH[2]} ;;
      esac || {
        P_ERROR="record $n of its answer repeats an earlier one"
        return 1
      }
    elif [[ $line =~ $R_SESSION ]] && [ -z "$P_SESSION" ]; then
      P_SESSION=${BASH_REMATCH[1]} P_LOCK=${BASH_REMATCH[2]}
      P_CONSUMER=${BASH_REMATCH[3]} P_POSTURE=${BASH_REMATCH[4]}
    elif [[ $line =~ $R_WAITING ]] && [ -z "$P_WAITING" ]; then
      P_WAITING=${BASH_REMATCH[1]} P_OLDEST=${BASH_REMATCH[2]}
    elif [[ $line =~ $R_HELD ]] && [ -z "$P_BLOCKED" ]; then
      P_BLOCKED=${BASH_REMATCH[1]} P_DATED=${BASH_REMATCH[2]} P_AGED=${BASH_REMATCH[3]}
    elif [[ $line =~ $R_QUEUED ]] && [ -z "$P_QUEUED" ]; then
      P_QUEUED=${BASH_REMATCH[1]}
    elif [ "${#line}" -le 400 ] && [[ $line =~ $R_PR ]] && [ "${line#*/./}" = "$line" ] &&
      [ "${line#*/../}" = "$line" ]; then
      printf '%s\n' "$line" >> "$TMP/prs"
    elif [[ $line =~ $R_OMITTED ]]; then
      P_OMITTED="$P_OMITTED${BASH_REMATCH[1]} "
    else
      P_ERROR="record $n of its answer is not one this command knows"
      return 1
    fi
  done < "$TMP/records"

  if [ "$last" != end ]; then
    P_ERROR="its answer stops before its last record"
    return 1
  fi
  if [ -z "$P_LEVEL" ] || [ -z "$P_OBSERVED" ] || [ -z "$P_V_STATUS" ] || [ -z "$P_V_READY" ] ||
    [ -z "$P_V_BACKLOG" ]; then
    P_ERROR="its answer lacks a record every answer holds"
    return 1
  fi
  if [ "$P_LEVEL" = counts ] &&
    { [ -e "$TMP/t-status" ] || [ -e "$TMP/t-ready" ] || [ -e "$TMP/t-backlog" ] || [ "$P_OMITTED" != ' ' ]; }; then
    P_ERROR="its answer holds text though it says it sends none"
    return 1
  fi
  if [ "$P_V_STATUS" = ok ] && { [ -z "$P_INBOX" ] || [ -z "$P_FLIGHT" ]; }; then
    P_ERROR="its answer lacks the records of a view it calls readable"
    return 1
  fi
  if [ "$P_V_READY" = ok ] && [ -z "$P_SESSION" ]; then
    P_ERROR="its answer lacks the records of a view it calls readable"
    return 1
  fi
  if [ "$P_V_BACKLOG" = ok ] && { [ -z "$P_WAITING" ] || [ -z "$P_BLOCKED" ] || [ -z "$P_QUEUED" ]; }; then
    P_ERROR="its answer lacks the records of a view it calls readable"
    return 1
  fi
  if [ "$(wc -l < "$TMP/workers" | tr -d ' ')" -gt 200 ] || [ "$(wc -l < "$TMP/prs" | tr -d ' ')" -gt 100 ]; then
    P_ERROR="its answer holds more worker or pull request records than a gate sends"
    return 1
  fi
}

# --- the digest of one machine ---------------------------------------------------------------

# fl_unread <view result> <what>: why a view's lines are not checked.
fl_unread() {
  local why
  case $1 in
    failed) why="that machine's $2 view failed" ;;
    timeout) why="that machine's $2 view did not finish in time" ;;
    *) why="that machine's gate could not read its $2 view" ;;
  esac
  [ "$P_JQ" = present ] || why="$why, and its gate found no jq"
  printf 'not checked: %s' "$why"
}

fl_digest() {  # <name>
  local name=$1 value kinds states newest count more pass link reported at said ready other list
  local shown=0 total line

  if [ "$P_V_READY" != ok ]; then
    value=$(fl_unread "$P_V_READY" readiness)
  else
    case $P_SESSION in
      yes) value="can take input now" ;;
      no) value="cannot take input now" ;;
      *) value="not known to take input now" ;;
    esac
    value="$value (session lock $P_LOCK, wake consumer $P_CONSUMER, owner $P_POSTURE)"
  fi
  printf '  %s session: %s\n' "$name" "$value"

  if [ "$P_V_BACKLOG" != ok ]; then
    value=$(fl_unread "$P_V_BACKLOG" backlog)
  else
    if [ "$P_WAITING" -eq 0 ]; then
      value="nothing on the owner now"
    else
      value="$P_WAITING on the owner now"
      [ "$P_OLDEST" = - ] || value="$value, the oldest for $(fl_plural "$P_OLDEST" day)"
    fi
    more=$((P_BLOCKED + P_DATED + P_AGED))
    [ "$more" -eq 0 ] ||
      value="$value; $more more held and not asking now: $P_BLOCKED blocked, $P_DATED dated, $P_AGED aged"
  fi
  printf '  %s waiting: %s\n' "$name" "$value"

  if [ "$P_V_BACKLOG" != ok ]; then
    value=$(fl_unread "$P_V_BACKLOG" backlog)
  else
    ready=0 other=0 list=''
    # Ready first: a link whose task last reported done.
    for pass in ready other; do
      while read -r _ link reported at; do
        [ -n "$link" ] || continue
        if [ "$pass" = ready ]; then
          [ "$reported" = "done" ] || continue
          ready=$((ready + 1))
        else
          [ "$reported" != "done" ] || continue
          other=$((other + 1))
        fi
        case $reported in
          -) said="its task is not among the task records read" ;;
          none) said="its task has reported nothing yet" ;;
          *) said="its task last reported $reported" ;;
        esac
        [ "$at" = - ] || said="$said at $(fl_time "$at")"
        list="$list${list:+, }$link ($said)"
      done < "$TMP/prs"
    done
    if [ $((ready + other)) -eq 0 ]; then
      value="none recorded"
    else
      value="$ready ready, $other other: $list"
    fi
    [ -z "$P_PRS_MORE" ] || value="$value; $P_PRS_MORE more not sent"
    [ -z "$P_PRS_WITHHELD" ] || value="$value; $(fl_plural "$P_PRS_WITHHELD" link) withheld by that machine as not a plain https link"
  fi
  printf '  %s pull requests: %s\n' "$name" "$value"

  if [ "$P_V_STATUS" != ok ]; then
    value=$(fl_unread "$P_V_STATUS" status)
  else
    count=$(wc -l < "$TMP/workers" | tr -d ' ')
    if [ "$count" -eq 0 ]; then
      value="no task record"
    else
      # Every field of these records was checked against a fixed list above.
      line=$(awk '
        function listed(counts, names,    n, part, k, out) {
          n = split(names, part, " ")
          for (k = 1; k <= n; k++)
            if (counts[part[k]] > 0) out = out (out == "" ? "" : ", ") counts[part[k]] " " part[k]
          return out
        }
        { kind[$2]++; state[$3]++; if ($4 != "-" && $4 + 0 > newest + 0) newest = $4 }
        END {
          printf "%s\t%s\t%s\n", listed(kind, "ship scout secondmate other"),
            listed(state, "working done blocked paused needs-decision failed resolved other none"),
            (newest == "" ? "-" : newest)
        }' "$TMP/workers")
      IFS=$'\t' read -r kinds states newest <<< "$line"
      value="$(fl_plural "$count" "task record"): $kinds; last reported: $states"
      [ "$newest" = - ] || value="$value; the newest report at $(fl_time "$newest")"
      [ -z "$P_WORKERS_MORE" ] || value="$value; $P_WORKERS_MORE more not sent"
    fi
  fi
  printf '  %s workers: %s\n' "$name" "$value"

  if [ "$P_V_STATUS" != ok ]; then
    value=$(fl_unread "$P_V_STATUS" status)
  else
    value="$(fl_plural "$P_INBOX" note) waiting for its primary"
    if [ "$P_FLIGHT" = - ]; then
      value="$value, no backlog read"
    else
      value="$value, $(fl_plural "$P_FLIGHT" row) in flight"
    fi
  fi
  if [ "$P_V_BACKLOG" = ok ]; then
    value="$value, $P_QUEUED queued"
  fi
  printf '  %s queue: %s\n' "$name" "$value"

  [ "$P_LEVEL" = text ] || return 0

  # The status view as that machine printed it, made safe to show.
  if [ -f "$TMP/t-status" ]; then
    total=$(wc -l < "$TMP/t-status" | tr -d ' ')
    fl_clean < "$TMP/t-status" > "$TMP/shown"
    while IFS= read -r line; do
      shown=$((shown + 1))
      [ "$shown" -le "$TEXT_LINES" ] || break
      printf '  %s text:%s\n' "$name" "${line:+ $line}"
    done < "$TMP/shown"
    [ "$total" -le "$TEXT_LINES" ] ||
      printf '  %s text: %s more lines not shown\n' "$name" "$((total - TEXT_LINES))"
  else
    case $P_OMITTED in
      *' status '*) printf '  %s text: not shown: that machine left its status text out as too long\n' "$name" ;;
    esac
  fi

  # Each hold that waits on the owner now, from the backlog text. The text is
  # data for jq, on standard input, and its answer is made safe like the rest.
  if [ ! -f "$TMP/t-backlog" ]; then
    case $P_OMITTED in
      *' backlog '*) printf '  %s hold: not shown: that machine left its backlog text out as too long\n' "$name" ;;
    esac
  elif ! command -v jq > /dev/null 2>&1; then
    printf '  %s hold: not shown: jq is not installed on this machine\n' "$name"
  elif ! jq -r '.backlog.records[]? | select(.structured == true and .captain_actionable == true)
      | "\(.id | tostring) - \(.title // "" | tostring) (\(.hold_reason // "no reason recorded" | tostring))"' \
    < "$TMP/t-backlog" > "$TMP/holds" 2> /dev/null; then
    printf '  %s hold: not shown: the backlog text that machine sent cannot be read\n' "$name"
  else
    shown=0
    total=$(wc -l < "$TMP/holds" | tr -d ' ')
    fl_clean < "$TMP/holds" > "$TMP/shown"
    while IFS= read -r line; do
      shown=$((shown + 1))
      [ "$shown" -le "$HOLD_LINES" ] || break
      printf '  %s hold: %s\n' "$name" "$line"
    done < "$TMP/shown"
    [ "$total" -le "$HOLD_LINES" ] ||
      printf '  %s hold: %s more not shown\n' "$name" "$((total - HOLD_LINES))"
  fi
}

# --- every machine, one after another ------------------------------------------------------------

N_READ=0
N_UNREACHABLE=0
N_REFUSED=0
N_UNREADABLE=0

# fl_miss <name> <words> <reason>: the line of a machine that was not read,
# and its record: the time it was last read stays, "since" starts now unless
# it was already not answering.
fl_miss() {
  local name=$1 since=$WAS_SINCE before
  [ "$since" != - ] || since=$NOW
  if [ "$WAS_REACHED" = - ]; then
    before="never reached from this home"
  else
    before="last reached $WAS_REACHED"
  fi
  printf 'machine %s: %s since %s (%s): %s\n' "$name" "$2" "$since" "$before" "$3"
  NEW_LINES="$NEW_LINES$name"$'\t'"$WAS_REACHED"$'\t'"$since"$'\n'
}

fl_record_load

echo "cortex fleet status: home $FM_HOME"
echo "machines: $CORTEX_FLEET_COUNT listed in $CORTEX_FLEET_FILE"

I=0
while [ "$I" -lt "$CORTEX_FLEET_COUNT" ]; do
  NAME=${CORTEX_FLEET_NAME[I]}
  ALIAS=${CORTEX_FLEET_ALIAS[I]}
  FAR_HOME=${CORTEX_FLEET_HOME[I]}
  I=$((I + 1))
  fl_record_of "$NAME"
  fl_ask "$ALIAS" "$FAR_HOME"
  NOW=$(fl_now)
  SIZE=$(wc -c < "$TMP/out" | tr -d ' ')
  REASON=$(fl_reason "$TMP/err")

  if [ "$SIZE" -gt "$MAX_BYTES" ]; then
    N_UNREADABLE=$((N_UNREADABLE + 1))
    fl_miss "$NAME" "not understood" "its answer is longer than $MAX_BYTES bytes"
  elif [ "$ASK_RC" = 124 ]; then
    N_UNREACHABLE=$((N_UNREACHABLE + 1))
    fl_miss "$NAME" "not reachable" "no answer within $(fl_plural "$TOTAL_SECONDS" second)"
  elif [ "$ASK_RC" = unfinished ]; then
    N_UNREACHABLE=$((N_UNREACHABLE + 1))
    fl_miss "$NAME" "not reachable" "the read ended before it gave a result"
  elif [ -n "$ALIAS" ] && [ "$ASK_RC" = 255 ]; then
    N_UNREACHABLE=$((N_UNREACHABLE + 1))
    fl_miss "$NAME" "not reachable" "${REASON:-ssh gave no reason}"
  elif [ "$ASK_RC" = 2 ] && [ "${REASON#cortex-fleet-gate: refused: }" != "$REASON" ]; then
    N_REFUSED=$((N_REFUSED + 1))
    fl_miss "$NAME" "refused" "${REASON#cortex-fleet-gate: refused: }"
  elif [ "$ASK_RC" != 0 ]; then
    N_UNREADABLE=$((N_UNREADABLE + 1))
    if [ "$ASK_RC" = 127 ]; then
      fl_miss "$NAME" "not understood" "no fleet gate answered there (exit status 127); is it the forced command of that key?"
    else
      fl_miss "$NAME" "not understood" "what answered there ended with status $ASK_RC${REASON:+: $REASON}"
    fi
  elif ! fl_parse; then
    N_UNREADABLE=$((N_UNREADABLE + 1))
    fl_miss "$NAME" "not understood" "$P_ERROR"
  else
    N_READ=$((N_READ + 1))
    if [ -z "$ALIAS" ]; then HOW="this machine"; else HOW="over the ssh alias $ALIAS"; fi
    if [ "$P_LEVEL" = text ]; then SENT="counts and text"; else SENT="counts only"; fi
    printf 'machine %s: reached at %s, %s, %s; its clock read %s\n' "$NAME" "$NOW" "$HOW" "$SENT" "$P_OBSERVED"
    NEW_LINES="$NEW_LINES$NAME"$'\t'"$NOW"$'\t'-$'\n'
    fl_digest "$NAME"
  fi
done

fl_record_save

SUMMARY="$N_READ of $(fl_plural "$CORTEX_FLEET_COUNT" machine) read, $N_UNREACHABLE not reachable, $N_REFUSED refused, $N_UNREADABLE not understood"
[ -z "$RECORD_NOTE" ] || SUMMARY="$SUMMARY; $RECORD_NOTE"
echo "summary: $SUMMARY"
[ "$N_READ" -eq "$CORTEX_FLEET_COUNT" ]
