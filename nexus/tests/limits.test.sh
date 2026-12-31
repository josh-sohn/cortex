#!/usr/bin/env bash
# nexus/tests/limits.test.sh - `nexus limits`, the one file of the plans' usage limits.
#
# Run from the repository root: bash nexus/tests/limits.test.sh
# Offline. Prints one line per case and stops at the first that fails. The
# homes are temporary, and the only quota-axi that runs is a stand-in that
# prints the answer a case gives it, in the form of quota-axi 0.1.77's --json.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-limits)
MAIN=$TMP_ROOT/main
FILE=$MAIN/state/nexus-limits.json
mkdir -p "$TMP_ROOT/bin" "$MAIN/state" "$MAIN/config"
cat > "$TMP_ROOT/bin/quota-axi" <<SH
#!/usr/bin/env bash
echo "\$*" >> "$TMP_ROOT/asked"
cat "$TMP_ROOT/answer"
exit "\$(cat "$TMP_ROOT/status")"
SH
chmod +x "$TMP_ROOT/bin/quota-axi"

limits() { PATH=$TMP_ROOT/bin:$PATH FM_HOME=$MAIN "$BASH" "$ROOT/nexus/bin/nexus" limits "$@"; }

# answer <exit status> <plan rows as jq>: what quota-axi prints next.
answer() {
  echo "$1" > "$TMP_ROOT/status"
  jq -n "{generatedAt: \"2026-01-06T12:00:00Z\", schemaVersion: 6, providers: $2}" > "$TMP_ROOT/answer"
}

CLAUDE='{provider: "claude", accountKey: "default", state: {status: "fresh"}, windows: [
  {id: "five_hour", kind: "session", percentUsed: 20.4, percentRemaining: 79.6, resetsAt: "2026-01-06T15:00:00Z"},
  {id: "seven_day", kind: "weekly", percentUsed: 38, resetsAt: "2026-01-09T12:00:00Z"},
  {id: "seven_day_opus", kind: "model", percentUsed: 90}]}'
CODEX='{provider: "codex", accountKey: "codex-home", state: {status: "fresh"}, windows: [{id: "weekly", kind: "weekly", percentUsed: 99}]}'
PI_CODEX='{provider: "codex", accountKey: "openai-codex", state: {status: "fresh", refreshedAt: "2026-01-06T11:58:00Z"}, windows: [
  {id: "code_review_weekly", kind: "weekly", percentUsed: 1}, {id: "weekly", kind: "weekly", percentUsed: 41}]}'

test_a_reading_keeps_the_two_limits_of_each_plan() {
  answer 0 "[$CLAUDE, $CODEX, $PI_CODEX]"
  limits read || fail "the reading failed"
  assert_equals '{"claude":{"at":"2026-01-06T12:00:00Z","fiveHour":{"percentUsed":20.4,"resetsAt":"2026-01-06T15:00:00Z"},"weekly":{"percentUsed":38,"resetsAt":"2026-01-09T12:00:00Z"}},"codex":{"at":"2026-01-06T11:58:00Z","weekly":{"percentUsed":41}}}' \
    "$(jq -cS .providers "$FILE")" "what the file holds"
  assert_equals $'claude: weekly 38% used, resets 2026-01-09T12:00:00Z; five hour 20% used, resets 2026-01-06T15:00:00Z; read 2026-01-06T12:00:00Z\ncodex: weekly 41% used; read 2026-01-06T11:58:00Z' "$(limits)" "what show prints"
  assert_contains "$(cat "$TMP_ROOT/asked")" "--no-credential-refresh" "a reading must renew no sign-in"
  pass "a reading keeps the weekly and the five hour limit of each plan with its time, and of two sign-ins the one Pi uses"
}

test_what_fails_is_not_in_the_file() {
  answer 1 "[$CLAUDE, ($PI_CODEX | .state.status = \"stale\"), {provider: \"grok\", state: {status: \"auth_required\"}, windows: []}]"
  limits read || fail "one plan that cannot be read failed the others"
  assert_equals '["claude"]' "$(jq -c '.providers | keys' "$FILE")" "the plans that could be read"
  echo 'quota-axi: something broke' > "$TMP_ROOT/answer"
  ! limits read 2> "$TMP_ROOT/said" || fail "an answer that is none was taken"
  assert_grep "gave no answer that can be read" "$TMP_ROOT/said" "the reason"
  assert_equals '{"schema":1,"providers":{}}' "$(cat "$FILE")" "the file after a reading that failed"
  assert_equals "the last reading found no plan" "$(limits)" "what show prints then"
  pass "a plan that could not be read is not in the file, and a reading that failed leaves none in it"
}

# run_check: the check as the watcher runs it, until the reading it starts is there.
run_check() {
  rm -f "$FILE"
  PATH=$TMP_ROOT/bin:$PATH bash "$MAIN/state/nexus-limits.check.sh" > "$TMP_ROOT/said" 2>&1 || fail "the check failed"
  assert_equals '' "$(cat "$TMP_ROOT/said")" "the check has to be silent, or it wakes the primary"
}

test_the_watcher_takes_the_readings() {
  local _
  answer 0 "[$CLAUDE]"
  assert_contains "$(limits arm)" "does nothing until" "arm without the screen"
  [ -f "$MAIN/state/nexus-limits.check-trust" ] || fail "the watcher would refuse the check"
  : > "$TMP_ROOT/asked"
  run_check
  echo protoss > "$MAIN/config/nexus-theme"
  assert_equals '' "$(cat "$TMP_ROOT/asked")" "a home without the screen asked for limits"
  run_check
  for _ in $(seq 100); do [ ! -s "$FILE" ] || break; sleep 0.1; done
  assert_equals '["claude"]' "$(jq -c '.providers | keys' "$FILE")" "the reading the check started"
  limits disarm > /dev/null || fail "disarm failed"
  assert_absent "$MAIN/state/nexus-limits.check.sh" "the check after disarm"
  assert_absent "$FILE" "the file after disarm"
  assert_contains "$(limits)" "no reading yet" "show without a file"
  pass "armed, the watcher's check starts a reading and says nothing, only while the screen is on, and disarm takes both away"
}

test_only_the_primarys_home_has_limits() {
  touch "$MAIN/.fm-secondmate-home"
  ! limits read 2> "$TMP_ROOT/said" || fail "a second mate's home took a reading"
  rm "$MAIN/.fm-secondmate-home"
  assert_grep "second mate's home" "$TMP_ROOT/said" "the reason"
  limits frobnicate 2> /dev/null
  assert_equals 2 "$?" "an unknown word"
  pass "a second mate's home and an unknown word are refused"
}

test_a_reading_keeps_the_two_limits_of_each_plan
test_what_fails_is_not_in_the_file
test_the_watcher_takes_the_readings
test_only_the_primarys_home_has_limits
