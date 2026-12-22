#!/usr/bin/env bash
# cortex-error-pause-lib.sh - Cortex's pause after error-ended continuations
# (integration point IP6). bin/fm-claude-stop-autoarm.sh sources it when this
# file exists. Without it, that hook is exactly upstream's.
#
# Claude Code primary only. The hook is Claude Code's Stop and StopFailure
# hook, so nothing here runs for any other harness.
#
# Upstream paces every StopFailure-driven continuation to one per fixed
# cooldown (FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN, 300 seconds). While the API
# keeps failing, error -> continuation -> error therefore repeats at that one
# spacing with no growth and no end: 288 turns a day that can only fail again.
#
# This file changes two things, and nothing else.
#
#   1. Growing pause. The first continuation after an error, and the retry
#      after it, are spaced exactly as upstream spaces them. From the second
#      consecutive error-ended continuation on, the pause doubles each time up
#      to a ceiling (CORTEX_ERROR_PAUSE_MAX, 900 seconds). One ordinary Stop,
#      which is a turn the API answered, puts the pause back to upstream's.
#      The ceiling is also the longest a held notification can lag behind a
#      recovery, which is why its default is short.
#
#   2. Sign-in failure. A retry cannot repair an expired sign-in; a person
#      has to. When a continuation ends in a sign-in failure, the next
#      continuation is the last automatic one and carries one line saying so.
#      If that one fails the same way, later firings end silently and nothing
#      more fires until a person acts: an ordinary Stop, or an error of another
#      kind, ends the wait.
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
# The one continuation that is deliberately not scheduled is the one after a
# repeated sign-in failure. Nothing is lost by it: the wake stays in the
# durable queue, and the first turn that ends after a person signs in and
# sends a message arms supervision again. What is given up is recovery with
# nobody at the keyboard, which a sign-in failure does not have anyway until
# somebody signs in.
#
# What it owns:
#   - The count of consecutive error-ended continuations. It is read from
#     upstream's own pacing marker: that marker moves only when a
#     StopFailure-driven continuation is committed, so a StopFailure firing that
#     finds it moved since the last look follows a continuation that ended in an
#     error.
#   - The sign-in decision above.
#   - Its record, state/.cortex-error-pause, kept beside upstream's
#     state/.claude-autoarm-stopfailure-rewake. One line:
#       count=<n> marker=<mtime> signin=<none|announced|waiting> pause=<seconds>
#     It reads upstream's marker and never writes it. A record that is missing,
#     unreadable or cannot be written leaves upstream's fixed pause in force.
#
# Hook in bin/fm-claude-stop-autoarm.sh, marked cortex:IP6:
#   cortex_error_pause_turn_end   once for every firing, after the scope and
#                                 identity gates and before the claim, so an
#                                 ordinary Stop that defers to a parked firing
#                                 still resets the count
#
# It reads the hook's STATE, HOOK_EVENT_NAME, PAYLOAD and STOPFAIL_REWAKE_MARKER,
# and sets STOPFAIL_REWAKE_COOLDOWN for the firing that called it. If any of
# them is missing it changes nothing.
#
# Settings (environment of the Claude Code session):
#   CORTEX_ERROR_PAUSE_MAX   ceiling of the growing pause in seconds; default
#                            900; a value that is not a whole number uses the
#                            default; never below upstream's cooldown and never
#                            above CORTEX_ERROR_PAUSE_HARD_MAX
#
# It is sourced, never run: --help prints this summary.
#
# Regression tests: cortex/tests/error-pause.test.sh.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h|--help)
      cat <<'EOF'
cortex-error-pause-lib.sh - Cortex pause for bin/fm-claude-stop-autoarm.sh (IP6).

Sourced by bin/fm-claude-stop-autoarm.sh when present; never run on its own.
Claude Code primary only. After consecutive error-ended continuations the
pause doubles up to CORTEX_ERROR_PAUSE_MAX (default 900 seconds), and one
ordinary Stop resets it. After a repeated sign-in failure nothing more fires
until a person signs in and sends a message. Its record is
state/.cortex-error-pause.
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
        case "$value" in announced|waiting) CORTEX_ERROR_PAUSE_SIGNIN=$value ;; esac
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

# The hook's one call. Returns 0 when the firing goes on, 1 when it must end
# silently because supervision is waiting for a person after a sign-in failure.
cortex_error_pause_turn_end() {
  local record base max marker_now error_kind count signin pause advanced=0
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
  [ -n "${STOPFAIL_REWAKE_MARKER:-}" ] || return 0
  command -v fm_sup_stat_mtime >/dev/null 2>&1 || return 0

  marker_now=$(fm_sup_stat_mtime "$STOPFAIL_REWAKE_MARKER" 2>/dev/null || true)
  case "$marker_now" in *[!0-9]*) marker_now= ;; esac
  error_kind=$(printf '%s' "${PAYLOAD:-}" | jq -r '.error // empty | strings' 2>/dev/null || true)

  cortex_error_pause_read "$record"
  count=$CORTEX_ERROR_PAUSE_COUNT
  signin=$CORTEX_ERROR_PAUSE_SIGNIN
  # Upstream's marker moved since the last look: a continuation was committed,
  # and this StopFailure says a turn after it ended in an error. With no record
  # there was no last look: this firing only notes where the marker stands.
  if [ "$CORTEX_ERROR_PAUSE_SEEN" -eq 1 ] && [ -n "$marker_now" ] \
    && [ "$marker_now" != "$CORTEX_ERROR_PAUSE_MARKER" ]; then
    advanced=1
  fi

  if [ "$error_kind" = "$CORTEX_ERROR_PAUSE_SIGNIN_ERROR" ]; then
    [ "$signin" != waiting ] || return 1
    if [ "$signin" = announced ] && [ "$advanced" -eq 1 ]; then
      # The announced last retry was delivered and failed the same way.
      cortex_error_pause_write "$record" "$count" "$marker_now" waiting "$base" || true
      return 1
    fi
  fi

  if [ "$advanced" -eq 1 ] && [ "$count" -lt 999 ]; then
    count=$((count + 1))
  fi
  signin=none
  if [ "$error_kind" = "$CORTEX_ERROR_PAUSE_SIGNIN_ERROR" ] && [ "$count" -ge 1 ]; then
    signin=announced
    # Text on stderr reaches the session only with the exit-2 continuation this
    # firing ends in, so the line is delivered with the last retry or not at all.
    printf 'firstmate sign-in failure - the last automatic continuation ended in %s, so this one is the final automatic retry. If it fails the same way, nothing more fires until a person signs in and sends any message in this session; queued wakes stay durable until then.\n' "$error_kind" >&2
  fi

  max=$(cortex_error_pause_max)
  pause=$(cortex_error_pause_seconds "$count" "$((10#$base))" "$max")
  cortex_error_pause_write "$record" "$count" "$marker_now" "$signin" "$pause" || true
  # shellcheck disable=SC2034 # Read by the hook's stopfailure_pace.
  STOPFAIL_REWAKE_COOLDOWN=$pause
  return 0
}
