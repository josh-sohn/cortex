#!/usr/bin/env bash
# nexus/tests/run.test.sh - nexus/tests/run.sh, the runner for every Nexus
# test: what it runs, in which environment, what it reports and how it exits.
#
# Run from the repository root: bash nexus/tests/run.test.sh
# Offline. Prints one line per case and exits non-zero when any case fails.
#
# Each case copies the runner into a disposable repository root in a temporary
# folder, next to small fixture tests, and runs it there with the bash running
# this file. The fixture tests write what they see to a file named by
# NEXUS_TEST_FACTS, the one kind of setting the runner passes through.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
RUNNER=$ROOT/nexus/tests/run.sh

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-run-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

FAILURES=0
ok() { printf 'ok - %s\n' "$1"; }
not_ok() {
  printf 'not ok - %s: %s\n' "$1" "$2"
  FAILURES=$((FAILURES + 1))
}

# fixture_root <name> <test>...: a repository root holding a copy of the
# runner and the named fixture tests; prints its path.
fixture_root() {
  local dir=$TMP_ROOT/$1 name
  shift
  mkdir -p "$dir/nexus/tests"
  cp "$RUNNER" "$dir/nexus/tests/run.sh"
  for name in "$@"; do
    fixture_test "$name" >"$dir/nexus/tests/$name.test.sh"
  done
  printf '%s' "$dir"
}

# fixture_test <name>: the body of one fixture test.
fixture_test() {
  case $1 in
    alpha | beta | gamma)
      cat <<'EOF'
#!/usr/bin/env bash
facts=${NEXUS_TEST_FACTS:-/dev/null}
name=$(basename "$0" .test.sh)
{
  printf '%s pwd=%s\n' "$name" "$(pwd -P)"
  printf '%s bash=%s\n' "$name" "$BASH_VERSION"
  printf '%s tmpdir=%s\n' "$name" "${TMPDIR-unset}"
  printf '%s tmpdir-entries=%s\n' "$name" "$(ls -A "${TMPDIR:-/nonexistent}" 2>/dev/null | wc -l | tr -d ' ')"
  for var in FM_HOME FM_ROOT NEXUS_PRIVATE_DIR NEXUS_QUALITY_DIR GIT_DIR GIT_CONFIG_GLOBAL HERDR_ENV TMUX \
    ZELLIJ_SESSION_NAME TREEHOUSE_ROOT TASKS_AXI_FILE TERM_PROGRAM REX_SESSION CMUX_WORKSPACE_ID HC_SESSION \
    WEZTERM_CONFIG_FILE XDG_CONFIG_HOME NEXUS_TEST_FACTS RUN_TEST_KEEP; do
    printf '%s %s=%s\n' "$name" "$var" "${!var-unset}"
  done
  if [ -t 0 ]; then echo "$name stdin=terminal"; elif read -r _; then echo "$name stdin=data"; else echo "$name stdin=empty"; fi
} >>"$facts"
echo "ok - $name one"
echo "ok - $name two"
EOF
      ;;
    failing)
      printf '#!/usr/bin/env bash\necho "ok - failing first"\necho "not ok - failing second: broken"\necho "a diagnostic line"\nexit 1\n'
      ;;
    lying)
      printf '#!/usr/bin/env bash\necho "ok - lying first"\necho "not ok - lying second"\nexit 0\n'
      ;;
    silent)
      printf '#!/usr/bin/env bash\necho "nothing that looks like a case"\nexit 0\n'
      ;;
    skipping)
      # Two cases that ran, one of which only says the word, and two that did
      # not: the directive in capitals and in small letters.
      cat <<'EOF'
#!/usr/bin/env bash
echo "ok - skipping ran"
echo "ok - skipping ran and says SKIP in its title"
echo "ok - skipping needs a tool # SKIP the tool is not installed"
echo "ok - skipping needs another # skip"
EOF
      ;;
    only-skips)
      printf '#!/usr/bin/env bash\necho "ok - only-skips needs a tool # SKIP not installed"\nexit 0\n'
      ;;
    failing-skip)
      printf '#!/usr/bin/env bash\necho "ok - failing-skip first"\necho "not ok - failing-skip second"\necho "ok - failing-skip third # SKIP not installed"\nexit 1\n'
      ;;
    sleeping)
      cat <<'EOF'
#!/usr/bin/env bash
trap 'kill "$pause" 2>/dev/null; exit 143' TERM
sleep 60 &
pause=$!
printf 'started %s %s\n' "$$" "$pause" >"$NEXUS_TEST_FIFO"
wait "$pause"
echo "ok - sleeping woke up"
EOF
      ;;
  esac
}

# run_fixture <root> <args...>: runs the copied runner; sets OUT, ERR and RC.
run_fixture() {
  local dir=$1
  shift
  RC=0
  OUT=$("$BASH" "$dir/nexus/tests/run.sh" "$@" 2>"$TMP_ROOT/stderr") || RC=$?
  ERR=$(cat "$TMP_ROOT/stderr")
}

# without_seconds: the runner's lines with every duration replaced by N.
without_seconds() {
  sed -E 's/ in [0-9]+s$/ in Ns/; s/, [0-9]+s$/, Ns/'
}

# --- every file passes --------------------------------------------------------

dir=$(fixture_root all-pass beta alpha)
run_fixture "$dir"
expected='ok - alpha: 2 cases in Ns
ok - beta: 2 cases in Ns
total: 2 of 2 test files passed, 4 cases, Ns'
if [ "$RC" -ne 0 ]; then
  not_ok "every test file passes: one line per file in name order, a total, exit 0" "exit $RC, stdout: $OUT, stderr: $ERR"
elif [ "$(printf '%s\n' "$OUT" | without_seconds)" != "$expected" ] || [ -n "$ERR" ]; then
  not_ok "every test file passes: one line per file in name order, a total, exit 0" "stdout: $OUT, stderr: $ERR"
else
  ok "every test file passes: one line per file in name order, a total, exit 0"
fi

# --- failures -------------------------------------------------------------------

dir=$(fixture_root failures alpha failing lying silent)
run_fixture "$dir"
expected='ok - alpha: 2 cases in Ns
not ok - failing: exit 1, 1 of 2 cases failed, in Ns
not ok - lying: exit 0 but 1 of 2 cases failed, in Ns
not ok - silent: exit 0 but no case line was printed, in Ns
total: 1 of 4 test files passed, 6 cases, Ns'
if [ "$RC" -ne 1 ] || [ "$(printf '%s\n' "$OUT" | without_seconds)" != "$expected" ]; then
  not_ok "a failed file, a not ok line under exit 0 and a file without cases each fail the run" "exit $RC, stdout: $OUT"
else
  ok "a failed file, a not ok line under exit 0 and a file without cases each fail the run"
fi
case $ERR in
  *'--- output of nexus/tests/failing.test.sh ---'*'a diagnostic line'*'--- end of nexus/tests/failing.test.sh ---'*'--- output of nexus/tests/lying.test.sh ---'*'--- output of nexus/tests/silent.test.sh ---'*)
    case $ERR in
      *'alpha one'*) not_ok "the output of each failed file, and only those, follows on stderr" "a passing file's output was printed: $ERR" ;;
      *) ok "the output of each failed file, and only those, follows on stderr" ;;
    esac
    ;;
  *) not_ok "the output of each failed file, and only those, follows on stderr" "stderr: $ERR" ;;
esac

# --- skipped cases ----------------------------------------------------------------

# A case line that carries the directive did not run, so it is no case that
# passed: the runner counts it by itself, in the file's line and in the total.
# The two expectations above hold the other half: a run without a skip prints
# no word about skips.
dir=$(fixture_root skips alpha skipping)
run_fixture "$dir"
expected='ok - alpha: 2 cases in Ns
ok - skipping: 2 cases and 2 skipped in Ns
total: 2 of 2 test files passed, 4 cases and 2 skipped, Ns'
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$OUT" | without_seconds)" = "$expected" ] && [ -z "$ERR" ]; then
  ok "a skipped case is counted apart from the cases that ran, in its file's line and in the total"
else
  not_ok "a skipped case is counted apart from the cases that ran, in its file's line and in the total" \
    "exit $RC, stdout: $OUT, stderr: $ERR"
fi

dir=$(fixture_root only-skips only-skips)
run_fixture "$dir"
expected='ok - only-skips: 0 cases and 1 skipped in Ns
total: 1 of 1 test files passed, 0 cases and 1 skipped, Ns'
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$OUT" | without_seconds)" = "$expected" ]; then
  ok "a file whose only case was skipped passes, and is reported as no case run and one skipped"
else
  not_ok "a file whose only case was skipped passes, and is reported as no case run and one skipped" "exit $RC, stdout: $OUT"
fi

dir=$(fixture_root failing-skip failing-skip lying)
run_fixture "$dir"
expected='not ok - failing-skip: exit 1, 1 of 2 cases failed and 1 skipped, in Ns
not ok - lying: exit 0 but 1 of 2 cases failed, in Ns
total: 0 of 2 test files passed, 4 cases and 1 skipped, Ns'
if [ "$RC" -eq 1 ] && [ "$(printf '%s\n' "$OUT" | without_seconds)" = "$expected" ]; then
  ok "a failed file says how many of its cases were skipped, and a file with none says nothing of skips"
else
  not_ok "a failed file says how many of its cases were skipped, and a file with none says nothing of skips" "exit $RC, stdout: $OUT"
fi

# --- the environment each test file gets ----------------------------------------

dir=$(fixture_root environment alpha beta)
facts=$TMP_ROOT/facts.environment
: >"$facts"
RC=0
(
  cd "$TMP_ROOT" || exit 1
  export FM_HOME=/nonexistent/home FM_ROOT=/nonexistent/root NEXUS_PRIVATE_DIR=/nonexistent/private
  export NEXUS_QUALITY_DIR=/nonexistent/quality GIT_DIR=/nonexistent/git GIT_CONFIG_GLOBAL=/nonexistent/gitconfig
  export HERDR_ENV=1 TMUX=/nonexistent/tmux,1,0 ZELLIJ_SESSION_NAME=fixture TREEHOUSE_ROOT=/nonexistent/pool
  export TASKS_AXI_FILE=/nonexistent/backlog.md TERM_PROGRAM=fixture REX_SESSION=fixture
  export WEZTERM_CONFIG_FILE=/nonexistent/wezterm.lua XDG_CONFIG_HOME=/nonexistent/config
  export CMUX_WORKSPACE_ID=fixture HC_SESSION=fixture RUN_TEST_KEEP=kept NEXUS_TEST_FACTS=$facts
  echo "data on stdin" | "$BASH" "$dir/nexus/tests/run.sh" >/dev/null 2>&1
) || RC=$?
fact() {  # <test> <name>: the value the fixture test recorded
  sed -n "s|^$1 $2=||p" "$facts"
}
problems=
for var in FM_HOME FM_ROOT NEXUS_PRIVATE_DIR NEXUS_QUALITY_DIR GIT_DIR GIT_CONFIG_GLOBAL HERDR_ENV TMUX \
  ZELLIJ_SESSION_NAME TREEHOUSE_ROOT TASKS_AXI_FILE TERM_PROGRAM REX_SESSION CMUX_WORKSPACE_ID HC_SESSION \
  WEZTERM_CONFIG_FILE XDG_CONFIG_HOME; do
  [ "$(fact alpha "$var")" = unset ] || problems="$problems $var=$(fact alpha "$var")"
done
if [ "$RC" -ne 0 ] || [ -n "$problems" ] || [ "$(fact alpha NEXUS_TEST_FACTS)" != "$facts" ] ||
  [ "$(fact alpha RUN_TEST_KEEP)" != kept ]; then
  not_ok "the variables that could reach a real home, session or repository are gone; NEXUS_TEST_ and the rest pass" \
    "exit $RC, still set:${problems:- none}, facts: $(tr '\n' ';' <"$facts")"
else
  ok "the variables that could reach a real home, session or repository are gone; NEXUS_TEST_ and the rest pass"
fi
if [ "$(fact alpha pwd)" = "$dir" ] && [ "$(fact beta pwd)" = "$dir" ] && [ "$(fact alpha stdin)" = empty ] &&
  [ "$(fact alpha bash)" = "$BASH_VERSION" ]; then
  ok "each file runs from the repository root, with stdin closed and the runner's own bash"
else
  not_ok "each file runs from the repository root, with stdin closed and the runner's own bash" \
    "pwd $(fact alpha pwd), stdin $(fact alpha stdin), bash $(fact alpha bash) against $BASH_VERSION"
fi
alpha_tmp=$(fact alpha tmpdir) beta_tmp=$(fact beta tmpdir)
if [ "$alpha_tmp" != unset ] && [ "$alpha_tmp" != "$beta_tmp" ] && [ "$(fact alpha tmpdir-entries)" = 0 ] &&
  [ "$(fact beta tmpdir-entries)" = 0 ] && [ ! -e "$alpha_tmp" ]; then
  ok "each file gets its own empty TMPDIR, removed after the run"
else
  not_ok "each file gets its own empty TMPDIR, removed after the run" \
    "alpha $alpha_tmp ($(fact alpha tmpdir-entries) entries), beta $beta_tmp ($(fact beta tmpdir-entries) entries)"
fi

# --- a named subset ---------------------------------------------------------------

dir=$(fixture_root subset alpha beta gamma)
run_fixture "$dir" gamma nexus/tests/alpha.test.sh
first=$(printf '%s\n' "$OUT" | without_seconds)
run_fixture "$dir" alpha.test.sh "$dir/nexus/tests/gamma.test.sh" alpha
second=$(printf '%s\n' "$OUT" | without_seconds)
expected='ok - alpha: 2 cases in Ns
ok - gamma: 2 cases in Ns
total: 2 of 2 test files passed, 4 cases, Ns'
if [ "$first" = "$expected" ] && [ "$second" = "$expected" ]; then
  ok "a subset named by topic, file name or path runs once each, in name order"
else
  not_ok "a subset named by topic, file name or path runs once each, in name order" "got: $first / $second"
fi
run_fixture "$dir" alpha delta
if [ "$RC" -eq 2 ] && [ -z "$OUT" ]; then
  case $ERR in
    *"no test named 'delta'"*) ok "an unknown name is a usage error and runs nothing" ;;
    *) not_ok "an unknown name is a usage error and runs nothing" "stderr: $ERR" ;;
  esac
else
  not_ok "an unknown name is a usage error and runs nothing" "exit $RC, stdout: $OUT"
fi
run_fixture "$dir" --list beta
listed=$OUT
run_fixture "$dir" --list
if [ "$listed" = nexus/tests/beta.test.sh ] &&
  [ "$OUT" = "$(printf 'nexus/tests/alpha.test.sh\nnexus/tests/beta.test.sh\nnexus/tests/gamma.test.sh')" ]; then
  ok "--list prints the files that would run, as paths from the root"
else
  not_ok "--list prints the files that would run, as paths from the root" "got: $listed / $OUT"
fi

# --- parallel runs ------------------------------------------------------------------

dir=$(fixture_root parallel gamma alpha failing beta lying silent)
run_fixture "$dir"
serial_out=$(printf '%s\n' "$OUT" | without_seconds) serial_rc=$RC serial_err=$ERR
run_fixture "$dir" --jobs 4
if [ "$RC" = "$serial_rc" ] && [ "$(printf '%s\n' "$OUT" | without_seconds)" = "$serial_out" ] &&
  [ "$ERR" = "$serial_err" ]; then
  ok "--jobs 4 reports exactly what one file at a time reports"
else
  not_ok "--jobs 4 reports exactly what one file at a time reports" "exit $RC against $serial_rc, stdout: $OUT"
fi
bad=
for jobs in 0 -1 two 08 ''; do
  run_fixture "$dir" --jobs "$jobs"
  [ "$RC" -eq 2 ] && [ -z "$OUT" ] || bad="$bad '$jobs'"
done
if [ -z "$bad" ]; then
  ok "--jobs takes only a whole number above 0"
else
  not_ok "--jobs takes only a whole number above 0" "accepted:$bad"
fi

# --- nothing to run -------------------------------------------------------------------

dir=$(fixture_root empty)
run_fixture "$dir"
if [ "$RC" -eq 1 ] && [ -z "$OUT" ]; then
  ok "with no test file the run fails"
else
  not_ok "with no test file the run fails" "exit $RC, stdout: $OUT"
fi

# --- stopping a run -------------------------------------------------------------------

for jobs in 1 2; do
  dir=$(fixture_root "stop-$jobs" alpha sleeping)
  fifo=$TMP_ROOT/fifo-$jobs
  mkfifo "$fifo"
  exec 3<>"$fifo"
  NEXUS_TEST_FIFO=$fifo "$BASH" "$dir/nexus/tests/run.sh" --jobs "$jobs" >/dev/null 2>&1 &
  runner=$!
  word='' test_pid='' pause_pid=''
  read -r -t 30 -u 3 word test_pid pause_pid || true
  exec 3<&-
  kill -TERM "$runner" 2>/dev/null
  wait "$runner"
  RC=$?
  if [ "$word" != started ]; then
    not_ok "stopping the runner with --jobs $jobs stops the test it is running" "the sleeping test never started"
  elif kill -0 "$test_pid" 2>/dev/null || kill -0 "$pause_pid" 2>/dev/null; then
    not_ok "stopping the runner with --jobs $jobs stops the test it is running" "test $test_pid or its sleep $pause_pid still runs"
    kill -TERM "$test_pid" "$pause_pid" 2>/dev/null
  elif [ "$RC" -ne 143 ]; then
    not_ok "stopping the runner with --jobs $jobs stops the test it is running" "the runner exited $RC, not 143"
  else
    ok "stopping the runner with --jobs $jobs stops the test it is running"
  fi
done

# --- this repository ------------------------------------------------------------------

listed=$("$BASH" "$RUNNER" --list)
expected=$(cd "$ROOT" && printf '%s\n' nexus/tests/*.test.sh | LC_ALL=C sort)
if [ -n "$listed" ] && [ "$listed" = "$expected" ]; then
  ok "in this repository it finds every nexus/tests/*.test.sh, this file included"
else
  not_ok "in this repository it finds every nexus/tests/*.test.sh, this file included" "listed: $listed"
fi

# not_executable <dir>: the *.test.sh files in <dir> without the executable
# bit, one per line.
not_executable() {
  local file
  for file in "$1"/*.test.sh; do
    [ -f "$file" ] && [ ! -x "$file" ] && printf '%s\n' "${file##*/}"
  done
  return 0
}
mkdir -p "$TMP_ROOT/modes"
printf '#!/usr/bin/env bash\necho "ok - a"\n' >"$TMP_ROOT/modes/a.test.sh"
cp "$TMP_ROOT/modes/a.test.sh" "$TMP_ROOT/modes/b.test.sh"
chmod 755 "$TMP_ROOT/modes/a.test.sh"
chmod 644 "$TMP_ROOT/modes/b.test.sh"
found=$(not_executable "$ROOT/nexus/tests")
if [ "$(not_executable "$TMP_ROOT/modes")" != b.test.sh ]; then
  not_ok "every nexus/tests/*.test.sh is executable, so each runs alone as a program" \
    "the check does not find a fixture test without the bit"
elif [ -n "$found" ]; then
  not_ok "every nexus/tests/*.test.sh is executable, so each runs alone as a program" \
    "not executable: $(printf '%s' "$found" | tr '\n' ' ')"
else
  ok "every nexus/tests/*.test.sh is executable, so each runs alone as a program"
fi

[ "$FAILURES" -eq 0 ]
