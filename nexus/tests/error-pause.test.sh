#!/usr/bin/env bash
# Regression tests for integration point IP6: the hook in
# bin/fm-claude-stop-autoarm.sh and the pause it loads from
# nexus/bin/nexus-error-pause-lib.sh.
#
# The case these exist for: while the API kept failing, every error-ended
# continuation was followed by another one at a fixed spacing, with no growth
# and no end, and an expired sign-in was retried the same way although no retry
# can repair it. These cases pin the changed behavior: consecutive errors are
# spaced further and further apart up to a ceiling, one ordinary Stop puts the
# spacing back, and an error that needs a person, a sign-in failure first of
# all, is retried only at that ceiling, with one line that names it and says
# what to look at first. A firing that ends a failed turn also hands what it starts a
# longer hand-back retry interval, its pause plus upstream's cooldown, so that
# upstream's hand-back owner does not ring inside the pause; the cases here pin
# the value, and nexus/tests/error-pause-handback.test.sh runs it against
# upstream's real host and owner. They also pin what must not change: an
# ordinary Stop behaves as it always did, a paused continuation is still
# delivered, and the hook is exactly upstream's in a home that did not opt in
# with config/nexus-error-pause, whether or not the Nexus file is there.
#
# The seams are the hook's own, as tests/fm-claude-stop-autoarm.test.sh uses
# them: the hook runs as a child of a fake harness (a bash symlink named
# "claude") that holds the fixture home's state/.lock, and the arm wrapper is a
# fixture, so no real harness, watcher, model or network is touched. Time is
# simulated by moving upstream's pacing marker into the past. Where the spacing
# itself is the subject the marker is moved just past the pause under test,
# with a short cooldown so that a wrong pause fails within a minute instead of
# holding the suite; elsewhere it is moved further back than any pause.
#
# Run from the repository root: bash nexus/tests/error-pause.test.sh
# shellcheck disable=SC2016 # single quotes are deliberate: $FM_HOME expands inside the fake harness child
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

HOOK="$ROOT/bin/fm-claude-stop-autoarm.sh"
NEXUS_LIB="$ROOT/nexus/bin/nexus-error-pause-lib.sh"
TMP_ROOT=$(fm_test_tmproot nexus-error-pause)

# Exported at the top level, as upstream's suite does, because the fixture
# builders run inside command substitutions and make commits of their own.
fm_git_identity fmtest fmtest@example.invalid

# Nothing from the caller's environment may bend a run's timing; each case sets
# what it needs.
unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN NEXUS_ERROR_PAUSE_MAX FM_GUARD_GRACE \
  FM_CLAUDE_AUTOARM_ATTEMPTS FM_ARM_SUCCESSOR_CONFIRM_TIMEOUT FM_CLAUDE_TURNEND_BLOCK_BUDGET \
  FM_SUPERVISION_HANDOFF_RETRY_SECONDS

FAKEBIN=$(fm_fakebin "$TMP_ROOT/fakebin")
BASH_BIN=$(command -v bash) || fail "bash is not on PATH"
ln -s "$BASH_BIN" "$FAKEBIN/claude"
FAKE_CLAUDE="$FAKEBIN/claude"
export FAKE_CLAUDE

# Further in the past than the longest pause the Nexus file can ever apply.
LONG_AGO=100000

STOP_PAYLOAD='{"session_id":"sess-nexus","hook_event_name":"Stop","stop_hook_active":false}'
# Upstream's own fixture shape for an ordinary Stop: no event name at all.
BARE_STOP_PAYLOAD='{"session_id":"sess-nexus","stop_hook_active":false}'

failure_payload() {  # <error kind>
  printf '{"session_id":"sess-nexus","hook_event_name":"StopFailure","error":"%s","transcript_path":"/tmp/sess.jsonl"}' "$1"
}

# The arm wrapper: an actionable close, held open while state/arm-hold exists.
# A handling successor (FM_WATCH_PREDECESSOR_ARM_PID set) is recorded apart, so
# state/arm-ran counts the hook's foreground arms only.
write_arm_fixture() {  # <dir>
  cat > "$1/bin/fm-watch-arm.sh" <<'SH'
#!/usr/bin/env bash
if [ -n "${FM_WATCH_PREDECESSOR_ARM_PID:-}" ]; then
  printf 'arm=%s predecessor=%s\n' "$$" "$FM_WATCH_PREDECESSOR_ARM_PID" >> "$FM_HOME/state/successor-ran"
  printf 'watcher: started pid=%s (beacon fresh)\n' "$$"
  exit 0
fi
echo "$$" >> "$FM_HOME/state/arm-ran"
while [ -e "$FM_HOME/state/arm-hold" ]; do sleep 0.05; done
printf 'pending:downtime:fixture-generation\n' > "$FM_HOME/state/.watcher-down"
touch "$FM_HOME/state/.last-watcher-beat"
printf 'watcher: started pid=%s (beacon fresh)\n' "$$"
printf 'stale: fixture-win actionable\n'
exit 0
SH
  chmod +x "$1/bin/fm-watch-arm.sh"
}

# The supervision host in the arm's place, as on a Claude home that has not
# opted out of it: a stub that hands one wake back to main, the way upstream's
# own suite stands in for bin/fm-supervision-host.sh. Each run is recorded in
# state/host-ran.
write_host_fixture() {  # <dir>
  cat > "$1/bin/fm-supervision-host.sh" <<'SH'
#!/usr/bin/env bash
echo "$$" >> "$FM_HOME/state/host-ran"
printf 'pending:downtime:fixture-generation\n' > "$FM_HOME/state/.watcher-down"
touch "$FM_HOME/state/.last-watcher-beat"
printf 'signal: fixture.status\n'
printf 'supervision-host: the away session could not take this wake: fixture; this wake is yours\n'
exit 0
SH
  chmod +x "$1/bin/fm-supervision-host.sh"
}

# The same stand-in, keeping the environment each run was started with: one
# file per run, $FM_HOME/host-env/<n>. The host is what starts upstream's
# hand-back owner, so what the host is given is what that owner is given.
write_recording_host_fixture() {  # <dir>
  mkdir -p "$1/host-env"
  cat > "$1/bin/fm-supervision-host.sh" <<'SH'
#!/usr/bin/env bash
n=$(( $(find "$FM_HOME/host-env" -type f | wc -l) + 1 ))
env > "$FM_HOME/host-env/$n"
printf 'pending:downtime:fixture-generation\n' > "$FM_HOME/state/.watcher-down"
touch "$FM_HOME/state/.last-watcher-beat"
printf 'signal: fixture.status\n'
printf 'supervision-host: the away session could not take this wake: fixture; this wake is yours\n'
exit 0
SH
  chmod +x "$1/bin/fm-supervision-host.sh"
}

# The hand-back retry interval the host's run <n> was started with, or "unset".
host_retry() {  # <dir> <n>
  local file="$1/host-env/$2"
  [ -f "$file" ] || { printf 'no-run\n'; return 0; }
  if grep -q '^FM_SUPERVISION_HANDOFF_RETRY_SECONDS=' "$file"; then
    sed -n 's/^FM_SUPERVISION_HANDOFF_RETRY_SECONDS=//p' "$file"
  else
    printf 'unset\n'
  fi
}

# make_home <name> <kind>: a primary home with one task in flight and the
# supervision host opted out, holding a copy of the hook and of every library
# it can source. The kinds:
#   nexus       the Nexus file and the opt-in flag: the pause is on
#   nexus-off   the Nexus file without the flag: a home that did not opt in
#   upstream    neither: a plain upstream home
#   broken      the flag and a Nexus file that cannot be loaded
#   broken-off  a Nexus file that cannot be loaded, without the flag
make_home() {
  local dir="$TMP_ROOT/$1" kind=$2
  mkdir -p "$dir/state" "$dir/config" "$dir/bin"
  git init -q "$dir"
  git -C "$dir" commit -q --allow-empty -m init
  : > "$dir/AGENTS.md"
  : > "$dir/config/supervision-host-off"
  : > "$dir/state/task.meta"
  cp "$HOOK" "$ROOT"/bin/fm-*-lib.sh "$ROOT/bin/fm-lock.sh" "$ROOT/bin/fm-afk-contract.sh" "$dir/bin/"
  chmod +x "$dir/bin/fm-claude-stop-autoarm.sh" "$dir/bin/fm-lock.sh" "$dir/bin/fm-afk-contract.sh"
  case "$kind" in
    nexus|nexus-off)
      mkdir -p "$dir/nexus/bin"
      cp "$NEXUS_LIB" "$dir/nexus/bin/"
      ;;
    broken|broken-off)
      mkdir -p "$dir/nexus/bin"
      printf 'nexus_error_pause_turn_end() {\n  if then\n' > "$dir/nexus/bin/nexus-error-pause-lib.sh"
      ;;
    upstream) : ;;
    *) echo "unknown home kind: $kind" >&2; return 2 ;;
  esac
  case "$kind" in
    nexus|broken) : > "$dir/config/nexus-error-pause" ;;
  esac
  write_arm_fixture "$dir"
  printf '%s\n' "$dir"
}

# Run the hook once as a child of the fake harness that holds the home's
# session lock. Prints the hook's stdout and stderr; returns its exit status.
run_hook() {  # <dir> <payload>
  local dir=$1 payload=$2 rc=0
  printf '%s\n' "$payload" \
    | FM_HOME="$dir" "$FAKE_CLAUDE" -c '
        printf "%s\n" "$$" > "$FM_HOME/state/.lock"
        "$FM_HOME/bin/fm-claude-stop-autoarm.sh"
      ' 2>&1 || rc=$?
  return "$rc"
}

record_of() {
  printf '%s\n' "$1/state/.nexus-error-pause"
}

record_field() {  # <dir> <field>
  local tok line=
  IFS= read -r line 2>/dev/null < "$(record_of "$1")" || true
  for tok in $line; do
    case "$tok" in
      "$2="*) printf '%s\n' "${tok#*=}"; return 0 ;;
    esac
  done
  return 1
}

expect_record() {  # <dir> <count> <pause> <signin> <label>
  local dir=$1 label=$5 got
  [ -f "$(record_of "$dir")" ] || fail "$label: no Nexus record was written"
  got="count=$(record_field "$dir" count) pause=$(record_field "$dir" pause) signin=$(record_field "$dir" signin)"
  [ "$got" = "count=$2 pause=$3 signin=$4" ] \
    || fail "$label: expected count=$2 pause=$3 signin=$4, got $got"
}

epoch_outcome() {
  sed -n '1s/^.*outcome=\([a-z][a-z-]*\) .*$/\1/p' "$1/state/.claude-autoarm-epoch" 2>/dev/null || true
}

arm_runs() {
  if [ -e "$1/state/arm-ran" ]; then
    wc -l < "$1/state/arm-ran" | tr -d ' '
  else
    echo 0
  fi
}

# age_marker <dir> <seconds>: move upstream's pacing marker <seconds> into the
# past, which is how this suite lets that much time pass since the last
# committed continuation. Two continuations committed in the same second of a
# fast test run would leave the marker where the record last saw it, which real
# pacing never does, so the result is kept different from that value.
age_marker() {
  local dir=$1 target seen
  target=$(( $(date +%s) - $2 ))
  seen=$(record_field "$dir" marker || true)
  [ "$target" != "$seen" ] || target=$((target - 1))
  fm_touch_epoch "$target" "$dir/state/.claude-autoarm-stopfailure-rewake"
}

# One error-ended turn: the hook must deliver its continuation (exit 2 with the
# arm's reason) without waiting, because the simulated time already passed.
expect_delivered_at_once() {  # <dir> <payload> <label>
  local dir=$1 payload=$2 label=$3 out status t0 elapsed
  t0=$(date +%s)
  out=$(run_hook "$dir" "$payload"); status=$?
  elapsed=$(( $(date +%s) - t0 ))
  expect_code 2 "$status" "$label: the continuation must be delivered"
  assert_contains "$out" "stale: fixture-win actionable" "$label: the continuation must carry the arm's reason"
  [ "$(epoch_outcome "$dir")" = rewake ] || fail "$label: expected outcome=rewake, got: $(epoch_outcome "$dir")"
  [ "$elapsed" -lt 60 ] || fail "$label: the pause had already passed, but the hook took ${elapsed}s"
  LAST_OUT=$out
}
LAST_OUT=

# --- the pause itself ---------------------------------------------------------

test_pause_doubles_up_to_the_ceiling() {
  local got
  got=$(bash -c '. "$1"; max=$(nexus_error_pause_max); for count in 0 1 2 3 4 5; do nexus_error_pause_seconds "$count" 300 "$max"; done' _ "$NEXUS_LIB" | tr '\n' ' ')
  [ "$got" = "300 300 600 900 900 900 " ] \
    || fail "with the default ceiling the pause after 0 to 5 consecutive errors must be 300 300 600 900 900 900, got: $got"

  got=$(bash -c '. "$1"; for count in 0 1 2 3 4 5 6 7; do nexus_error_pause_seconds "$count" 300 3600; done' _ "$NEXUS_LIB" | tr '\n' ' ')
  [ "$got" = "300 300 600 1200 2400 3600 3600 3600 " ] \
    || fail "with a ceiling of 3600 the pause after 0 to 7 consecutive errors must be 300 300 600 1200 2400 3600 3600 3600, got: $got"

  got=$(bash -c '. "$1"; nexus_error_pause_seconds 9 300 100; nexus_error_pause_seconds 9 0 3600; nexus_error_pause_seconds 3 7 20' _ "$NEXUS_LIB" | tr '\n' ' ')
  [ "$got" = "300 0 20 " ] \
    || fail "a ceiling below upstream's cooldown must keep the cooldown, a cooldown of 0 must stay 0, and a ceiling must cap an uneven doubling, got: $got"

  got=$(bash -c '
    . "$1"
    unset NEXUS_ERROR_PAUSE_MAX; nexus_error_pause_max
    NEXUS_ERROR_PAUSE_MAX=1800 nexus_error_pause_max
    NEXUS_ERROR_PAUSE_MAX=01800 nexus_error_pause_max
    NEXUS_ERROR_PAUSE_MAX=soon nexus_error_pause_max
    NEXUS_ERROR_PAUSE_MAX=99999999999999999999 nexus_error_pause_max
  ' _ "$NEXUS_LIB" | tr '\n' ' ')
  [ "$got" = "900 1800 1800 900 14400 " ] \
    || fail "the ceiling must default to 900, read decimal values, and stop at the hard limit, got: $got"

  pass "error pause: the pause doubles from upstream's cooldown up to the ceiling"
}

# The ceiling can be raised, but never to where a pause could run a firing into
# the timeout the hook is registered with: Claude Code ends the hook there and
# does not deliver its continuation, which would be a dropped notification.
test_ceiling_stays_under_the_registered_hook_timeout() {
  local hard timeout
  hard=$(NEXUS_ERROR_PAUSE_MAX=999999999 bash -c '. "$1"; nexus_error_pause_max' _ "$NEXUS_LIB")
  timeout=$(jq -r '[.hooks.StopFailure[].hooks[] | select(.command | contains("fm-claude-stop-autoarm.sh")) | .timeout] | min' "$ROOT/.claude/settings.json")
  case "$hard" in ''|*[!0-9]*) fail "the hard limit of the ceiling is not a number: $hard" ;; esac
  case "$timeout" in ''|*[!0-9]*) fail "no StopFailure timeout is registered for the hook: $timeout" ;; esac
  [ $(( hard * 2 )) -le "$timeout" ] \
    || fail "the longest pause the ceiling allows (${hard}s) must be at most half the registered hook timeout (${timeout}s)"
  pass "error pause: the longest allowed pause is at most half the registered hook timeout"
}

# --- consecutive errors -------------------------------------------------------

test_consecutive_errors_are_spaced_further_apart() {
  local dir payload step count pause
  dir=$(make_home grow nexus) || fail "could not build the fixture home"
  payload=$(failure_payload server_error)
  export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=5 NEXUS_ERROR_PAUSE_MAX=60

  # The first error-ended turn follows an ordinary one: nothing to wait for.
  expect_delivered_at_once "$dir" "$payload" "first error"
  expect_record "$dir" 0 5 none "first error"

  # Each later firing follows a continuation that ended in an error. The
  # marker is moved one second past the pause that firing must apply, so a
  # longer pause would hold the hook and a different one shows in the record.
  step=1
  for pause in 5 10 20 40 60 60; do
    count=$step
    age_marker "$dir" $(( pause + 1 ))
    expect_delivered_at_once "$dir" "$payload" "consecutive error $count"
    expect_record "$dir" "$count" "$pause" none "consecutive error $count"
    step=$((step + 1))
  done
  unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN NEXUS_ERROR_PAUSE_MAX
  [ "$(arm_runs "$dir")" -eq 7 ] || fail "every one of the 7 error-ended turns must have armed, saw $(arm_runs "$dir")"

  pass "error pause: consecutive error-ended continuations are spaced further apart, doubling up to the ceiling"
}

# The number in the record is the number the hook waits. With a 3 second
# cooldown the third error in a row must wait 6 seconds from the last
# continuation: 3 seconds after it, upstream would deliver at once.
test_grown_pause_is_waited_then_delivered() {
  local dir payload out status t0 elapsed
  dir=$(make_home grow-wait nexus) || fail "could not build the fixture home"
  payload=$(failure_payload server_error)
  export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=3

  expect_delivered_at_once "$dir" "$payload" "first error"
  age_marker "$dir" 4
  expect_delivered_at_once "$dir" "$payload" "second error"
  expect_record "$dir" 1 3 none "second error"

  t0=$(date +%s)
  age_marker "$dir" 3
  out=$(run_hook "$dir" "$payload"); status=$?
  elapsed=$(( $(date +%s) - t0 ))
  unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN
  expect_record "$dir" 2 6 none "third error"
  [ "$elapsed" -ge 3 ] || fail "the third error in a row must wait out the doubled pause, took ${elapsed}s"
  expect_code 2 "$status" "a continuation that waited out the grown pause must still be delivered"
  assert_contains "$out" "stale: fixture-win actionable" "the delayed continuation must carry the arm's reason"
  [ "$(epoch_outcome "$dir")" = rewake ] || fail "the delayed continuation must record outcome=rewake, got: $(epoch_outcome "$dir")"

  pass "error pause: a grown pause is waited out and its continuation is still delivered"
}

# --- one success --------------------------------------------------------------

test_one_ordinary_stop_resets_the_pause() {
  local dir payload out status t0 elapsed
  dir=$(make_home reset nexus) || fail "could not build the fixture home"
  payload=$(failure_payload server_error)

  expect_delivered_at_once "$dir" "$payload" "first error"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second error"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "third error"
  expect_record "$dir" 2 600 none "third error"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "fourth error"
  expect_record "$dir" 3 900 none "fourth error"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "fifth error"
  expect_record "$dir" 4 900 none "fifth error"

  # The turn after that is answered and ends in an ordinary Stop, seconds
  # after the last continuation. It is delivered at once, as every Stop is.
  t0=$(date +%s)
  out=$(run_hook "$dir" "$STOP_PAYLOAD"); status=$?
  elapsed=$(( $(date +%s) - t0 ))
  expect_code 2 "$status" "an ordinary Stop after the errors must rewake as usual"
  [ "$elapsed" -lt 60 ] || fail "an ordinary Stop must never be paced, took ${elapsed}s"
  assert_absent "$(record_of "$dir")" "one ordinary Stop must clear the count of consecutive errors"

  # The next errors start from upstream's spacing again.
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "first error after the Stop"
  expect_record "$dir" 0 300 none "first error after the Stop"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second error after the Stop"
  expect_record "$dir" 1 300 none "second error after the Stop"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "third error after the Stop"
  expect_record "$dir" 2 600 none "third error after the Stop"

  pass "error pause: one ordinary Stop puts the pause back to upstream's"
}

# The reset must not depend on winning the claim. While an error-ended firing
# is still parked, an ordinary Stop of the same session defers to it and
# exits 0, and has still cleared the count.
test_a_stop_that_defers_to_a_parked_firing_still_resets() {
  local dir payload stop_rc parked_rc
  dir=$(make_home reset-deferred nexus) || fail "could not build the fixture home"
  payload=$(failure_payload server_error)

  expect_delivered_at_once "$dir" "$payload" "first error"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second error"
  age_marker "$dir" "$LONG_AGO"
  : > "$dir/state/arm-hold"

  FM_HOME="$dir" FAIL_PAYLOAD="$payload" STOP_PAYLOAD="$STOP_PAYLOAD" "$FAKE_CLAUDE" -c '
    printf "%s\n" "$$" > "$FM_HOME/state/.lock"
    printf "%s\n" "$FAIL_PAYLOAD" | "$FM_HOME/bin/fm-claude-stop-autoarm.sh" >/dev/null 2>&1 &
    parked=$!
    i=0
    while [ "$(wc -l < "$FM_HOME/state/arm-ran" | tr -d " ")" -lt 3 ] && [ "$i" -lt 400 ]; do
      sleep 0.05
      i=$((i + 1))
    done
    cp "$FM_HOME/state/.nexus-error-pause" "$FM_HOME/state/record-while-parked" 2>/dev/null
    printf "%s\n" "$STOP_PAYLOAD" | "$FM_HOME/bin/fm-claude-stop-autoarm.sh" > "$FM_HOME/state/stop-out" 2>&1
    echo $? > "$FM_HOME/state/stop-rc"
    [ ! -e "$FM_HOME/state/.nexus-error-pause" ] || : > "$FM_HOME/state/record-after-stop"
    rm -f "$FM_HOME/state/arm-hold"
    wait "$parked"
    echo $? > "$FM_HOME/state/parked-rc"
  '
  [ "$(arm_runs "$dir")" -eq 3 ] || fail "the third error-ended firing never parked in its arm"
  grep -q 'count=2 ' "$dir/state/record-while-parked" 2>/dev/null \
    || fail "the parked firing must have counted its two predecessors: $(cat "$dir/state/record-while-parked" 2>/dev/null)"
  stop_rc=$(cat "$dir/state/stop-rc")
  parked_rc=$(cat "$dir/state/parked-rc")
  expect_code 0 "$stop_rc" "an ordinary Stop must defer to the parked firing"
  [ ! -s "$dir/state/stop-out" ] || fail "a deferring Stop printed output: $(cat "$dir/state/stop-out")"
  assert_absent "$dir/state/record-after-stop" "a Stop that deferred to a parked firing must still clear the count"
  expect_code 2 "$parked_rc" "the parked firing must still deliver its own continuation"

  pass "error pause: an ordinary Stop that defers to a parked firing still resets the pause"
}

# --- sign-in failure ----------------------------------------------------------

# How many times the hook's output holds the one line for an error that needs
# a person.
person_lines() {  # <hook output>
  printf '%s\n' "$1" | grep -c '^Nexus needs a person - ' || true
}

# A sign-in failure is never given up on: supervision has to come back by
# itself once somebody signs in. It is retried at the ceiling from the first
# continuation that failed that way, and that one continuation says so. The
# value Claude Code sends for it also covers a revoked sign-in, a missing
# credential, an organization sign-in and a request refused on the way, so the
# line must hold for all of them: it promises nothing about signing in, and it
# says what to look at first.
test_signin_failure_is_retried_at_the_ceiling_and_says_so_once() {
  local dir payload out status step
  dir=$(make_home signin nexus) || fail "could not build the fixture home"
  payload=$(failure_payload authentication_failed)

  # The first sign-in failure is retried like any other error, and says nothing.
  expect_delivered_at_once "$dir" "$payload" "first sign-in failure"
  expect_record "$dir" 0 300 none "first sign-in failure"
  [ "$(person_lines "$LAST_OUT")" -eq 0 ] || fail "a first sign-in failure must not print the sign-in line: $LAST_OUT"

  # That continuation failed the same way: straight to the ceiling, not to the
  # next step of the growing pause, with the one line.
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second sign-in failure"
  expect_record "$dir" 1 900 announced "second sign-in failure"
  [ "$(person_lines "$LAST_OUT")" -eq 1 ] || fail "the first continuation paced at the ceiling must carry exactly one sign-in line: $LAST_OUT"
  [ "$(record_field "$dir" kind)" = authentication_failed ] || fail "the record must name the error the line was printed for: $(cat "$(record_of "$dir")")"
  assert_contains "$LAST_OUT" "ended in authentication_failed" "the line must name the error value"
  assert_contains "$LAST_OUT" "only every 900 seconds until one is answered" "the line must say how often a retry is made and what ends it"
  assert_contains "$LAST_OUT" "resumes by itself" "the line must say that no message is needed"
  assert_contains "$LAST_OUT" "first at this session's sign-in" "the line must say what to look at first"
  assert_contains "$LAST_OUT" "a network or policy block" "the line must also hold for a request that signing in does not repair"
  assert_not_contains "$LAST_OUT" "until somebody signs in" "the line must not promise that signing in ends it"

  # Every later sign-in failure is still retried, at the ceiling, and silently.
  for step in 3 4 5 6; do
    age_marker "$dir" "$LONG_AGO"
    expect_delivered_at_once "$dir" "$payload" "sign-in failure $step"
    expect_record "$dir" $(( step - 1 )) 900 told "sign-in failure $step"
    [ "$(person_lines "$LAST_OUT")" -eq 0 ] || fail "sign-in failure $step: the line must not be repeated: $LAST_OUT"
  done
  [ "$(arm_runs "$dir")" -eq 6 ] || fail "every one of the 6 sign-in failures must have armed, saw $(arm_runs "$dir")"

  # Somebody signs in. The next retry is answered and ends in an ordinary
  # Stop, with nobody typing into the session, and the episode is over.
  out=$(run_hook "$dir" "$STOP_PAYLOAD"); status=$?
  expect_code 2 "$status" "the first ordinary Stop after the sign-in failures must arm and rewake"
  assert_absent "$(record_of "$dir")" "an ordinary Stop must end the sign-in episode"

  # A later sign-in failure is a new episode: retried at once, then the line again.
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "sign-in failure in a new episode"
  expect_record "$dir" 0 300 none "sign-in failure in a new episode"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second sign-in failure in a new episode"
  [ "$(person_lines "$LAST_OUT")" -eq 1 ] || fail "a new episode must print the sign-in line again: $LAST_OUT"

  pass "error pause: a sign-in failure is retried at the ceiling and says so once"
}

# The ceiling for a sign-in failure is really waited. With a 2 second cooldown
# and a 6 second ceiling the second sign-in failure waits 6 seconds from the
# last continuation, where the growing pause alone would have waited 2.
test_signin_ceiling_is_waited_then_delivered() {
  local dir payload out status t0 elapsed
  dir=$(make_home signin-wait nexus) || fail "could not build the fixture home"
  payload=$(failure_payload authentication_failed)
  export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=2 NEXUS_ERROR_PAUSE_MAX=6

  expect_delivered_at_once "$dir" "$payload" "first sign-in failure"
  t0=$(date +%s)
  age_marker "$dir" 2
  out=$(run_hook "$dir" "$payload"); status=$?
  elapsed=$(( $(date +%s) - t0 ))
  unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN NEXUS_ERROR_PAUSE_MAX
  expect_record "$dir" 1 6 announced "second sign-in failure"
  [ "$elapsed" -ge 4 ] || fail "the second sign-in failure must wait out the ceiling, took ${elapsed}s"
  expect_code 2 "$status" "a sign-in retry that waited out the ceiling must still be delivered"
  [ "$(person_lines "$out")" -eq 1 ] || fail "the delayed retry must carry the sign-in line: $out"
  assert_contains "$out" "stale: fixture-win actionable" "the delayed retry must carry the arm's reason"

  pass "error pause: a sign-in retry waits out the ceiling and is still delivered"
}

# An error of another kind can clear by itself, so it goes back to the growing
# pause; a sign-in failure after it is announced again.
test_another_error_goes_back_to_the_growing_pause() {
  local dir payload
  dir=$(make_home signin-other nexus) || fail "could not build the fixture home"
  payload=$(failure_payload authentication_failed)

  expect_delivered_at_once "$dir" "$payload" "first sign-in failure"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second sign-in failure"
  expect_record "$dir" 1 900 announced "second sign-in failure"

  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$(failure_payload server_error)" "an error of another kind"
  [ "$(person_lines "$LAST_OUT")" -eq 0 ] || fail "an error of another kind must not carry the sign-in line: $LAST_OUT"
  expect_record "$dir" 2 600 none "an error of another kind"

  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "a sign-in failure after the other error"
  [ "$(person_lines "$LAST_OUT")" -eq 1 ] || fail "a sign-in failure after another kind of error must be announced again: $LAST_OUT"
  expect_record "$dir" 3 900 announced "a sign-in failure after the other error"

  pass "error pause: an error of another kind goes back to the growing pause"
}

# Three more error values name a cause no retry repairs by itself, by the
# vendor's own error reference: an organization that does not accept the
# sign-in, a held account, and cloud credentials that did not load. Each is
# treated as a sign-in failure is: straight to the ceiling, with one line that
# names the value and says what to look at, and silently from then on.
test_other_errors_that_need_a_person_are_retried_at_the_ceiling() {
  local kind hint dir payload
  for kind in oauth_org_not_allowed account_on_hold cloud_credential_error; do
    case "$kind" in
      oauth_org_not_allowed) hint="does not accept subscription sign-ins" ;;
      account_on_hold) hint="is on hold" ;;
      cloud_credential_error) hint="cloud provider's credentials did not load" ;;
    esac
    dir=$(make_home "person-$kind" nexus) || fail "could not build the fixture home"
    payload=$(failure_payload "$kind")

    expect_delivered_at_once "$dir" "$payload" "$kind: first failure"
    expect_record "$dir" 0 300 none "$kind: first failure"
    [ "$(person_lines "$LAST_OUT")" -eq 0 ] || fail "$kind: a first failure must not print the line: $LAST_OUT"

    age_marker "$dir" "$LONG_AGO"
    expect_delivered_at_once "$dir" "$payload" "$kind: second failure"
    expect_record "$dir" 1 900 announced "$kind: second failure"
    [ "$(record_field "$dir" kind)" = "$kind" ] || fail "$kind: the record must name the error the line was printed for: $(cat "$(record_of "$dir")")"
    [ "$(person_lines "$LAST_OUT")" -eq 1 ] || fail "$kind: the first continuation paced at the ceiling must carry exactly one line: $LAST_OUT"
    assert_contains "$LAST_OUT" "ended in $kind." "$kind: the line must name the error value"
    assert_contains "$LAST_OUT" "$hint" "$kind: the line must say what to look at"
    assert_contains "$LAST_OUT" "only every 900 seconds until one is answered" "$kind: the line must say how often a retry is made and what ends it"

    age_marker "$dir" "$LONG_AGO"
    expect_delivered_at_once "$dir" "$payload" "$kind: third failure"
    expect_record "$dir" 2 900 told "$kind: third failure"
    [ "$(person_lines "$LAST_OUT")" -eq 0 ] || fail "$kind: the line must not be repeated: $LAST_OUT"
  done
  pass "error pause: an organization that refuses the sign-in, a held account and cloud credentials that do not load are each retried at the ceiling, with one line naming the error"
}

# When one such error follows another, the cause changed: the new one gets its
# own line, once.
test_another_error_that_needs_a_person_is_announced_by_its_own_line() {
  local dir
  dir=$(make_home person-change nexus) || fail "could not build the fixture home"

  expect_delivered_at_once "$dir" "$(failure_payload authentication_failed)" "first sign-in failure"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$(failure_payload authentication_failed)" "second sign-in failure"
  assert_contains "$LAST_OUT" "ended in authentication_failed." "the sign-in failure must be announced"

  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$(failure_payload account_on_hold)" "a held account after the sign-in failures"
  [ "$(person_lines "$LAST_OUT")" -eq 1 ] || fail "an error with another cause must be announced by a line of its own: $LAST_OUT"
  assert_contains "$LAST_OUT" "ended in account_on_hold." "the new line must name the new error value"
  expect_record "$dir" 2 900 announced "a held account after the sign-in failures"
  [ "$(record_field "$dir" kind)" = account_on_hold ] || fail "the record must name the new error: $(cat "$(record_of "$dir")")"

  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$(failure_payload account_on_hold)" "the held account again"
  [ "$(person_lines "$LAST_OUT")" -eq 0 ] || fail "the line for the held account must not be repeated: $LAST_OUT"
  expect_record "$dir" 3 900 told "the held account again"

  pass "error pause: when another error that needs a person follows, it is announced by its own line, once"
}

# Every other value keeps the growing pause and prints nothing: a billing
# error, which the vendor's documentation does not tie to a cause only a
# person removes, a value this file has never heard of, and a failure that
# names no error at all. After one failed continuation the pause is still
# upstream's, where an error that needs a person would already be at the
# ceiling.
test_other_error_values_keep_the_growing_pause() {
  local kind dir payload
  for kind in billing_error rate_limit unknown a_value_nobody_documented none-given; do
    dir=$(make_home "other-$kind" nexus) || fail "could not build the fixture home"
    if [ "$kind" = none-given ]; then
      payload='{"session_id":"sess-nexus","hook_event_name":"StopFailure"}'
    else
      payload=$(failure_payload "$kind")
    fi
    expect_delivered_at_once "$dir" "$payload" "$kind: first failure"
    age_marker "$dir" "$LONG_AGO"
    expect_delivered_at_once "$dir" "$payload" "$kind: second failure"
    expect_record "$dir" 1 300 none "$kind: second failure"
    [ "$(record_field "$dir" kind)" = none ] || fail "$kind: the record must name no error: $(cat "$(record_of "$dir")")"
    [ "$(person_lines "$LAST_OUT")" -eq 0 ] || fail "$kind: an error that is not singled out must not print the line: $LAST_OUT"
    age_marker "$dir" "$LONG_AGO"
    expect_delivered_at_once "$dir" "$payload" "$kind: third failure"
    expect_record "$dir" 2 600 none "$kind: third failure"
    [ "$(person_lines "$LAST_OUT")" -eq 0 ] || fail "$kind: an error that is not singled out must not print the line: $LAST_OUT"
  done
  pass "error pause: a billing error, an unknown value and a failure that names no error keep the growing pause and print no line"
}

# --- the supervision host -----------------------------------------------------

# A Claude home runs the supervision host in the arm's place unless it opts
# out. The pause sits in front of that choice, so a hand-back from the host is
# spaced exactly like an arm's close.
test_the_supervision_host_path_is_paced_the_same() {
  local dir payload out status runs_before
  dir=$(make_home host nexus) || fail "could not build the fixture home"
  rm -f "$dir/config/supervision-host-off"
  write_host_fixture "$dir"
  payload=$(failure_payload server_error)

  out=$(run_hook "$dir" "$payload"); status=$?
  expect_code 2 "$status" "first error: the host's hand-back must be delivered"
  assert_contains "$out" "supervision-host: the away session could not take this wake" "first error: the continuation must carry the host's hand-back"
  expect_record "$dir" 0 300 none "first error"
  age_marker "$dir" "$LONG_AGO"
  out=$(run_hook "$dir" "$payload"); status=$?
  expect_code 2 "$status" "second error: the host's hand-back must be delivered"
  expect_record "$dir" 1 300 none "second error"
  age_marker "$dir" "$LONG_AGO"
  out=$(run_hook "$dir" "$payload"); status=$?
  expect_code 2 "$status" "third error: the host's hand-back must be delivered"
  expect_record "$dir" 2 600 none "third error"
  [ ! -e "$dir/state/arm-ran" ] || fail "with the supervision host enabled the hook must not run the plain arm"

  # A sign-in failure after those errors: the line once, and still retried.
  payload=$(failure_payload authentication_failed)
  age_marker "$dir" "$LONG_AGO"
  out=$(run_hook "$dir" "$payload"); status=$?
  expect_code 2 "$status" "a sign-in failure must be retried through the host path"
  [ "$(person_lines "$out")" -eq 1 ] || fail "the first sign-in retry at the ceiling must carry exactly one sign-in line: $out"
  assert_contains "$out" "supervision-host: the away session could not take this wake" "the retry must still carry the host's hand-back"
  expect_record "$dir" 3 900 announced "sign-in failure after three errors"
  runs_before=$(wc -l < "$dir/state/host-ran" | tr -d ' ')
  age_marker "$dir" "$LONG_AGO"
  out=$(run_hook "$dir" "$payload"); status=$?
  expect_code 2 "$status" "a later sign-in failure must still be retried through the host path"
  [ "$(person_lines "$out")" -eq 0 ] || fail "the sign-in line must not be repeated: $out"
  expect_record "$dir" 4 900 told "second sign-in failure"
  [ "$(wc -l < "$dir/state/host-ran" | tr -d ' ')" -eq $(( runs_before + 1 )) ] || fail "a later sign-in failure must run the supervision host again"

  pass "error pause: with the supervision host running the cycle, the pause and the sign-in retry are the same"
}

# --- the hand-back retry ------------------------------------------------------

# The rule by itself: the pause plus upstream's cooldown, exported, and an
# interval the session already set at least that long is kept. A value the
# owner itself would not accept (empty, a leading 0, not a number) is no
# interval to keep. Nothing is printed: in the hook, standard error is the
# banner a continuation carries.
test_handback_retry_is_the_pause_plus_the_cooldown_and_is_never_lowered() {
  local got
  got=$(bash -c '
    . "$1"
    show() {  # <pause> <base>: the value a child process sees afterwards
      nexus_error_pause_handoff_retry "$1" "$2"
      bash -c '"'"'printf "%s " "${FM_SUPERVISION_HANDOFF_RETRY_SECONDS-unset}"'"'"'
    }
    unset FM_SUPERVISION_HANDOFF_RETRY_SECONDS; show 300 300
    unset FM_SUPERVISION_HANDOFF_RETRY_SECONDS; show 900 300
    unset FM_SUPERVISION_HANDOFF_RETRY_SECONDS; show 12 4
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=300; show 300 300
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=1199; show 900 300
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=600; show 300 300
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=1500; show 900 300
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=99999999999999999999; show 900 300
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=; show 300 300
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=soon; show 300 300
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=0900; show 300 300
    FM_SUPERVISION_HANDOFF_RETRY_SECONDS=-5; show 300 300
  ' _ "$NEXUS_LIB" 2>&1)
  [ "$got" = "600 1200 16 600 1200 600 1500 99999999999999999999 600 600 600 600 " ] \
    || fail "the hand-back retry must be the pause plus the cooldown (600 1200 16), lengthen a shorter interval (600 1200), keep one at least as long (600 1500 99999999999999999999) and replace a value the owner would not accept (600 600 600 600), got: $got"
  pass "error pause: the hand-back retry is the pause plus upstream's cooldown, and a longer interval is kept"
}

# Through the real hook: every firing that ends a failed turn starts its host
# with the interval of its own pause, and the firing that ends an answered turn
# starts its host with whatever the session itself has, here nothing.
test_a_failed_turn_starts_its_host_with_the_longer_handback_retry() {
  local dir payload step want run=0
  dir=$(make_home retry nexus) || fail "could not build the fixture home"
  rm -f "$dir/config/supervision-host-off"
  write_recording_host_fixture "$dir"
  payload=$(failure_payload server_error)

  # Pauses of 300, 300, 600, 900 and 900 seconds, each plus upstream's 300.
  step=1
  for want in 600 600 900 1200 1200; do
    [ "$step" -eq 1 ] || age_marker "$dir" "$LONG_AGO"
    run_hook "$dir" "$payload" >/dev/null
    run=$((run + 1))
    [ "$(host_retry "$dir" "$run")" = "$want" ] \
      || fail "failed turn $step: its host must be started with a hand-back retry of $want seconds, got: $(host_retry "$dir" "$run") (record: $(cat "$(record_of "$dir")" 2>/dev/null))"
    step=$((step + 1))
  done

  # A sign-in failure pauses at the ceiling at once, and so does its interval.
  age_marker "$dir" "$LONG_AGO"
  run_hook "$dir" "$(failure_payload authentication_failed)" >/dev/null
  run=$((run + 1))
  [ "$(host_retry "$dir" "$run")" = 1200 ] \
    || fail "a sign-in failure's host must be started with the ceiling plus the cooldown, 1200, got: $(host_retry "$dir" "$run")"

  # The answered turn: nothing is exported, so upstream's owner uses its own
  # interval, and the next failed turn starts from the first step again.
  run_hook "$dir" "$STOP_PAYLOAD" >/dev/null
  run=$((run + 1))
  [ "$(host_retry "$dir" "$run")" = unset ] \
    || fail "the firing that ends an answered turn must start its host with the session's own hand-back retry, here none, got: $(host_retry "$dir" "$run")"
  age_marker "$dir" "$LONG_AGO"
  run_hook "$dir" "$payload" >/dev/null
  run=$((run + 1))
  [ "$(host_retry "$dir" "$run")" = 600 ] \
    || fail "the first failed turn after an answered one must start its host with 600 again, got: $(host_retry "$dir" "$run")"

  pass "error pause: a firing that ends a failed turn starts its host with its pause plus the cooldown as hand-back retry, and an answered turn's firing with the session's own"
}

# The session's own interval, when it has one: kept while it is the longer,
# lengthened once the pause outgrows it, and handed on untouched by the firing
# that ends an answered turn.
test_a_sessions_longer_handback_retry_is_kept() {
  local dir payload step want run=0
  dir=$(make_home retry-kept nexus) || fail "could not build the fixture home"
  rm -f "$dir/config/supervision-host-off"
  write_recording_host_fixture "$dir"
  payload=$(failure_payload server_error)
  export FM_SUPERVISION_HANDOFF_RETRY_SECONDS=700

  step=1
  for want in 700 700 900; do
    [ "$step" -eq 1 ] || age_marker "$dir" "$LONG_AGO"
    run_hook "$dir" "$payload" >/dev/null
    run=$((run + 1))
    [ "$(host_retry "$dir" "$run")" = "$want" ] \
      || fail "failed turn $step in a session that set 700: its host must be started with $want, got: $(host_retry "$dir" "$run")"
    step=$((step + 1))
  done
  run_hook "$dir" "$STOP_PAYLOAD" >/dev/null
  run=$((run + 1))
  unset FM_SUPERVISION_HANDOFF_RETRY_SECONDS
  [ "$(host_retry "$dir" "$run")" = 700 ] \
    || fail "the firing that ends an answered turn must hand on the session's own 700, got: $(host_retry "$dir" "$run")"

  pass "error pause: a hand-back retry the session set longer is kept, and lengthened only once the pause outgrows it"
}

# --- opt-in -------------------------------------------------------------------

# The same error-ended turns as upstream sees them: the pause stays fixed and a
# sign-in failure is retried every time without a word. One second past the
# fixed cooldown is always enough, however many errors came before. The Nexus
# record is looked for after every firing, so a home that wrongly ran the
# Nexus file fails here at once instead of first sitting out a grown pause.
# Leaves every firing's output in SEQUENCE_OUT, for comparison between homes.
run_upstream_error_sequence() {  # <dir> <label>
  local dir=$1 label=$2 payload step all=''
  payload=$(failure_payload authentication_failed)
  expect_delivered_at_once "$dir" "$payload" "$label: first error"
  assert_absent "$(record_of "$dir")" "$label: no Nexus record may appear"
  all=$LAST_OUT
  for step in 2 3 4 5 6; do
    age_marker "$dir" 301
    expect_delivered_at_once "$dir" "$payload" "$label: error $step, 301 seconds after the last continuation"
    assert_absent "$(record_of "$dir")" "$label: no Nexus record may appear"
    all="$all"$'\n'"$LAST_OUT"
  done
  [ "$(arm_runs "$dir")" -eq 6 ] || fail "$label: every one of the 6 error-ended turns must have armed, saw $(arm_runs "$dir")"
  SEQUENCE_OUT=$all
}
SEQUENCE_OUT=

# A home that did not opt in is upstream's, whatever is in nexus/bin: with no
# Nexus file, with the Nexus file, and with a Nexus file that cannot even
# be loaded, the same six error-ended turns print exactly the same.
test_without_the_flag_the_hook_is_upstream() {
  local kind dir upstream_out=''
  export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=300
  for kind in upstream nexus-off broken-off; do
    dir=$(make_home "unconfigured-$kind" "$kind") || fail "could not build the $kind fixture home"
    run_upstream_error_sequence "$dir" "$kind"
    [ "$(person_lines "$SEQUENCE_OUT")" -eq 0 ] || fail "$kind: a home that did not opt in must not print the Nexus sign-in line"
    if [ "$kind" = upstream ]; then
      upstream_out=$SEQUENCE_OUT
    else
      [ "$SEQUENCE_OUT" = "$upstream_out" ] \
        || fail "$kind: a home that did not opt in must print exactly what upstream prints"$'\n'"--- $kind ---"$'\n'"$SEQUENCE_OUT"$'\n'"--- upstream ---"$'\n'"$upstream_out"
    fi
  done
  unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN
  pass "error pause: without the opt-in flag the hook is upstream's, with or without the Nexus file"
}

# The environment one run of the host was started with, without the three
# values that differ between any two runs: the home's own path, the hook's
# process id and the shell's record of the last command.
host_environment() {  # <dir> <n>
  sed -e "s#$1#<home>#g" -e 's/^FM_SUPERVISION_HOST_OWNER_PID=.*/FM_SUPERVISION_HOST_OWNER_PID=<pid>/' \
    -e '/^_=/d' "$1/host-env/$2" | LC_ALL=C sort
}

# Without the flag nothing about the hand-back changes. The host is what
# starts upstream's hand-back owner, and in a home that did not opt in it is
# started with byte for byte the same environment whether there is no Nexus
# file, the Nexus file, or one that cannot be loaded: after an answered turn
# and after failed ones, with the session's retry interval unset and set.
test_without_the_flag_the_host_is_started_as_upstream_starts_it() {
  local kind dir run runs=0 env_now upstream_env=''
  export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=300
  for kind in upstream nexus-off broken-off; do
    dir=$(make_home "host-unconfigured-$kind" "$kind") || fail "could not build the $kind fixture home"
    rm -f "$dir/config/supervision-host-off"
    write_recording_host_fixture "$dir"
    run_hook "$dir" "$STOP_PAYLOAD" >/dev/null
    run_hook "$dir" "$(failure_payload server_error)" >/dev/null
    age_marker "$dir" 301
    run_hook "$dir" "$(failure_payload authentication_failed)" >/dev/null
    export FM_SUPERVISION_HANDOFF_RETRY_SECONDS=450
    age_marker "$dir" 301
    run_hook "$dir" "$(failure_payload server_error)" >/dev/null
    run_hook "$dir" "$STOP_PAYLOAD" >/dev/null
    unset FM_SUPERVISION_HANDOFF_RETRY_SECONDS
    assert_absent "$(record_of "$dir")" "$kind: no Nexus record may appear"

    runs=$(find "$dir/host-env" -type f | wc -l | tr -d ' ')
    [ "$runs" -eq 5 ] || fail "$kind: each of the 5 turn ends must have started the host once, saw $runs"
    [ "$(host_retry "$dir" 1) $(host_retry "$dir" 2) $(host_retry "$dir" 3) $(host_retry "$dir" 4) $(host_retry "$dir" 5)" = "unset unset unset 450 450" ] \
      || fail "$kind: a home that did not opt in must hand the host the session's own hand-back retry, got: $(host_retry "$dir" 1) $(host_retry "$dir" 2) $(host_retry "$dir" 3) $(host_retry "$dir" 4) $(host_retry "$dir" 5)"
    env_now=
    for run in 1 2 3 4 5; do
      env_now="$env_now--- host run $run ---"$'\n'"$(host_environment "$dir" "$run")"$'\n'
    done
    if [ "$kind" = upstream ]; then
      upstream_env=$env_now
    else
      [ "$env_now" = "$upstream_env" ] \
        || fail "$kind: a home that did not opt in must start the host with exactly the environment upstream gives it"$'\n'"$(diff <(printf '%s' "$upstream_env") <(printf '%s' "$env_now") || true)"
    fi
  done
  unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN
  pass "error pause: without the opt-in flag the host, and so the hand-back owner, is started with exactly upstream's environment"
}

# The flag is read at every turn end. Deleting it turns the pause off at the
# next one, and putting it back starts from a clean count: a record written
# before the flag was last put in place is not counted.
test_the_flag_turns_the_pause_off_and_on() {
  local dir payload record_before
  dir=$(make_home toggle nexus) || fail "could not build the fixture home"
  payload=$(failure_payload server_error)
  export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=300

  expect_delivered_at_once "$dir" "$payload" "first error"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second error"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "third error"
  expect_record "$dir" 2 600 none "third error"

  # Off: the Nexus file is not run for the next error, which shows in its
  # record: every error-ended turn it handles rewrites that record, and this
  # one leaves it exactly as it was. The spacing of a home without the flag
  # is the subject of the case above.
  rm -f "$dir/config/nexus-error-pause"
  record_before=$(cat "$(record_of "$dir")")
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "fourth error, with the flag deleted"
  [ "$(cat "$(record_of "$dir")")" = "$record_before" ] || fail "with the flag deleted the Nexus record must be left alone"

  # On again, some time later: the old record is older than the flag and is
  # not counted, so the first error starts from upstream's spacing.
  fm_touch_epoch $(( $(date +%s) - 600 )) "$(record_of "$dir")"
  : > "$dir/config/nexus-error-pause"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "first error after the flag is back"
  expect_record "$dir" 0 300 none "first error after the flag is back"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second error after the flag is back"
  expect_record "$dir" 1 300 none "second error after the flag is back"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "third error after the flag is back"
  expect_record "$dir" 2 600 none "third error after the flag is back"
  unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN

  pass "error pause: deleting the flag turns the pause off, and putting it back starts clean"
}

# --- upstream's turn-failure stop ----------------------------------------------

# Upstream's own opt-in config/claude-turn-failure-stop ends the retries where
# this file spaces them. With both flags the stop decides, a firing it ends is
# not counted or announced here, the retries before it still get the pause, and
# the next answered turn clears both records.
test_upstreams_turn_failure_stop_decides_when_both_are_on() {
  local dir payload out status
  dir=$(make_home both-flags nexus) || fail "could not build the fixture home"
  : > "$dir/config/claude-turn-failure-stop"
  export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=300

  # An error that needs a person: stopped at once, with nothing said here.
  out=$(run_hook "$dir" "$(failure_payload authentication_failed)"); status=$?
  expect_code 0 "$status" "with both flags a sign-in failure must stop the retries"
  [ -z "$out" ] || fail "a stopped firing must print nothing, got: $out"
  assert_absent "$(record_of "$dir")" "a firing the stop ended must not be counted"
  assert_grep 'blocked [key=claude-turn-failure]' "$dir/state/supervisor-health.status" "the stop must leave its blocker"

  # One answered turn clears the stop.
  out=$(run_hook "$dir" "$STOP_PAYLOAD"); status=$?
  expect_code 2 "$status" "an answered turn must deliver again"
  assert_absent "$dir/state/.claude-turn-failure-count" "an answered turn must clear upstream's count"
  assert_grep 'resolved [key=claude-turn-failure]' "$dir/state/supervisor-health.status" "an answered turn must close the blocker"

  # Any other error: two paused retries, then the stop.
  payload=$(failure_payload server_error)
  expect_delivered_at_once "$dir" "$payload" "first error with both flags"
  expect_record "$dir" 0 300 none "first error with both flags"
  age_marker "$dir" "$LONG_AGO"
  expect_delivered_at_once "$dir" "$payload" "second error with both flags"
  expect_record "$dir" 1 300 none "second error with both flags"
  age_marker "$dir" "$LONG_AGO"
  out=$(run_hook "$dir" "$payload"); status=$?
  expect_code 0 "$status" "the third error in a row must stop the retries"
  expect_record "$dir" 1 300 none "third error with both flags"

  run_hook "$dir" "$STOP_PAYLOAD" >/dev/null; status=$?
  unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN
  expect_code 2 "$status" "an answered turn after the stop must deliver again"
  assert_absent "$(record_of "$dir")" "an answered turn must clear the Nexus record"

  pass "error pause: with upstream's turn-failure stop also on, the stop decides and an answered turn clears both"
}

# --- what must not change -----------------------------------------------------

# An ordinary Stop gets the same exit status, the same banner, the same ledger
# outcome and the same files in a home that opted in as in one that did not
# and in a plain upstream home, including a Stop that lands inside the
# StopFailure cooldown.
test_an_ordinary_stop_is_unchanged() {
  local kind dir out status t0 elapsed files upstream_out='' upstream_files=''
  for kind in upstream nexus-off nexus; do
    dir=$(make_home "stop-$kind" "$kind") || fail "could not build the $kind fixture home"
    out=$(run_hook "$dir" "$BARE_STOP_PAYLOAD"); status=$?
    expect_code 2 "$status" "$kind: an ordinary Stop with an actionable close must rewake"
    [ "$(epoch_outcome "$dir")" = rewake ] || fail "$kind: an ordinary Stop must record outcome=rewake, got: $(epoch_outcome "$dir")"

    : > "$dir/state/.claude-autoarm-stopfailure-rewake"
    t0=$(date +%s)
    out="$out"$'\n'"$(run_hook "$dir" "$STOP_PAYLOAD")"; status=$?
    elapsed=$(( $(date +%s) - t0 ))
    expect_code 2 "$status" "$kind: an ordinary Stop inside the cooldown must still rewake"
    [ "$elapsed" -lt 60 ] || fail "$kind: an ordinary Stop must never wait out the cooldown, took ${elapsed}s"
    assert_absent "$(record_of "$dir")" "$kind: an ordinary Stop must leave no Nexus record"

    files=$(cd "$dir/state" && find . -maxdepth 1 | LC_ALL=C sort)
    if [ "$kind" = upstream ]; then
      upstream_out=$out
      upstream_files=$files
      continue
    fi
    [ "$out" = "$upstream_out" ] \
      || fail "$kind: an ordinary Stop must print exactly what upstream prints"$'\n'"--- $kind ---"$'\n'"$out"$'\n'"--- upstream ---"$'\n'"$upstream_out"
    [ "$files" = "$upstream_files" ] \
      || fail "$kind: an ordinary Stop must leave the same state files as upstream"$'\n'"--- $kind ---"$'\n'"$files"$'\n'"--- upstream ---"$'\n'"$upstream_files"
  done
  pass "error pause: an ordinary Stop behaves exactly as upstream's, with the flag and without it"
}

# In a home that opted in, a Nexus file that cannot be loaded must never stop
# the hook: continuations are still delivered, at upstream's fixed spacing.
test_a_nexus_file_that_cannot_load_never_stops_the_hook() {
  local dir payload out status step
  dir=$(make_home broken broken) || fail "could not build the fixture home"
  payload=$(failure_payload server_error)
  export FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN=300

  for step in 1 2 3 4; do
    [ "$step" -eq 1 ] || age_marker "$dir" 301
    expect_delivered_at_once "$dir" "$payload" "error $step with a Nexus file that cannot load"
  done
  unset FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN
  out=$(run_hook "$dir" "$BARE_STOP_PAYLOAD"); status=$?
  expect_code 2 "$status" "an ordinary Stop must rewake although the Nexus file cannot load"
  assert_absent "$(record_of "$dir")" "a Nexus file that cannot load must leave no record"

  pass "error pause: a Nexus file that cannot load leaves the hook delivering as upstream does"
}

test_the_nexus_file_documents_itself() {
  local out status
  out=$("$NEXUS_LIB" --help 2>&1); status=$?
  expect_code 0 "$status" "--help must succeed"
  assert_contains "$out" "Claude Code primary only" "--help must say which harness this covers"
  assert_contains "$out" "config/nexus-error-pause" "--help must name the opt-in flag"
  out=$("$NEXUS_LIB" 2>&1); status=$?
  expect_code 2 "$status" "running the file must be refused"
  assert_contains "$out" "sourced by bin/fm-claude-stop-autoarm.sh" "the refusal must say how the file is used"
  pass "error pause: the Nexus file prints its summary and refuses to be run"
}

fm_test_run \
  test_pause_doubles_up_to_the_ceiling \
  test_ceiling_stays_under_the_registered_hook_timeout \
  test_consecutive_errors_are_spaced_further_apart \
  test_grown_pause_is_waited_then_delivered \
  test_one_ordinary_stop_resets_the_pause \
  test_a_stop_that_defers_to_a_parked_firing_still_resets \
  test_signin_failure_is_retried_at_the_ceiling_and_says_so_once \
  test_signin_ceiling_is_waited_then_delivered \
  test_another_error_goes_back_to_the_growing_pause \
  test_other_errors_that_need_a_person_are_retried_at_the_ceiling \
  test_another_error_that_needs_a_person_is_announced_by_its_own_line \
  test_other_error_values_keep_the_growing_pause \
  test_the_supervision_host_path_is_paced_the_same \
  test_handback_retry_is_the_pause_plus_the_cooldown_and_is_never_lowered \
  test_a_failed_turn_starts_its_host_with_the_longer_handback_retry \
  test_a_sessions_longer_handback_retry_is_kept \
  test_without_the_flag_the_hook_is_upstream \
  test_without_the_flag_the_host_is_started_as_upstream_starts_it \
  test_the_flag_turns_the_pause_off_and_on \
  test_upstreams_turn_failure_stop_decides_when_both_are_on \
  test_an_ordinary_stop_is_unchanged \
  test_a_nexus_file_that_cannot_load_never_stops_the_hook \
  test_the_nexus_file_documents_itself
