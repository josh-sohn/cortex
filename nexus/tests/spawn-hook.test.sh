#!/usr/bin/env bash
# Tests for integration point IP1: the one line in bin/fm-spawn.sh and the
# script it runs, nexus/bin/nexus-spawn-hook.sh.
#
# What these pin: a ship worker's first launch gets exactly one quality
# section, at the level its task text declares in a reasoned `Quality:` line,
# and that section reaches the launch file the worker reads; a task text
# without such a line stops the launch before anything is written, and
# nothing else the task text holds is read or recorded; every file the
# section sends the worker to, at every level and after a raise, is a copy
# inside the task's data folder; a relaunch, a scout and a secondmate launch
# are never touched and never read a quality setting; a
# malformed setting and the strict refusal stop the launch before anything is
# started; a worker, first launched or relaunched, ship or scout, starts on a
# tool or model provider other than Claude Code only where the home's list of
# allowed tools lets its project go there; and a home with no private layer, a home whose mode is off, and a
# copy of this code without the Nexus file all launch exactly as the launch
# script does without its Nexus line, line or no line.
#
# Every launch runs the real bin/fm-spawn.sh through upstream's spawn-world
# fixtures (tests/fixtures.sh): a fake terminal, a fake worktree pool, a
# throwaway user home and a lab home from bin/fm-lab-home.sh. No harness, no
# model, no network and no real home is touched. The private layer is always a
# temporary folder handed over through NEXUS_PRIVATE_DIR or
# NEXUS_PRIVATE_POINTER, so no test home ever holds config/nexus-private.
#
# What the hook does with the quality section does not depend on the harness it
# is told of, so every case about it that launches a worker runs three times: with the launch script's codex, claude
# and pi command templates in turn, named by the home's config/crew-harness,
# each time from an empty work folder. A template only builds the command the
# fake terminal is handed. The pi template looks for its executable first, so
# the stub folder holds a stand-in named pi that does nothing. The cases that
# run the hook on its own launch nothing and run once.
#
# A launch leaves two folders under the fixed path /tmp/fm-<task-id>, so every
# task id carries this run's process id and the exit trap removes them.
#
# Run from the repository root: bash nexus/tests/spawn-hook.test.sh
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/fixtures.sh"
# shellcheck source=bin/fm-brief-heading-lib.sh
. "$ROOT/bin/fm-brief-heading-lib.sh"

HOOK="$ROOT/nexus/bin/nexus-spawn-hook.sh"
QUALITY="$ROOT/nexus/bin/nexus-quality.sh"
IP_MARKER='nexus:IP1'
TMP_ROOT=$(fm_test_tmproot nexus-spawn-hook)
ID_PREFIX="nxh$$"

# Nothing from the caller's environment may point a run at a real private
# layer or other quality texts; each case sets what it needs.
unset NEXUS_PRIVATE_DIR NEXUS_PRIVATE_POINTER NEXUS_QUALITY_DIR

# Fixture commits get one fixed identity and date, so two builds of the same
# case are the same bytes.
fm_git_identity fmtest fmtest@example.invalid
export GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z'

remove_task_tmp() {  # <task-id>
  local d
  for d in "/tmp/fm-$1" "/tmp/fm-$1+"*; do
    [ -e "$d" ] || continue
    fm_test_remove_tree "$d"
  done
}

spawn_hook_cleanup() {
  local d
  for d in "/tmp/fm-$ID_PREFIX-"*; do
    [ -e "$d" ] || continue
    fm_test_remove_tree "$d"
  done
  fm_test_cleanup
}
trap spawn_hook_cleanup EXIT

# The command templates the launching cases run with, the one in use, and
# what a case line says about it.
TEMPLATES='codex claude pi'
TEMPLATE=codex
CASE_NOTE=''
pass() { printf 'ok - %s%s\n' "$1" "$CASE_NOTE"; }

HIGH_TASK='Fix the migration that drops the orders table.'
STANDARD_TASK='Fix the crash when the list is empty.'
LOW_TASK='Fix a typo in the README.'
# Under the auto and strict modes a launch takes its level from one reasoned
# line of the task text. A case that launches under one of them hands a line
# to make_case or unit_case; the cases that prove a launch is left alone hand
# none, so they also prove that such a launch needs none.
HIGH_LINE='Quality: high - it rewrites rows that cannot be rebuilt'
STANDARD_LINE='Quality: standard - one screen and its own helper'
LOW_LINE='Quality: low - wording only'
# What the stop for a missing line says each level is for.
LEVEL_HELP='low: typographical changes, documentation, formatting, nonfunctional cleanup; standard: localized bug fixes, ordinary feature development, isolated business logic, routine refactoring, local UI behavior; high: authentication, authorization, financial calculations, payments, data migrations, schema changes, concurrency, distributed processing, retry behavior, idempotency, cache invalidation, public API contracts, shared infrastructure, production deployment, potential data loss. When unsure between two, take the higher.'

# --- fixtures --------------------------------------------------------------

# make_case <name> <id> <local-only|direct-PR|no-mistakes|scout> <task text>
# [<line>] builds, at a path that depends only on <name>, a lab home whose
# registry holds the project, a project with one pooled worktree, a fake
# terminal, and a scaffolded and filled brief. <task text> fills the owner's
# part of the task text; <line>, when given, follows the supervising session's
# own instructions in the other part. Building the same case again replaces it.
# Sets CASE_DIR, HOME_DIR, PROJECT_DIR, POOL_DIR, FAKEBIN_DIR, TASK_DIR,
# BRIEF_FILE, LAUNCH_FILE and RECORD.
make_case() {
  local name=$1 id=$2 mode=$3 text=$4 line=${5:-} content registry spec
  CASE_DIR="$TMP_ROOT/$name"
  fm_test_remove_tree "$CASE_DIR"
  remove_task_tmp "$id"
  HOME_DIR="$CASE_DIR/home"
  PROJECT_DIR="$CASE_DIR/project"
  POOL_DIR="$CASE_DIR/pool"
  FAKEBIN_DIR=$(make_spawn_fakebin "$CASE_DIR/fake" no-mistakes gh gh-axi pi)
  fm_test_fake_sleep_noop "$FAKEBIN_DIR"
  "$ROOT/bin/fm-lab-home.sh" create "$HOME_DIR" >/dev/null || fail "$name: the lab home was not created"
  printf '%s\n' "$TEMPLATE" > "$HOME_DIR/config/crew-harness"
  registry=$mode
  [ "$mode" != scout ] || registry=no-mistakes
  printf -- '- project [%s] - fixture (added 2026-01-01)\n' "$registry" > "$HOME_DIR/data/projects.md"
  touch "$HOME_DIR/state/.last-watcher-beat"
  git init --quiet -b main "$PROJECT_DIR"
  printf 'base\n' > "$PROJECT_DIR/README.md"
  git -C "$PROJECT_DIR" add README.md
  git -C "$PROJECT_DIR" commit -qm initial
  git -C "$PROJECT_DIR" worktree add --quiet --detach "$POOL_DIR" "$(git -C "$PROJECT_DIR" rev-parse HEAD)"
  if [ "$mode" = scout ]; then
    FM_HOME="$HOME_DIR" "$ROOT/bin/fm-brief.sh" "$id" project --scout >/dev/null \
      || fail "$name: the scout brief was not scaffolded"
  else
    FM_HOME="$HOME_DIR" "$ROOT/bin/fm-brief.sh" "$id" project --mode "$mode" >/dev/null \
      || fail "$name: the $mode brief was not scaffolded"
  fi
  TASK_DIR="$HOME_DIR/data/$id"
  BRIEF_FILE="$TASK_DIR/brief.md"
  LAUNCH_FILE="$TASK_DIR/launch-brief.md"
  RECORD="$TASK_DIR/quality.record"
  content=$(cat "$BRIEF_FILE")
  content=${content//'{TASK}'/$text}
  spec='Exercise the launch path.'
  [ -z "$line" ] || spec="$spec"$'\n'"$line"
  content=${content//'{FIRSTMATE_SPEC}'/$spec}
  printf '%s\n' "$content" > "$BRIEF_FILE"
  cp "$BRIEF_FILE" "$CASE_DIR/brief.scaffolded"
}

# make_private <dir> <quality.conf line>...: a private layer folder.
make_private() {
  local dir=$1
  shift
  mkdir -p "$dir"
  printf '%s\n' "$@" > "$dir/quality.conf"
}

# launch <code-root> <private> <fm-spawn args...>: runs <code-root>'s launch
# script through upstream's fixture and sets OUT and STATUS. <private> is `-`
# for no private layer, `pointer:<file>` for a pointer file, or the folder.
launch() {
  local code=$1 private=$2 dir='' pointer=''
  shift 2
  case $private in
    -) ;;
    pointer:*) pointer=${private#pointer:} ;;
    *) dir=$private ;;
  esac
  OUT=$(ROOT="$code" NEXUS_PRIVATE_DIR="$dir" NEXUS_PRIVATE_POINTER="$pointer" \
    fm_test_run_spawn "$HOME_DIR" "$POOL_DIR" "$FAKEBIN_DIR" "$@")
  STATUS=$?
  # A launch that started a worker says which template it used.
  case $OUT in
    *"spawned $1 harness="*)
      assert_contains "$OUT" "spawned $1 harness=$TEMPLATE kind=" \
        "the launch of $1 should have used the $TEMPLATE template"$'\n'"$OUT" ;;
  esac
}

# The number of quality section headings in a file.
quality_headings() {  # <file>
  local n
  n=$(grep -c -E '^# Quality: (low|standard|high)$' "$1") || true
  printf '%s\n' "${n:-0}"
}

# expected_brief <code-root> <level> <out-file>: the scaffolded brief with the
# level's section appended by the quality script itself, told to put the
# reference copies where the hook puts them. That writes the same copies
# again, so what the launch left is set aside first and compared afterwards.
expected_brief() {
  local launched="$CASE_DIR/references.launched"
  fm_test_remove_tree "$launched"
  [ -d "$TASK_DIR/quality" ] || fail "the launch left no reference copies in the task data folder"
  cp -R "$TASK_DIR/quality" "$launched"
  cp "$CASE_DIR/brief.scaffolded" "$3"
  "$BASH" "$1/nexus/bin/nexus-quality.sh" render "$3" "$2" --task-data "$TASK_DIR" \
    --references "$TASK_DIR/quality" >/dev/null \
    || fail "the quality script could not render level $2 for the comparison"
  diff -r "$launched" "$TASK_DIR/quality" >/dev/null \
    || fail "the reference copies the launch left are not the quality script's for level $2"
}

# The facts a quality record holds, in order. A record with another line
# would be keeping something the launch did not decide by.
RECORD_KEYS='level mode min source declared reason delivery home project'
record_keys() {  # <record>
  sed 's/=.*//' "$1" | tr '\n' ' ' | sed 's/ $//'
}

# placed <text>: the text with the path of this run's temporary folder
# written as <tmp> and the repository's written as <root>. A check that a word
# is not in a launch's output, or that a copy holds no unfilled placeholder,
# reads this text: both name paths under those two folders, and a word in the
# name of a folder the run was given is not a word of the hook's.
placed() {
  local text=$1
  text=${text//"$TMP_ROOT"/<tmp>}
  text=${text//"$ROOT"/<root>}
  printf '%s\n' "$text"
}

# Asserts that a refused launch started nothing and changed nothing.
assert_nothing_started() {  # <id> <label>
  local id=$1 label=$2
  assert_not_contains "$(placed "$OUT")" "spawned $id" "$label: the launch reported a worker"
  assert_absent "$HOME_DIR/state/$id.meta" "$label: a task record was published"
  assert_absent "$LAUNCH_FILE" "$label: a launch file was rendered"
  assert_absent "$RECORD" "$label: a quality record was written"
  assert_absent "$TASK_DIR/quality" "$label: reference copies were written"
  assert_absent "$FAKEBIN_DIR/.spawn-window" "$label: a terminal window was created"
  assert_absent "/tmp/fm-$id" "$label: a task temp folder was created"
  cmp -s "$CASE_DIR/brief.scaffolded" "$BRIEF_FILE" || fail "$label: the instruction file was changed"
}

# --- a copy of this code, to launch with the Nexus file removed --------------

CODE="$TMP_ROOT/code"
mkdir -p "$CODE"
cp -R "$ROOT/bin" "$ROOT/nexus" "$ROOT/.agents" "$ROOT/docs" "$CODE/" || fail "the code copy was not made"
cp "$ROOT/AGENTS.md" "$CODE/AGENTS.md"
# A publishing launch asks whether the project shares the code root's history,
# so the copy needs a history of its own.
git -C "$CODE" init --quiet -b main
git -C "$CODE" add -A .
git -C "$CODE" commit -qm 'code copy'
grep -v -F -e "$IP_MARKER" "$ROOT/bin/fm-spawn.sh" > "$TMP_ROOT/fm-spawn.upstream"
[ "$(($(wc -l < "$ROOT/bin/fm-spawn.sh") - $(wc -l < "$TMP_ROOT/fm-spawn.upstream")))" -eq 1 ] \
  || fail "bin/fm-spawn.sh should hold exactly one line marked $IP_MARKER"
chmod +x "$TMP_ROOT/fm-spawn.upstream"

# code_variant <hooked|absent|upstream>: the copy as this tree is, the copy
# without the Nexus file, or that plus the launch script without its line.
code_variant() {
  rm -f "$CODE/nexus/bin/nexus-spawn-hook.sh" "$CODE/bin/fm-spawn.sh"
  case $1 in
    hooked)
      cp -p "$HOOK" "$CODE/nexus/bin/nexus-spawn-hook.sh"
      cp -p "$ROOT/bin/fm-spawn.sh" "$CODE/bin/fm-spawn.sh" ;;
    absent) cp -p "$ROOT/bin/fm-spawn.sh" "$CODE/bin/fm-spawn.sh" ;;
    upstream) cp -p "$TMP_ROOT/fm-spawn.upstream" "$CODE/bin/fm-spawn.sh" ;;
    *) fail "code_variant: unknown variant $1" ;;
  esac
}

# snapshot <dir>: what the last launch left, for a byte comparison.
snapshot() {
  mkdir -p "$1"
  printf '%s\n' "$STATUS" > "$1/status"
  printf '%s\n' "$OUT" > "$1/output"
  cp "$BRIEF_FILE" "$1/brief.md"
  [ ! -e "$LAUNCH_FILE" ] || cp "$LAUNCH_FILE" "$1/launch-brief.md"
  [ ! -e "$RECORD" ] || cp "$RECORD" "$1/quality.record"
  ls "$TASK_DIR" > "$1/task-data-listing"
}

# same_snapshot <dir-a> <dir-b> <label>
same_snapshot() {
  local f
  for f in status output brief.md launch-brief.md task-data-listing; do
    cmp -s "$1/$f" "$2/$f" || fail "$3: $f differs"$'\n'"$(diff "$1/$f" "$2/$f" | sed -n '1,12p')"
  done
}

# compare_variants <name> <id> <mode> <task> <private> <variant-a> <variant-b>
# <fm-spawn flags...>: builds the same case twice, launches it from each
# variant of the copy, and requires both to leave the same bytes.
compare_variants() {
  local name=$1 id=$2 mode=$3 text=$4 private=$5 a=$6 b=$7 v
  shift 7
  for v in "$a" "$b"; do
    make_case "$name" "$id" "$mode" "$text"
    code_variant "$v"
    launch "$CODE" "$private" "$id" "$PROJECT_DIR" "$@"
    expect_code 0 "$STATUS" "$name ($v): the launch should succeed"$'\n'"$OUT"
    snapshot "$TMP_ROOT/snap/$name/$v"
  done
  same_snapshot "$TMP_ROOT/snap/$name/$a" "$TMP_ROOT/snap/$name/$b" "$name: $a against $b"
}

# --- with nothing configured, the launch is the launch script's own --------

test_no_private_layer_is_byte_identical() {
  local id="$ID_PREFIX-nolayer"
  compare_variants nolayer "$id" local-only "$HIGH_TASK" - hooked absent --mode local-only --yolo off
  cmp -s "$CASE_DIR/brief.scaffolded" "$TMP_ROOT/snap/nolayer/hooked/brief.md" \
    || fail "with no private layer the instruction file was changed"
  assert_absent "$TMP_ROOT/snap/nolayer/hooked/quality.record" "with no private layer a record was written"
  assert_no_grep quality "$TMP_ROOT/snap/nolayer/hooked/task-data-listing" "with no private layer something was copied into the task data folder"
  assert_equals 0 "$(quality_headings "$TMP_ROOT/snap/nolayer/hooked/launch-brief.md")" \
    "with no private layer the launch file holds a quality section"
  pass "no private layer: the instruction file, the launch file and the output are byte-identical to a launch without the Nexus file"
}

test_mode_off_is_byte_identical() {
  local id="$ID_PREFIX-off" p="$TMP_ROOT/private-off" v
  # A project line that turns the layer off wins over the default.
  make_private "$p" 'default strict min=high' 'project project off'
  for v in hooked absent; do
    make_case off "$id" local-only "$HIGH_TASK"
    code_variant "$v"
    if [ "$v" = hooked ]; then
      launch "$CODE" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
    else
      launch "$CODE" - "$id" "$PROJECT_DIR" --mode local-only --yolo off
    fi
    expect_code 0 "$STATUS" "mode off ($v): the launch should succeed"$'\n'"$OUT"
    snapshot "$TMP_ROOT/snap/off/$v"
  done
  same_snapshot "$TMP_ROOT/snap/off/hooked" "$TMP_ROOT/snap/off/absent" "mode off against no Nexus file"
  cmp -s "$CASE_DIR/brief.scaffolded" "$TMP_ROOT/snap/off/hooked/brief.md" \
    || fail "under mode off the instruction file was changed"
  assert_absent "$TMP_ROOT/snap/off/hooked/quality.record" "under mode off a record was written"
  assert_no_grep quality "$TMP_ROOT/snap/off/hooked/task-data-listing" "under mode off something was copied into the task data folder"
  pass "mode off: the instruction file, the launch file and the output are byte-identical to a launch without the Nexus file"
}

test_nexus_file_absent_behaves_as_upstream() {
  local id p="$TMP_ROOT/private-absent"
  # A setting that would refuse this launch, and one that would stop any
  # launch that reads it: without the Nexus file neither is ever read.
  make_private "$p" 'default strict'
  id="$ID_PREFIX-absent-ship"
  compare_variants absent-ship "$id" local-only "$HIGH_TASK" "$p" absent upstream --mode local-only --yolo off
  cmp -s "$CASE_DIR/brief.scaffolded" "$BRIEF_FILE" || fail "without the Nexus file the instruction file was changed"
  assert_absent "$RECORD" "without the Nexus file a record was written"
  id="$ID_PREFIX-absent-pipeline"
  compare_variants absent-pipeline "$id" no-mistakes "$HIGH_TASK" "$p" absent upstream --mode no-mistakes --yolo off
  make_private "$p" 'default sometimes'
  id="$ID_PREFIX-absent-scout"
  compare_variants absent-scout "$id" scout "$HIGH_TASK" "$p" absent upstream --scout
  pass "Nexus file absent: ship and scout launches leave the same bytes and output as the launch script without its Nexus line"
}

# --- the automatic mode ----------------------------------------------------

test_auto_adds_one_section_at_the_declared_level() {
  local p="$TMP_ROOT/private-auto" text line level reason id n
  make_private "$p" 'default auto'
  # Each task's words describe work of another level than its line declares,
  # so a launch that followed the words would be caught at every level.
  for n in 1 2 3; do
    case $n in
      1) level=low text=$HIGH_TASK line=$LOW_LINE ;;
      2) level=standard text=$LOW_TASK line=$STANDARD_LINE ;;
      *) level=high text=$STANDARD_TASK line=$HIGH_LINE ;;
    esac
    reason=${line#"Quality: $level - "}
    id="$ID_PREFIX-auto$n"
    make_case "auto$n" "$id" no-mistakes "$text" "$line"
    launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode no-mistakes --yolo off
    expect_code 0 "$STATUS" "auto ($line): the launch should succeed"$'\n'"$OUT"
    expected_brief "$ROOT" "$level" "$CASE_DIR/brief.expected"
    cmp -s "$CASE_DIR/brief.expected" "$BRIEF_FILE" \
      || fail "auto ($line): the instruction file is not the brief plus the quality script's $level section"
    assert_equals 1 "$(quality_headings "$BRIEF_FILE")" "auto ($line): quality sections in the instruction file"
    assert_equals 1 "$(quality_headings "$LAUNCH_FILE")" "auto ($line): quality sections in the launch file"
    assert_grep "# Quality: $level" "$LAUNCH_FILE" "auto ($line): the launch file lacks the $level section"
    assert_no_grep "$ROOT/nexus/quality" "$LAUNCH_FILE" \
      "auto ($line): the launch file names the code root's quality folder, which a worker's file tools are not granted"
    assert_contains "$OUT" "quality level $level added to the instructions of $id (mode auto from default): its task text declares $level - $reason" \
      "auto ($line): the launch did not say which level it chose and why"
    assert_equals "level=$level" "$(sed -n '1p' "$RECORD")" "auto ($line): the record's level"
    assert_equals "declared=$level" "$(grep '^declared=' "$RECORD")" "auto ($line): the record's declared level"
    assert_equals "reason=$reason" "$(grep '^reason=' "$RECORD")" "auto ($line): the record's reason"
    assert_equals "$RECORD_KEYS" "$(record_keys "$RECORD")" \
      "auto ($line): the record should hold its nine facts and nothing about the words of the task text"
    assert_grep 'delivery=no-mistakes' "$RECORD" "auto ($line): the record lacks the delivery mode"
    assert_grep 'home=main' "$RECORD" "auto ($line): the record lacks the home id"
    assert_not_contains "$(placed "$OUT")" 'notice: nexus-spawn-hook' "auto ($line): a pipeline launch was warned about"
  done
  pass "auto: the section is present once, in the instruction file and the launch file, at the level the task text's line declares (low, standard and high), whatever its words imply"
}

test_the_declared_level_alone_decides() {
  local p="$TMP_ROOT/private-path" id="$ID_PREFIX-path" text line
  text='Rename the helper in services/ledger/format.ts.'
  line='Quality: standard - a rename, and its callers are in one file'
  make_private "$p" 'default auto'
  # The private rules list the folder as a high path rule, and the task text
  # names a file under it. A rule is matched against a diff, never against a
  # task text, so the launch is at the level the line declares.
  printf '%s\n' 'high path ledger-service (^|/)services/ledger/' > "$p/quality-rules"
  make_case path "$id" local-only "$text" "$line"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "a task declared standard should launch"$'\n'"$OUT"
  expected_brief "$ROOT" standard "$CASE_DIR/brief.expected"
  cmp -s "$CASE_DIR/brief.expected" "$BRIEF_FILE" \
    || fail "the task that names a listed high path and declares standard did not get the standard text"
  assert_equals 1 "$(quality_headings "$LAUNCH_FILE")" "quality sections in the launch file"
  assert_grep '# Quality: standard' "$LAUNCH_FILE" "the launch file lacks the standard section"
  assert_equals 'level=standard' "$(sed -n '1p' "$RECORD")" "the record's level"
  assert_grep 'declared=standard' "$RECORD" "the record should keep the declared level"
  assert_equals "$RECORD_KEYS" "$(record_keys "$RECORD")" "the record should hold nothing about the path the task text names"
  assert_contains "$OUT" "quality level standard added to the instructions of $id (mode auto from default): its task text declares standard - a rename, and its callers are in one file" \
    "the launch did not give the declaration as its reason"
  assert_not_contains "$(placed "$OUT")" 'notice: nexus-spawn-hook' "a task declared standard was warned about as high risk"

  # A task declared high whose words say nothing risky is the one auto warns
  # about outside the pipeline.
  make_case path "$id" local-only "$STANDARD_TASK" "$HIGH_LINE"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "a high-risk task under auto still launches"$'\n'"$OUT"
  assert_grep '# Quality: high' "$LAUNCH_FILE" "the launch file lacks the high section"
  assert_contains "$OUT" "notice: nexus-spawn-hook: $id is high risk and ships in delivery mode local-only" \
    "auto should warn that high-risk work is skipping the pipeline"

  # Under strict a path the default rules call high refuses nothing when the
  # task text names it: the declared level is the one the refusal reads.
  unit_case path-strict 'Bump the runner image in .github/workflows/release.yml.' \
    'Quality: standard - the image tag of a job that publishes nothing'
  make_private "$TMP_ROOT/private-path-strict" 'default strict'
  run_hook_as "$TMP_ROOT/private-path-strict" ship 0 local-only
  expect_code 0 "$STATUS" "strict should launch a task declared standard that names a high-risk path: $ERR"
  assert_equals 'level=standard' "$(sed -n '1p' "$UNIT_DATA/quality.record")" "the record's level under strict"
  assert_equals "$RECORD_KEYS" "$(record_keys "$UNIT_DATA/quality.record")" \
    "the record under strict should hold nothing about the path the task text names"
  pass "the declared level alone decides: a task text that names a path under a high path rule and declares standard gets the standard text, with nothing about the path in its record; the declared level is the one auto warns about and the strict refusal reads"
}

# A stopped launch says the same thing whichever mode asked for the line.
assert_stopped_for_the_line() {  # <id> <label> <what was found> <how to fix it>
  local id=$1 label=$2
  [ "$STATUS" -ne 0 ] || fail "$label: the launch was not stopped"$'\n'"$OUT"
  assert_equals 1 "$(printf '%s\n' "$OUT" | grep -c .)" "$label: the stop should be one line"$'\n'"$OUT"
  assert_contains "$OUT" "takes a ship task's level from one line of its task text, 'Quality: <low|standard|high> - <reason>', and $3. " \
    "$label: the stop should give the format and say what it found"
  assert_contains "$OUT" " $LEVEL_HELP " "$label: the stop should say what each level is for and which to take when unsure"
  assert_contains "$OUT" " $4 and launch again" "$label: the stop should say what to do"
  assert_nothing_started "$id" "$label"
}

test_a_task_text_without_a_reasoned_line_stops_the_launch() {
  local p="$TMP_ROOT/private-line" id="$ID_PREFIX-line" mode line
  for mode in auto strict; do
    make_private "$p" "default $mode"
    make_case line "$id" no-mistakes "$HIGH_TASK"
    launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode no-mistakes --yolo off
    assert_contains "$OUT" "error: nexus-spawn-hook: launch of $id stopped: quality mode $mode (default) takes a ship task's level" \
      "$mode, no line: the stop should name the mode and its source"
    assert_stopped_for_the_line "$id" "$mode, no line" "the # Task section of $BRIEF_FILE has none" \
      'Write the line under its ## Firstmate spec heading'
  done

  # A line that gives no reason is no better, whichever level it names.
  for line in 'Quality: high' 'Quality: low'; do
    make_case line "$id" no-mistakes "$STANDARD_TASK" "$line"
    launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode no-mistakes --yolo off
    assert_stopped_for_the_line "$id" "$line" "the line '$line' in the # Task section of $BRIEF_FILE gives no reason" \
      'Give the line its reason'
  done

  # With its reason the same task launches, at the level the line names.
  make_private "$p" 'default auto'
  make_case line "$id" no-mistakes "$STANDARD_TASK" "$LOW_LINE"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode no-mistakes --yolo off
  expect_code 0 "$STATUS" "a task text with a reasoned line should launch"$'\n'"$OUT"
  assert_grep '# Quality: low' "$LAUNCH_FILE" "the launch file lacks the declared section"
  pass "auto and strict: a task text with no Quality: line, or with one that gives no reason, stops the launch with one line that gives the format, what each level is for and which to take when unsure, and starts nothing"
}

test_generated_sections_are_unchanged() {
  local p="$TMP_ROOT/private-sections" mode id v f base hooked heading added
  make_private "$p" 'default auto'
  for mode in local-only no-mistakes; do
    id="$ID_PREFIX-sec-$mode"
    for v in absent hooked; do
      make_case "sections-$mode" "$id" "$mode" "$HIGH_TASK" "$HIGH_LINE"
      code_variant "$v"
      launch "$CODE" "$p" "$id" "$PROJECT_DIR" --mode "$mode" --yolo off
      expect_code 0 "$STATUS" "sections ($mode, $v): the launch should succeed"$'\n'"$OUT"
      snapshot "$TMP_ROOT/snap/sections-$mode/$v"
    done
    base="$TMP_ROOT/snap/sections-$mode/absent"
    hooked="$TMP_ROOT/snap/sections-$mode/hooked"
    for f in brief.md launch-brief.md; do
      # Every line of the launch without the hook survives, in place and in
      # order: the difference is one block of added lines.
      diff "$base/$f" "$hooked/$f" > "$TMP_ROOT/sections.diff"
      [ "$(grep -c -v '^> ' "$TMP_ROOT/sections.diff")" -eq 1 ] \
        || fail "sections ($mode): $f differs from the launch without the hook by more than one added block"
      sed -n '1p' "$TMP_ROOT/sections.diff" | grep -q -E '^[0-9]+a[0-9]+(,[0-9]+)?$' \
        || fail "sections ($mode): $f has changed or removed lines"
      added=$(sed -n 's/^> //p; s/^>$//p' "$TMP_ROOT/sections.diff" | sed '/./,$!d')
      [ "$(printf '%s\n' "$added" | sed -n '1p')" = '# Quality: high' ] \
        || fail "sections ($mode): the lines added to $f do not start with the quality heading"
      while IFS= read -r heading; do
        [ "$(fm_brief_heading_body "$base/$f" "$heading")" = "$(fm_brief_heading_body "$hooked/$f" "$heading")" ] \
          || fail "sections ($mode): the section '$heading' of $f changed"
      done <<EOF
$(grep -E '^# ' "$base/$f")
EOF
    done
    # The comparison above holds for a section both launches lack, so the
    # launch file must also speak of isolation at all. Its wording and its
    # section belong to upstream's brief generator, so only the word is
    # looked for, standing alone as prose: one inside a path does not count.
    grep -q -i -E '(^|[[:space:]*])isolation([[:space:].,;:*]|$)' "$hooked/launch-brief.md" \
      || fail "sections ($mode): the worktree-isolation assertion is missing from the launch file"
  done
  pass "auto: the worktree-isolation assertion and every other generated section are byte-identical with and without the hook, under local-only and no-mistakes"
}

# --- relaunch, scout, secondmate -------------------------------------------

# A terminal that reports the task's pane as holding no agent, which is what
# a relaunch requires, and is the shared fixture for everything else.
make_relaunch_fakebin() {  # <dir>
  mkdir -p "$1"
  cat > "$1/tmux" <<SH
#!/usr/bin/env bash
case "\$*" in
  *'#{pane_current_command}'*) printf 'zsh\n'; exit 0 ;;
esac
exec "$FAKEBIN_DIR/tmux" "\$@"
SH
  chmod +x "$1/tmux"
}

relaunch() {  # <private> <id>
  local saved=$FAKEBIN_DIR
  make_relaunch_fakebin "$CASE_DIR/relaunch-bin"
  FAKEBIN_DIR="$CASE_DIR/relaunch-bin:$saved"
  launch "$ROOT" "$1" "$2" --relaunch
  FAKEBIN_DIR=$saved
}

test_relaunch_adds_nothing() {
  local p="$TMP_ROOT/private-relaunch" id="$ID_PREFIX-relaunch"
  make_private "$p" 'default auto'
  make_case relaunch "$id" local-only "$STANDARD_TASK" "$STANDARD_LINE"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "the first launch should succeed"$'\n'"$OUT"
  assert_equals 1 "$(quality_headings "$BRIEF_FILE")" "quality sections after the first launch"
  cp "$BRIEF_FILE" "$CASE_DIR/brief.launched"
  cp "$RECORD" "$CASE_DIR/record.launched"
  cp "$LAUNCH_FILE" "$CASE_DIR/launch.launched"
  cp -R "$TASK_DIR/quality" "$CASE_DIR/references.first"
  # A copy the worker has since marked up must come through a relaunch as it is.
  printf 'a note the worker left\n' >> "$TASK_DIR/quality/high.md"
  cp -R "$TASK_DIR/quality" "$CASE_DIR/references.before-relaunch"

  relaunch "$p" "$id"
  expect_code 0 "$STATUS" "the relaunch should succeed"$'\n'"$OUT"
  assert_contains "$OUT" "spawned $id" "the relaunch did not report its worker"
  cmp -s "$CASE_DIR/brief.launched" "$BRIEF_FILE" || fail "the relaunch changed the instruction file"
  cmp -s "$CASE_DIR/launch.launched" "$LAUNCH_FILE" || fail "the relaunch rendered a different launch file"
  assert_equals 1 "$(quality_headings "$LAUNCH_FILE")" "quality sections in the relaunched launch file"
  cmp -s "$CASE_DIR/record.launched" "$RECORD" || fail "the relaunch rewrote the quality record"
  diff -r "$CASE_DIR/references.before-relaunch" "$TASK_DIR/quality" >/dev/null \
    || fail "the relaunch rewrote the reference copies"
  assert_not_contains "$(placed "$OUT")" 'nexus-spawn-hook:' "the relaunch should print nothing from the hook"

  # A relaunch reads no quality setting, so one that would stop a first launch
  # does not reach a task that is under way.
  make_private "$p" 'default sometimes'
  relaunch "$p" "$id"
  expect_code 0 "$STATUS" "a relaunch must not depend on the quality settings"$'\n'"$OUT"
  cmp -s "$CASE_DIR/brief.launched" "$BRIEF_FILE" || fail "the second relaunch changed the instruction file"
  pass "relaunch: the section is not added again, the launch file still holds it once, and no quality setting is read"
}

test_relaunch_of_an_unsectioned_task_adds_nothing() {
  local p="$TMP_ROOT/private-late" id="$ID_PREFIX-late"
  make_case late "$id" local-only "$HIGH_TASK"
  launch "$ROOT" - "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "the first launch should succeed"$'\n'"$OUT"
  # The layer is turned on, strictly, after the task was launched.
  make_private "$p" 'default strict'
  relaunch "$p" "$id"
  expect_code 0 "$STATUS" "the relaunch should succeed"$'\n'"$OUT"
  cmp -s "$CASE_DIR/brief.scaffolded" "$BRIEF_FILE" || fail "the relaunch added a section to a task launched without one"
  assert_absent "$RECORD" "the relaunch wrote a record for a task launched without a section"
  assert_absent "$TASK_DIR/quality" "the relaunch copied reference files for a task launched without a section"
  assert_equals 0 "$(quality_headings "$LAUNCH_FILE")" "quality sections in the relaunched launch file"
  pass "relaunch: a task launched without a section stays without one, and is not refused, when the layer is turned on later"
}

test_scout_is_untouched() {
  local p="$TMP_ROOT/private-scout" id="$ID_PREFIX-scout"
  make_private "$p" 'default strict min=high'
  compare_variants scout "$id" scout "$HIGH_TASK" "$p" hooked absent --scout
  cmp -s "$CASE_DIR/brief.scaffolded" "$BRIEF_FILE" || fail "the scout's instruction file was changed"
  assert_absent "$RECORD" "a record was written for a scout"
  # A scout launch reads no quality setting either.
  make_private "$p" 'default sometimes'
  make_case scout "$id" scout "$HIGH_TASK"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --scout
  expect_code 0 "$STATUS" "a scout launch must not depend on the quality settings"$'\n'"$OUT"
  cmp -s "$CASE_DIR/brief.scaffolded" "$BRIEF_FILE" || fail "the scout's instruction file was changed"
  pass "scout: the instruction file, the launch file and the output are byte-identical to a launch without the Nexus file, and no quality setting is read"
}

test_secondmate_launch_is_untouched() {
  local p="$TMP_ROOT/private-mate" id="$ID_PREFIX-mate" mate charter
  make_private "$p" 'default sometimes'
  make_case mate "$id" local-only "$HIGH_TASK"
  mate="$CASE_DIR/mate-home"
  # A seeded secondmate home: a repository with the contract and bin/, the
  # marker naming its id, and its charter.
  mkdir -p "$mate/bin" "$mate/data" "$mate/state" "$mate/config"
  printf '# Firstmate\n' > "$mate/AGENTS.md"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$mate/bin/fm-guard.sh"
  chmod +x "$mate/bin/fm-guard.sh"
  git -C "$mate" init --quiet -b main
  git -C "$mate" add AGENTS.md bin/fm-guard.sh
  git -C "$mate" commit -qm initial
  printf '%s\n' "$id" > "$mate/.fm-secondmate-home"
  charter="$mate/data/charter.md"
  printf '# Charter\nOwn the migration that drops the orders table.\n' > "$charter"
  cp "$charter" "$CASE_DIR/charter.before"
  POOL_DIR=$mate
  launch "$ROOT" "$p" "$id" "$mate" --secondmate
  expect_code 0 "$STATUS" "a secondmate launch must not depend on the quality settings"$'\n'"$OUT"
  assert_contains "$OUT" "spawned $id" "the secondmate launch did not report its agent"
  cmp -s "$CASE_DIR/charter.before" "$charter" || fail "the secondmate's charter was changed"
  assert_equals '' "$(find "$HOME_DIR" "$mate" -name quality.record)" "a quality record was written for a secondmate"
  assert_not_contains "$(placed "$OUT")" 'nexus-spawn-hook:' "the secondmate launch should print nothing from the hook"
  pass "secondmate: the launch reads no quality setting, and the charter stays as it was"
}

# The hook run on its own, as the launch script runs it. <private> is `-` for
# no private layer, or the folder. Sets OUT, ERR and STATUS.
run_hook() {  # <private> <hook args...>
  local dir=$1
  shift
  [ "$dir" != - ] || dir=''
  OUT=$(NEXUS_PRIVATE_DIR="$dir" FM_HOME="$UNIT_HOME" "$BASH" "$HOOK" "$@" 2> "$TMP_ROOT/hook.err")
  STATUS=$?
  ERR=$(cat "$TMP_ROOT/hook.err")
}

# unit_case <name> <task text> [<line>]: an instruction file and a task data
# folder beside a home that has no private layer of its own. <line>, when
# given, follows the supervising session's own instructions. Sets UNIT_HOME,
# UNIT_FILE and UNIT_DATA.
unit_case() {
  local line=''
  [ -z "${3:-}" ] || line="$3"$'\n'
  UNIT_HOME="$TMP_ROOT/unit/$1/home"
  UNIT_DATA="$UNIT_HOME/data/task"
  UNIT_FILE="$UNIT_DATA/brief.md"
  fm_test_remove_tree "$TMP_ROOT/unit/$1"
  mkdir -p "$UNIT_DATA" "$UNIT_HOME/config"
  printf '# Task\n## Captain'"'"'s intent\n%s\n\n## Firstmate spec\nDo it.\n%s\n# Rules\n1. Report status.\n' "$2" "$line" > "$UNIT_FILE"
  cp "$UNIT_FILE" "$TMP_ROOT/unit/$1/brief.before"
}

run_hook_as() {  # <private> <kind> <relaunch> <mode> [<harness> [<model> [<raw-launch>]]]
  run_hook "$1" --kind "$2" --relaunch "$3" --task unit-task --instructions "$UNIT_FILE" \
    --task-data "$UNIT_DATA" --mode "$4" --project /projects/payments \
    --harness "${5:-codex}" --model "${6:-}" --raw-launch "${7:-0}"
}

test_every_other_kind_and_relaunch_is_a_silent_no_op() {
  local p="$TMP_ROOT/private-kinds" kind
  make_private "$p" 'default sometimes'
  unit_case kinds "$HIGH_TASK"
  for kind in scout secondmate review anything; do
    run_hook_as "$p" "$kind" 0 local-only
    assert_equals "0||" "$STATUS|$OUT|$ERR" "kind $kind: the hook should exit 0 in silence"
  done
  run_hook_as "$p" ship 1 local-only
  assert_equals "0||" "$STATUS|$OUT|$ERR" "a ship relaunch: the hook should exit 0 in silence"
  cmp -s "$TMP_ROOT/unit/kinds/brief.before" "$UNIT_FILE" || fail "a kind that is not a first ship launch changed the instruction file"
  assert_equals 'brief.md' "$(ls "$UNIT_DATA")" "a kind that is not a first ship launch wrote into the task data folder"
  pass "every kind but ship, and every relaunch: the hook exits 0 in silence without reading a setting or writing a file"
}

# --- which tool a project's worker may start on ----------------------------

ALLOWED_LIST='# our own projects
payments  pi/some-provider grok codex/some-provider
website claude'

test_the_list_decides_tool_and_provider() {
  local list harness model raw want label
  unit_case allowed "$STANDARD_TASK"
  list="$UNIT_HOME/config/nexus-allowed-tools"
  # Without a list every tool starts, as it did before there was one.
  run_hook_as - scout 0 '' pi other-provider/some-model
  assert_equals "0||" "$STATUS|$OUT|$ERR" "no list: the hook should exit 0 in silence"
  printf '%s\n' "$ALLOWED_LIST" > "$list"
  while IFS='|' read -r harness model raw want; do
    label="$harness, model '$model', raw $raw"
    run_hook_as - scout 0 '' "$harness" "$model" "$raw"
    if [ -z "$want" ]; then
      assert_equals "0||" "$STATUS|$OUT|$ERR" "$label: the hook should exit 0 in silence"
      continue
    fi
    assert_equals "1|" "$STATUS|$OUT" "$label: the hook should refuse"
    assert_equals "error: nexus-spawn-hook: launch of unit-task stopped: project payments may not go to $want; $list allows it Claude Code and pi/some-provider grok codex/some-provider" \
      "$ERR" "$label: the refusal"
  done <<'CASES'
claude||0|
claude|some-model|1|
pi|some-provider/some-model|0|
pi|some-provider/family/some-model|0|
grok||0|
grok|some-model|0|
grok|any-provider/some-model|1|
pi|other-provider/some-model|0|pi with provider other-provider
pi|some-provider-two/some-model|0|pi with provider some-provider-two
pi|some-model|0|pi with no model provider named
pi|/some-model|0|pi with no model provider named
pi||0|pi with no model provider named
pi|some-provider/some-model|1|pi with no model provider named
pi-signed|some-provider/some-model|0|pi-signed with provider some-provider
opencode|some-provider/some-model|0|opencode with provider some-provider
CASES
  assert_equals 'brief.md' "$(ls "$UNIT_DATA")" "the check wrote into the task data folder"

  # A project the list does not name, and one it keeps on Claude Code.
  printf 'website claude\n' > "$list"
  run_hook_as - ship 1 local-only grok
  assert_equals "1|error: nexus-spawn-hook: launch of unit-task stopped: project payments may not go to grok with no model provider named; $list does not name it, so it stays on Claude Code" \
    "$STATUS|$ERR" "a project the list does not name"
  printf 'payments claude\n' > "$list"
  run_hook_as - ship 0 local-only grok
  assert_equals "1|error: nexus-spawn-hook: launch of unit-task stopped: project payments may not go to grok with no model provider named; $list keeps it on Claude Code" \
    "$STATUS|$ERR" "a project kept on Claude Code"
  run_hook_as - ship 0 local-only claude
  assert_equals "0||" "$STATUS|$OUT|$ERR" "a project kept on Claude Code should start there"
  # The rule is about a project, and a secondmate has none.
  run_hook_as - secondmate 0 '' grok
  assert_equals "0||" "$STATUS|$OUT|$ERR" "a secondmate launch should meet no rule"
  pass "the list decides by tool and by provider: an allowed launch is silent, a refused one names the project, the tool and the file, and Claude Code always starts"
}

test_an_unusable_list_stops_every_other_tool() {
  local list content why n=0
  unit_case unusable "$STANDARD_TASK"
  list="$UNIT_HOME/config/nexus-allowed-tools"
  while IFS='|' read -r content why; do
    n=$((n + 1))
    printf '%b\n' "$content" > "$list"
    run_hook_as - ship 0 local-only pi some-provider/some-model
    expect_code 1 "$STATUS" "list $n ($content): the launch should stop"
    assert_equals "error: nexus-spawn-hook: launch of unit-task stopped: $list $why, so project payments cannot go to pi until it is fixed" \
      "$ERR" "list $n ($content): the message"
    run_hook_as - ship 0 local-only claude
    assert_equals "0||" "$STATUS|$OUT|$ERR" "list $n ($content): a launch on Claude Code should not depend on it"
  done <<'CASES'
payments pi\nwebsite|line 2 names no tool for project website
payments pi\npayments grok|line 2 names project payments a second time
payments pi *|line 1 must hold a project followed by tools written as <tool> or <tool>/<provider>, and claude without a provider
payments pi, grok|line 1 must hold a project followed by tools written as <tool> or <tool>/<provider>, and claude without a provider
payments pi/|line 1 must hold a project followed by tools written as <tool> or <tool>/<provider>, and claude without a provider
payments pi/a/b|line 1 must hold a project followed by tools written as <tool> or <tool>/<provider>, and claude without a provider
payments claude/some-provider pi|line 1 must hold a project followed by tools written as <tool> or <tool>/<provider>, and claude without a provider
CASES
  rm "$list"
  ln -s "$UNIT_HOME/nowhere" "$list"
  run_hook_as - ship 0 local-only pi some-provider/some-model
  expect_code 1 "$STATUS" "a list that is a link to nothing should stop the launch"
  assert_contains "$ERR" "$list is not a readable regular file" "a link to nothing should be named"
  pass "a list that cannot be read as one stops every launch on another tool than Claude Code, naming the line"
}

test_a_second_mate_home_follows_its_primary() {
  local primary="$TMP_ROOT/unit/primary"
  unit_case mate-list "$STANDARD_TASK"
  mkdir -p "$primary/config"
  printf 'payments grok\n' > "$primary/config/nexus-allowed-tools"
  printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$primary" > "$UNIT_HOME/.fm-secondmate-parent"
  run_hook_as - ship 0 local-only grok
  assert_equals "0||" "$STATUS|$OUT|$ERR" "the primary's list allows grok"
  run_hook_as - ship 0 local-only pi some-provider/some-model
  assert_equals 1 "$STATUS" "the primary's list does not allow pi"
  assert_contains "$ERR" "$primary/config/nexus-allowed-tools allows it Claude Code and grok" "the refusal should name the primary's list"
  printf 'payments pi\n' > "$UNIT_HOME/config/nexus-allowed-tools"
  run_hook_as - ship 0 local-only pi some-provider/some-model
  assert_equals "0||" "$STATUS|$OUT|$ERR" "a list of the home's own should win"
  pass "a second mate's home follows its primary's list, and its own when it has one"
}

# The real launch script, with each tool's own command and a stand-in for the
# tool itself.
test_launches_follow_the_list() {
  local id="$ID_PREFIX-tools" harness flags
  for harness in claude pi grok; do
    TEMPLATE=$harness
    case $harness in
      claude) flags='' ;;
      pi) flags='--model some-provider/some-model' ;;
      grok) flags='--model some-model' ;;
    esac
    make_case tools "$id" local-only "$STANDARD_TASK"
    printf 'project pi/some-provider grok\n' > "$HOME_DIR/config/nexus-allowed-tools"
    # shellcheck disable=SC2086 # The flags are split on purpose.
    launch "$ROOT" - "$id" "$PROJECT_DIR" --mode local-only --yolo off --harness "$harness" $flags
    expect_code 0 "$STATUS" "$harness, allowed: the launch should succeed"$'\n'"$OUT"
    assert_contains "$OUT" "spawned $id harness=$harness" "$harness, allowed: no worker was reported"

    # A relaunch follows the list as it stands by then.
    printf 'other pi grok\n' > "$HOME_DIR/config/nexus-allowed-tools"
    relaunch - "$id"
    if [ "$harness" = claude ]; then
      expect_code 0 "$STATUS" "claude: a relaunch needs no entry"$'\n'"$OUT"
    else
      expect_code 1 "$STATUS" "$harness: a relaunch the list no longer allows should stop"$'\n'"$OUT"
      assert_contains "$OUT" "project project may not go to $harness with " "$harness: the relaunch's refusal"
    fi

    make_case tools "$id" local-only "$STANDARD_TASK"
    printf 'other pi grok\n' > "$HOME_DIR/config/nexus-allowed-tools"
    # shellcheck disable=SC2086 # The flags are split on purpose.
    launch "$ROOT" - "$id" "$PROJECT_DIR" --mode local-only --yolo off --harness "$harness" $flags
    if [ "$harness" = claude ]; then
      expect_code 0 "$STATUS" "claude: a project the list does not name should start there"$'\n'"$OUT"
      continue
    fi
    expect_code 1 "$STATUS" "$harness, not allowed: the launch should stop"$'\n'"$OUT"
    assert_contains "$OUT" "project project may not go to $harness with " "$harness, not allowed: the refusal"
    assert_contains "$OUT" "$HOME_DIR/config/nexus-allowed-tools does not name it, so it stays on Claude Code" \
      "$harness, not allowed: the refusal should name the file"
    assert_nothing_started "$id" "$harness, not allowed"
  done

  # A launch command written out by the caller names its model where no script
  # reads it.
  TEMPLATE=pi
  make_case tools "$id" local-only "$STANDARD_TASK"
  printf 'project pi/some-provider\n' > "$HOME_DIR/config/nexus-allowed-tools"
  launch "$ROOT" - "$id" "$PROJECT_DIR" 'pi --model other-provider/some-model' --model some-provider/some-model --mode local-only --yolo off
  expect_code 1 "$STATUS" "a written-out command should stop"$'\n'"$OUT"
  assert_contains "$OUT" "project project may not go to pi with no model provider named" "a written-out command's refusal"
  assert_nothing_started "$id" "a written-out command"
  TEMPLATE=codex
  pass "the launch script starts a worker on Claude Code, Pi and Grok where the list allows it, and starts nothing where it does not, at a first launch and at a relaunch"
}

# --- every file the section names is one the worker may read ----------------

# The absolute paths a text names: each run that starts with a slash where a
# word starts. Backticks, quotes and brackets around a path end it, and
# punctuation after it is dropped. A blank ends a run too, and the two folders
# this run was given, its temporary folder and the repository, may hold one in
# their own paths: each is written as one word while the text is cut, and put
# back in what is printed.
absolute_paths() {  # <file>
  local text path
  text=$(cat "$1")
  text=${text//"$TMP_ROOT"//@tmp-root@}
  text=${text//"$ROOT"//@root@}
  printf '%s\n' "$text" | sed -e "s/[][\`\"()<>']/ /g" | tr -s '[:space:]' '\n' | grep '^/' | sed 's/[.,;:]*$//' | sort -u \
    | while IFS= read -r path; do
        case $path in
          /@tmp-root@*) path=$TMP_ROOT${path#/@tmp-root@} ;;
          /@root@*) path=$ROOT${path#/@root@} ;;
        esac
        printf '%s\n' "$path"
      done
}

# check_named_paths <level> <file>: every absolute path <file> names is the
# quality script, which a worker runs and does not read, or lies inside the
# task data folder. A reference copy it names must exist and hold no unfilled
# placeholder, is added to the list in REACHED_FILE, and is checked the same
# way, so the files a worker reaches by following what it reads are covered.
check_named_paths() {  # <level> <file>
  local level=$1 file=$2 path
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    [ "$path" != "$QUALITY" ] || continue
    case $path in
      "$UNIT_DATA"/*) ;;
      *) fail "level $level: $file names $path, which is outside the task data folder and is not the quality script" ;;
    esac
    case $path in
      "$UNIT_DATA"/quality/*) ;;
      *) continue ;;
    esac
    ! grep -q -x -F -e "$path" "$REACHED_FILE" || continue
    printf '%s\n' "$path" >> "$REACHED_FILE"
    [ -f "$path" ] || fail "level $level: $file names the reference $path, which was not copied"
    placed "$(cat "$path")" > "$TMP_ROOT/placed-copy"
    assert_no_regex '[{][A-Z][A-Z_]*[}]' "$TMP_ROOT/placed-copy" "level $level: the copy $path holds a placeholder that was not filled in"
    check_named_paths "$level" "$path"
  done <<EOF
$(absolute_paths "$file")
EOF
}

test_every_named_path_is_inside_the_task_data() {
  local p="$TMP_ROOT/private-names" line level levels='' n=0 section path high_text
  make_private "$p" 'default auto'
  for line in "$LOW_LINE" "$STANDARD_LINE" "$HIGH_LINE"; do
    n=$((n + 1))
    unit_case "names$n" "$STANDARD_TASK" "$line"
    run_hook_as "$p" ship 0 local-only
    expect_code 0 "$STATUS" "names ($line): the hook should succeed: $ERR"
    level=$(sed -n 's/^level=//p' "$UNIT_DATA/quality.record")
    levels="$levels$level "
    section="$TMP_ROOT/unit/names$n/section"
    fm_brief_heading_body "$UNIT_FILE" "# Quality: $level" > "$section"
    [ -n "$(absolute_paths "$section")" ] || fail "level $level: the section names no path, so this case would prove nothing"
    REACHED_FILE="$TMP_ROOT/unit/names$n/reached"
    : > "$REACHED_FILE"
    check_named_paths "$level" "$section"
    # What was copied is exactly what the section leads to, and the level's
    # own text, which the evidence check reads.
    assert_equals "$( { cat "$REACHED_FILE"; printf '%s\n' "$UNIT_DATA/quality/$level.md"; } | sort -u)" \
      "$(find "$UNIT_DATA/quality" -type f | sort)" \
      "level $level: the copies in the task data folder are not exactly the level's text and the files the section leads to"
    # A worker that raises its level follows the high text, so below high one
    # of the copies the section leads to must be it. The high text sends its
    # worker to no other level.
    high_text=''
    while IFS= read -r path; do
      if fm_brief_heading_present "$path" '# Quality: high'; then
        high_text=$path
      fi
    done < "$REACHED_FILE"
    if [ "$level" = high ]; then
      [ -z "$high_text" ] || fail "level high: the section leads to another copy of the high text, and no level is above it"
    else
      [ -n "$high_text" ] || fail "level $level: the section leads to no copy of the high text, so a raise would leave the task data folder"
    fi
  done
  assert_equals 'low standard high ' "$levels" "the three lines should have covered all three levels"
  pass "every path a section names, at every level and in the high text a raise leads to, is inside the task data folder or is the quality script"
}

# --- stopping the launch ---------------------------------------------------

test_malformed_setting_stops_the_launch() {
  local p="$TMP_ROOT/private-bad" id="$ID_PREFIX-bad" pointer="$TMP_ROOT/pointer-bad"
  make_private "$p" 'default auto' 'project project auot'
  make_case bad "$id" local-only "$STANDARD_TASK" "$STANDARD_LINE"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a malformed quality.conf did not stop the launch"$'\n'"$OUT"
  assert_equals 1 "$(printf '%s\n' "$OUT" | grep -c .)" "a malformed setting should stop the launch with one line"$'\n'"$OUT"
  assert_contains "$OUT" "error: nexus-spawn-hook: launch of $id stopped: " "the message should say the launch stopped"
  assert_contains "$OUT" "$p/quality.conf" "the message should name the settings file"
  assert_contains "$OUT" 'auot' "the message should name the word at fault"
  assert_nothing_started "$id" "malformed quality.conf"

  # A pointer that does not name a folder is an error, never a silent off.
  printf 'relative/private\n' > "$pointer"
  make_case bad "$id" local-only "$STANDARD_TASK" "$STANDARD_LINE"
  launch "$ROOT" "pointer:$pointer" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a malformed pointer did not stop the launch"$'\n'"$OUT"
  assert_equals 1 "$(printf '%s\n' "$OUT" | grep -c .)" "a malformed pointer should stop the launch with one line"$'\n'"$OUT"
  assert_contains "$OUT" "error: nexus-spawn-hook: launch of $id stopped: " "the message should say the launch stopped"
  assert_contains "$OUT" "$pointer" "the message should name the pointer file"
  assert_nothing_started "$id" "malformed pointer"

  # So are a malformed rule and a task text that declares two levels.
  make_private "$p" 'default auto'
  printf '%s\n' 'urgent path bad-class anything' > "$p/quality-rules"
  make_case bad "$id" local-only "$STANDARD_TASK" "$STANDARD_LINE"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a malformed rule did not stop the launch"$'\n'"$OUT"
  assert_contains "$OUT" "error: nexus-spawn-hook: launch of $id stopped: " "the message should say the launch stopped"
  assert_contains "$OUT" "$p/quality-rules" "the message should name the rules file"
  assert_contains "$OUT" 'urgent' "the message should name the word at fault"
  assert_nothing_started "$id" "malformed rule"

  # A rule matched against the words of a task text is a form that is no
  # longer read. A private rules file that still holds one stops the launch
  # with the file, the rule's line and that fact, and is never read past.
  printf '%s\n' '# rules of this home' 'high word ledger ledgers?' > "$p/quality-rules"
  make_case bad "$id" local-only "$STANDARD_TASK" "$STANDARD_LINE"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a private rules file that holds a word rule did not stop the launch"$'\n'"$OUT"
  assert_equals 1 "$(printf '%s\n' "$OUT" | grep -c .)" "a word rule should stop the launch with one line"$'\n'"$OUT"
  assert_contains "$OUT" "error: nexus-spawn-hook: launch of $id stopped: $p/quality-rules:2: 'high word ledger' is a word rule, and word rules are no longer read" \
    "the message should name the rules file, the rule's line and say that the form is no longer read"
  assert_nothing_started "$id" "word rule"
  rm -f "$p/quality-rules"
  make_case bad "$id" local-only "$STANDARD_TASK"$'\n''Quality: low - wording only'$'\n''Quality: high - or not'
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a task text with two Quality: lines did not stop the launch"$'\n'"$OUT"
  assert_contains "$OUT" "error: nexus-spawn-hook: launch of $id stopped: " "the message should say the launch stopped"
  assert_contains "$OUT" "$BRIEF_FILE" "the message should name the instruction file whose task text is at fault"
  assert_nothing_started "$id" "two declarations"
  pass "malformed setting, pointer, rule or declaration, and a private rule of the form that is no longer read: the launch stops with one clear message and starts nothing"
}

test_strict_refuses_high_risk_outside_the_pipeline() {
  local p="$TMP_ROOT/private-strict" id mode
  make_private "$p" 'default auto' 'project project strict'
  # The task's words say nothing risky: it is the declared level that is refused.
  for mode in local-only direct-PR; do
    id="$ID_PREFIX-strict-$mode"
    make_case "strict-$mode" "$id" "$mode" "$STANDARD_TASK" "$HIGH_LINE"
    launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode "$mode" --yolo off
    [ "$STATUS" -ne 0 ] || fail "strict launched a high-risk task in $mode"$'\n'"$OUT"
    assert_equals 1 "$(printf '%s\n' "$OUT" | grep -c .)" "strict ($mode): the refusal should be one line"$'\n'"$OUT"
    assert_contains "$OUT" "error: nexus-spawn-hook: launch of $id stopped: quality mode strict (project project) refuses a high-risk task in delivery mode $mode, which does not run the validation pipeline" \
      "strict ($mode): the refusal should give the mode, its source and the delivery mode"
    assert_contains "$OUT" "this task is high because its task text declares high - ${HIGH_LINE#Quality: high - }. " \
      "strict ($mode): the refusal should say why the task is high"
    assert_nothing_started "$id" "strict refusal in $mode"
  done

  # The same task goes through under the pipeline, with the high text.
  id="$ID_PREFIX-strict-pipeline"
  make_case strict-pipeline "$id" no-mistakes "$STANDARD_TASK" "$HIGH_LINE"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode no-mistakes --yolo off
  expect_code 0 "$STATUS" "strict: a high-risk task in no-mistakes should launch"$'\n'"$OUT"
  assert_equals 1 "$(quality_headings "$LAUNCH_FILE")" "strict: quality sections in the pipeline launch file"
  assert_grep '# Quality: high' "$LAUNCH_FILE" "strict: the pipeline launch file lacks the high section"

  # A task that is not high launches in a mode without the pipeline, at
  # strict's minimum of standard even when its line says low.
  id="$ID_PREFIX-strict-low"
  make_case strict-low "$id" local-only "$LOW_TASK" "$LOW_LINE"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "strict: a low-risk task in local-only should launch"$'\n'"$OUT"
  assert_grep '# Quality: standard' "$LAUNCH_FILE" "strict: the minimum of standard was not applied"
  assert_contains "$OUT" "quality level standard added to the instructions of $id (mode strict from project project): the minimum for project project is standard" \
    "strict: the launch should say the minimum raised the level"
  assert_grep 'declared=low' "$RECORD" "strict: the record should keep the level the line declared"

  # A task whose words describe high-risk work and whose line declares
  # standard, with its reason, is not refused.
  id="$ID_PREFIX-strict-declared"
  make_case strict-declared "$id" local-only "$HIGH_TASK" 'Quality: standard - the table is a scratch copy nobody reads'
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "strict: a task declared standard should launch"$'\n'"$OUT"
  assert_grep '# Quality: standard' "$LAUNCH_FILE" "strict: the declared level was not rendered"
  assert_grep 'reason=the table is a scratch copy nobody reads' "$RECORD" "strict: the record should keep the reason"
  pass "strict: a task declared high is refused in local-only or direct-PR with the reason and starts nothing; no-mistakes, a lower declared level raised to the minimum, and a declared standard over risky words launch"
}

# --- the hook on its own ---------------------------------------------------

test_a_second_first_launch_keeps_the_section() {
  local p="$TMP_ROOT/private-again"
  make_private "$p" 'default auto'
  unit_case again "$STANDARD_TASK" "$STANDARD_LINE"
  run_hook_as "$p" ship 0 local-only
  expect_code 0 "$STATUS" "the first run should succeed: $ERR"
  assert_equals 1 "$(quality_headings "$UNIT_FILE")" "quality sections after the first run"
  cp "$UNIT_FILE" "$TMP_ROOT/unit/again/brief.first"
  cp "$UNIT_DATA/quality.record" "$TMP_ROOT/unit/again/record.first"
  printf 'a note left in a copy\n' >> "$UNIT_DATA/quality/high.md"
  cp -R "$UNIT_DATA/quality" "$TMP_ROOT/unit/again/references.first"
  # The launch failed later and is tried again, now with a riskier task text.
  make_private "$p" 'default auto min=high'
  run_hook_as "$p" ship 0 local-only
  expect_code 0 "$STATUS" "the second run should succeed: $ERR"
  cmp -s "$TMP_ROOT/unit/again/brief.first" "$UNIT_FILE" || fail "a second first launch changed the instruction file"
  cmp -s "$TMP_ROOT/unit/again/record.first" "$UNIT_DATA/quality.record" || fail "a second first launch rewrote the record"
  diff -r "$TMP_ROOT/unit/again/references.first" "$UNIT_DATA/quality" >/dev/null \
    || fail "a second first launch rewrote the reference copies"
  assert_contains "$OUT" 'already hold the section # Quality: standard, which stands' "the second run should say the section stands"
  assert_contains "$OUT" "this launch would choose high because the minimum for default is high - remove that section from $UNIT_FILE" \
    "the second run should say how to have the section rendered again"

  # Under strict, a high section already in the instructions is refused in a
  # mode without the pipeline, whatever this launch would have chosen.
  unit_case again-strict "$LOW_TASK" "$LOW_LINE"
  printf '\n# Quality: high\nwritten by hand\n' >> "$UNIT_FILE"
  cp "$UNIT_FILE" "$TMP_ROOT/unit/again-strict/brief.before"
  make_private "$p" 'default strict'
  run_hook_as "$p" ship 0 direct-PR
  expect_code 1 "$STATUS" "strict should refuse a high section that is already there"
  assert_contains "$ERR" 'this task is high because its instructions already hold the section # Quality: high' \
    "the refusal should name the section already there"
  cmp -s "$TMP_ROOT/unit/again-strict/brief.before" "$UNIT_FILE" || fail "the refusal changed the instruction file"
  assert_absent "$UNIT_DATA/quality.record" "the refusal wrote a record"
  assert_absent "$UNIT_DATA/quality" "the refusal copied reference files"

  # The line is asked for whatever the file holds: a section that is already
  # there does not stand in for it.
  unit_case again-no-line "$STANDARD_TASK"
  printf '\n# Quality: standard\nwritten by hand\n' >> "$UNIT_FILE"
  cp "$UNIT_FILE" "$TMP_ROOT/unit/again-no-line/brief.before"
  make_private "$p" 'default auto'
  run_hook_as "$p" ship 0 local-only
  expect_code 1 "$STATUS" "a file that holds a section and no line should stop the launch"
  assert_contains "$ERR" "and the # Task section of $UNIT_FILE has none. " "the stop should say the line is missing"
  cmp -s "$TMP_ROOT/unit/again-no-line/brief.before" "$UNIT_FILE" || fail "the stop changed the instruction file"
  assert_equals 'brief.md' "$(ls -A "$UNIT_DATA")" "the stopped run left something beside the instruction file"
  pass "a first launch tried again: the section already there stands, nothing is rewritten, strict still refuses a high one outside the pipeline, and the line is still asked for"
}

# The stop names the place it looked in, and where the line goes there.
test_the_stop_for_the_line_names_where_it_looked() {
  local p="$TMP_ROOT/private-where"
  make_private "$p" 'default auto'
  unit_case where "$STANDARD_TASK"
  run_hook_as "$p" ship 0 local-only
  expect_code 1 "$STATUS" "a task text with no line should stop the launch"
  assert_equals "1|" "$(printf '%s\n' "$ERR" | grep -c .)|$OUT" "the stop should be one line and nothing else"$'\n'"$ERR"
  assert_equals "error: nexus-spawn-hook: launch of unit-task stopped: quality mode auto (default) takes a ship task's level from one line of its task text, 'Quality: <low|standard|high> - <reason>', and the # Task section of $UNIT_FILE has none. $LEVEL_HELP Write the line under its ## Firstmate spec heading and launch again" \
    "$ERR" "the whole stop for a scaffolded task text"
  cmp -s "$TMP_ROOT/unit/where/brief.before" "$UNIT_FILE" || fail "the stop changed the instruction file"
  assert_equals 'brief.md' "$(ls -A "$UNIT_DATA")" "the stopped run left something beside the instruction file"

  # A task section without that heading, and a file without a task section,
  # which the quality script reads whole.
  printf '# Task\nFix the crash when the list is empty.\n\n# Rules\n1. Report status.\n' > "$UNIT_FILE"
  run_hook_as "$p" ship 0 local-only
  expect_code 1 "$STATUS" "a task section with no line should stop the launch"
  assert_contains "$ERR" "and the # Task section of $UNIT_FILE has none. " "the stop should name the task section"
  assert_contains "$ERR" ' Write the line there and launch again' "without the heading the stop should not name it"
  printf 'Fix the crash when the list is empty.\n' > "$UNIT_FILE"
  run_hook_as "$p" ship 0 local-only
  expect_code 1 "$STATUS" "a file with no line should stop the launch"
  assert_contains "$ERR" "<reason>', and $UNIT_FILE has none. " "the stop should name the file it read whole"
  assert_contains "$ERR" ' Write the line there and launch again' "for a file read whole the stop should name no heading"
  printf 'Fix the crash when the list is empty.\nQuality: standard\n' > "$UNIT_FILE"
  run_hook_as "$p" ship 0 local-only
  expect_code 1 "$STATUS" "a line without a reason should stop the launch"
  assert_contains "$ERR" "and the line 'Quality: standard' in $UNIT_FILE gives no reason. " "the stop should quote the line"
  assert_contains "$ERR" ' Give the line its reason and launch again' "the stop should ask for the reason"
  assert_equals 'brief.md' "$(ls -A "$UNIT_DATA")" "a stopped run left something beside the instruction file"
  pass "the stop for a missing or unreasoned line is one line that names the task section or the file it read, and the heading the line goes under when the file has it"
}

test_unwritable_task_data_stops_the_launch() {
  local p="$TMP_ROOT/private-record"
  make_private "$p" 'default auto'
  unit_case record "$STANDARD_TASK" "$STANDARD_LINE"
  if [ "$(id -u)" -eq 0 ]; then
    pass "a task data folder that cannot be written: not checked as root, which can write anywhere"
    return 0
  fi
  # The instruction file can be appended to, but nothing can be created
  # beside it. The reference copies come first, so the launch stops before
  # the section is added.
  chmod 555 "$UNIT_DATA"
  run_hook_as "$p" ship 0 local-only
  chmod 755 "$UNIT_DATA"
  expect_code 1 "$STATUS" "reference copies that cannot be written should stop the launch"
  assert_equals "1|" "$(printf '%s\n' "$ERR" | grep -c .)|$OUT" "the stop should be one line and nothing else"$'\n'"$ERR"
  assert_contains "$ERR" "error: nexus-spawn-hook: launch of unit-task stopped: " "the message should say the launch stopped"
  assert_contains "$ERR" "$UNIT_DATA/quality" "the message should name the folder that could not be made"
  cmp -s "$TMP_ROOT/unit/record/brief.before" "$UNIT_FILE" \
    || fail "a launch stopped for its reference copies changed the instruction file"
  assert_equals 'brief.md' "$(ls -A "$UNIT_DATA")" "the stopped run left something beside the instruction file"

  # Now the copies can be written, and only the record cannot be created.
  mkdir "$UNIT_DATA/quality"
  chmod 555 "$UNIT_DATA"
  run_hook_as "$p" ship 0 local-only
  chmod 755 "$UNIT_DATA"
  expect_code 1 "$STATUS" "a record that cannot be written should stop the launch"
  assert_equals "1|" "$(printf '%s\n' "$ERR" | grep -c .)|$OUT" "the stop should be one line and nothing else"$'\n'"$ERR"
  assert_contains "$ERR" "error: nexus-spawn-hook: launch of unit-task stopped: the section # Quality: standard was added to $UNIT_FILE, but $UNIT_DATA/quality.record could not be written" \
    "the message should say what was added and what could not be written"
  assert_equals "$UNIT_DATA/brief.md"$'\n'"$UNIT_DATA/quality" "$(find "$UNIT_DATA" -mindepth 1 -maxdepth 1 | sort)" \
    "the stopped run left a file beside the instruction file and the copies"
  # The next attempt finds the section and goes through.
  run_hook_as "$p" ship 0 local-only
  expect_code 0 "$STATUS" "the next attempt should succeed: $ERR"
  assert_contains "$OUT" 'already hold the section # Quality: standard, which stands' "the next attempt should keep the section"
  assert_equals 1 "$(quality_headings "$UNIT_FILE")" "quality sections after the second attempt"
  pass "a task data folder that cannot be written: the launch stops with one line, before the section when the copies fail and after it when the record does, and the next attempt keeps the section it finds"
}

# A record is moved into its place, and a move onto a folder would put the
# file inside the folder and report success with no record written.
test_a_folder_in_the_records_place_stops_the_launch() {
  local p="$TMP_ROOT/private-record-folder" kind
  make_private "$p" 'default auto'
  for kind in folder link-to-a-folder; do
    unit_case "record-$kind" "$STANDARD_TASK" "$STANDARD_LINE"
    if [ "$kind" = folder ]; then
      mkdir "$UNIT_DATA/quality.record"
    else
      mkdir "$TMP_ROOT/unit/record-$kind/elsewhere"
      ln -s "$TMP_ROOT/unit/record-$kind/elsewhere" "$UNIT_DATA/quality.record"
    fi
    run_hook_as "$p" ship 0 local-only
    expect_code 1 "$STATUS" "a $kind where the record belongs should stop the launch"
    assert_equals "1|" "$(printf '%s\n' "$ERR" | grep -c .)|$OUT" "$kind: the stop should be one line and nothing else"$'\n'"$ERR"
    assert_contains "$ERR" "error: nexus-spawn-hook: launch of unit-task stopped: '$UNIT_DATA/quality.record', where the quality record belongs, is a folder" \
      "$kind: the message should name what is in the record's place"
    cmp -s "$TMP_ROOT/unit/record-$kind/brief.before" "$UNIT_FILE" || fail "$kind: the stopped run changed the instruction file"
    assert_absent "$UNIT_DATA/quality" "$kind: the stopped run copied reference files"
    assert_equals '' "$(find "$UNIT_DATA/quality.record/" "$TMP_ROOT/unit/record-$kind" -name '.quality.record.*')" \
      "$kind: the stopped run left its unfinished record behind"
  done

  # With the folder gone the launch goes through and the record is a file.
  rmdir "$TMP_ROOT/unit/record-link-to-a-folder/elsewhere"
  rm -f "$UNIT_DATA/quality.record"
  run_hook_as "$p" ship 0 local-only
  expect_code 0 "$STATUS" "the next attempt should succeed: $ERR"
  [ -f "$UNIT_DATA/quality.record" ] && [ ! -L "$UNIT_DATA/quality.record" ] || fail "the next attempt left no record file"
  assert_grep 'level=standard' "$UNIT_DATA/quality.record" "the record should hold the level"
  assert_equals 1 "$(quality_headings "$UNIT_FILE")" "quality sections after the next attempt"
  pass "a folder where the record belongs: the launch stops with one line before anything is written, and the next attempt writes the section and the record"
}

test_home_and_project_lines_select_the_mode() {
  local p="$TMP_ROOT/private-lines"
  make_private "$p" 'default off' 'home main auto' 'home docs-mate strict min=high' 'project notes off'
  unit_case lines "$STANDARD_TASK" "$STANDARD_LINE"
  run_hook_as "$p" ship 0 no-mistakes
  expect_code 0 "$STATUS" "the main home's line should apply: $ERR"
  assert_contains "$OUT" 'quality level standard added to the instructions of unit-task (mode auto from home main)' \
    "the main home should resolve through its home line"
  assert_grep 'project=payments' "$UNIT_DATA/quality.record" "the record should name the project folder's last component"

  # A second mate's home is known by the id in its marker.
  unit_case lines-mate "$STANDARD_TASK" "$STANDARD_LINE"
  printf 'docs-mate\n' > "$UNIT_HOME/.fm-secondmate-home"
  run_hook_as "$p" ship 0 no-mistakes
  expect_code 0 "$STATUS" "the second mate's line should apply: $ERR"
  assert_contains "$OUT" 'quality level high added to the instructions of unit-task (mode strict from home docs-mate): the minimum for home docs-mate is high' \
    "a second mate's home should resolve through its own line"
  assert_grep 'home=docs-mate' "$UNIT_DATA/quality.record" "the record should name the second mate's home id"

  # A marker that cannot be trusted stops the launch only when a quality.conf
  # exists, because only then can a home line apply.
  unit_case lines-broken "$STANDARD_TASK" "$STANDARD_LINE"
  printf '../escape\n' > "$UNIT_HOME/.fm-secondmate-home"
  run_hook_as "$p" ship 0 no-mistakes
  expect_code 1 "$STATUS" "an unusable home marker should stop the launch when a quality.conf exists"
  assert_contains "$ERR" "error: nexus-spawn-hook: launch of unit-task stopped: " "the message should say the launch stopped"
  assert_contains "$ERR" "$UNIT_HOME/.fm-secondmate-home" "the message should name the marker"
  cmp -s "$TMP_ROOT/unit/lines-broken/brief.before" "$UNIT_FILE" || fail "the stopped run changed the instruction file"
  run_hook_as - ship 0 no-mistakes
  assert_equals "0||" "$STATUS|$OUT|$ERR" "with no private layer an unusable home marker changes nothing"

  # The pointer in the home's own config folder is the one a real home uses.
  unit_case lines-pointer "$STANDARD_TASK" "$STANDARD_LINE"
  mkdir -p "$TMP_ROOT/unit/lines-pointer/pointer-config"
  printf '%s\n' "$p" > "$TMP_ROOT/unit/lines-pointer/pointer-config/nexus-private"
  OUT=$(FM_HOME="$UNIT_HOME" FM_CONFIG_OVERRIDE="$TMP_ROOT/unit/lines-pointer/pointer-config" \
    "$BASH" "$HOOK" --kind ship --relaunch 0 --task unit-task --instructions "$UNIT_FILE" \
    --task-data "$UNIT_DATA" --mode no-mistakes --project /projects/payments \
    --harness codex --model '' --raw-launch 0 2>&1)
  STATUS=$?
  expect_code 0 "$STATUS" "a pointer in the config folder should be followed: $OUT"
  assert_contains "$OUT" '(mode auto from home main)' "the pointer in the config folder was not followed"
  pass "the home line for main or for a second mate's id, and the project folder's name, select the mode; an unusable home marker stops the launch only when a quality.conf exists"
}

test_usage() {
  unit_case usage "$STANDARD_TASK"
  run_hook - --help
  expect_code 0 "$STATUS" "--help should exit 0"
  assert_contains "$OUT" 'Usage: nexus-spawn-hook.sh --kind <kind> --relaunch <0|1> --task <id>' "--help should print the usage"
  assert_equals '# nexus-spawn-hook.sh - stops a worker'"'"'s launch on a tool its project may not go to, and adds the quality section to a ship worker'"'"'s instructions.' \
    "$(sed -n '2p' "$HOOK")" "line 2 should be the one-sentence summary the launcher prints"
  run_hook - --kind ship --relaunch 0
  expect_code 2 "$STATUS" "a missing option should be a usage error"
  assert_contains "$ERR" 'nexus-spawn-hook: --task is required' "a missing option should be named"
  run_hook - --kind ship --relaunch maybe --task t --instructions "$UNIT_FILE" --task-data "$UNIT_DATA" --mode local-only --project /p --harness claude --model '' --raw-launch 0
  expect_code 2 "$STATUS" "a bad --relaunch value should be a usage error"
  run_hook - --kind ship --relaunch 0 --task t --instructions "$UNIT_FILE" --task-data relative/dir --mode local-only --project /p --harness claude --model '' --raw-launch 0
  expect_code 2 "$STATUS" "a relative --task-data should be a usage error"
  cmp -s "$TMP_ROOT/unit/usage/brief.before" "$UNIT_FILE" || fail "a usage error changed the instruction file"
  pass "usage: --help prints the header, and a missing or malformed option is refused with status 2"
}

# use_template <template>: the launching cases that follow run with it. A
# change of template empties the work folder first, so a case never meets what
# the same case left under the template before; the code copy and the launch
# script without its Nexus line are kept.
TEMPLATE_IN_USE=''
use_template() {
  local entry
  TEMPLATE=$1
  CASE_NOTE=" [$1 template]"
  [ "$TEMPLATE_IN_USE" != "$1" ] || return 0
  TEMPLATE_IN_USE=$1
  for entry in "$TMP_ROOT"/*; do
    case ${entry##*/} in
      code | fm-spawn.upstream) ;;
      *) fm_test_remove_tree "$entry" ;;
    esac
  done
}

# The cases that launch a worker, and the cases that run the hook on its own.
LAUNCH_CASES='
  test_no_private_layer_is_byte_identical
  test_mode_off_is_byte_identical
  test_nexus_file_absent_behaves_as_upstream
  test_auto_adds_one_section_at_the_declared_level
  test_the_declared_level_alone_decides
  test_a_task_text_without_a_reasoned_line_stops_the_launch
  test_generated_sections_are_unchanged
  test_relaunch_adds_nothing
  test_relaunch_of_an_unsectioned_task_adds_nothing
  test_scout_is_untouched
  test_secondmate_launch_is_untouched
  test_malformed_setting_stops_the_launch
  test_strict_refuses_high_risk_outside_the_pipeline
'
HOOK_CASES='
  test_every_other_kind_and_relaunch_is_a_silent_no_op
  test_the_list_decides_tool_and_provider
  test_an_unusable_list_stops_every_other_tool
  test_a_second_mate_home_follows_its_primary
  test_launches_follow_the_list
  test_every_named_path_is_inside_the_task_data
  test_a_second_first_launch_keeps_the_section
  test_the_stop_for_the_line_names_where_it_looked
  test_unwritable_task_data_stops_the_launch
  test_a_folder_in_the_records_place_stops_the_launch
  test_home_and_project_lines_select_the_mode
  test_usage
'

# fm_test_run takes function names, so each launching case gets one function
# for each template, which sets the template and runs the case.
CASES=()
for template in $TEMPLATES; do
  for name in $LAUNCH_CASES; do
    eval "${name}_on_${template}() { use_template ${template}; ${name}; CASE_NOTE=''; }"
    CASES+=("${name}_on_${template}")
  done
done
# shellcheck disable=SC2086 # The list is split into its function names on purpose.
fm_test_run "${CASES[@]}" $HOOK_CASES
