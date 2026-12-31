#!/usr/bin/env bash
# nexus/tests/run.sh - run every Nexus test, or a named subset, each one alone
# in a clean environment, and say which failed.
#
# Usage: bash nexus/tests/run.sh [--jobs <n>] [<test>...]
#        bash nexus/tests/run.sh --list [<test>...]
#        bash nexus/tests/run.sh -h | --help
#
#   <test>      a test to run, named by its topic (doctor), its file name
#               (doctor.test.sh) or its path (nexus/tests/doctor.test.sh).
#               Without one, every nexus/tests/*.test.sh runs.
#   --jobs <n>  run up to <n> test files at the same time (default 1). Results
#               are reported in the same order and form either way.
#   --list      print the path of each test file that would run, and run none.
#
# This file is the one owner of "run every Nexus test". It runs each test file
# as its own process, with the bash that runs this script, from the repository
# root, with stdin closed and a fresh empty TMPDIR. Before the start it removes
# every variable that could point a test at a real home, terminal session or
# git repository: the families FM_, NEXUS_, GIT_, HERDR_, TMUX, ZELLIJ, REX_,
# TREEHOUSE_, TASKS_AXI_, TERM_PROGRAM, CMUX_, HC_, PASEO_ and TERN_; and those
# that name a person's real settings, WEZTERM_, which WezTerm sets in every
# shell it opens, and XDG_CONFIG_HOME. Only NEXUS_TEST_ settings, which are
# meant for the tests, pass through. Run it with /bin/bash to run every test
# under the stock macOS bash 3.2.
#
# A test file passes when it exits 0, prints at least one "ok" case line and
# prints no "not ok" line. An "ok" line that carries the directive "# SKIP"
# is a case that did not run: it is counted apart from the cases, never as
# one that passed, and a file's line and the total say how many were skipped
# whenever any was. A run without a skip prints no word about skips. Output:
# one line per test file, then a total, on stdout; the output of each failed
# test file follows on stderr.
#
# Exit status: 0 every test file passed; 1 one failed, or none was found;
# 2 usage error.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P) || exit 1
SCRIPT=$ROOT/nexus/tests/run.sh

usage() {
  sed -n '2,${/^#/!q;p;}' "$SCRIPT" | sed 's/^# \{0,1\}//'
}

die_usage() {  # <message>
  printf 'nexus/tests/run.sh: %s\n' "$1" >&2
  echo "usage: bash nexus/tests/run.sh [--jobs <n>] [--list] [<test>...] (see --help)" >&2
  exit 2
}

JOBS=1
LIST=0
NAMES=()
while [ "$#" -gt 0 ]; do
  case $1 in
    -h | --help) usage; exit 0 ;;
    --list) LIST=1 ;;
    --jobs | -j)
      [ "$#" -ge 2 ] || die_usage "$1 needs a number"
      JOBS=$2
      shift
      ;;
    --jobs=*) JOBS=${1#--jobs=} ;;
    --) shift; NAMES+=("$@"); break ;;
    -*) die_usage "unknown option $1" ;;
    *) NAMES+=("$1") ;;
  esac
  shift
done
case $JOBS in
  '' | *[!0-9]* | 0*) die_usage "--jobs needs a whole number above 0, not '$JOBS'" ;;
esac

# Every test file, in byte order of its name.
ALL=()
while IFS= read -r file; do
  [ -f "$file" ] && ALL+=("$file")
done < <(printf '%s\n' "$ROOT"/nexus/tests/*.test.sh | LC_ALL=C sort)

topic_of() {  # <path or name>: the topic, without folder or .test.sh
  local name=${1##*/}
  printf '%s' "${name%.test.sh}"
}

# The files to run: all of them, or the named ones, in the same order.
TESTS=()
if [ "${#NAMES[@]}" -eq 0 ]; then
  TESTS=(${ALL[@]+"${ALL[@]}"})
else
  for name in "${NAMES[@]}"; do
    found=0
    for file in ${ALL[@]+"${ALL[@]}"}; do
      [ "$(topic_of "$file")" = "$(topic_of "$name")" ] && found=1
    done
    [ "$found" -eq 1 ] || die_usage "no test named '$name' in nexus/tests/ (--list shows them)"
  done
  for file in ${ALL[@]+"${ALL[@]}"}; do
    for name in "${NAMES[@]}"; do
      if [ "$(topic_of "$file")" = "$(topic_of "$name")" ]; then
        TESTS+=("$file")
        break
      fi
    done
  done
fi
COUNT=${#TESTS[@]}
if [ "$COUNT" -eq 0 ]; then
  echo "nexus/tests/run.sh: no nexus/tests/*.test.sh found" >&2
  exit 1
fi

if [ "$LIST" -eq 1 ]; then
  for file in "${TESTS[@]}"; do
    printf '%s\n' "${file#"$ROOT"/}"
  done
  exit 0
fi

RUN=$(mktemp -d "${TMPDIR:-/tmp}/nexus-tests.XXXXXX") || exit 1
RUNNING=' '
stop_running() {
  local pid
  for pid in $RUNNING; do
    kill -TERM "$pid" 2>/dev/null || true
  done
}
trap 'rm -rf "$RUN"' EXIT
trap 'stop_running; wait; exit 130' INT
trap 'stop_running; wait; exit 143' TERM

clean_environment() {
  local name
  for name in $(compgen -v); do
    case $name in
      NEXUS_TEST_*) ;;
      FM_* | NEXUS_* | GIT_* | HERDR_* | TMUX* | ZELLIJ* | REX_* | TREEHOUSE_* | TASKS_AXI_* | \
        TERM_PROGRAM* | CMUX_* | HC_* | PASEO_* | TERN_* | WEZTERM_* | XDG_CONFIG_HOME)
        unset "$name" 2>/dev/null || true
        ;;
    esac
  done
}

# run_one <index>: runs one test file and records "<exit status> <seconds>".
# Always started in the background, so an interrupt reaches the test through
# the TERM trap below whether one job runs or several.
run_one() {
  local i=$1 start=$SECONDS child rc=0
  mkdir -p "$RUN/$i.tmp"
  (
    cd "$ROOT" || exit 1
    clean_environment
    export TMPDIR=$RUN/$i.tmp
    exec "$BASH" "${TESTS[i]}"
  ) >"$RUN/$i.log" 2>&1 </dev/null &
  child=$!
  trap 'kill -TERM "$child" 2>/dev/null; wait "$child"; exit 143' TERM
  wait "$child" || rc=$?
  printf '%s %s\n' "$rc" "$((SECONDS - start))" >"$RUN/$i.result"
}

PIDS=()
start_one() {  # <index>
  run_one "$1" &
  PIDS[$1]=$!
  RUNNING="$RUNNING$! "
}

# report_one <index>: prints the test file's line; returns 1 when it failed.
report_one() {
  local i=$1 topic rc secs passed failed skipped skips=''
  topic=$(topic_of "${TESTS[i]}")
  read -r rc secs <"$RUN/$i.result" || { rc=1 secs=0; }
  # A case line that carries the directive "# SKIP", in either case, did not
  # run. It is taken out of the cases that passed and counted by itself.
  skipped=$(grep -c -E '^ok .*# [Ss][Kk][Ii][Pp]( |$)' "$RUN/$i.log")
  passed=$(($(grep -c '^ok ' "$RUN/$i.log") - skipped))
  failed=$(grep -c '^not ok ' "$RUN/$i.log")
  CASES=$((CASES + passed + failed))
  SKIPPED=$((SKIPPED + skipped))
  [ "$skipped" -eq 0 ] || skips=" and $skipped skipped"
  if [ "$rc" -eq 0 ] && [ "$failed" -eq 0 ] && [ "$((passed + skipped))" -gt 0 ]; then
    printf 'ok - %s: %s cases%s in %ss\n' "$topic" "$passed" "$skips" "$secs"
    return 0
  fi
  if [ "$rc" -ne 0 ]; then
    printf 'not ok - %s: exit %s, %s of %s cases failed%s, in %ss\n' \
      "$topic" "$rc" "$failed" "$((passed + failed))" "$skips" "$secs"
  elif [ "$failed" -gt 0 ]; then
    printf 'not ok - %s: exit 0 but %s of %s cases failed%s, in %ss\n' \
      "$topic" "$failed" "$((passed + failed))" "$skips" "$secs"
  else
    printf 'not ok - %s: exit 0 but no case line was printed, in %ss\n' "$topic" "$secs"
  fi
  return 1
}

CASES=0
SKIPPED=0
FAILED=()
began=$SECONDS
next=0
while [ "$next" -lt "$COUNT" ] && [ "$next" -lt "$JOBS" ]; do
  start_one "$next"
  next=$((next + 1))
done
i=0
while [ "$i" -lt "$COUNT" ]; do
  wait "${PIDS[i]}" 2>/dev/null || true
  RUNNING=${RUNNING/ ${PIDS[i]} / }
  report_one "$i" || FAILED+=("$i")
  if [ "$next" -lt "$COUNT" ]; then
    start_one "$next"
    next=$((next + 1))
  fi
  i=$((i + 1))
done

TOTAL_SKIPS=''
[ "$SKIPPED" -eq 0 ] || TOTAL_SKIPS=" and $SKIPPED skipped"
printf 'total: %s of %s test files passed, %s cases%s, %ss\n' \
  "$((COUNT - ${#FAILED[@]}))" "$COUNT" "$CASES" "$TOTAL_SKIPS" "$((SECONDS - began))"
for i in ${FAILED[@]+"${FAILED[@]}"}; do
  {
    printf -- '--- output of %s ---\n' "${TESTS[i]#"$ROOT"/}"
    cat "$RUN/$i.log"
    printf -- '--- end of %s ---\n' "${TESTS[i]#"$ROOT"/}"
  } >&2
done
[ "${#FAILED[@]}" -eq 0 ]
