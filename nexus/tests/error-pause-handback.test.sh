#!/usr/bin/env bash
# Regression tests for the two switches together: Cortex's
# config/cortex-error-pause and upstream's config/supervision-handoff-ack in
# one home, while main's turns keep ending in an API error.
#
# The case these exist for: upstream's hand-back owner rings main again at a
# fixed interval for as long as its hand-back is unacknowledged, and a failing
# turn acknowledges nothing. With the two switches in one home the ring started
# a turn in every gap of the growing pause, so the pause saved nothing. The
# Cortex file now hands a firing that ends a failed turn a retry interval of
# its own pause plus upstream's cooldown (cortex/bin/cortex-error-pause-lib.sh,
# "The hand-back retry"). These cases pin what that must give: no ring before a
# continuation that arrives, a ring for one that never does, and upstream's own
# interval again once a turn is answered. cortex/tests/error-pause.test.sh
# holds the cases for the exported value itself and for a home without the
# error pause.
#
# What is real and what is not. The scripts are the real ones: the Stop and
# StopFailure hook, the Cortex file, the supervision host, the hand-back owner,
# the watcher and its arm, the wake queue and the drain. Upstream's own fixture
# (tests/supervision-host-helpers.sh) supplies the rest: main's session is a
# bash process named "claude" that holds the home's session lock, the pane the
# owner rings is a recording stand-in for tmux that always reads idle with an
# empty input line, and no model runs. Unlike upstream's fixture session, this
# one starts every hook firing as its own background process group, as Claude
# Code does. The test plays main: it ends a turn by firing the hook, takes a
# continuation up by firing the next one, and loses a continuation by doing
# nothing.
#
# Time is scaled, and what the scale assumes. Upstream's cooldown and retry
# interval are 4 seconds here for 300, and the ceiling is 12 for 900, so one run
# takes about a minute where the real intervals would take an hour.
#   - The scripts' own work is not scaled. One firing needs about five seconds
#     from its start to its hand-back on an idle machine, which is nothing
#     against 300 seconds and more than the scaled cooldown.
#   - So every bound that says "not before" is measured from the hand-back
#     itself, by the owner's own clock: a slow machine can only move a ring
#     later, never make one early.
#   - One step leans on the scale. The owner of a hand-back whose continuation
#     arrived must be replaced by the next firing before its ring is due. In a
#     real home that leaves 300 seconds for a failing turn to end. Here the turn
#     is instant and the next firing's host has the scaled cooldown plus the
#     time the previous firing took, about nine seconds, to take over. A
#     machine that stalls longer than that at that moment shows a ring a real
#     home would not get, and the first case prints the whole timeline so the
#     two can be told apart.
#   - The pane always reads idle, so every ring that falls due is typed. A real
#     pane is busy while a turn runs, which can only remove rings.
#
# Needs node and perl, as upstream's fixture does.
#
# Run from the repository root: bash cortex/tests/error-pause-handback.test.sh
# shellcheck disable=SC2016 # single quotes are deliberate: variables expand inside the fake session
set -u

missing=
for tool in node perl; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
if [ -n "$missing" ]; then
  if [ "${CORTEX_TEST_REQUIRE_TOOLS:-}" = 1 ]; then
    printf 'not ok - error pause with the hand-back switch [CORTEX_TEST_REQUIRE_TOOLS is set and these are not installed:%s]\n' "$missing"
    exit 1
  fi
  printf 'ok - error pause with the hand-back switch # SKIP not installed:%s\n' "$missing"
  exit 0
fi

# shellcheck source=tests/supervision-host-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/supervision-host-helpers.sh"

# Upstream's cooldown and hand-back retry interval, and the ceiling of the
# pause, in scaled seconds. A firing that pauses at the ceiling must hand back
# with RETRY_AT_CEILING.
BASE=4
CEILING=12
RETRY_AT_CEILING=$((CEILING + BASE))

unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN CORTEX_ERROR_PAUSE_MAX FM_SUPERVISION_HANDOFF_RETRY_SECONDS \
  FM_GUARD_GRACE TMUX TMUX_PANE

mtime_of() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }

# Programs no part of this may reach: each call is recorded and refused.
write_forbidden_stubs() {  # <home>
  local name
  for name in herdr treehouse no-mistakes gh gh-axi; do
    cat > "$1/fakebin/$name" <<'SH'
#!/usr/bin/env bash
printf '%s %s\n' "$(basename "$0")" "$*" >> "$FM_HOME/forbidden-calls"
exit 1
SH
    chmod +x "$1/fakebin/$name"
  done
}

# The pane the owner rings, as upstream's own retry case fakes it: one tmux
# pane whose shell is the session-lock holder, idle, with an empty input line.
# Every key the owner sends is recorded with its time in $home/submits.
write_pane() {  # <home>
  local home=$1 real_ps
  real_ps=$(command -v ps)
  cat > "$home/fakebin/ps" <<SH
#!/usr/bin/env bash
if [ "\$1:\$2" = '-o:pgid=,tpgid=' ]; then printf '77 77\\n'; exit 0; fi
exec "$real_ps" "\$@"
SH
  chmod +x "$home/fakebin/ps"
  printf '❯ \n' > "$home/screen"
  cat > "$home/fakebin/tmux" <<'SH'
#!/usr/bin/env bash
if [ "$1" = list-panes ]; then printf '%s\n' '%77'; exit 0; fi
case "$*" in *'%77'*) ;; *) exit 1 ;; esac
case "$1:$*" in
  display-message:*'#{pane_pid}'*) cat "$FM_HOME/state/.lock" ;;
  display-message:*'#{cursor_y}'*) printf '0\n' ;;
  capture-pane:*) cat "$FM_HOME/screen" ;;
  send-keys:*) printf '%s\t%s\n' "$(date +%s)" "$*" >> "$FM_HOME/submits" ;;
  *) exit 1 ;;
esac
SH
  chmod +x "$home/fakebin/tmux"
}

# Main's session. Each $home/fire.<n>.req is one turn end: the session starts
# the real hook on that payload as a background child in a process group of its
# own, and when the hook exits it records "<exit status> <epoch>" in
# $home/hook.<n>.rc and tears the group down.
start_session() {  # <home>
  local home=$1
  TMUX_PANE=%77 FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=$BASE CORTEX_ERROR_PAUSE_MAX=$CEILING \
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=$BASE \
    FM_HOME="$home" FM_ROOT_OVERRIDE="$home" FM_CREW_STATE_BIN="$home/fakebin/fm-crew-state.sh" \
    PATH="$home/fakebin:$PATH" "$FAKE_CLAUDE" -c '
      printf "%s\n" "$$" > "$FM_HOME/state/.lock"
      printf "%s\n" "$$" >> "$FM_HOME/claude-pids"
      for seed in "$FM_HOME"/mirror-seed.*; do
        [ -f "$seed" ] || continue
        "$FM_HOME/bin/fm-host-mirror.sh" hook claude < "$seed"
      done
      set -m
      running=""
      while [ ! -e "$FM_HOME/session.stop" ] && [ -d "$FM_HOME" ] \
        && kill -0 "$FM_TEST_SUITE_PID" 2>/dev/null; do
        for req in "$FM_HOME"/fire.*.req; do
          [ -f "$req" ] || continue
          id=${req##*/fire.}
          id=${id%.req}
          mv "$req" "$FM_HOME/fire.$id.payload"
          "$FM_HOME/bin/fm-claude-stop-autoarm.sh" < "$FM_HOME/fire.$id.payload" \
            > "$FM_HOME/hook.$id.out" 2> "$FM_HOME/hook.$id.err" &
          running="$running $id:$!"
        done
        still=""
        for ent in $running; do
          id=${ent%%:*}
          pid=${ent##*:}
          if kill -0 "$pid" 2>/dev/null; then
            still="$still $ent"
          else
            wait "$pid"
            rc=$?
            kill -TERM -- "-$pid" 2>/dev/null
            printf "%s %s\n" "$rc" "$(date +%s)" > "$FM_HOME/hook.$id.rc.tmp"
            mv "$FM_HOME/hook.$id.rc.tmp" "$FM_HOME/hook.$id.rc"
          fi
        done
        running=$still
        sleep 0.1
      done
    ' 2>> "$home/claude.err" &
}

# End a turn of main: in an API error (a sign-in failure, which sends the pause
# straight to its ceiling) or answered.
fire() {  # <home> <n> <failed|answered>
  local home=$1 n=$2
  if [ "$3" = failed ]; then
    printf '{"session_id":"sess-two-switches","hook_event_name":"StopFailure","error":"authentication_failed"}\n' > "$home/fire.$n.tmp"
  else
    printf '{"session_id":"sess-two-switches","hook_event_name":"Stop","stop_hook_active":false}\n' > "$home/fire.$n.tmp"
  fi
  mv "$home/fire.$n.tmp" "$home/fire.$n.req"
}

firing_ended() { [ -s "$1/hook.$2.rc" ]; }

# Wait for firing <n> to end in a continuation; print the second it did.
continuation_of() {  # <home> <n> <label>
  local home=$1 n=$2 rc at
  wait_until_deadline 120 firing_ended "$home" "$n" \
    || fail "$3: the firing never ended: $(timeline "$home")"
  read -r rc at < "$home/hook.$n.rc"
  [ "$rc" = 2 ] || fail "$3: the firing must end in a continuation (exit status 2), got $rc: $(cat "$home/hook.$n.err" 2>/dev/null)"$'\n'"$(timeline "$home")"
  printf '%s\n' "$at"
}

# The hand-back that is open now: its token, and the second it was recorded,
# which is before its owner started.
open_handback() {  # <home> <label>; sets HANDBACK_TOKEN and HANDBACK_AT
  local pending="$1/state/.supervision-handoff-pending"
  [ -s "$pending" ] || fail "$2: the firing left no open hand-back: $(timeline "$1")"
  HANDBACK_TOKEN=$(cat "$pending")
  HANDBACK_AT=$(mtime_of "$pending")
}
HANDBACK_TOKEN=
HANDBACK_AT=

# The seconds at which the owner submitted a ring into the pane.
rings() {  # <home>
  awk -F '\t' '/Enter$/ { print $1 }' "$1/submits" 2>/dev/null || true
}

first_ring_after() {  # <home> <epoch>: the first ring later than <epoch>, or nothing
  rings "$1" | awk -v after="$2" '$1 > after { print; exit }'
}

rang_after() { [ -n "$(first_ring_after "$1" "$2")" ]; }

rings_between() {  # <home> <after> <up to>: how many rings fell in (after, up to]
  rings "$1" | awk -v a="$2" -v b="$3" '$1 > a && $1 <= b { n++ } END { print n + 0 }'
}

record_field() {  # <home> <field>
  local tok line=
  IFS= read -r line 2>/dev/null < "$1/state/.cortex-error-pause" || true
  for tok in $line; do
    case "$tok" in "$2="*) printf '%s\n' "${tok#*=}"; return 0 ;; esac
  done
  return 1
}

# Everything a reader needs to tell a regression from a stalled machine.
timeline() {  # <home>
  local home=$1 f
  printf '\n--- timeline (seconds since the epoch) ---\n'
  for f in "$home"/hook.*.rc; do
    [ -f "$f" ] && printf 'firing %s ended: %s\n' "${f##*/}" "$(cat "$f")"
  done
  printf 'rings: %s\n' "$(rings "$home" | tr '\n' ' ')"
  printf -- '--- hand-back owner log ---\n'
  cat "$home/state/.supervision-handoff.log" 2>/dev/null
  printf -- '--- supervision host log ---\n'
  sed "s#$home#<home>#g" "$home/state/.supervision-host.log" 2>/dev/null
}

# What the one run below saw. Each case reads these.
HOME_DIR=
PACED_HANDBACK_AT=
PACED_CONTINUATION_AT=
LOST_HANDBACK_AT=
LOST_HANDBACK_TOKEN=
LOST_CONTINUATION_AT=
LOST_RING_AT=
ANSWERED_HANDBACK_AT=
ANSWERED_HANDBACK_TOKEN=
ANSWERED_RING_AT=

# One error episode in a home with both switches, from its first failed turn to
# the first hand-back after an answered one.
run_episode() {
  local home first_token
  local -a ack_args=()
  home=$(make_primary_home two-switches) || fail "could not build the fixture home"
  HOME_DIR=$home
  : > "$home/config/supervision-handoff-ack"
  : > "$home/config/cortex-error-pause"
  write_forbidden_stubs "$home"
  write_pane "$home"
  start_session "$home"

  # The first failed turn. Its firing arms the cycle; a worker then asks a
  # question, the host hands that to main, and with no earlier continuation to
  # wait for, the continuation is delivered at once.
  fire "$home" 1 failed
  wait_until 600 watcher_live "$home" || fail "first failed turn: no watcher was started: $(cat "$home/hook.1.err" 2>/dev/null)"
  append_status "$home" 'which export format?' needs-decision
  continuation_of "$home" 1 "first failed turn" >/dev/null || exit 1
  [ "$(record_field "$home" count)" = 0 ] || fail "first failed turn: the Cortex record must count no continuation yet: $(cat "$home/state/.cortex-error-pause" 2>/dev/null)"
  open_handback "$home" "first failed turn"
  first_token=$HANDBACK_TOKEN

  # Its turn fails too: the pause goes to the ceiling. Main takes the
  # continuation up when it comes.
  fire "$home" 2 failed
  continuation_of "$home" 2 "second failed turn" >/dev/null || exit 1
  open_handback "$home" "second failed turn"
  [ "$HANDBACK_TOKEN" != "$first_token" ] || fail "second failed turn: its firing made no hand-back of its own: $(timeline "$home")"
  PACED_HANDBACK_AT=$HANDBACK_AT
  [ "$(record_field "$home" pause)" = "$CEILING" ] || fail "second failed turn: the pause must be at its ceiling of $CEILING: $(cat "$home/state/.cortex-error-pause" 2>/dev/null)"

  # And that turn fails. This firing's continuation is the one main never
  # takes up.
  fire "$home" 3 failed
  LOST_CONTINUATION_AT=$(continuation_of "$home" 3 "third failed turn") || exit 1
  PACED_CONTINUATION_AT=$LOST_CONTINUATION_AT
  open_handback "$home" "third failed turn"
  LOST_HANDBACK_AT=$HANDBACK_AT
  LOST_HANDBACK_TOKEN=$HANDBACK_TOKEN
  [ "$(record_field "$home" count)" = 2 ] && [ "$(record_field "$home" pause)" = "$CEILING" ] \
    || fail "third failed turn: the Cortex record must count two continuations at the ceiling: $(cat "$home/state/.cortex-error-pause" 2>/dev/null)"

  # Nothing happens in main. The owner's ring is the only thing left to come.
  wait_until_deadline $((RETRY_AT_CEILING + 60)) rang_after "$home" "$LOST_HANDBACK_AT" \
    || fail "a continuation main never took up was not rung within $((RETRY_AT_CEILING + 60)) seconds of its hand-back: $(timeline "$home")"
  LOST_RING_AT=$(first_ring_after "$home" "$LOST_HANDBACK_AT")
  wait_until 300 grep -qsF "$LOST_HANDBACK_TOKEN" "$home/state/.supervision-handoff.log" \
    || fail "the ring after the lost continuation was not logged by that hand-back's owner: $(timeline "$home")"

  # The ring's turn is answered: main drains, handles and acknowledges, and the
  # turn ends in an ordinary Stop.
  main_drain "$home" > "$home/main-drain.out"
  [ -n "$MAIN_ACK" ] || fail "the answered turn's drain printed no acknowledgement: $(cat "$home/main-drain.out")"
  read -r -a ack_args <<< "$MAIN_ACK"
  FM_HOME="$home" "$FAKE_CLAUDE" -c '"$0" "$@" >/dev/null 2>&1' "$ROOT/bin/fm-wake-drain.sh" "${ack_args[@]}" \
    || fail "the answered turn could not acknowledge: $(cat "$home/main-drain.out")"
  wait_until 300 bash -c '[ ! -e "$1/state/.supervision-handoff-pending" ]' _ "$home" \
    || fail "the acknowledgement did not close the hand-back: $(timeline "$home")"
  fire "$home" 4 answered
  wait_until 600 bash -c '[ ! -e "$1/state/.cortex-error-pause" ]' _ "$home" \
    || fail "an answered turn must end the error episode: $(cat "$home/state/.cortex-error-pause" 2>/dev/null)"

  # A worker asks again. This hand-back comes from the firing that ended the
  # answered turn, and main loses its continuation as well.
  append_status "$home" 'and which locale?' needs-decision
  continuation_of "$home" 4 "answered turn" >/dev/null || exit 1
  open_handback "$home" "answered turn"
  ANSWERED_HANDBACK_AT=$HANDBACK_AT
  ANSWERED_HANDBACK_TOKEN=$HANDBACK_TOKEN
  wait_until_deadline $((RETRY_AT_CEILING + 60)) rang_after "$home" "$ANSWERED_HANDBACK_AT" \
    || fail "the hand-back after an answered turn was not rung within $((RETRY_AT_CEILING + 60)) seconds: $(timeline "$home")"
  ANSWERED_RING_AT=$(first_ring_after "$home" "$ANSWERED_HANDBACK_AT")
  wait_until 300 grep -qsF "$ANSWERED_HANDBACK_TOKEN" "$home/state/.supervision-handoff.log" \
    || fail "the ring after the answered turn was not logged by that hand-back's owner: $(timeline "$home")"

  : > "$home/session.stop"
  stop_home_processes "$home"
}

# While every turn fails and main takes each continuation up, the owner does
# not ring between two of them: not while the second failed turn's firing sat
# out its pause, and not after its continuation arrived and the third firing
# sat out its own. Before the change the owner rang 4 seconds after each
# hand-back, inside both pauses.
test_no_ring_falls_between_two_continuations() {
  local n
  n=$(rings_between "$HOME_DIR" "$PACED_HANDBACK_AT" "$PACED_CONTINUATION_AT")
  [ "$n" -eq 0 ] \
    || fail "$n ring(s) fell between the hand-back of the second failed turn (second $PACED_HANDBACK_AT) and the continuation after the third (second $PACED_CONTINUATION_AT), where every continuation was taken up at once: $(timeline "$HOME_DIR")"
  pass "error pause with the hand-back switch: while every turn fails, no ring falls between two continuations"
}

# A continuation main never takes up is still rung, and not before the pause
# plus upstream's cooldown have passed since its hand-back. One second is
# allowed for the two clocks being read in different whole seconds.
test_a_lost_continuation_is_still_rung() {
  local waited=$((LOST_RING_AT - LOST_HANDBACK_AT))
  [ "$waited" -ge $((RETRY_AT_CEILING - 1)) ] \
    || fail "the owner rang ${waited}s after the hand-back of a firing that paused ${CEILING}s; it must not ring before the pause plus upstream's cooldown, ${RETRY_AT_CEILING}s: $(timeline "$HOME_DIR")"
  pass "error pause with the hand-back switch: a lost continuation is still rung, one cooldown after it was due"
}

# The longer interval belongs to the firing that ended a failed turn. The
# hand-back of the firing that ended an answered turn is rung at the session's
# own interval again: not sooner, and well before the interval the last failed
# turn's firing used.
test_after_an_answered_turn_the_retry_is_upstreams_again() {
  local waited=$((ANSWERED_RING_AT - ANSWERED_HANDBACK_AT))
  [ "$waited" -ge $((BASE - 1)) ] \
    || fail "the owner rang ${waited}s after the hand-back that followed an answered turn, sooner than the session's own interval of ${BASE}s: $(timeline "$HOME_DIR")"
  [ "$waited" -lt $((RETRY_AT_CEILING - 1)) ] \
    || fail "the owner rang ${waited}s after the hand-back that followed an answered turn; the session's own interval is ${BASE}s, and ${RETRY_AT_CEILING}s is what the last failed turn's firing used: $(timeline "$HOME_DIR")"
  pass "error pause with the hand-back switch: after an answered turn the next hand-back is rung at upstream's interval again"
}

test_nothing_real_was_reached() {
  [ ! -s "$HOME_DIR/forbidden-calls" ] \
    || fail "the run called a program it must never reach: $(cat "$HOME_DIR/forbidden-calls")"
  pass "error pause with the hand-back switch: the run reached no terminal session, pool, pipeline or forge"
}

run_episode

fm_test_run \
  test_no_ring_falls_between_two_continuations \
  test_a_lost_continuation_is_still_rung \
  test_after_an_answered_turn_the_retry_is_upstreams_again \
  test_nothing_real_was_reached
