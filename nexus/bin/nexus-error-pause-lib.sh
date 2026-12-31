#!/usr/bin/env bash
# nexus-error-pause-lib.sh - Nexus's pause after error-ended continuations, integration point IP6.
#
# bin/fm-claude-stop-autoarm.sh sources it in a home that opted in. Anywhere
# else that hook is exactly upstream's.
#
# Opt-in, one home at a time: the presence flag config/nexus-error-pause.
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
#      to a ceiling (NEXUS_ERROR_PAUSE_MAX, 900 seconds). One ordinary Stop,
#      which is a turn the API answered, puts the pause back to upstream's.
#      The ceiling is also the longest a held notification can lag behind a
#      recovery, which is why its default is short.
#
#   2. Errors that need a person. Four error values name a cause no retry
#      repairs by itself (nexus_error_pause_person_hint lists them): the
#      sign-in or what else refuses the session's requests, an organization
#      that does not accept the sign-in, an account on hold, and cloud
#      credentials that do not load. Supervision must still come back by
#      itself once somebody has put the cause right, in every home, without a
#      message typed into each session. So such an error keeps being retried,
#      but only at the ceiling: when a continuation ends in one, the pause
#      goes straight to the ceiling and stays there, and the first continuation
#      paced that way carries one line that names the value and says what to
#      look at first. An ordinary Stop ends it, an error of another kind goes
#      back to the growing pause, and another of the four is announced with a
#      line of its own. Every other value, a billing error and a value this
#      file does not know included, gets the growing pause and no line.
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
#     pause. The ceiling is refused above NEXUS_ERROR_PAUSE_HARD_MAX, half the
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
#   - The one line for an error that needs a person: printed when the pause
#     first goes to the ceiling for that error value, and not again once a
#     continuation has delivered it.
#   - Its record, state/.nexus-error-pause, kept beside upstream's
#     state/.claude-autoarm-stopfailure-rewake. One line:
#       count=<n> marker=<mtime> signin=<none|announced|told> kind=<error value|none> pause=<seconds>
#     signin is the state of that one line and kind the error value it named.
#     It reads upstream's marker and never writes it. A record that is missing,
#     unreadable or cannot be written leaves upstream's fixed pause in force.
#     A record older than the flag was written under an earlier opt-in and is
#     not counted, so turning this off and on again starts clean.
#
# Hook in bin/fm-claude-stop-autoarm.sh, marked nexus:IP6:
#   nexus_error_pause_turn_end    once for every firing in a home with the
#                                 flag, after the scope and identity gates and
#                                 before the claim, so an ordinary Stop that
#                                 defers to a parked firing still resets the
#                                 count. Upstream's own opt-in turn-failure
#                                 stop runs first, so a firing it ends is not
#                                 counted here, except when that firing has to
#                                 take over a dead session's lock, where the
#                                 stop comes later.
#
# It reads the hook's STATE, CONFIG, HOOK_EVENT_NAME, PAYLOAD and
# STOPFAIL_REWAKE_MARKER, sets STOPFAIL_REWAKE_COOLDOWN for the firing that
# called it, and exports FM_SUPERVISION_HANDOFF_RETRY_SECONDS to what that
# firing starts. If any of them is missing it changes nothing, and with
# upstream's cooldown set to 0, which is "no pacing", it paces nothing and
# exports nothing either.
#
# Settings (environment of the Claude Code session):
#   NEXUS_ERROR_PAUSE_MAX    ceiling of the growing pause in seconds; default
#                            900; a value that is not a whole number uses the
#                            default; never below upstream's cooldown and never
#                            above NEXUS_ERROR_PAUSE_HARD_MAX
#
# It is sourced, never run: --help prints this summary.
#
# Regression tests: nexus/tests/error-pause.test.sh, and
# nexus/tests/error-pause-handback.test.sh for the hand-back retry with
# upstream's real host and owner.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h|--help)
      cat <<'EOF'
nexus-error-pause-lib.sh - Nexus pause for bin/fm-claude-stop-autoarm.sh (IP6).

Sourced by bin/fm-claude-stop-autoarm.sh in a home that has the presence
flag config/nexus-error-pause; never run on its own. Off without the flag.
Claude Code primary only. After consecutive error-ended continuations the
pause doubles up to NEXUS_ERROR_PAUSE_MAX (default 900 seconds), and one
ordinary Stop resets it. An error that needs a person (a sign-in or refused
request, an organization that does not accept the sign-in, an account on
hold, cloud credentials that do not load) is retried at that ceiling, with
one line that names it and says what to look at first. With upstream's
config/supervision-handoff-ack also on, the hand-back of a firing that ends
a failed turn is rung again only after that firing's pause plus upstream's
cooldown. Its record is state/.nexus-error-pause.
EOF
      exit 0
      ;;
    *)
      printf 'nexus-error-pause-lib.sh: sourced by bin/fm-claude-stop-autoarm.sh, not run; see --help\n' >&2
      exit 2
      ;;
  esac
fi

NEXUS_ERROR_PAUSE_MAX_DEFAULT=900
# Half of the 28800 seconds the hook is registered with in .claude/settings.json.
NEXUS_ERROR_PAUSE_HARD_MAX=14400

# Set by nexus_error_pause_read.
NEXUS_ERROR_PAUSE_SEEN=0
NEXUS_ERROR_PAUSE_COUNT=0
NEXUS_ERROR_PAUSE_MARKER=
NEXUS_ERROR_PAUSE_SIGNIN=none
NEXUS_ERROR_PAUSE_KIND=none

# Set by nexus_error_pause_person_hint.
NEXUS_ERROR_PAUSE_HINT=

# The StopFailure payload's error values whose cause no retry repairs by
# itself, each with what somebody looks at first. Returns 0 and sets
# NEXUS_ERROR_PAUSE_HINT for one of them; returns 1 for every other value.
#
# authentication_failed is wider than an expired sign-in: Claude Code also
# sends it for a revoked sign-in, for a session with no credential at all, for
# a sign-in that would replace an organization's, and for a request refused on
# the way, by a firewall or a policy, that signing in again does not repair.
# The other three are the values the vendor's error reference ties to a cause
# a person removes: an organization that does not accept subscription sign-ins,
# a held account, and AWS, Google Cloud or Azure credentials that did not load.
# billing_error is not here on purpose: the vendor documents billing conditions
# that clear without anybody, such as a plan window that resets, and does not
# say which of them carry that value.
nexus_error_pause_person_hint() {  # <error value>
  case "$1" in
    authentication_failed)
      NEXUS_ERROR_PAUSE_HINT="first at this session's sign-in (an expired or revoked login, a missing credential, an organization sign-in), then at whatever else refuses its requests, such as a network or policy block." ;;
    oauth_org_not_allowed)
      NEXUS_ERROR_PAUSE_HINT="the organization does not accept subscription sign-ins for Claude Code; an administrator can allow them, or the session can use another credential." ;;
    account_on_hold)
      NEXUS_ERROR_PAUSE_HINT="the account behind this session's sign-in is on hold, and signing in again with the same account does not lift it." ;;
    cloud_credential_error)
      NEXUS_ERROR_PAUSE_HINT="the cloud provider's credentials did not load on this machine; the provider's own sign-in command is the usual repair." ;;
    *)
      NEXUS_ERROR_PAUSE_HINT=
      return 1 ;;
  esac
}

# The configured ceiling in seconds, after the default and the hard limit.
nexus_error_pause_max() {
  local max=${NEXUS_ERROR_PAUSE_MAX:-}
  case "$max" in
    ''|*[!0-9]*) max=$NEXUS_ERROR_PAUSE_MAX_DEFAULT ;;
    ??????????*) max=$NEXUS_ERROR_PAUSE_HARD_MAX ;;
  esac
  max=$((10#$max))
  [ "$max" -le "$NEXUS_ERROR_PAUSE_HARD_MAX" ] || max=$NEXUS_ERROR_PAUSE_HARD_MAX
  printf '%s\n' "$max"
}

# The pause that follows <count> consecutive error-ended continuations: <base>
# for none or one, then doubled for each further one, up to <max> and never
# below <base>. A base of 0 is upstream's "no pacing" and stays 0.
nexus_error_pause_seconds() {  # <count> <base> <max>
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

# Read <record> into NEXUS_ERROR_PAUSE_COUNT, _MARKER, _SIGNIN and _KIND, and
# set NEXUS_ERROR_PAUSE_SEEN to 1 when a record was there. Anything missing or
# malformed reads as no consecutive error and no line said.
nexus_error_pause_read() {  # <record>
  local record=$1 tok value
  local -a toks=()
  NEXUS_ERROR_PAUSE_SEEN=0
  NEXUS_ERROR_PAUSE_COUNT=0
  NEXUS_ERROR_PAUSE_MARKER=
  NEXUS_ERROR_PAUSE_SIGNIN=none
  NEXUS_ERROR_PAUSE_KIND=none
  [ -f "$record" ] && [ ! -L "$record" ] || return 0
  NEXUS_ERROR_PAUSE_SEEN=1
  # 2> before <: a failed input redirection reports through whatever stderr is
  # current when it runs, and this hook's stderr is the rewake banner.
  IFS=' ' read -r -a toks 2>/dev/null < "$record" || true
  for tok in ${toks[@]+"${toks[@]}"}; do
    value=${tok#*=}
    case "$tok" in
      count=*)
        case "$value" in ''|*[!0-9]*|????*) : ;; *) NEXUS_ERROR_PAUSE_COUNT=$((10#$value)) ;; esac
        ;;
      marker=*)
        case "$value" in *[!0-9]*) : ;; *) NEXUS_ERROR_PAUSE_MARKER=$value ;; esac
        ;;
      signin=*)
        case "$value" in announced|told) NEXUS_ERROR_PAUSE_SIGNIN=$value ;; esac
        ;;
      kind=*)
        case "$value" in ''|*[!a-z_]*) : ;; *) NEXUS_ERROR_PAUSE_KIND=$value ;; esac
        ;;
    esac
  done
  return 0
}

# Replace <record> in one rename. Failure is silent and leaves the old record.
nexus_error_pause_write() {  # <record> <count> <marker> <signin> <kind> <pause>
  local record=$1 tmp
  tmp="$record.tmp.${BASHPID:-$$}"
  if printf 'count=%s marker=%s signin=%s kind=%s pause=%s\n' "$2" "$3" "$4" "$5" "$6" 2>/dev/null > "$tmp" \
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
nexus_error_pause_handoff_retry() {  # <pause> <base>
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
# hand-back retry for this firing and may print the one line for an error that
# needs a person, and never ends the firing.
nexus_error_pause_turn_end() {
  local record base max marker_now error_kind count told told_kind signin kind pause advanced=0
  [ -n "${STATE:-}" ] || return 0
  record="$STATE/.nexus-error-pause"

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

  nexus_error_pause_read "$record"
  # Written before the flag was last put in place: an earlier opt-in's record.
  if [ "$NEXUS_ERROR_PAUSE_SEEN" -eq 1 ] && [ "$record" -ot "${CONFIG:-}/nexus-error-pause" ]; then
    NEXUS_ERROR_PAUSE_SEEN=0
    NEXUS_ERROR_PAUSE_COUNT=0
    NEXUS_ERROR_PAUSE_MARKER=
    NEXUS_ERROR_PAUSE_SIGNIN=none
    NEXUS_ERROR_PAUSE_KIND=none
  fi
  count=$NEXUS_ERROR_PAUSE_COUNT
  told=$NEXUS_ERROR_PAUSE_SIGNIN
  told_kind=$NEXUS_ERROR_PAUSE_KIND
  # Upstream's marker moved since the last look: a continuation was committed,
  # and this StopFailure says a turn after it ended in an error. With no record
  # there was no last look: this firing only notes where the marker stands.
  if [ "$NEXUS_ERROR_PAUSE_SEEN" -eq 1 ] && [ -n "$marker_now" ] \
    && [ "$marker_now" != "$NEXUS_ERROR_PAUSE_MARKER" ]; then
    advanced=1
  fi

  if [ "$advanced" -eq 1 ] && [ "$count" -lt 999 ]; then
    count=$((count + 1))
  fi
  max=$(nexus_error_pause_max)
  pause=$(nexus_error_pause_seconds "$count" "$base" "$max")

  signin=none
  kind=none
  if [ "$count" -ge 1 ] && nexus_error_pause_person_hint "$error_kind"; then
    # A continuation ended in an error that needs a person: straight to the
    # ceiling.
    [ "$pause" -ge "$max" ] || pause=$max
    kind=$error_kind
    if [ "$told_kind" = "$kind" ] \
      && { [ "$told" = told ] || { [ "$told" = announced ] && [ "$advanced" -eq 1 ]; }; }; then
      # A continuation committed since the line was printed has delivered it.
      signin=told
    else
      signin=announced
      # Text on stderr reaches the session only with the exit-2 continuation
      # this firing ends in, so a firing that ends silently has said nothing
      # and the next one prints the line again.
      printf 'Nexus needs a person - the last automatic continuation ended in %s. A retry alone cannot repair that, so from now on one is made only every %s seconds until one is answered; supervision then resumes by itself, and queued wakes stay durable until then. Somebody has to look: %s\n' "$kind" "$pause" "$NEXUS_ERROR_PAUSE_HINT" >&2
    fi
  fi

  nexus_error_pause_write "$record" "$count" "$marker_now" "$signin" "$kind" "$pause" || true
  # shellcheck disable=SC2034 # Read by the hook's stopfailure_pace.
  STOPFAIL_REWAKE_COOLDOWN=$pause
  nexus_error_pause_handoff_retry "$pause" "$base"
  return 0
}
