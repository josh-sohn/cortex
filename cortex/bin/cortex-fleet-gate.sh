#!/usr/bin/env bash
# cortex-fleet-gate.sh - answer one fixed read-only request about one home, as the forced command of an SSH key.
#
# Usage:
#   cortex-fleet-gate.sh <home>       the request is read from SSH_ORIGINAL_COMMAND
#   cortex-fleet-gate.sh -h | --help
#
# Owns: the far side of `cortex fleet status`: which request is served, which
# of the home's read-only views run for it, and what of their output crosses
# to the machine that asked. cortex-fleet.sh owns the calling side and the
# digest; cortex/docs/fleet.md owns the setup on each machine.
#
# Self-contained: it needs no other Cortex file, so it can be copied alone
# onto a machine whose home still runs the original Firstmate. From the home
# it runs the three views named below and loads bin/fm-timeout-lib.sh, which
# bounds each of them.
#
# <home> is the one home this gate may read, an absolute path of letters,
# digits, ., _, - and / with no empty, . or .. component and no trailing /,
# at most 1024 characters long. As a forced command it is written once, by the
# machine's owner, on the key's line in authorized_keys:
#
#   restrict,command="<this file> <home>" <key type> <key> <comment>
#
# so the machine that asks cannot name another home.
#
# The request. SSH_ORIGINAL_COMMAND is read as data and compared, as one
# string, with the single form this gate serves:
#
#   cortex-fleet-status-1 <home>
#
# where <home> must be this gate's own argument, character for character. It
# is never evaluated, expanded or split into a command, and it is never
# printed back. Anything else is refused with one line on standard error,
# `cortex-fleet-gate: refused: <reason>`, and exit status 2: no request, a
# request over 2048 characters, another home, or any other text.
#
# The views. For a served request it runs, in the home, with a clean
# environment (PATH, HOME and FM_HOME only), each bounded at 20 seconds:
#
#   bin/fm-inbox.sh status                        notes waiting, work in flight, task records
#   bin/fm-inbox.sh ready                         whether the primary session can take input
#   bin/fm-fleet-snapshot.sh --contribution-input the backlog's rows and each task's pull request
#
# All three read records and send no wake. This gate writes no file, in the
# home or elsewhere. The third view and the bounding library keep scratch
# files in the system's temporary folder while they run and remove them. The
# second loads a library that creates the home's state folder when it is
# missing, so a home without one is refused before any view runs.
# The PATH is fixed here and takes nothing from the caller or from a login
# shell: /usr/bin:/bin:/usr/sbin:/sbin, then each of /opt/homebrew/bin,
# /usr/local/bin, /home/linuxbrew/.linuxbrew/bin, /run/current-system/sw/bin
# and /nix/var/nix/profiles/default/bin that exists.
# Of the caller's other variables only HOME and SSH_ORIGINAL_COMMAND are read.
# The rest are dropped first, because the bounding library runs in this shell
# and not in a view's clean environment: it takes a scratch folder and a
# mechanism from variables, and so does the perl it may run.
#
# The level decides what crosses, and it is set on this machine only: the
# request cannot raise it.
#   counts  the default. Numbers, states from fixed lists, times and pull
#           request links. No name, title, path or other free text.
#   text    when the home holds the regular file config/cortex-fleet-text:
#           the counts, then each view's output as it prints, up to 524288
#           bytes a view as sent, so a whole reply stays under 2097152 bytes.
#
# The reply, on standard output, one record per line:
#
#   cortex-fleet-reply 1
#   level counts|text
#   observed <UTC time, YYYY-MM-DDTHH:MM:SSZ>     this machine's clock
#   missing jq                                    only when jq is not on the PATH above
#   view status ok|failed|timeout|unreadable
#   inbox <n>                                     notes waiting for the primary
#   flight <n>|-                                  backlog rows in flight; - without a backlog
#   worker <kind> <state> <epoch>|-               one per task record, at most 200
#   workers-more <n>                              task records beyond those
#   view ready ok|failed|timeout|unreadable
#   session yes|no|unknown <lock> <consumer> <posture>
#   view backlog ok|failed|timeout|unreadable
#   waiting <n> <days>|-                          holds waiting on the owner now, and the oldest's age
#   held <blocked> <dated> <aged>                 owner holds that are not asking now
#   queued <n>                                    queued backlog rows
#   pr <link> <state> <epoch>|-                   one per task record that holds a link, at most 100
#   prs-more <n>                                  links beyond those
#   prs-withheld <n>                              recorded links that are not plain https links
#   t status|ready|backlog <line>                 text level: one line of that view's output
#   t-omitted status|ready|backlog                text level: that view's lines would take over 524288 bytes
#   end
#
# A view is failed when it ended with an error, timeout when it passed its
# bound, and unreadable when its output is not what this gate reads or is over
# the size limit; a view that is not ok sends none of its records.
# <kind> is ship, scout, secondmate or other. <state> is the first word of the
# task's last status line (working, done, blocked, paused, needs-decision,
# failed, resolved), other for any different word, none before the first
# line, and - on a pr record whose task the status view did not list; it is
# history, not current state. <epoch> is that line's own time stamp. <lock> is
# held, free, stale, unreadable, unknown or other; <consumer> is healthy,
# down, unknown or other; <posture> is present, away, quiet, unknown or
# other. A link is https, a host, a path of letters, digits, ., _, + and -,
# and a number, at most 300 characters.
#
# Exit status: 0 the request was served, whatever each view returned;
# 2 refused, or a usage error.
set -u
# Before any variable of this script's own is set, so none of them is dropped.
for NAME in $(compgen -e); do
  case $NAME in
    PATH | HOME | SSH_ORIGINAL_COMMAND) ;;
    *) unset "$NAME" 2> /dev/null || : ;; # a shell's own read-only one stays
  esac
done
LC_ALL=C
export LC_ALL

REQUEST_WORD=cortex-fleet-status-1
REPLY_VERSION=1
MAX_REQUEST=2048
VIEW_SECONDS=20
VIEW_BYTES=524288
MAX_WORKERS=200
MAX_PRS=100

usage() {
  sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
}

# The one line a refusal prints. The request itself is never part of it.
refuse() {  # <reason>
  printf 'cortex-fleet-gate: refused: %s\n' "$1" >&2
  exit 2
}

# plain_home <path>: the rule for <home> stated in the header.
plain_home() {
  case $1 in
    /*) ;;
    *) return 1 ;;
  esac
  case $1 in
    *[!A-Za-z0-9._/-]* | *//* | */) return 1 ;;
  esac
  case $1/ in
    */./* | */../*) return 1 ;;
  esac
  [ "${#1}" -le 1024 ]
}

case ${1-} in
  -h | --help)
    usage
    exit 0
    ;;
esac
[ "$#" -eq 1 ] || refuse "this gate takes one argument, the home it may read"
HOME_DIR=$1
plain_home "$HOME_DIR" || refuse "the home this gate was given is not a plain absolute path"

REQUEST=${SSH_ORIGINAL_COMMAND-}
[ -n "$REQUEST" ] || refuse "no request: this gate answers only as the forced command of an SSH key"
[ "${#REQUEST}" -le "$MAX_REQUEST" ] || refuse "the request is too long"
if [ "$REQUEST" != "$REQUEST_WORD $HOME_DIR" ]; then
  case $REQUEST in
    "$REQUEST_WORD "*)
      if plain_home "${REQUEST#"$REQUEST_WORD "}"; then
        refuse "the request names another home than the one this key may read"
      fi
      ;;
  esac
  refuse "not the request this gate serves"
fi

[ -d "$HOME_DIR" ] || refuse "the home this key may read is not a directory on this machine"
for NEEDED in bin/fm-inbox.sh bin/fm-fleet-snapshot.sh bin/fm-timeout-lib.sh; do
  [ -f "$HOME_DIR/$NEEDED" ] ||
    refuse "the home this key may read holds no $NEEDED, so it is not a Firstmate or Cortex home"
done
[ -d "$HOME_DIR/state" ] ||
  refuse "the home this key may read has no state folder, and reading it would create one"

# The fixed PATH of the header, and the only environment a view is given.
GATE_PATH=/usr/bin:/bin:/usr/sbin:/sbin
for EXTRA in /opt/homebrew/bin /usr/local/bin /home/linuxbrew/.linuxbrew/bin \
  /run/current-system/sw/bin /nix/var/nix/profiles/default/bin; do
  [ ! -d "$EXTRA" ] || GATE_PATH=$GATE_PATH:$EXTRA
done
PATH=$GATE_PATH
export PATH
GATE_HOME=${HOME:-/}

LEVEL=counts
if [ -f "$HOME_DIR/config/cortex-fleet-text" ] && [ ! -L "$HOME_DIR/config/cortex-fleet-text" ]; then
  LEVEL=text
fi

# shellcheck source=bin/fm-timeout-lib.sh
. "$HOME_DIR/bin/fm-timeout-lib.sh"
command -v fm_run_timed > /dev/null 2>&1 ||
  refuse "the home's bin/fm-timeout-lib.sh does not provide fm_run_timed, so no view can be bounded"

HAVE_JQ=yes
command -v jq > /dev/null 2>&1 || HAVE_JQ=no

# --- the three views ---------------------------------------------------------------

# Each view's output is captured with its exit status on a last line of its
# own, and cut off a little past the size limit, so a view that prints without
# end cannot fill this shell. split_capture then sets VIEW_RC (a number, or
# `large` when the output passed the limit) and VIEW_BODY.
CAPTURE_BYTES=$((VIEW_BYTES + 64))

split_capture() {  # <captured text>
  local last
  # The last line is cut out by tail and by length, not by a shell pattern: a
  # pattern that finds no line end in half a megabyte keeps this shell busy
  # for longer than any caller waits.
  last=$(printf '%s' "$1" | tail -n 1 | head -c 32)
  VIEW_BODY=
  VIEW_RC=large
  case $last in
    '[rc='*']')
      VIEW_RC=${last#'[rc='}
      VIEW_RC=${VIEW_RC%']'}
      case $VIEW_RC in
        '' | *[!0-9]*) VIEW_RC=large ;;
      esac
      ;;
  esac
  [ "$VIEW_RC" != large ] || return 0
  VIEW_BODY=${1:0:$((${#1} - ${#last}))}
  VIEW_BODY=${VIEW_BODY%$'\n'}
  VIEW_BODY=${VIEW_BODY%$'\n'}
  [ "${#VIEW_BODY}" -le "$VIEW_BYTES" ] || {
    VIEW_BODY=
    VIEW_RC=large
  }
}

# view_result <rc>: ok, failed, timeout or, for output past the limit,
# unreadable. 124 is how fm_run_timed reports the bound.
view_result() {
  case $1 in
    0) printf ok ;;
    124) printf timeout ;;
    large) printf unreadable ;;
    *) printf failed ;;
  esac
}

CAPTURED=$(
  {
    fm_run_timed "$VIEW_SECONDS" env -i "PATH=$GATE_PATH" "HOME=$GATE_HOME" "FM_HOME=$HOME_DIR" \
      "$HOME_DIR/bin/fm-inbox.sh" status < /dev/null 2> /dev/null
    printf '\n[rc=%s]' "$?"
  } | head -c "$CAPTURE_BYTES"
)
split_capture "$CAPTURED"
STATUS_RC=$VIEW_RC STATUS_BODY=$VIEW_BODY

CAPTURED=$(
  {
    fm_run_timed "$VIEW_SECONDS" env -i "PATH=$GATE_PATH" "HOME=$GATE_HOME" "FM_HOME=$HOME_DIR" \
      "$HOME_DIR/bin/fm-inbox.sh" ready < /dev/null 2> /dev/null
    printf '\n[rc=%s]' "$?"
  } | head -c "$CAPTURE_BYTES"
)
split_capture "$CAPTURED"
READY_RC=$VIEW_RC READY_BODY=$VIEW_BODY

CAPTURED=$(
  {
    fm_run_timed "$VIEW_SECONDS" env -i "PATH=$GATE_PATH" "HOME=$GATE_HOME" "FM_HOME=$HOME_DIR" \
      "$HOME_DIR/bin/fm-fleet-snapshot.sh" --contribution-input < /dev/null 2> /dev/null
    printf '\n[rc=%s]' "$?"
  } | head -c "$CAPTURE_BYTES"
)
split_capture "$CAPTURED"
BACKLOG_RC=$VIEW_RC BACKLOG_BODY=$VIEW_BODY
CAPTURED=

# --- what crosses at the counts level --------------------------------------------------

# The status view is the human one, so it is read by its shape: the inbox
# line, the rows under "in flight" up to the next blank line, and the rows
# under "workers", whose first three fields are the task's id, kind and
# delivery mode and whose rest is its last status line. Prints
#   I <n> / F <n or -> / W <id> <kind> <state> <epoch or ->
# tab-separated; the ids are used here to join the pull request links and
# never leave this machine at the counts level.
status_rows() {
  awk '
    function state_of(rest,    head, cut) {
      if (rest == "(no events yet)") return "none"
      head = rest
      cut = index(head, ":")
      if (cut > 0) head = substr(head, 1, cut - 1)
      cut = index(head, "[")
      if (cut > 0) head = substr(head, 1, cut - 1)
      gsub(/^[ \t]+|[ \t]+$/, "", head)
      if (head == "working" || head == "done" || head == "blocked" || head == "paused" ||
          head == "needs-decision" || head == "failed" || head == "resolved") return head
      return "other"
    }
    function at_of(rest,    head, cut) {
      head = rest
      cut = index(head, ":")
      if (cut > 0) head = substr(head, 1, cut - 1)
      if (match(head, /\[at=[0-9]+\]/) && RLENGTH <= 17) return substr(head, RSTART + 4, RLENGTH - 5)
      return "-"
    }
    /^inbox +[0-9]+ note/ { printf "I\t%s\n", $2; next }
    /^--- in flight ---$/ { section = "flight"; flight = 0; seen_flight = 1; next }
    /^--- workers ---$/ { section = "workers"; next }
    /^\(no backlog at / { section = ""; no_backlog = 1; next }
    /^$/ { section = ""; next }
    section == "flight" { flight++; next }
    section == "workers" && NF >= 3 {
      kind = $2
      if (kind != "ship" && kind != "scout" && kind != "secondmate") kind = "other"
      rest = $0
      sub(/^[ \t]*[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]*/, "", rest)
      printf "W\t%s\t%s\t%s\t%s\n", $1, kind, state_of(rest), at_of(rest)
    }
    END {
      if (seen_flight) printf "F\t%d\n", flight
      else if (no_backlog) printf "F\t-\n"
    }
  '
}

LINK_RE='^https://[a-z0-9]([a-z0-9.-]{0,251}[a-z0-9])?(/[A-Za-z0-9._+-]+)+/[1-9][0-9]{0,9}$'
WAITING_RE='^waiting [0-9]+ ([0-9]+|-)$'
HELD_RE='^held [0-9]+ [0-9]+ [0-9]+$'
QUEUED_RE='^queued [0-9]+$'
SESSION_RE='^session (yes|no|unknown) [a-z]+ [a-z]+ [a-z]+$'

# plain_link <text>: the rule for a link stated in the header.
plain_link() {
  [ "${#1}" -le 300 ] || return 1
  case $1/ in
    */./* | */../*) return 1 ;;
  esac
  [[ $1 =~ $LINK_RE ]]
}

RECORDS=

record() {  # <line>: one record of the reply
  RECORDS="$RECORDS$1"$'\n'
}

ROWS=
STATUS_VIEW=$(view_result "$STATUS_RC")
if [ "$STATUS_VIEW" = ok ]; then
  ROWS=$(printf '%s\n' "$STATUS_BODY" | status_rows)
  INBOX=$(printf '%s\n' "$ROWS" | awk -F '\t' '$1 == "I" { print $2; exit }')
  case $INBOX in
    '' | *[!0-9]*) STATUS_VIEW=unreadable ;;
  esac
fi
record "view status $STATUS_VIEW"
if [ "$STATUS_VIEW" = ok ]; then
  record "inbox $INBOX"
  FLIGHT=$(printf '%s\n' "$ROWS" | awk -F '\t' '$1 == "F" { print $2; exit }')
  case $FLIGHT in
    '' | *[!0-9]*) FLIGHT=- ;;
  esac
  record "flight $FLIGHT"
  # Sorted, so the order says nothing about the ids the rows came from.
  WORKERS=$(printf '%s\n' "$ROWS" | awk -F '\t' '$1 == "W" { printf "worker %s %s %s\n", $3, $4, $5 }' | sort)
  TOTAL=0
  while IFS= read -r LINE; do
    [ -n "$LINE" ] || continue
    TOTAL=$((TOTAL + 1))
    [ "$TOTAL" -gt "$MAX_WORKERS" ] || record "$LINE"
  done << EOF
$WORKERS
EOF
  [ "$TOTAL" -le "$MAX_WORKERS" ] || record "workers-more $((TOTAL - MAX_WORKERS))"
else
  ROWS=
fi

READY_VIEW=$(view_result "$READY_RC")
SESSION=
if [ "$READY_VIEW" = ok ]; then
  if [ "$HAVE_JQ" = yes ] && SESSION=$(printf '%s\n' "$READY_BODY" | jq -r '
      def word($known): . as $v | if ($v | type) == "string" and any($known[]; . == $v) then $v else "other" end;
      if type == "object" and .schema == "fm-primary-ready.v1" then
        "session \(if .can_receive == true then "yes" elif .can_receive == false then "no" else "unknown" end)"
        + " \(.lock.state | word(["held", "free", "stale", "unreadable", "unknown"]))"
        + " \(.wake_consumer.state | word(["healthy", "down", "unknown"]))"
        + " \(.posture.state | word(["present", "away", "quiet", "unknown"]))"
      else error("not a readiness record") end' 2> /dev/null) && [[ $SESSION =~ $SESSION_RE ]]; then
    :
  else
    READY_VIEW=unreadable
  fi
fi
record "view ready $READY_VIEW"
[ "$READY_VIEW" != ok ] || record "$SESSION"

BACKLOG_VIEW=$(view_result "$BACKLOG_RC")
COUNTS=
if [ "$BACKLOG_VIEW" = ok ]; then
  # Three count lines, then one "<task id> <link>" line per task record that
  # holds a link, written by @tsv so a tab, a line end or a backslash inside
  # either stays on its line as an escape, which no plain link holds. A row
  # without upstream's hold classification makes the view unreadable instead
  # of counting as no hold.
  if [ "$HAVE_JQ" = yes ] && COUNTS=$(printf '%s\n' "$BACKLOG_BODY" | jq -r '
      def rows: [.backlog.records[]? | select(.structured == true)];
      if (type != "object") or (.backlog | type) != "object" or (.tasks | type) != "array" then
        error("not a contribution input")
      elif any(rows[]; (has("captain_actionable") and has("hold_bucket")) | not) then
        error("rows without a hold classification")
      else
        ([rows[] | select(.captain_actionable == true)]) as $live
        | ([$live[] | .hold_age_days | numbers | floor | select(. >= 0)] | max) as $oldest
        | "waiting \($live | length) \(if $oldest == null then "-" else $oldest end)",
          "held \([rows[] | select(.hold_bucket == "blocked")] | length) \([rows[] | select(.hold_bucket == "dated")] | length) \([rows[] | select(.hold_bucket == "aged")] | length)",
          "queued \([rows[] | select(.state == "queued")] | length)",
          (.tasks[] | select((.id | type) == "string" and (.pr.url | type) == "string" and .pr.url != "")
            | [.id, .pr.url] | @tsv)
      end' 2> /dev/null); then
    :
  else
    BACKLOG_VIEW=unreadable
  fi
fi
if [ "$BACKLOG_VIEW" = ok ]; then
  WAITING=$(printf '%s\n' "$COUNTS" | sed -n '1p')
  HELD=$(printf '%s\n' "$COUNTS" | sed -n '2p')
  QUEUED=$(printf '%s\n' "$COUNTS" | sed -n '3p')
  [[ $WAITING =~ $WAITING_RE ]] || BACKLOG_VIEW=unreadable
  [[ $HELD =~ $HELD_RE ]] || BACKLOG_VIEW=unreadable
  [[ $QUEUED =~ $QUEUED_RE ]] || BACKLOG_VIEW=unreadable
fi
record "view backlog $BACKLOG_VIEW"
if [ "$BACKLOG_VIEW" = ok ]; then
  record "$WAITING"
  record "$HELD"
  record "$QUEUED"
  # Each link with its task's last state and time, joined by task id.
  JOINED=$(
    {
      printf '%s\n' "$ROWS"
      printf '%s\n' ---
      printf '%s\n' "$COUNTS" | sed -n '4,$p'
    } | awk -F '\t' '
      $0 == "---" { links = 1; next }
      !links { if ($1 == "W") { state[$2] = $4; at[$2] = $5 }; next }
      NF == 2 { printf "%s\t%s\t%s\n", $2, ($1 in state) ? state[$1] : "-", ($1 in at) ? at[$1] : "-" }
    ' | sort
  )
  SENT=0
  MORE=0
  WITHHELD=0
  while IFS=$'\t' read -r LINK STATE AT; do
    [ -n "$LINK" ] || continue
    if ! plain_link "$LINK"; then
      WITHHELD=$((WITHHELD + 1))
    elif [ "$SENT" -ge "$MAX_PRS" ]; then
      MORE=$((MORE + 1))
    else
      SENT=$((SENT + 1))
      record "pr $LINK $STATE $AT"
    fi
  done << EOF
$JOINED
EOF
  [ "$MORE" -eq 0 ] || record "prs-more $MORE"
  [ "$WITHHELD" -eq 0 ] || record "prs-withheld $WITHHELD"
fi

# --- the reply ------------------------------------------------------------------------

# text_of <view name> <rc> <body>: that view as it printed, at the text
# level. The limit is counted on the lines as sent, each with its prefix, so
# three views of many short lines cannot make a reply longer than a reader
# takes.
text_of() {
  local sent
  if [ "$2" = large ]; then
    printf 't-omitted %s\n' "$1"
    return 0
  fi
  [ -n "$3" ] || return 0
  sent=$(printf '%s\n' "$3" | sed "s/^/t $1 /")
  if [ "${#sent}" -gt "$VIEW_BYTES" ]; then
    printf 't-omitted %s\n' "$1"
  else
    printf '%s\n' "$sent"
  fi
}

printf 'cortex-fleet-reply %s\n' "$REPLY_VERSION"
printf 'level %s\n' "$LEVEL"
printf 'observed %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
[ "$HAVE_JQ" = yes ] || printf 'missing jq\n'
printf '%s' "$RECORDS"
if [ "$LEVEL" = text ]; then
  text_of status "$STATUS_RC" "$STATUS_BODY"
  text_of ready "$READY_RC" "$READY_BODY"
  text_of backlog "$BACKLOG_RC" "$BACKLOG_BODY"
fi
printf 'end\n'
exit 0
