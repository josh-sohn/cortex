#!/usr/bin/env bash
# cortex/tests/launcher.test.sh - the launcher finds its home and starts a stub in place of the harness.
#
# Run from the repository root: bash cortex/tests/launcher.test.sh
# Offline. Each case copies the launcher into a temporary home and runs it with
# the PATH narrowed to a folder of stub harnesses plus /usr/bin and /bin, so no
# real harness can start. A stub records the directory it started in and the
# arguments it received. One case also runs upstream's bin/fm-harness.sh, which
# only reads the process table, to show what it sees above a started harness.
# Prints one line per case and exits non-zero when any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
LAUNCHER=$ROOT/cortex/bin/cortex

# Nothing from the shell that started the suite may point a case at a real home.
unset FM_HOME FM_ROOT FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_TASK_ID FM_TASK_INBOX FM_BACKEND FM_PI_HARNESS

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cortex-launcher-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

STUBS=$TMP_ROOT/stubs
SAFE_PATH=$STUBS:/usr/bin:/bin
ELSEWHERE=$TMP_ROOT/elsewhere
mkdir -p "$STUBS" "$ELSEWHERE"
for harness in claude codex pi pi-signed; do
  cat > "$STUBS/$harness" <<'SH'
#!/bin/sh
{
  printf 'name=%s\n' "${0##*/}"
  printf 'cwd=%s\n' "$(pwd -P)"
  for arg in "$@"; do printf 'arg=%s\n' "$arg"; done
} > "$CORTEX_TEST_RECORD"
SH
  chmod +x "$STUBS/$harness"
done

FAILURES=0
CASE_ERRORS=

pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s\n' "$1"; FAILURES=$((FAILURES + 1)); }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
# lacks <text> <needle>: the text does not hold the needle. The path of this
# run's temporary folder is taken out of the text first: the scripts print it,
# and a word in the name of a folder the run was given is not a word of
# theirs. A needle that is itself a path under that folder is searched for in
# the text as it is.
lacks() {
  local text=$1
  case $2 in *"$TMP_ROOT"*) ;; *) text=${text//"$TMP_ROOT"/<tmp>} ;; esac
  ! has "$text" "$2"
}
expect() {  # <what> <command>...
  "${@:2}" || CASE_ERRORS="$CASE_ERRORS; $1"
}
finish() {  # <case>
  if [ -z "$CASE_ERRORS" ]; then pass "$1"; else fail "$1:${CASE_ERRORS#;}"; fi
  CASE_ERRORS=
}

# A temporary home holding a copy of the launcher. Echoes its physical path.
make_home() {  # <name>
  local home=$TMP_ROOT/$1
  mkdir -p "$home/cortex/bin" "$home/config"
  cp "$LAUNCHER" "$home/cortex/bin/cortex"
  chmod +x "$home/cortex/bin/cortex"
  printf '%s\n' "$home"
}

RECORD=$TMP_ROOT/record
OUT=
RC=

# with_env [VAR=value...] <command> [<arg>...]: exports the leading
# assignments and replaces this process with the command. The env program is
# not used for it: env takes any first word that holds `=` for an assignment,
# and the path of a launcher under a folder named with `=` is such a word.
# Here a word is an assignment only when a variable's name stands before its
# first `=`, which no path with a slash in front of it does.
with_env() {
  local name
  while [ "$#" -gt 0 ]; do
    case $1 in *=*) ;; *) break ;; esac
    name=${1%%=*}
    case $name in '' | [!A-Za-z_]* | *[!A-Za-z0-9_]*) break ;; esac
    export "${1?}"
    shift
  done
  exec "$@"
}

# Run a launcher path from a directory outside every home, with the narrowed
# PATH. Extra environment assignments go before the path.
run() {  # [VAR=value...] <launcher> [<arg>...]
  rm -f "$RECORD"
  OUT=$(cd "$ELSEWHERE" && with_env PATH="$SAFE_PATH" CORTEX_TEST_RECORD="$RECORD" "$@" 2>&1)
  RC=$?
}

recorded() { [ -f "$RECORD" ] && cat "$RECORD"; }

test_start_runs_configured_harness_in_home() {
  local home harness
  home=$(make_home h1)
  for harness in codex pi; do
    printf '%s\n' "$harness" > "$home/config/cortex-primary"
    run "$home/cortex/bin/cortex" start one 'two words'
    expect "$harness: exit $RC" [ "$RC" -eq 0 ]
    expect "$harness: it is the harness started" has "$(recorded)" "name=$harness"
    expect "$harness: started in the home" has "$(recorded)" "cwd=$home"
    expect "$harness: first argument passed" has "$(recorded)" "arg=one"
    expect "$harness: argument with a space kept whole" has "$(recorded)" "arg=two words"
  done
  finish "start changes to the home and runs config/cortex-primary's harness with the arguments"
}

test_no_argument_defaults_to_claude() {
  local home
  home=$(make_home h2)
  run "$home/cortex/bin/cortex"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "harness is claude" has "$(recorded)" "name=claude"
  expect "started in the home" has "$(recorded)" "cwd=$home"
  expect "no arguments passed" lacks "$(recorded)" "arg="
  finish "no argument starts claude in the home when config/cortex-primary is absent"
}

test_link_on_path_finds_home() {
  local home linkbin
  home=$(make_home h3)
  linkbin=$TMP_ROOT/linkbin
  mkdir -p "$linkbin"
  ln -s "$home/cortex/bin/cortex" "$linkbin/cortex"
  run PATH="$linkbin:$SAFE_PATH" cortex start --resume
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "started in the home, not the link's folder" has "$(recorded)" "cwd=$home"
  expect "harness argument passed" has "$(recorded)" "arg=--resume"
  finish "a link to the launcher placed on the PATH finds the launcher's home"
}

test_relative_link_chain_and_linked_folder_find_home() {
  local home chain alias
  home=$(make_home h4)
  chain=$TMP_ROOT/chain
  mkdir -p "$chain/a" "$chain/b"
  # b/cortex -> ../a/cortex (relative) -> the launcher (absolute)
  ln -s "$home/cortex/bin/cortex" "$chain/a/cortex"
  ln -s ../a/cortex "$chain/b/cortex"
  run "$chain/b/cortex"
  expect "relative chain: started in the home" has "$(recorded)" "cwd=$home"
  # A linked folder above the launcher resolves to the physical home too.
  alias=$TMP_ROOT/alias-home
  ln -s "$home" "$alias"
  run "$alias/cortex/bin/cortex"
  expect "linked folder: started in the physical home" has "$(recorded)" "cwd=$home"
  finish "a relative chain of links and a linked parent folder both resolve to the physical home"
}

test_unusable_primary_file_refuses() {
  local home content label
  home=$(make_home h5)
  for content in 'claude --flag' $'claude\ncodex' '../claude' ''; do
    label=${content//$'\n'/\\n}
    printf '%s\n' "$content" > "$home/config/cortex-primary"
    run "$home/cortex/bin/cortex"
    expect "'$label': exit $RC" [ "$RC" -eq 1 ]
    expect "'$label': no harness started" [ ! -f "$RECORD" ]
    expect "'$label': names the file" has "$OUT" "config/cortex-primary"
  done
  rm -f "$home/config/cortex-primary"
  mkdir "$home/config/cortex-primary"
  run "$home/cortex/bin/cortex"
  expect "folder in place of the file: exit $RC" [ "$RC" -eq 1 ]
  expect "folder in place of the file: no harness started" [ ! -f "$RECORD" ]
  finish "an unusable config/cortex-primary stops the launch instead of falling back to claude"
}

test_missing_harness_exits_127() {
  local home
  home=$(make_home h6)
  printf 'nosuchharness\n' > "$home/config/cortex-primary"
  run "$home/cortex/bin/cortex"
  expect "exit $RC" [ "$RC" -eq 127 ]
  expect "names the harness" has "$OUT" "nosuchharness"
  finish "a primary harness that is not on the PATH exits 127 with its name"
}

# Upstream tells a session of the signed Pi wrapper from one of plain Pi by
# FM_PI_HARNESS alone, and config/cortex-primary holds a command name and
# nothing else. Started without the variable, such a session would be
# supervised as plain Pi, so the launcher refuses the name until the caller
# sets it.
test_signed_pi_needs_its_marker() {
  local home
  home=$(make_home h14)
  printf 'pi-signed\n' > "$home/config/cortex-primary"
  run "$home/cortex/bin/cortex" start one
  expect "no marker: exit $RC" [ "$RC" -eq 1 ]
  expect "no marker: one line" [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" -eq 1 ]
  expect "no marker: names the file" has "$OUT" "$home/config/cortex-primary names pi-signed"
  expect "no marker: says why" has "$OUT" "takes the session for plain pi"
  expect "no marker: says what to do" has "$OUT" "start it as 'FM_PI_HARNESS=pi-signed cortex', or name pi in that file"
  expect "no marker: nothing started" [ ! -f "$RECORD" ]
  run FM_PI_HARNESS=pi "$home/cortex/bin/cortex" start one
  expect "another value: exit $RC" [ "$RC" -eq 1 ]
  expect "another value: nothing started" [ ! -f "$RECORD" ]
  run FM_PI_HARNESS=pi-signed "$home/cortex/bin/cortex" start one
  expect "marker set: exit $RC" [ "$RC" -eq 0 ]
  expect "marker set: the signed wrapper is started" has "$(recorded)" "name=pi-signed"
  expect "marker set: started in the home" has "$(recorded)" "cwd=$home"
  expect "marker set: argument passed" has "$(recorded)" "arg=one"
  finish "a primary named pi-signed is refused in one line, with the reason and what to do, unless FM_PI_HARNESS=pi-signed is in the environment"
}

test_fm_home_must_match() {
  local home
  home=$(make_home h7)
  mkdir -p "$TMP_ROOT/other-home"
  ln -s "$home" "$TMP_ROOT/h7-alias"
  run FM_HOME="$TMP_ROOT/other-home" "$home/cortex/bin/cortex"
  expect "another home: exit $RC" [ "$RC" -eq 1 ]
  expect "another home: no harness started" [ ! -f "$RECORD" ]
  expect "another home: names FM_HOME" has "$OUT" "FM_HOME"
  run FM_HOME="$TMP_ROOT/h7-alias" "$home/cortex/bin/cortex"
  expect "same home by another path: exit $RC" [ "$RC" -eq 0 ]
  expect "same home by another path: started" has "$(recorded)" "cwd=$home"
  finish "start refuses an FM_HOME naming another home and accepts one naming its own"
}

test_subcommands_dispatch_by_file_name() {
  local home
  home=$(make_home h8)
  cat > "$home/cortex/bin/cortex-hello.sh" <<'SH'
#!/bin/sh
# cortex-hello.sh - says hello for the test.
for arg in "$@"; do printf 'arg=%s\n' "$arg"; done > "$CORTEX_TEST_RECORD"
SH
  chmod +x "$home/cortex/bin/cortex-hello.sh"
  run "$home/cortex/bin/cortex" hello a 'b c'
  expect "hello: exit $RC" [ "$RC" -eq 0 ]
  expect "hello: first argument" has "$(recorded)" "arg=a"
  expect "hello: argument with a space" has "$(recorded)" "arg=b c"
  run "$home/cortex/bin/cortex" nope
  expect "unknown: exit $RC" [ "$RC" -eq 2 ]
  expect "unknown: says so" has "$OUT" "unknown command 'nope'"
  run "$home/cortex/bin/cortex" ../cortex
  expect "path as name: exit $RC" [ "$RC" -eq 2 ]
  run "$home/cortex/bin/cortex" --resume
  expect "option first: exit $RC" [ "$RC" -eq 2 ]
  expect "nothing started by a refused word" [ ! -f "$RECORD" ]
  finish "cortex <name> runs cortex-<name>.sh with its arguments; unknown names, paths and options exit 2"
}

test_help_lists_what_exists() {
  local home out
  home=$(make_home h9)
  printf '#!/bin/sh\n# cortex-hello.sh - says hello for the test.\n' > "$home/cortex/bin/cortex-hello.sh"
  chmod +x "$home/cortex/bin/cortex-hello.sh"
  run "$home/cortex/bin/cortex" --help
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "lists start" has "$OUT" "start"
  expect "lists hello with its summary" has "$OUT" "hello says hello for the test"
  expect "nothing started" [ ! -f "$RECORD" ]
  out=$("$LAUNCHER" --help 2>&1)
  expect "the repository's launcher lists doctor" has "$out" "doctor"
  finish "--help lists start and every cortex-<name>.sh present, with its summary"
}

# The column each command line's summary starts in, one per line.
summary_columns() {  # <help text>
  printf '%s\n' "$1" | sed -n '/^commands:$/,/^$/p' | sed -n 's/^\(  [a-z0-9-]* *\)[^ ].*/\1/p' |
    while IFS= read -r lead; do printf '%s\n' "${#lead}"; done | sort -u
}

test_help_column_fits_the_longest_name() {
  local home columns
  home=$(make_home h11)
  printf '#!/bin/sh\n# cortex-a.sh - the shortest name.\n' > "$home/cortex/bin/cortex-a.sh"
  printf '#!/bin/sh\n# cortex-a-much-longer-name.sh - the longest name.\n' \
    > "$home/cortex/bin/cortex-a-much-longer-name.sh"
  chmod +x "$home/cortex/bin/cortex-a.sh" "$home/cortex/bin/cortex-a-much-longer-name.sh"
  run "$home/cortex/bin/cortex" --help
  columns=$(summary_columns "$OUT")
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "every summary starts in one column, found: $columns" [ "$columns" = 21 ]
  expect "the longest name is listed" has "$OUT" "  a-much-longer-name the longest name"
  expect "the short name is padded" has "$OUT" "  a                  the shortest name"
  expect "start is padded" has "$OUT" "  start              start the primary harness"
  columns=$(summary_columns "$("$LAUNCHER" --help 2>&1)")
  expect "the repository's launcher keeps one column, found: $columns" [ "$(printf '%s\n' "$columns" | wc -l | tr -d ' ')" -eq 1 ]
  finish "--help sizes its column to the longest command name"
}

test_libraries_are_not_commands() {
  local home lib
  home=$(make_home h10)
  for lib in cortex-hello-lib.sh cortex-lib.sh; do
    cat > "$home/cortex/bin/$lib" <<'SH'
#!/bin/sh
# cortex-hello-lib.sh - a library other scripts source, for the test.
printf 'ran\n' > "$CORTEX_TEST_RECORD"
SH
    chmod +x "$home/cortex/bin/$lib"
  done
  run "$home/cortex/bin/cortex" --help
  expect "help: exit $RC" [ "$RC" -eq 0 ]
  expect "help does not list hello-lib" lacks "$OUT" "hello-lib"
  expect "help does not list the library's summary" lacks "$OUT" "a library other scripts source"
  expect "help does not list lib" lacks "$OUT" "  lib "
  run "$home/cortex/bin/cortex" hello-lib
  expect "hello-lib: exit $RC" [ "$RC" -eq 2 ]
  expect "hello-lib: unknown command" has "$OUT" "unknown command 'hello-lib'"
  expect "hello-lib: not run" [ ! -f "$RECORD" ]
  run "$home/cortex/bin/cortex" lib
  expect "lib: exit $RC" [ "$RC" -eq 2 ]
  expect "lib: not run" [ ! -f "$RECORD" ]
  expect "the repository's launcher lists no library" lacks "$("$LAUNCHER" --help 2>&1)" "-lib"
  finish "a cortex-<name>-lib.sh library is neither listed nor run as a command"
}

# Upstream ships a worker runtime also named cortex, and its runtime detector,
# bin/fm-harness.sh, recognizes that runtime by a process named exactly cortex.
# The launcher must therefore replace itself with what it starts, so no process
# of that name stays above the primary harness. A stub records its own process
# id and what the real detector reports from a child of it. The control case
# first shows that the detector, on this machine, does name a parent process
# called cortex, so the check below it cannot pass by seeing nothing.
DETECTOR=$ROOT/bin/fm-harness.sh

launch_and_record() {  # <PATH> <word>...: run the words in the background through PATH; sets PID
  rm -f "$RECORD"
  (cd "$ELSEWHERE" && with_env PATH="$1" CORTEX_TEST_RECORD="$RECORD" CORTEX_TEST_BASH="$BASH" \
    CORTEX_TEST_DETECTOR="$DETECTOR" "${@:2}") > /dev/null 2>&1 &
  PID=$!
  wait "$PID"
}

test_no_process_named_cortex_stays_above_the_harness() {
  local home linkbin ctl baseline verdict
  home=$(make_home h12)
  cat > "$STUBS/stubprimary" <<'SH'
#!/bin/sh
printf 'pid=%s\n' "$$" > "$CORTEX_TEST_RECORD"
printf 'verdict=%s\n' "$("$CORTEX_TEST_BASH" "$CORTEX_TEST_DETECTOR" ancestry 2>/dev/null)" >> "$CORTEX_TEST_RECORD"
SH
  chmod +x "$STUBS/stubprimary"
  cp "$STUBS/stubprimary" "$home/cortex/bin/cortex-probe.sh"
  printf 'stubprimary\n' > "$home/config/cortex-primary"

  ctl=$TMP_ROOT/control-bin
  mkdir -p "$ctl"
  ln -s "$BASH" "$ctl/cortex"
  # shellcheck disable=SC2016 # $1 belongs to the control shell, not this one.
  launch_and_record "$ctl:$SAFE_PATH" cortex -c '"$1"; :' cortex "$STUBS/stubprimary"
  # The detector prints "<strength> <harness>"; only the harness it names is read.
  verdict=$(sed -n 's/^verdict=//p' "$RECORD" 2>/dev/null)
  expect "control: the detector names a parent called cortex, found '$verdict'" [ "${verdict#* }" = cortex ]

  baseline=$("$BASH" "$DETECTOR" ancestry 2>/dev/null)
  linkbin=$TMP_ROOT/linkbin-h12
  mkdir -p "$linkbin"
  ln -s "$home/cortex/bin/cortex" "$linkbin/cortex"
  for words in start probe; do
    launch_and_record "$linkbin:$SAFE_PATH" cortex "$words"
    expect "$words: the started program ran" [ -f "$RECORD" ]
    expect "$words: it runs in the process the launcher had" has "$(recorded)" "pid=$PID"
    verdict=$(sed -n 's/^verdict=//p' "$RECORD" 2>/dev/null)
    if [ "${baseline#* }" = cortex ]; then
      printf '# skip %s: this suite already runs under a process named cortex\n' "$words"
    else
      expect "$words: the detector does not see cortex, found '$verdict'" [ "${verdict#* }" != cortex ]
    fi
  done
  finish "the launcher replaces itself, so upstream's detector finds no process named cortex above the harness"
}

# bin/fm-spawn.sh starts its cortex worker runtime as
#   cortex --dangerously-allow-all-tool-calls --plugin-dir <dir> [--model <m>] [--effort <e>] -- <brief>
# (--bypass is that flag's alias). Through a link named cortex, that must stop
# with one line and start nothing; an explicit start still passes it on.
test_worker_runtime_arguments_are_refused() {
  local home linkbin flag
  home=$(make_home h13)
  linkbin=$TMP_ROOT/linkbin-h13
  mkdir -p "$linkbin"
  ln -s "$home/cortex/bin/cortex" "$linkbin/cortex"
  for flag in --dangerously-allow-all-tool-calls --bypass; do
    run PATH="$linkbin:$SAFE_PATH" cortex "$flag" --plugin-dir "$TMP_ROOT/plugin" \
      --model some-model --effort high -- 'the launch brief'
    expect "$flag: exit $RC" [ "$RC" -eq 2 ]
    expect "$flag: one line" [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" -eq 1 ]
    expect "$flag: says why" has "$OUT" "not the Cortex Code worker runtime"
    expect "$flag: names the argument" has "$OUT" "'$flag'"
    expect "$flag: nothing started" [ ! -f "$RECORD" ]
  done
  run PATH="$linkbin:$SAFE_PATH" cortex start --bypass
  expect "explicit start: exit $RC" [ "$RC" -eq 0 ]
  expect "explicit start: passed to the harness" has "$(recorded)" "arg=--bypass"
  finish "a worker runtime's launch arguments are refused in one line; an explicit start passes them on"
}

test_start_runs_configured_harness_in_home
test_no_argument_defaults_to_claude
test_link_on_path_finds_home
test_relative_link_chain_and_linked_folder_find_home
test_unusable_primary_file_refuses
test_missing_harness_exits_127
test_signed_pi_needs_its_marker
test_fm_home_must_match
test_subcommands_dispatch_by_file_name
test_help_lists_what_exists
test_libraries_are_not_commands
test_help_column_fits_the_longest_name
test_no_process_named_cortex_stays_above_the_harness
test_worker_runtime_arguments_are_refused

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
