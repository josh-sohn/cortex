#!/usr/bin/env bash
# cortex-error-pause-lib.sh - Cortex's pause after error-ended continuations, integration point IP6.
#
# bin/fm-claude-stop-autoarm.sh sources it in a home that opted in. Anywhere
# else that hook is exactly upstream's.
#
# Opt-in, one home at a time: the presence flag config/cortex-error-pause.
# The file's presence turns this on; its content is not read. It is off when
# absent and is not inherited by another home. The hook looks for the flag at
# every turn end and does not even read this file without it, so a home that
# never set the flag cannot be affected by anything here, and deleting the
# flag turns it off at the next turn end with no restart.
#
# Claude Code primary only. The hook is Claude Code's Stop and StopFailure
# hook, so nothing here runs for any other harness.
#
# Upstream paces every StopFailure-driven continuation to one per fixed
# cooldown (FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN, 300 seconds). While the API
# keeps failing, error -> continuation -> error therefore repeats at that one
# spacing with no growth and no end: 288 turns a day that can only fail again.
#
# This file changes three things, and nothing else.
#
#   1. Growing pause. The first continuation after an error, and the retry
#      after it, are spaced exactly as upstream spaces them. From the second
#      consecutive error-ended continuation on, the pause doubles each time up
#      to a ceiling (CORTEX_ERROR_PAUSE_MAX, 900 seconds). One ordinary Stop,
#      which is a turn the API answered, puts the pause back to upstream's.
#      The ceiling is also the longest a held notification can lag behind a
#      recovery, which is why its default is short.
#
#   2. Sign-in failure. A retry cannot repair an expired sign-in; somebody
#      has to sign in. Supervision must still come back by itself once
#      somebody has, in every home, without a message typed into each session.
#      So a sign-in failure keeps being retried, but only at the ceiling: when
#      a continuation ends in a sign-in failure the pause goes straight to the
#      ceiling and stays there, and the first continuation paced that way
#      carries one line saying so. An ordinary Stop ends it, and an error of
#      another kind goes back to the growing pause.
#
#   3. The hand-back retry. A home that also has upstream's
#      config/supervision-handoff-ack gets, with every hand-back, an owner
#      (bin/fm-supervision-handoff.sh) that rings main again at a fixed
#      interval, FM_SUPERVISION_HANDOFF_RETRY_SECONDS, 300 seconds, for as long
#      as the hand-back is unacknowledged. A failing turn acknowledges nothing,
#      so at that interval the ring would start a turn in every gap of a longer
#      pause and the pause would save nothing. A StopFailure firing therefore
#      exports that variable as its own pause plus upstream's cooldown before
#      it starts anything: the owner its host starts rings one cooldown after
#      this firing's continuation was due, and not before it. If the
#      continuation arrives and its turn fails too, the next firing's host
#      replaces the owner before it rings; if the continuation is lost, the
#      ring still comes. The interval is only ever lengthened: a value the
#      session already set at least that long is left alone. The export lives
#      in the firing's own process, so the firing that ends the next answered
#      turn starts from the session's own value again. The ring is never
#      switched off: it stays the backup for a continuation that never starts
#      a turn.
#
# What stays upstream's, including the "delayed, never dropped" guarantee:
#   - The wait itself. This file only sets the number of seconds the hook's own
#     stopfailure_pace waits. The firing still holds its open claim, waits,
#     commits, and delivers its exit-2 continuation, and a newer generation that
#     supersedes it still owns continuity instead.
#   - The hook timeout. A firing starts after the continuation it follows was
#     committed, so it lives at most as long as the longer of its park and its
#     pause. The ceiling is refused above CORTEX_ERROR_PAUSE_HARD_MAX, half the
#     hook's registered timeout, because a hook that Claude Code ends at that
#     timeout loses its continuation.
#   - Every ordinary Stop. It is never paced, here or upstream.
#
# Nothing here ever ends a firing or withholds a continuation. The hook's one
# call can only set the number of seconds to wait and print one line.
#
# What it owns:
#   - The count of consecutive error-ended continuations. It is read from
#     upstream's own pacing marker: that marker moves only when a
#     StopFailure-driven continuation is committed, so a StopFailure firing that
#     finds it moved since the last look follows a continuation that ended in an
#     error.
#   - The sign-in line: printed when the pause first goes to the ceiling for
#     a sign-in failure, and not again once a continuation has delivered it.
#   - Its record, state/.cortex-error-pause, kept beside upstream's
#     state/.claude-autoarm-stopfailure-rewake. One line:
#       count=<n> marker=<mtime> signin=<none|announced|told> pause=<seconds>
#     It reads upstream's marker and never writes it. A record that is missing,
#     unreadable or cannot be written leaves upstream's fixed pause in force.
#     A record older than the flag was written under an earlier opt-in and is
#     not counted, so turning this off and on again starts clean.
#
# Hook in bin/fm-claude-stop-autoarm.sh, marked cortex:IP6:
#   cortex_error_pause_turn_end   once for every firing in a home with the
#                                 flag, after the scope and identity gates and
#                                 before the claim, so an ordinary Stop that
#                                 defers to a parked firing still resets the
#                                 count
#
# It reads the hook's STATE, CONFIG, HOOK_EVENT_NAME, PAYLOAD and
# STOPFAIL_REWAKE_MARKER, sets STOPFAIL_REWAKE_COOLDOWN for the firing that
# called it, and exports FM_SUPERVISION_HANDOFF_RETRY_SECONDS to what that
# firing starts. If any of them is missing it changes nothing, and with
# upstream's cooldown set to 0, which is "no pacing", it paces nothing and
# exports nothing either.
#
# Settings (environment of the Claude Code session):
#   CORTEX_ERROR_PAUSE_MAX   ceiling of the growing pause in seconds; default
#                            900; a value that is not a whole number uses the
#                            default; never below upstream's cooldown and never
#                            above CORTEX_ERROR_PAUSE_HARD_MAX
#
# It is sourced, never run: --help prints this summary.
#
# Regression tests: cortex/tests/error-pause.test.sh, and
# cortex/tests/error-pause-handback.test.sh for the hand-back retry with
# upstream's real host and owner.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h|--help)
      cat <<'EOF'
cortex-error-pause-lib.sh - Cortex pause for bin/fm-claude-stop-autoarm.sh (IP6).

Sourced by bin/fm-claude-stop-autoarm.sh in a home that has the presence
flag config/cortex-error-pause; never run on its own. Off without the flag.
Claude Code primary only. After consecutive error-ended continuations the
pause doubles up to CORTEX_ERROR_PAUSE_MAX (default 900 seconds), and one
ordinary Stop resets it. A sign-in failure is retried at that ceiling, with
one line saying so, until somebody signs in. With upstream's
config/supervision-handoff-ack also on, the hand-back of a firing that ends
a failed turn is rung again only after that firing's pause plus upstream's
cooldown. Its record is state/.cortex-error-pause.
EOF
      exit 0
      ;;
    *)
      printf 'cortex-error-pause-lib.sh: sourced by bin/fm-claude-stop-autoarm.sh, not run; see --help\n' >&2
      exit 2
      ;;
  esac
fi

CORTEX_ERROR_PAUSE_MAX_DEFAULT=900
# Half of the 28800 seconds the hook is registered with in .claude/settings.json.
CORTEX_ERROR_PAUSE_HARD_MAX=14400
# The StopFailure payload's error value for a sign-in a retry cannot repair.
CORTEX_ERROR_PAUSE_SIGNIN_ERROR=authentication_failed

# Set by cortex_error_pause_read.
CORTEX_ERROR_PAUSE_SEEN=0
CORTEX_ERROR_PAUSE_COUNT=0
CORTEX_ERROR_PAUSE_MARKER=
CORTEX_ERROR_PAUSE_SIGNIN=none

# The configured ceiling in seconds, after the default and the hard limit.
cortex_error_pause_max() {
  local max=${CORTEX_ERROR_PAUSE_MAX:-}
  case "$max" in
    ''|*[!0-9]*) max=$CORTEX_ERROR_PAUSE_MAX_DEFAULT ;;
    ??????????*) max=$CORTEX_ERROR_PAUSE_HARD_MAX ;;
  esac
  max=$((10#$max))
  [ "$max" -le "$CORTEX_ERROR_PAUSE_HARD_MAX" ] || max=$CORTEX_ERROR_PAUSE_HARD_MAX
  printf '%s\n' "$max"
}

# The pause that follows <count> consecutive error-ended continuations: <base>
# for none or one, then doubled for each further one, up to <max> and never
# below <base>. A base of 0 is upstream's "no pacing" and stays 0.
cortex_error_pause_seconds() {  # <count> <base> <max>
  local count=$1 base=$2 max=$3 pause i=1
  pause=$base
  if [ "$base" -gt 0 ]; then
    while [ "$i" -lt "$count" ] && [ "$pause" -lt "$max" ]; do
      pause=$((pause * 2))
      i=$((i + 1))
    done
    [ "$pause" -le "$max" ] || pause=$max
    [ "$pause" -ge "$base" ] || pause=$base
  fi
  printf '%s\n' "$pause"
}

# Read <record> into CORTEX_ERROR_PAUSE_COUNT, _MARKER and _SIGNIN, and set
# CORTEX_ERROR_PAUSE_SEEN to 1 when a record was there. Anything missing or
# malformed reads as no consecutive error and no sign-in state.
cortex_error_pause_read() {  # <record>
  local record=$1 tok value
  local -a toks=()
  CORTEX_ERROR_PAUSE_SEEN=0
  CORTEX_ERROR_PAUSE_COUNT=0
  CORTEX_ERROR_PAUSE_MARKER=
  CORTEX_ERROR_PAUSE_SIGNIN=none
  [ -f "$record" ] && [ ! -L "$record" ] || return 0
  CORTEX_ERROR_PAUSE_SEEN=1
  # 2> before <: a failed input redirection reports through whatever stderr is
  # current when it runs, and this hook's stderr is the rewake banner.
  IFS=' ' read -r -a toks 2>/dev/null < "$record" || true
  for tok in ${toks[@]+"${toks[@]}"}; do
    value=${tok#*=}
    case "$tok" in
      count=*)
        case "$value" in ''|*[!0-9]*|????*) : ;; *) CORTEX_ERROR_PAUSE_COUNT=$((10#$value)) ;; esac
        ;;
      marker=*)
        case "$value" in *[!0-9]*) : ;; *) CORTEX_ERROR_PAUSE_MARKER=$value ;; esac
        ;;
      signin=*)
        case "$value" in announced|told) CORTEX_ERROR_PAUSE_SIGNIN=$value ;; esac
        ;;
    esac
  done
  return 0
}

# Replace <record> in one rename. Failure is silent and leaves the old record.
cortex_error_pause_write() {  # <record> <count> <marker> <signin> <pause>
  local record=$1 tmp
  tmp="$record.tmp.${BASHPID:-$$}"
  if printf 'count=%s marker=%s signin=%s pause=%s\n' "$2" "$3" "$4" "$5" 2>/dev/null > "$tmp" \
    && mv -f "$tmp" "$record" 2>/dev/null; then
    return 0
  fi
  rm -f "$tmp" 2>/dev/null || true
  return 1
}

# Export the interval at which the hand-back owner started under this firing
# rings main again: <pause> plus <base>, one cooldown after this firing's own
# continuation was due. The owner reads the variable once, when the host this
# firing runs starts it.
cortex_error_pause_handoff_retry() {  # <pause> <base>
  local want=$(( $1 + $2 ))
  case "${FM_SUPERVISION_HANDOFF_RETRY_SECONDS:-}" in
    # Unset, empty, a leading 0 or not a number: the owner would use its own
    # default, so there is no interval of the session's to keep.
    ''|0*|*[!0-9]*) : ;;
    # Ten digits or more: longer than any pause, and too long to compare.
    ??????????*) return 0 ;;
    *) [ "$FM_SUPERVISION_HANDOFF_RETRY_SECONDS" -lt "$want" ] || return 0 ;;
  esac
  export FM_SUPERVISION_HANDOFF_RETRY_SECONDS=$want
}

# The hook's one call. It always returns 0: it sets the pause and the
# hand-back retry for this firing and may print the sign-in line, and never
# ends the firing.
cortex_error_pause_turn_end() {
  local record base max marker_now error_kind count told signin pause advanced=0
  [ -n "${STATE:-}" ] || return 0
  record="$STATE/.cortex-error-pause"

  # Any firing that is not a StopFailure is an ordinary Stop: the API answered.
  # With no record there is nothing to reset, and the firing costs no process.
  if [ "${HOOK_EVENT_NAME:-}" != StopFailure ]; then
    if [ -e "$record" ] || [ -L "$record" ]; then
      rm -f "$record" 2>/dev/null || true
    fi
    return 0
  fi

  base=${STOPFAIL_REWAKE_COOLDOWN:-}
  case "$base" in ''|*[!0-9]*) return 0 ;; esac
  base=$((10#$base))
  [ "$base" -gt 0 ] || return 0
  [ -n "${STOPFAIL_REWAKE_MARKER:-}" ] || return 0
  command -v fm_sup_stat_mtime >/dev/null 2>&1 || return 0

  marker_now=$(fm_sup_stat_mtime "$STOPFAIL_REWAKE_MARKER" 2>/dev/null || true)
  case "$marker_now" in *[!0-9]*) marker_now= ;; esac
  error_kind=$(printf '%s' "${PAYLOAD:-}" | jq -r '.error // empty | strings' 2>/dev/null || true)

  cortex_error_pause_read "$record"
  # Written before the flag was last put in place: an earlier opt-in's record.
  if [ "$CORTEX_ERROR_PAUSE_SEEN" -eq 1 ] && [ "$record" -ot "${CONFIG:-}/cortex-error-pause" ]; then
    CORTEX_ERROR_PAUSE_SEEN=0
    CORTEX_ERROR_PAUSE_COUNT=0
    CORTEX_ERROR_PAUSE_MARKER=
    CORTEX_ERROR_PAUSE_SIGNIN=none
  fi
  count=$CORTEX_ERROR_PAUSE_COUNT
  told=$CORTEX_ERROR_PAUSE_SIGNIN
  # Upstream's marker moved since the last look: a continuation was committed,
  # and this StopFailure says a turn after it ended in an error. With no record
  # there was no last look: this firing only notes where the marker stands.
  if [ "$CORTEX_ERROR_PAUSE_SEEN" -eq 1 ] && [ -n "$marker_now" ] \
    && [ "$marker_now" != "$CORTEX_ERROR_PAUSE_MARKER" ]; then
    advanced=1
  fi

  if [ "$advanced" -eq 1 ] && [ "$count" -lt 999 ]; then
    count=$((count + 1))
  fi
  max=$(cortex_error_pause_max)
  pause=$(cortex_error_pause_seconds "$count" "$base" "$max")

  signin=none
  if [ "$error_kind" = "$CORTEX_ERROR_PAUSE_SIGNIN_ERROR" ] && [ "$count" -ge 1 ]; then
    # A continuation ended in a sign-in failure: straight to the ceiling.
    [ "$pause" -ge "$max" ] || pause=$max
    if [ "$told" = told ] || { [ "$told" = announced ] && [ "$advanced" -eq 1 ]; }; then
      # A continuation committed since the line was printed has delivered it.
      signin=told
    else
      signin=announced
      # Text on stderr reaches the session only with the exit-2 continuation
      # this firing ends in, so a firing that ends silently has said nothing
      # and the next one prints the line again.
      printf 'firstmate sign-in failure - the last automatic continuation ended in %s. A retry cannot repair that, so from now on one is made only every %s seconds until somebody signs in; supervision then resumes by itself, and queued wakes stay durable until then.\n' "$error_kind" "$pause" >&2
    fi
  fi

  cortex_error_pause_write "$record" "$count" "$marker_now" "$signin" "$pause" || true
  # shellcheck disable=SC2034 # Read by the hook's stopfailure_pace.
  STOPFAIL_REWAKE_COOLDOWN=$pause
  cortex_error_pause_handoff_retry "$pause" "$base"
  return 0
}
