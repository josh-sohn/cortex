#!/usr/bin/env bash
# Regression tests for integration point IP5: the hooks in
# bin/fm-tool-update-check.sh and the repeat test they load from
# nexus/bin/nexus-update-notice-lib.sh, which decides whether the tool update
# notice is news.
#
# The case these exist for: one pending update was announced again and again,
# because the repeat test compared the whole finding text. A probe failure that
# came and went (an origin that could not be reached for one sweep, a sweep that
# ran out of time before the tool) changed the text, so the same update looked
# new each time the probe answered again. These cases pin the fixed behavior:
# the same pending update is announced once across a transient probe failure, a
# new pending version is announced, the first announcement reads exactly as it
# always did, a home with nothing pending stays silent, and a new probe failure
# is still reported the way it was before. The fix is opt-in per home: without
# the presence flag config/nexus-update-notice-dedupe, or without the Nexus
# file, the check must behave exactly as upstream's, which the last cases show.
#
# Offline throughout: every remote is a bare repository in a temporary folder,
# every home is temporary, and the watched command name cannot exist on a host.
#
# Run from the repository root: bash nexus/tests/update-notice-repeat.test.sh
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

CHECK="$ROOT/bin/fm-tool-update-check.sh"
NEXUS_LIB="$ROOT/nexus/bin/nexus-update-notice-lib.sh"
TMP_ROOT=$(fm_test_tmproot nexus-update-notice)

# Exported at the top level, as upstream's suite does, because the fixture
# builders run inside command substitutions and make commits of their own.
fm_git_identity fmtest fmtest@example.invalid

# Nothing from the caller's environment may point a run at a real home or bend
# its timing; each case sets what it needs.
unset FM_STATE_OVERRIDE FM_CONFIG_OVERRIDE FM_ROOT_OVERRIDE \
  FM_TOOL_UPDATE_NOW FM_TOOL_UPDATE_BUDGET_SECS FM_TOOL_UPDATE_PROBE_SECS

FLAG=nexus-update-notice-dedupe
TOOL=nexus-notice-fixture
ABSENT=nexus-absent-notice-fixture

# make_home <name>: a temporary home that has opted in to the fix with the
# presence flag. make_plain_home makes one that has not.
make_home() {
  local home
  home=$(make_plain_home "$1")
  : > "$home/config/$FLAG"
  printf '%s\n' "$home"
}

make_plain_home() {
  local home="$TMP_ROOT/$1"
  mkdir -p "$home/state" "$home/config"
  printf '%s\n' "$home"
}

write_config() {
  printf '%s\n' "$2" > "$1/config/watched-tools.json"
}

# make_copy <dir> <command> <version-output>: an executable copy that answers
# --version with the given text.
make_copy() {
  mkdir -p "$1"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" %q\n' "$3" > "$1/$2"
  chmod 0755 "$1/$2"
}

# git_fixture <name>: a watched copy two commits behind its origin's main. The
# bare origin is "$TMP_ROOT/<name>.git".
git_fixture() {
  local name=$1 bare work step
  bare="$TMP_ROOT/$name.git"
  work="$TMP_ROOT/$name"
  git init -q --bare --initial-branch=main "$bare"
  git clone -q "$bare" "$work" 2>/dev/null
  for step in one two three; do
    printf '%s\n' "$step" > "$work/$step"
    git -C "$work" add "$step"
    git -C "$work" commit -qm "$step"
  done
  git -C "$work" push -q origin main
  git -C "$work" reset -q --hard HEAD~2
  printf '%s\n' "$work"
}

# advance_remote <bare>: one more commit on the origin's main, made from a
# separate clone so the watched copy has never seen it. Prints its short id.
advance_remote() {
  local bare=$1 other
  other=$(mktemp -d "$TMP_ROOT/advance.XXXXXX")
  git clone -q "$bare" "$other/clone" 2>/dev/null
  # The folder name is unique, so every call makes a real commit.
  printf '%s\n' "$other" > "$other/clone/next"
  git -C "$other/clone" add next
  git -C "$other/clone" commit -qm next >/dev/null
  git -C "$other/clone" push -q origin main
  git -C "$other/clone" rev-parse HEAD | cut -c1-12
}

git_tool() {
  printf '{"name":"%s","git":{"repo":"%s","remote":"origin","branch":"main"}}' "$1" "$2"
}

# The check's whole-second clock, read from a file, so a case can make a sweep
# run out of budget without waiting on a real clock. Upstream's suite uses the
# same seam: the check reads time through `date +%s` on PATH.
make_budget_clock() {
  local dir=$1 clock=$2 real_date
  real_date=$(command -v date)
  mkdir -p "$dir"
  cat > "$dir/date" <<SH
#!/usr/bin/env bash
if [ "\$1" = +%s ]; then cat '$clock'; else exec '$real_date' "\$@"; fi
SH
  chmod 0755 "$dir/date"
}

# make_clock_copy <dir> <command> <clock> <flag>: a copy that, while <flag>
# exists, moves the clock past the sweep deadline as it answers, the way a slow
# tool spends the budget before a later tool is reached.
make_clock_copy() {
  local dir=$1 command_name=$2 clock=$3 flag=$4
  mkdir -p "$dir"
  cat > "$dir/$command_name" <<SH
#!/usr/bin/env bash
if [ -e '$flag' ]; then printf '110\n' > '$clock'; fi
printf '$command_name 1.0.0\n'
SH
  chmod 0755 "$dir/$command_name"
}

# The watcher check timeout is pinned to its default, as upstream's suite does,
# so an ambient value cannot add a budget notice to a case meant to be silent.
run_check() {
  local home=$1 path=$2 out=$3 status=0
  shift 3
  # env reads a first word that holds `=` as an assignment, and the
  # repository's own path may hold one, so the shell is named before it.
  env FM_CHECK_TIMEOUT=30 "$@" FM_HOME="$home" PATH="$path" FM_TOOL_UPDATE_INTERVAL=0 "$BASH" "$CHECK" >"$out" 2>&1 || status=$?
  expect_code 0 "$status" "check exit"
}

BEHIND_2='firstmate update available: local main is 2 commits behind origin/main'

# --- cases -------------------------------------------------------------------

test_a_transient_probe_failure_does_not_reannounce_the_same_update() {
  local home work bare out report sweep announced bin clock slow path

  # The measured shape: the origin answers, cannot be reached, answers. One of
  # the outages lasts two sweeps.
  home=$(make_home flap-origin)
  work=$(git_fixture flap-origin-repo)
  bare="$TMP_ROOT/flap-origin-repo.git"
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work")]}"
  out="$home/out.txt"
  announced=0
  for sweep in up down down up down up; do
    [ "$sweep" = up ] || [ -e "$bare.away" ] || mv "$bare" "$bare.away"
    [ "$sweep" = down ] || [ ! -e "$bare.away" ] || mv "$bare.away" "$bare"
    run_check "$home" "$PATH" "$out"
    report=$(cat "$out")
    case "$report" in
      *'update available'*) announced=$((announced + 1)) ;;
    esac
  done
  [ "$announced" = 1 ] \
    || fail "the same pending update was announced $announced times across an origin that came and went"
  [ ! -s "$out" ] || fail "the sweep after the origin answered again re-announced: $(cat "$out")"

  # The other measured shape: a slow tool listed first spends the sweep budget,
  # so the sweep ends before the tool with the pending update.
  home=$(make_home flap-budget)
  work=$(git_fixture flap-budget-repo)
  bin="$home/bin"
  clock="$home/clock"
  slow="$home/slow"
  make_budget_clock "$bin" "$clock"
  make_clock_copy "$bin" "$TOOL" "$clock" "$slow"
  write_config "$home" "{\"tools\":[{\"name\":\"slowtool\",\"command\":\"$TOOL\"},$(git_tool firstmate "$work")]}"
  path="$bin:$PATH"
  out="$home/out.txt"
  announced=0
  for sweep in up down up down up; do
    printf '100\n' > "$clock"
    if [ "$sweep" = down ]; then : > "$slow"; else rm -f "$slow"; fi
    run_check "$home" "$path" "$out" FM_TOOL_UPDATE_BUDGET_SECS=5
    report=$(cat "$out")
    if [ "$sweep" = down ]; then
      assert_not_contains "$report" 'update available' "the budget fixture did not hide the update, so this case proves nothing"
    fi
    case "$report" in
      *'update available'*) announced=$((announced + 1)) ;;
    esac
  done
  [ "$announced" = 1 ] \
    || fail "the same pending update was announced $announced times across sweeps that ran out of time"
  [ ! -s "$out" ] || fail "the sweep after the budget sufficed again re-announced: $(cat "$out")"
  pass "the same pending update is announced once across a transient probe failure"
}

test_a_new_pending_version_is_still_announced() {
  local home work bare out short
  home=$(make_home new-version)
  work=$(git_fixture new-version-repo)
  bare="$TMP_ROOT/new-version-repo.git"
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work")]}"
  out="$home/out.txt"

  run_check "$home" "$PATH" "$out"
  assert_contains "$(cat "$out")" "$BEHIND_2" "the first pending version was not announced"
  run_check "$home" "$PATH" "$out"
  [ ! -s "$out" ] || fail "the same pending version was announced twice: $(cat "$out")"

  short=$(advance_remote "$bare")
  run_check "$home" "$PATH" "$out"
  assert_contains "$(cat "$out")" "firstmate update available: origin/main is at $short which this copy does not have" \
    "a newer pending version was suppressed as a repeat"

  # A version that lands while the probe is failing is news once it answers.
  mv "$bare" "$bare.away"
  run_check "$home" "$PATH" "$out"
  mv "$bare.away" "$bare"
  short=$(advance_remote "$bare")
  run_check "$home" "$PATH" "$out"
  assert_contains "$(cat "$out")" "firstmate update available: origin/main is at $short which this copy does not have" \
    "a version that arrived during a probe failure was suppressed as a repeat"
  pass "a new pending version is announced, also when it arrives during a probe failure"
}

test_the_first_announcement_of_an_update_is_unchanged() {
  local home work out status
  work=$(git_fixture first-repo)

  home=$(make_home first-alone)
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work")]}"
  out="$home/out.txt"
  run_check "$home" "$PATH" "$out"
  assert_equals "tool updates: $BEHIND_2" "$(cat "$out")" "the first announcement changed"

  # Upstream's record keeps its own three lines; Nexus's state sits beside it.
  assert_equals 3 "$(wc -l < "$home/state/.tool-updates" | tr -d ' ')" "upstream's record format changed"
  assert_grep "held=$BEHIND_2" "$home/state/.tool-updates-nexus" "the Nexus record does not hold the pending update"

  # A home that announced its update before Nexus was added has only
  # upstream's record, which still counts, so it is not told again.
  rm -f "$home/state/.tool-updates-nexus"
  run_check "$home" "$PATH" "$out"
  [ ! -s "$out" ] || fail "an update already announced under upstream's record was announced again: $(cat "$out")"

  # The Nexus record counts only beside the upstream record it was written
  # with: after a disarm removed upstream's record, the update is news again.
  status=0
  FM_HOME="$home" "$CHECK" disarm >/dev/null 2>&1 || status=$?
  expect_code 0 "$status" "disarm exit"
  assert_present "$home/state/.tool-updates-nexus" "the fixture lost the Nexus record, so this proves nothing"
  run_check "$home" "$PATH" "$out"
  assert_equals "tool updates: $BEHIND_2" "$(cat "$out")" "a Nexus record left from before the disarm suppressed the report"

  # With a probe failure in the same sweep, the line is still the whole finding
  # set in sweep order, and the record still holds that set uncut.
  home=$(make_home first-with-failure)
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work"),{\"name\":\"other\",\"command\":\"$ABSENT\"}]}"
  out="$home/out.txt"
  run_check "$home" "$PATH" "$out"
  assert_equals "tool updates: $BEHIND_2; other check failed: $ABSENT is not on PATH" "$(cat "$out")" \
    "the first announcement beside a probe failure changed"
  assert_grep "reported=$BEHIND_2; other check failed: $ABSENT is not on PATH" "$home/state/.tool-updates" \
    "the record no longer holds the whole finding set"
  run_check "$home" "$PATH" "$out"
  [ ! -s "$out" ] || fail "an unchanged report was announced again: $(cat "$out")"
  pass "the first announcement of an update reads exactly as before"
}

test_a_home_with_nothing_pending_stays_silent() {
  local home work out bin sweep
  home=$(make_home quiet)
  work=$(git_fixture quiet-repo)
  git -C "$work" merge -q --ff-only origin/main
  bin="$home/bin"
  make_copy "$bin" "$TOOL" "$TOOL 1.0.0"
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work"),{\"name\":\"herdr\",\"command\":\"$TOOL\"}]}"
  out="$home/out.txt"
  for sweep in 1 2 3; do
    run_check "$home" "$bin:$PATH" "$out"
    [ ! -s "$out" ] || fail "a home with nothing pending spoke on sweep $sweep: $(cat "$out")"
  done
  assert_grep 'fm-tool-updates-v1' "$home/state/.tool-updates" "the quiet sweep left no record"
  assert_present "$home/state/.tool-updates-nexus" "the quiet sweep left no Nexus record"
  assert_no_grep 'held=' "$home/state/.tool-updates-nexus" "a quiet sweep recorded a held finding"

  # A home whose pending update was installed goes quiet and stays quiet.
  home=$(make_home installed)
  work=$(git_fixture installed-repo)
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work")]}"
  out="$home/out.txt"
  run_check "$home" "$PATH" "$out"
  assert_contains "$(cat "$out")" "$BEHIND_2" "the fixture update was not announced, so this case proves nothing"
  git -C "$work" merge -q --ff-only origin/main
  for sweep in 1 2; do
    run_check "$home" "$PATH" "$out"
    [ ! -s "$out" ] || fail "a home whose update was installed spoke on sweep $sweep: $(cat "$out")"
  done
  assert_present "$home/state/.tool-updates-nexus" "the installed sweep left no Nexus record"
  assert_no_grep 'held=' "$home/state/.tool-updates-nexus" "an installed update is still held"
  pass "a home with nothing pending stays silent"
}

test_a_new_probe_failure_is_still_reported_as_before() {
  local home work bare out bin
  # Nothing pending: a failure is reported when it appears, once while it
  # lasts, not when it clears, and again when it returns.
  home=$(make_home failure-alone)
  work=$(git_fixture failure-alone-repo)
  bare="$TMP_ROOT/failure-alone-repo.git"
  git -C "$work" merge -q --ff-only origin/main
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work")]}"
  out="$home/out.txt"
  run_check "$home" "$PATH" "$out"
  [ ! -s "$out" ] || fail "a current home spoke: $(cat "$out")"
  mv "$bare" "$bare.away"
  run_check "$home" "$PATH" "$out"
  assert_contains "$(cat "$out")" "firstmate check failed: origin could not be reached or read" "a new probe failure was not reported"
  run_check "$home" "$PATH" "$out"
  [ ! -s "$out" ] || fail "a lasting probe failure was reported twice: $(cat "$out")"
  mv "$bare.away" "$bare"
  run_check "$home" "$PATH" "$out"
  [ ! -s "$out" ] || fail "a cleared probe failure produced a report: $(cat "$out")"
  mv "$bare" "$bare.away"
  run_check "$home" "$PATH" "$out"
  mv "$bare.away" "$bare"
  assert_contains "$(cat "$out")" "firstmate check failed: origin could not be reached or read" "a returning probe failure was not reported"

  # An update pending: a new failure beside it is reported as before, and the
  # sweep where it clears does not re-announce the update.
  home=$(make_home failure-beside)
  work=$(git_fixture failure-beside-repo)
  bin="$home/bin"
  make_copy "$bin" "$TOOL" "$TOOL 1.0.0"
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work"),{\"name\":\"other\",\"command\":\"$TOOL\"}]}"
  out="$home/out.txt"
  run_check "$home" "$bin:$PATH" "$out"
  assert_equals "tool updates: $BEHIND_2" "$(cat "$out")" "the pending update was not announced"
  mv "$bin/$TOOL" "$home/$TOOL.away"
  run_check "$home" "$bin:$PATH" "$out"
  assert_equals "tool updates: $BEHIND_2; other check failed: $TOOL is not on PATH" "$(cat "$out")" \
    "a new probe failure beside a pending update was not reported as before"
  mv "$home/$TOOL.away" "$bin/$TOOL"
  run_check "$home" "$bin:$PATH" "$out"
  [ ! -s "$out" ] || fail "the sweep where the failure cleared re-announced the pending update: $(cat "$out")"
  pass "a new probe failure is reported as before, and its clearing announces nothing"
}

# set_origin <bare> up|down: make the origin answer, or not.
set_origin() {
  case "$2" in
    down) [ -e "$1.away" ] || mv "$1" "$1.away" ;;
    up) [ ! -e "$1.away" ] || mv "$1.away" "$1" ;;
  esac
}

# flap_as_upstream <check> <home> <bare> <up|down>...: run one sweep per word
# and assert each reports exactly as upstream's own repeat test does: news when
# the whole finding text differs from the last one upstream recorded, silent
# otherwise. Leaves the number of reports that named the update in
# FLAP_ANNOUNCED.
FLAP_ANNOUNCED=0
flap_as_upstream() {
  local check=$1 home=$2 bare=$3 sweep report reported previous
  shift 3
  FLAP_ANNOUNCED=0
  previous=$(sed -n 's/^reported=//p' "$home/state/.tool-updates" 2>/dev/null)
  for sweep in "$@"; do
    set_origin "$bare" "$sweep"
    CHECK=$check run_check "$home" "$PATH" "$home/out.txt"
    report=$(cat "$home/out.txt")
    reported=$(sed -n 's/^reported=//p' "$home/state/.tool-updates")
    if [ -n "$reported" ] && [ "$reported" != "$previous" ]; then
      assert_equals "tool updates: $reported" "$report" "a $sweep sweep did not report as upstream does"
    else
      assert_equals '' "$report" "a $sweep sweep did not stay silent as upstream does"
    fi
    previous=$reported
    case "$report" in
      *'update available'*) FLAP_ANNOUNCED=$((FLAP_ANNOUNCED + 1)) ;;
    esac
  done
}

test_without_the_nexus_file_the_check_behaves_as_upstream() {
  local copy entry check home work bare
  # The same bin/ through links, with no nexus/ beside it, in a home that has
  # the opt-in flag: the hooks find no Nexus file, so nothing of Nexus may show
  # in the behavior or the state.
  [ -f "$NEXUS_LIB" ] || fail "the Nexus file is missing from this copy, so this case proves nothing"
  copy="$TMP_ROOT/upstream-copy"
  mkdir -p "$copy/bin"
  for entry in "$ROOT"/bin/*; do
    ln -s "$entry" "$copy/bin/"
  done
  check="$copy/bin/fm-tool-update-check.sh"
  [ ! -e "$copy/nexus" ] || fail "the upstream copy carries a nexus folder"

  home=$(make_home upstream-flap)
  assert_present "$home/config/$FLAG" "the home lacks the opt-in flag, so this case proves nothing"
  work=$(git_fixture upstream-flap-repo)
  bare="$TMP_ROOT/upstream-flap-repo.git"
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work")]}"
  flap_as_upstream "$check" "$home" "$bare" up down down up down up
  assert_equals 3 "$FLAP_ANNOUNCED" "without the Nexus file the flap was not announced the way upstream announces it"
  assert_absent "$home/state/.tool-updates-nexus" "a Nexus record was written without the Nexus file"
  assert_equals 3 "$(wc -l < "$home/state/.tool-updates" | tr -d ' ')" "upstream's record format changed"
  pass "without the Nexus file the check behaves exactly as upstream"
}

test_without_the_flag_the_check_behaves_as_upstream() {
  local home work bare
  # The Nexus file is present, the home never opted in.
  [ -f "$NEXUS_LIB" ] || fail "the Nexus file is missing from this copy, so this case proves nothing"
  home=$(make_plain_home no-flag)
  work=$(git_fixture no-flag-repo)
  bare="$TMP_ROOT/no-flag-repo.git"
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work")]}"
  flap_as_upstream "$CHECK" "$home" "$bare" up down down up down up
  assert_equals 3 "$FLAP_ANNOUNCED" "without the flag the flap was not announced the way upstream announces it"
  assert_absent "$home/state/.tool-updates-nexus" "a Nexus record was written in a home without the flag"
  assert_equals 3 "$(wc -l < "$home/state/.tool-updates" | tr -d ' ')" "upstream's record format changed"
  pass "without the opt-in flag the check behaves exactly as upstream, the Nexus file present"
}

# With config/nexus-daily-updates, a new version of a tool the daily updates
# install is not announced; an older copy that hides it still is, and so is
# everything about any other tool. With and without the repeat test's flag.
test_the_axi_tools_the_daily_updates_keep_are_left_out() {
  local home bin out flag
  bin=$TMP_ROOT/axi-bin
  mkdir -p "$bin"
  printf '#!/usr/bin/env bash\necho "1.0.0"\necho "news: 1.0.0 -> 2.0.0"\n' > "$bin/gh-axi"
  cp "$bin/gh-axi" "$bin/$TOOL"
  chmod 0755 "$bin/gh-axi" "$bin/$TOOL"
  make_copy "$TMP_ROOT/axi-older" tasks-axi 1.0.0
  make_copy "$bin" tasks-axi 1.5.0
  for flag in none "$FLAG"; do
    home=$(make_plain_home "axi-$flag")
    [ "$flag" = none ] || : > "$home/config/$flag"
    write_config "$home" '{"tools": [
      {"name": "gh-axi", "command": "gh-axi", "announce_pattern": "news: .*"},
      {"name": "'"$TOOL"'", "command": "'"$TOOL"'", "announce_pattern": "news: .*"},
      {"name": "tasks-axi", "command": "tasks-axi", "announce_pattern": "news: .*"}]}'
    out=$(PATH="$TMP_ROOT/axi-older:$bin:$PATH" FM_HOME="$home" FM_TOOL_UPDATE_INTERVAL=0 "$CHECK" check)
    assert_contains "$out" "gh-axi update available: news: 1.0.0 -> 2.0.0" "flag $flag, daily updates off: announced"
    rm -f "$home/state/".tool-updates*
    : > "$home/config/nexus-daily-updates"
    out=$(PATH="$TMP_ROOT/axi-older:$bin:$PATH" FM_HOME="$home" FM_TOOL_UPDATE_INTERVAL=0 "$CHECK" check)
    assert_not_contains "$out" "gh-axi" "flag $flag, daily updates on: left out"
    assert_contains "$out" "tool updates: $TOOL update available: news: 1.0.0 -> 2.0.0; tasks-axi update not in effect: PATH resolves 1.0.0" \
      "flag $flag, daily updates on: the rest reads as before"
    out=$(PATH="$TMP_ROOT/axi-older:$bin:$PATH" FM_HOME="$home" FM_TOOL_UPDATE_INTERVAL=0 "$CHECK" check)
    [ -z "$out" ] || fail "flag $flag, daily updates on: the same report was announced twice: $out"
  done
  pass "a new version of an axi tool the daily updates keep is not announced, and everything else is"
}

test_the_flag_turns_the_fix_on_and_off() {
  local home work bare out sweep announced=0
  home=$(make_home on-off)
  work=$(git_fixture on-off-repo)
  bare="$TMP_ROOT/on-off-repo.git"
  write_config "$home" "{\"tools\":[$(git_tool firstmate "$work")]}"
  out="$home/out.txt"

  # On: the update is announced once across the flap.
  for sweep in up down up; do
    set_origin "$bare" "$sweep"
    run_check "$home" "$PATH" "$out"
    case "$(cat "$out")" in
      *'update available'*) announced=$((announced + 1)) ;;
    esac
  done
  assert_equals 1 "$announced" "with the flag the flap was announced more than once"

  # Off by deleting the one file: upstream's behavior from the next sweep on, so
  # the update is announced again when the origin answers.
  rm -f "$home/config/$FLAG"
  flap_as_upstream "$CHECK" "$home" "$bare" down up
  assert_equals 1 "$FLAP_ANNOUNCED" "with the flag deleted the recovery was not announced as upstream does"

  # On again: the same flap is quiet once more.
  : > "$home/config/$FLAG"
  set_origin "$bare" down
  run_check "$home" "$PATH" "$out"
  assert_contains "$(cat "$out")" "firstmate check failed: origin could not be reached or read" "the new failure was not reported"
  set_origin "$bare" up
  run_check "$home" "$PATH" "$out"
  [ ! -s "$out" ] || fail "with the flag back the recovery re-announced the update: $(cat "$out")"
  pass "the opt-in flag turns the fix on, and deleting it turns the fix off"
}

test_the_axi_tools_the_daily_updates_keep_are_left_out
test_a_transient_probe_failure_does_not_reannounce_the_same_update
test_a_new_pending_version_is_still_announced
test_the_first_announcement_of_an_update_is_unchanged
test_a_home_with_nothing_pending_stays_silent
test_a_new_probe_failure_is_still_reported_as_before
test_without_the_nexus_file_the_check_behaves_as_upstream
test_without_the_flag_the_check_behaves_as_upstream
test_the_flag_turns_the_fix_on_and_off
