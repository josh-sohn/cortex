#!/usr/bin/env bash
# nexus/tests/launcher.test.sh - the launcher finds its home and starts a stub in place of the harness.
#
# Run from the repository root: bash nexus/tests/launcher.test.sh
# Offline. Each case copies the launcher, and the library it reads its settings
# with, into a temporary home and runs it with the PATH narrowed to a folder of
# stub harnesses plus /usr/bin and /bin, so no real harness can start. A stub records the directory it started in and the
# arguments it received. One case also runs upstream's bin/fm-harness.sh, which
# only reads the process table, to show what it sees above a started harness.
# Prints one line per case and exits non-zero when any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
LAUNCHER=$ROOT/nexus/bin/nexus

# Nothing from the shell that started the suite may point a case at a real home.
unset FM_HOME FM_ROOT FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_TASK_ID FM_TASK_INBOX FM_BACKEND FM_PI_HARNESS

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-launcher-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

STUBS=$TMP_ROOT/stubs
SAFE_PATH=$STUBS:/usr/bin:/bin
ELSEWHERE=$TMP_ROOT/elsewhere
mkdir -p "$STUBS" "$ELSEWHERE"
for harness in claude codex pi pi-signed grok; do
  cat > "$STUBS/$harness" <<'SH'
#!/bin/sh
{
  printf 'name=%s\n' "${0##*/}"
  printf 'cwd=%s\n' "$(pwd -P)"
  for arg in "$@"; do printf 'arg=%s\n' "$arg"; done
} > "$NEXUS_TEST_RECORD"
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
  mkdir -p "$home/nexus/bin" "$home/config"
  cp "$LAUNCHER" "$home/nexus/bin/nexus"
  cp "$ROOT/nexus/bin/nexus-primary-lib.sh" "$home/nexus/bin/nexus-primary-lib.sh"
  chmod +x "$home/nexus/bin/nexus"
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
  OUT=$(cd "$ELSEWHERE" && with_env PATH="$SAFE_PATH" NEXUS_TEST_RECORD="$RECORD" "$@" 2>&1)
  RC=$?
}

recorded() { [ -f "$RECORD" ] && cat "$RECORD"; }

test_start_runs_configured_harness_in_home() {
  local home harness
  home=$(make_home h1)
  for harness in codex pi grok; do
    printf '%s\n' "$harness" > "$home/config/nexus-primary"
    run "$home/nexus/bin/nexus" start one 'two words'
    expect "$harness: exit $RC" [ "$RC" -eq 0 ]
    expect "$harness: it is the harness started" has "$(recorded)" "name=$harness"
    expect "$harness: started in the home" has "$(recorded)" "cwd=$home"
    expect "$harness: first argument passed" has "$(recorded)" "arg=one"
    expect "$harness: argument with a space kept whole" has "$(recorded)" "arg=two words"
  done
  finish "start changes to the home and runs config/nexus-primary's harness with the arguments"
}

test_no_argument_defaults_to_claude() {
  local home
  home=$(make_home h2)
  run "$home/nexus/bin/nexus"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "harness is claude" has "$(recorded)" "name=claude"
  expect "started in the home" has "$(recorded)" "cwd=$home"
  expect "no arguments passed" lacks "$(recorded)" "arg="
  finish "no argument starts claude in the home when config/nexus-primary is absent"
}

test_link_on_path_finds_home() {
  local home linkbin
  home=$(make_home h3)
  linkbin=$TMP_ROOT/linkbin
  mkdir -p "$linkbin"
  ln -s "$home/nexus/bin/nexus" "$linkbin/nexus"
  run PATH="$linkbin:$SAFE_PATH" nexus start --resume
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
  # b/nexus -> ../a/nexus (relative) -> the launcher (absolute)
  ln -s "$home/nexus/bin/nexus" "$chain/a/nexus"
  ln -s ../a/nexus "$chain/b/nexus"
  run "$chain/b/nexus"
  expect "relative chain: started in the home" has "$(recorded)" "cwd=$home"
  # A linked folder above the launcher resolves to the physical home too.
  alias=$TMP_ROOT/alias-home
  ln -s "$home" "$alias"
  run "$alias/nexus/bin/nexus"
  expect "linked folder: started in the physical home" has "$(recorded)" "cwd=$home"
  finish "a relative chain of links and a linked parent folder both resolve to the physical home"
}

test_unusable_primary_file_refuses() {
  local home content label
  home=$(make_home h5)
  for content in 'claude --flag' $'claude\ncodex' '../claude' ''; do
    label=${content//$'\n'/\\n}
    printf '%s\n' "$content" > "$home/config/nexus-primary"
    run "$home/nexus/bin/nexus"
    expect "'$label': exit $RC" [ "$RC" -eq 1 ]
    expect "'$label': no harness started" [ ! -f "$RECORD" ]
    expect "'$label': names the file" has "$OUT" "config/nexus-primary"
  done
  rm -f "$home/config/nexus-primary"
  mkdir "$home/config/nexus-primary"
  run "$home/nexus/bin/nexus"
  expect "folder in place of the file: exit $RC" [ "$RC" -eq 1 ]
  expect "folder in place of the file: no harness started" [ ! -f "$RECORD" ]
  finish "an unusable config/nexus-primary stops the launch instead of falling back to claude"
}

# The arguments the stub received, each in brackets.
received() { sed -n 's/^arg=\(.*\)$/[\1]/p' "$RECORD" 2>/dev/null | tr -d '\n'; }

test_stored_arguments_are_passed_on() {
  local home harness line want
  home=$(make_home h15)
  while IFS='|' read -r harness line want; do
    printf '%s\n' "$harness" > "$home/config/nexus-primary"
    printf '%s\n' "$line" > "$home/config/nexus-primary-args"
    run "$home/nexus/bin/nexus"
    expect "$harness: exit $RC" [ "$RC" -eq 0 ]
    expect "$harness: it is the harness started" has "$(recorded)" "name=$harness"
    expect "$harness: started in the home" has "$(recorded)" "cwd=$home"
    expect "$harness: received $(received)" [ "$(received)" = "$want" ]
    run "$home/nexus/bin/nexus" start 'two words'
    expect "$harness: a typed word comes after them, received $(received)" [ "$(received)" = "${want}[two words]" ]
  done <<'CASES'
claude|--model some-model[1m]|[--model][some-model[1m]]
pi|  --model some-provider/some-model:high   --thinking high |[--model][some-provider/some-model:high][--thinking][high]
grok|--trust|[--trust]
CASES
  rm -f "$home/config/nexus-primary"
  printf '%s' '--effort=low' > "$home/config/nexus-primary-args"
  run "$home/nexus/bin/nexus"
  expect "no nexus-primary: claude gets them" has "$(recorded)" "name=claude"
  expect "a line without its newline, received $(received)" [ "$(received)" = '[--effort=low]' ]
  finish "the line in config/nexus-primary-args is split at its blanks and passed to the harness before what is typed"
}

test_typed_arguments_win() {
  local home typed want
  home=$(make_home h16)
  printf 'grok\n' > "$home/config/nexus-primary"
  printf '%s\n' '--model stored --trust --effort=low' > "$home/config/nexus-primary-args"
  while IFS='|' read -r typed want; do
    # shellcheck disable=SC2086 # The typed words are split on purpose.
    run "$home/nexus/bin/nexus" start $typed
    expect "'$typed': received $(received)" [ "$(received)" = "$want" ]
  done <<'CASES'
--model typed|[--trust][--effort=low][--model][typed]
--model=typed|[--trust][--effort=low][--model=typed]
--effort high --trust|[--model][stored][--effort][high][--trust]
--resume|[--model][stored][--trust][--effort=low][--resume]
--models|[--model][stored][--trust][--effort=low][--models]
-- --model|[--model][stored][--trust][--effort=low][--][--model]
CASES
  finish "an option typed on the command line replaces the stored one with its value, and every other stored one stays"
}

test_unusable_arguments_file_refuses() {
  local home content label ran=$TMP_ROOT/ran
  home=$(make_home h17)
  # shellcheck disable=SC2016 # The files hold what a shell would expand.
  for content in '--prompt "two words"' "--prompt 'x'" '--dir a\ b' '--model $MODEL' '--model $(touch '"$ran)" \
    '--model `touch '"$ran\`" "--trust; touch $ran" "--trust && touch $ran" "--log > $ran" '--files *' '--dir ~/x' \
    '--trust --' '-- --trust' $'--trust\n--resume' $'--trust\r' '--model modèle' '' '   '; do
    label=${content//$'\n'/\\n}
    printf '%s\n' "$content" > "$home/config/nexus-primary-args"
    run "$home/nexus/bin/nexus" start --model typed
    expect "'$label': exit $RC" [ "$RC" -eq 1 ]
    expect "'$label': no harness started" [ ! -f "$RECORD" ]
    expect "'$label': one line" [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" -eq 1 ]
    expect "'$label': names the file" has "$OUT" "$home/config/nexus-primary-args must hold exactly one line"
    expect "'$label': nothing in it ran" [ ! -e "$ran" ]
  done
  rm -f "$home/config/nexus-primary-args"
  ln -s "$TMP_ROOT/nowhere" "$home/config/nexus-primary-args"
  run "$home/nexus/bin/nexus"
  expect "a link to nothing: exit $RC" [ "$RC" -eq 1 ]
  expect "a link to nothing: no harness started" [ ! -f "$RECORD" ]
  finish "an arguments line that cannot be split safely stops the launch in one line, and no shell ever runs any of it"
}

test_missing_harness_exits_127() {
  local home
  home=$(make_home h6)
  printf 'nosuchharness\n' > "$home/config/nexus-primary"
  run "$home/nexus/bin/nexus"
  expect "exit $RC" [ "$RC" -eq 127 ]
  expect "names the harness" has "$OUT" "nosuchharness"
  finish "a primary harness that is not on the PATH exits 127 with its name"
}

# Upstream tells a session of the signed Pi wrapper from one of plain Pi by
# FM_PI_HARNESS alone, and config/nexus-primary holds a command name and
# nothing else. Started without the variable, such a session would be
# supervised as plain Pi, so the launcher refuses the name until the caller
# sets it.
test_signed_pi_needs_its_marker() {
  local home
  home=$(make_home h14)
  printf 'pi-signed\n' > "$home/config/nexus-primary"
  run "$home/nexus/bin/nexus" start one
  expect "no marker: exit $RC" [ "$RC" -eq 1 ]
  expect "no marker: one line" [ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" -eq 1 ]
  expect "no marker: names the file" has "$OUT" "$home/config/nexus-primary names pi-signed"
  expect "no marker: says why" has "$OUT" "takes the session for plain pi"
  expect "no marker: says what to do" has "$OUT" "start it as 'FM_PI_HARNESS=pi-signed nexus', or name pi in that file"
  expect "no marker: nothing started" [ ! -f "$RECORD" ]
  run FM_PI_HARNESS=pi "$home/nexus/bin/nexus" start one
  expect "another value: exit $RC" [ "$RC" -eq 1 ]
  expect "another value: nothing started" [ ! -f "$RECORD" ]
  run FM_PI_HARNESS=pi-signed "$home/nexus/bin/nexus" start one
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
  run FM_HOME="$TMP_ROOT/other-home" "$home/nexus/bin/nexus"
  expect "another home: exit $RC" [ "$RC" -eq 1 ]
  expect "another home: no harness started" [ ! -f "$RECORD" ]
  expect "another home: names FM_HOME" has "$OUT" "FM_HOME"
  run FM_HOME="$TMP_ROOT/h7-alias" "$home/nexus/bin/nexus"
  expect "same home by another path: exit $RC" [ "$RC" -eq 0 ]
  expect "same home by another path: started" has "$(recorded)" "cwd=$home"
  finish "start refuses an FM_HOME naming another home and accepts one naming its own"
}

test_subcommands_dispatch_by_file_name() {
  local home
  home=$(make_home h8)
  cat > "$home/nexus/bin/nexus-hello.sh" <<'SH'
#!/bin/sh
# nexus-hello.sh - says hello for the test.
for arg in "$@"; do printf 'arg=%s\n' "$arg"; done > "$NEXUS_TEST_RECORD"
SH
  chmod +x "$home/nexus/bin/nexus-hello.sh"
  run "$home/nexus/bin/nexus" hello a 'b c'
  expect "hello: exit $RC" [ "$RC" -eq 0 ]
  expect "hello: first argument" has "$(recorded)" "arg=a"
  expect "hello: argument with a space" has "$(recorded)" "arg=b c"
  run "$home/nexus/bin/nexus" nope
  expect "unknown: exit $RC" [ "$RC" -eq 2 ]
  expect "unknown: says so" has "$OUT" "unknown command 'nope'"
  run "$home/nexus/bin/nexus" ../nexus
  expect "path as name: exit $RC" [ "$RC" -eq 2 ]
  run "$home/nexus/bin/nexus" --resume
  expect "option first: exit $RC" [ "$RC" -eq 2 ]
  expect "nothing started by a refused word" [ ! -f "$RECORD" ]
  finish "nexus <name> runs nexus-<name>.sh with its arguments; unknown names, paths and options exit 2"
}

test_help_lists_what_exists() {
  local home out
  home=$(make_home h9)
  printf '#!/bin/sh\n# nexus-hello.sh - says hello for the test.\n' > "$home/nexus/bin/nexus-hello.sh"
  chmod +x "$home/nexus/bin/nexus-hello.sh"
  run "$home/nexus/bin/nexus" --help
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "lists start" has "$OUT" "start"
  expect "lists hello with its summary" has "$OUT" "hello says hello for the test"
  expect "nothing started" [ ! -f "$RECORD" ]
  out=$("$LAUNCHER" --help 2>&1)
  expect "the repository's launcher lists doctor" has "$out" "doctor"
  finish "--help lists start and every nexus-<name>.sh present, with its summary"
}

# The column each command line's summary starts in, one per line.
summary_columns() {  # <help text>
  printf '%s\n' "$1" | sed -n '/^commands:$/,/^$/p' | sed -n 's/^\(  [a-z0-9-]* *\)[^ ].*/\1/p' |
    while IFS= read -r lead; do printf '%s\n' "${#lead}"; done | sort -u
}

test_help_column_fits_the_longest_name() {
  local home columns
  home=$(make_home h11)
  printf '#!/bin/sh\n# nexus-a.sh - the shortest name.\n' > "$home/nexus/bin/nexus-a.sh"
  printf '#!/bin/sh\n# nexus-a-much-longer-name.sh - the longest name.\n' \
    > "$home/nexus/bin/nexus-a-much-longer-name.sh"
  chmod +x "$home/nexus/bin/nexus-a.sh" "$home/nexus/bin/nexus-a-much-longer-name.sh"
  run "$home/nexus/bin/nexus" --help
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
  for lib in nexus-hello-lib.sh nexus-lib.sh; do
    cat > "$home/nexus/bin/$lib" <<'SH'
#!/bin/sh
# nexus-hello-lib.sh - a library other scripts source, for the test.
printf 'ran\n' > "$NEXUS_TEST_RECORD"
SH
    chmod +x "$home/nexus/bin/$lib"
  done
  run "$home/nexus/bin/nexus" --help
  expect "help: exit $RC" [ "$RC" -eq 0 ]
  expect "help does not list hello-lib" lacks "$OUT" "hello-lib"
  expect "help does not list the library's summary" lacks "$OUT" "a library other scripts source"
  expect "help does not list lib" lacks "$OUT" "  lib "
  run "$home/nexus/bin/nexus" hello-lib
  expect "hello-lib: exit $RC" [ "$RC" -eq 2 ]
  expect "hello-lib: unknown command" has "$OUT" "unknown command 'hello-lib'"
  expect "hello-lib: not run" [ ! -f "$RECORD" ]
  run "$home/nexus/bin/nexus" lib
  expect "lib: exit $RC" [ "$RC" -eq 2 ]
  expect "lib: not run" [ ! -f "$RECORD" ]
  expect "the repository's launcher lists no library" lacks "$("$LAUNCHER" --help 2>&1)" "-lib"
  finish "a nexus-<name>-lib.sh library is neither listed nor run as a command"
}

# Upstream ships a worker runtime named cortex, and its runtime detector,
# bin/fm-harness.sh, recognizes that runtime by a process named exactly cortex.
# A link to the launcher can carry that name too, so the launcher must replace
# itself with what it starts, and no process of that name stays above the
# primary harness. The launcher is reached through such a link here. A stub
# records its own process id and what the real detector reports from a child of
# it. The control case first shows that the detector, on this machine, does name
# a parent process called cortex, so the check below it cannot pass by seeing
# nothing.
DETECTOR=$ROOT/bin/fm-harness.sh

launch_and_record() {  # <PATH> <word>...: run the words in the background through PATH; sets PID
  rm -f "$RECORD"
  (cd "$ELSEWHERE" && with_env PATH="$1" NEXUS_TEST_RECORD="$RECORD" NEXUS_TEST_BASH="$BASH" \
    NEXUS_TEST_DETECTOR="$DETECTOR" "${@:2}") > /dev/null 2>&1 &
  PID=$!
  wait "$PID"
}

test_no_process_named_cortex_stays_above_the_harness() {
  local home linkbin ctl baseline verdict
  home=$(make_home h12)
  cat > "$STUBS/stubprimary" <<'SH'
#!/bin/sh
printf 'pid=%s\n' "$$" > "$NEXUS_TEST_RECORD"
printf 'verdict=%s\n' "$("$NEXUS_TEST_BASH" "$NEXUS_TEST_DETECTOR" ancestry 2>/dev/null)" >> "$NEXUS_TEST_RECORD"
SH
  chmod +x "$STUBS/stubprimary"
  cp "$STUBS/stubprimary" "$home/nexus/bin/nexus-probe.sh"
  printf 'stubprimary\n' > "$home/config/nexus-primary"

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
  ln -s "$home/nexus/bin/nexus" "$linkbin/cortex"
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
  ln -s "$home/nexus/bin/nexus" "$linkbin/cortex"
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
test_stored_arguments_are_passed_on
test_typed_arguments_win
test_unusable_arguments_file_refuses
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
