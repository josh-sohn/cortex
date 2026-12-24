#!/usr/bin/env bash
# Tests for integration point IP1: the one line in bin/fm-spawn.sh and the
# script it runs, cortex/bin/cortex-spawn-hook.sh.
#
# What these pin: a ship worker's first launch gets exactly one quality
# section, at the level the quality script gives its task, and that section
# reaches the launch file the worker reads; every file the section sends the
# worker to, at every level and after a raise, is a copy inside the task's
# data folder; a relaunch, a scout and a
# secondmate launch are never touched and never read a quality setting; a
# malformed setting and the strict refusal stop the launch before anything is
# started; and a home with no private layer, a home whose mode is off, and a
# copy of this code without the Cortex file all launch exactly as the launch
# script does without its Cortex line.
#
# Every launch runs the real bin/fm-spawn.sh through upstream's spawn-world
# fixtures (tests/fixtures.sh): a fake terminal, a fake worktree pool, a
# throwaway user home and a lab home from bin/fm-lab-home.sh. No harness, no
# model, no network and no real home is touched. The private layer is always a
# temporary folder handed over through CORTEX_PRIVATE_DIR or
# CORTEX_PRIVATE_POINTER, so no test home ever holds config/cortex-private.
#
# The hook is never told which harness is launching, so every case that
# launches a worker runs three times: with the launch script's codex, claude
# and pi command templates in turn, named by the home's config/crew-harness,
# each time from an empty work folder. A template only builds the command the
# fake terminal is handed. The pi template looks for its executable first, so
# the stub folder holds a stand-in named pi that does nothing. The cases that
# run the hook on its own launch nothing and run once.
#
# A launch leaves two folders under the fixed path /tmp/fm-<task-id>, so every
# task id carries this run's process id and the exit trap removes them.
#
# Run from the repository root: bash cortex/tests/spawn-hook.test.sh
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/fixtures.sh"
# shellcheck source=bin/fm-brief-heading-lib.sh
. "$ROOT/bin/fm-brief-heading-lib.sh"

HOOK="$ROOT/cortex/bin/cortex-spawn-hook.sh"
QUALITY="$ROOT/cortex/bin/cortex-quality.sh"
IP_MARKER='cortex:IP1'
TMP_ROOT=$(fm_test_tmproot cortex-spawn-hook)
ID_PREFIX="cxh$$"

# Nothing from the caller's environment may point a run at a real private
# layer or other quality texts; each case sets what it needs.
unset CORTEX_PRIVATE_DIR CORTEX_PRIVATE_POINTER CORTEX_QUALITY_DIR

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

# --- fixtures --------------------------------------------------------------

# make_case <name> <id> <local-only|direct-PR|no-mistakes|scout> <task text>
# builds, at a path that depends only on <name>, a lab home whose registry
# holds the project, a project with one pooled worktree, a fake terminal, and
# a scaffolded and filled brief. Building the same case again replaces it.
# Sets CASE_DIR, HOME_DIR, PROJECT_DIR, POOL_DIR, FAKEBIN_DIR, TASK_DIR,
# BRIEF_FILE, LAUNCH_FILE and RECORD.
make_case() {
  local name=$1 id=$2 mode=$3 text=$4 content registry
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
  content=${content//'{FIRSTMATE_SPEC}'/Exercise the launch path.}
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
  OUT=$(ROOT="$code" CORTEX_PRIVATE_DIR="$dir" CORTEX_PRIVATE_POINTER="$pointer" \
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
  "$BASH" "$1/cortex/bin/cortex-quality.sh" render "$3" "$2" --task-data "$TASK_DIR" \
    --references "$TASK_DIR/quality" >/dev/null \
    || fail "the quality script could not render level $2 for the comparison"
  diff -r "$launched" "$TASK_DIR/quality" >/dev/null \
    || fail "the reference copies the launch left are not the quality script's for level $2"
}

# The level the quality script gives the scaffolded brief's task text.
script_level() {  # [private-dir]
  CORTEX_PRIVATE_DIR="${1:-}" "$BASH" "$QUALITY" floor --text "$CASE_DIR/brief.scaffolded" \
    | sed -n 's/^level=//p'
}

# placed <text>: the text with the path of this run's temporary folder
# written as <tmp>. A check that a word is not in a launch's output, or that a
# copy holds no unfilled placeholder, reads this text: both name paths under
# that folder, and a word in the name of a folder the run was given is not a
# word of the hook's.
placed() {
  local text=$1
  text=${text//"$TMP_ROOT"/<tmp>}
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

# --- a copy of this code, to launch with the Cortex file removed --------------

CODE="$TMP_ROOT/code"
mkdir -p "$CODE"
cp -R "$ROOT/bin" "$ROOT/cortex" "$ROOT/.agents" "$ROOT/docs" "$CODE/" || fail "the code copy was not made"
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
# without the Cortex file, or that plus the launch script without its line.
code_variant() {
  rm -f "$CODE/cortex/bin/cortex-spawn-hook.sh" "$CODE/bin/fm-spawn.sh"
  case $1 in
    hooked)
      cp -p "$HOOK" "$CODE/cortex/bin/cortex-spawn-hook.sh"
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
  pass "no private layer: the instruction file, the launch file and the output are byte-identical to a launch without the Cortex file"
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
  same_snapshot "$TMP_ROOT/snap/off/hooked" "$TMP_ROOT/snap/off/absent" "mode off against no Cortex file"
  cmp -s "$CASE_DIR/brief.scaffolded" "$TMP_ROOT/snap/off/hooked/brief.md" \
    || fail "under mode off the instruction file was changed"
  assert_absent "$TMP_ROOT/snap/off/hooked/quality.record" "under mode off a record was written"
  assert_no_grep quality "$TMP_ROOT/snap/off/hooked/task-data-listing" "under mode off something was copied into the task data folder"
  pass "mode off: the instruction file, the launch file and the output are byte-identical to a launch without the Cortex file"
}

test_cortex_file_absent_behaves_as_upstream() {
  local id p="$TMP_ROOT/private-absent"
  # A setting that would refuse this launch, and one that would stop any
  # launch that reads it: without the Cortex file neither is ever read.
  make_private "$p" 'default strict'
  id="$ID_PREFIX-absent-ship"
  compare_variants absent-ship "$id" local-only "$HIGH_TASK" "$p" absent upstream --mode local-only --yolo off
  cmp -s "$CASE_DIR/brief.scaffolded" "$BRIEF_FILE" || fail "without the Cortex file the instruction file was changed"
  assert_absent "$RECORD" "without the Cortex file a record was written"
  id="$ID_PREFIX-absent-pipeline"
  compare_variants absent-pipeline "$id" no-mistakes "$HIGH_TASK" "$p" absent upstream --mode no-mistakes --yolo off
  make_private "$p" 'default sometimes'
  id="$ID_PREFIX-absent-scout"
  compare_variants absent-scout "$id" scout "$HIGH_TASK" "$p" absent upstream --scout
  pass "Cortex file absent: ship and scout launches leave the same bytes and output as the launch script without its Cortex line"
}

# --- the automatic mode ----------------------------------------------------

test_auto_adds_one_section_at_the_script_level() {
  local p="$TMP_ROOT/private-auto" text level id n=0
  make_private "$p" 'default auto'
  for text in "$LOW_TASK" "$STANDARD_TASK" "$HIGH_TASK"; do
    n=$((n + 1))
    id="$ID_PREFIX-auto$n"
    make_case "auto$n" "$id" no-mistakes "$text"
    level=$(script_level)
    launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode no-mistakes --yolo off
    expect_code 0 "$STATUS" "auto ($text): the launch should succeed"$'\n'"$OUT"
    expected_brief "$ROOT" "$level" "$CASE_DIR/brief.expected"
    cmp -s "$CASE_DIR/brief.expected" "$BRIEF_FILE" \
      || fail "auto ($text): the instruction file is not the brief plus the quality script's $level section"
    assert_equals 1 "$(quality_headings "$BRIEF_FILE")" "auto ($text): quality sections in the instruction file"
    assert_equals 1 "$(quality_headings "$LAUNCH_FILE")" "auto ($text): quality sections in the launch file"
    assert_grep "# Quality: $level" "$LAUNCH_FILE" "auto ($text): the launch file lacks the $level section"
    assert_no_grep "$ROOT/cortex/quality" "$LAUNCH_FILE" \
      "auto ($text): the launch file names the code root's quality folder, which a worker's file tools are not granted"
    assert_contains "$OUT" "quality level $level added to the instructions of $id (mode auto from default)" \
      "auto ($text): the launch did not say which level it chose"
    assert_equals "level=$level" "$(sed -n '1p' "$RECORD")" "auto ($text): the record's level"
    assert_grep 'delivery=no-mistakes' "$RECORD" "auto ($text): the record lacks the delivery mode"
    assert_grep 'home=main' "$RECORD" "auto ($text): the record lacks the home id"
    assert_not_contains "$(placed "$OUT")" 'notice: cortex-spawn-hook' "auto ($text): a pipeline launch was warned about"
  done
  assert_equals 'low standard high' \
    "$(for n in 1 2 3; do sed -n 's/^level=//p' "$TMP_ROOT/auto$n/home/data/$ID_PREFIX-auto$n/quality.record"; done | tr '\n' ' ' | sed 's/ $//')" \
    "the three task texts should have covered all three levels"
  pass "auto: the section is present once, in the instruction file and the launch file, at the level the quality script gives the task (low, standard and high)"
}

test_auto_named_high_risk_path_gets_the_high_text() {
  local p="$TMP_ROOT/private-path" id="$ID_PREFIX-path" text named
  text='Rename the helper in services/ledger/format.ts.'
  make_private "$p" 'default auto'
  make_case path "$id" local-only "$text"
  assert_not_equals high "$(script_level "$p")" "before the path is listed the task should not be high"
  # The private rules list the folder as a path rule, and the task text names
  # a file under it. There is no diff yet, so the name is all there is.
  printf '%s\n' 'high path ledger-service (^|/)services/ledger/' > "$p/quality-rules"
  assert_equals high "$(script_level "$p")" "the quality script should give the named path the high level"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "a high-risk task under auto still launches"$'\n'"$OUT"
  expected_brief "$ROOT" high "$CASE_DIR/brief.expected"
  cmp -s "$CASE_DIR/brief.expected" "$BRIEF_FILE" || fail "the task that names a listed path did not get the high text"
  assert_equals 1 "$(quality_headings "$LAUNCH_FILE")" "quality sections in the launch file"
  assert_grep '# Quality: high' "$LAUNCH_FILE" "the launch file lacks the high section"
  # The quality script's line for a path the text names, the record and the
  # launch's own reason agree on the rule and the path.
  named='match=high named-path ledger-service: services/ledger/format.ts'
  assert_equals "$named" \
    "$(CORTEX_PRIVATE_DIR="$p" "$BASH" "$QUALITY" floor --text "$CASE_DIR/brief.scaffolded" | grep '^match=')" \
    "the quality script's match lines for the task text"
  assert_equals "$named" "$(grep '^match=' "$RECORD")" "the record should hold the quality script's match line as printed"
  assert_contains "$OUT" "its task text names a path that matches the high rule ledger-service: services/ledger/format.ts" \
    "the launch did not say which named path made the task high"
  assert_contains "$OUT" "notice: cortex-spawn-hook: $id is high risk and ships in delivery mode local-only" \
    "auto should warn that high-risk work is skipping the pipeline"

  # Under strict a named path refuses the launch outside the pipeline, like a
  # risky word, and the refusal gives the path as the reason.
  unit_case path-strict 'Bump the runner image in .github/workflows/release.yml.'
  make_private "$TMP_ROOT/private-path-strict" 'default strict'
  run_hook_as "$TMP_ROOT/private-path-strict" ship 0 local-only
  expect_code 1 "$STATUS" "strict should refuse a task that names a high-risk path outside the pipeline"
  assert_contains "$ERR" "this task is high because its task text names a path that matches the high rule ci: .github/workflows/release.yml" \
    "the refusal should give the named path as the reason"
  cmp -s "$TMP_ROOT/unit/path-strict/brief.before" "$UNIT_FILE" || fail "the refusal changed the instruction file"
  assert_absent "$UNIT_DATA/quality.record" "the refusal wrote a record"
  pass "a task whose text names a listed high-risk path gets the high text, with the path in the record and the reason; auto warns and strict refuses outside the pipeline"
}

test_generated_sections_are_unchanged() {
  local p="$TMP_ROOT/private-sections" mode id v f base hooked heading added
  make_private "$p" 'default auto'
  for mode in local-only no-mistakes; do
    id="$ID_PREFIX-sec-$mode"
    for v in absent hooked; do
      make_case "sections-$mode" "$id" "$mode" "$HIGH_TASK"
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
  make_case relaunch "$id" local-only "$STANDARD_TASK"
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
  assert_not_contains "$(placed "$OUT")" 'cortex-spawn-hook:' "the relaunch should print nothing from the hook"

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
  pass "scout: the instruction file, the launch file and the output are byte-identical to a launch without the Cortex file, and no quality setting is read"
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
  assert_not_contains "$(placed "$OUT")" 'cortex-spawn-hook:' "the secondmate launch should print nothing from the hook"
  pass "secondmate: the launch reads no quality setting, and the charter stays as it was"
}

# The hook run on its own, as the launch script runs it. <private> is `-` for
# no private layer, or the folder. Sets OUT, ERR and STATUS.
run_hook() {  # <private> <hook args...>
  local dir=$1
  shift
  [ "$dir" != - ] || dir=''
  OUT=$(CORTEX_PRIVATE_DIR="$dir" FM_HOME="$UNIT_HOME" "$BASH" "$HOOK" "$@" 2> "$TMP_ROOT/hook.err")
  STATUS=$?
  ERR=$(cat "$TMP_ROOT/hook.err")
}

# unit_case <name> <task text>: an instruction file and a task data folder
# beside a home that has no private layer of its own. Sets UNIT_HOME,
# UNIT_FILE and UNIT_DATA.
unit_case() {
  UNIT_HOME="$TMP_ROOT/unit/$1/home"
  UNIT_DATA="$UNIT_HOME/data/task"
  UNIT_FILE="$UNIT_DATA/brief.md"
  fm_test_remove_tree "$TMP_ROOT/unit/$1"
  mkdir -p "$UNIT_DATA" "$UNIT_HOME/config"
  printf '# Task\n## Captain'"'"'s intent\n%s\n\n## Firstmate spec\nDo it.\n\n# Rules\n1. Report status.\n' "$2" > "$UNIT_FILE"
  cp "$UNIT_FILE" "$TMP_ROOT/unit/$1/brief.before"
}

run_hook_as() {  # <private> <kind> <relaunch> <mode>
  run_hook "$1" --kind "$2" --relaunch "$3" --task unit-task --instructions "$UNIT_FILE" \
    --task-data "$UNIT_DATA" --mode "$4" --project /projects/payments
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

# --- every file the section names is one the worker may read ----------------

# The absolute paths a text names: each run that starts with a slash where a
# word starts. Backticks, quotes and brackets around a path end it, and
# punctuation after it is dropped.
absolute_paths() {  # <file>
  sed -e "s/[][\`\"()<>']/ /g" "$1" | tr -s '[:space:]' '\n' | grep '^/' | sed 's/[.,;:]*$//' | sort -u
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
  local p="$TMP_ROOT/private-names" text level levels='' n=0 section path high_text
  make_private "$p" 'default auto'
  for text in "$LOW_TASK" "$STANDARD_TASK" "$HIGH_TASK"; do
    n=$((n + 1))
    unit_case "names$n" "$text"
    run_hook_as "$p" ship 0 local-only
    expect_code 0 "$STATUS" "names ($text): the hook should succeed: $ERR"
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
    # A worker that raises its level follows the high text, so one of the
    # copies the section leads to must be it.
    high_text=''
    while IFS= read -r path; do
      if fm_brief_heading_present "$path" '# Quality: high'; then
        high_text=$path
      fi
    done < "$REACHED_FILE"
    [ -n "$high_text" ] || fail "level $level: the section leads to no copy of the high text, so a raise would leave the task data folder"
  done
  assert_equals 'low standard high ' "$levels" "the three task texts should have covered all three levels"
  pass "every path a section names, at every level and in the high text a raise leads to, is inside the task data folder or is the quality script"
}

# --- stopping the launch ---------------------------------------------------

test_malformed_setting_stops_the_launch() {
  local p="$TMP_ROOT/private-bad" id="$ID_PREFIX-bad" pointer="$TMP_ROOT/pointer-bad"
  make_private "$p" 'default auto' 'project project auot'
  make_case bad "$id" local-only "$STANDARD_TASK"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a malformed quality.conf did not stop the launch"$'\n'"$OUT"
  assert_equals 1 "$(printf '%s\n' "$OUT" | grep -c .)" "a malformed setting should stop the launch with one line"$'\n'"$OUT"
  assert_contains "$OUT" "error: cortex-spawn-hook: launch of $id stopped: " "the message should say the launch stopped"
  assert_contains "$OUT" "$p/quality.conf" "the message should name the settings file"
  assert_contains "$OUT" 'auot' "the message should name the word at fault"
  assert_nothing_started "$id" "malformed quality.conf"

  # A pointer that does not name a folder is an error, never a silent off.
  printf 'relative/private\n' > "$pointer"
  make_case bad "$id" local-only "$STANDARD_TASK"
  launch "$ROOT" "pointer:$pointer" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a malformed pointer did not stop the launch"$'\n'"$OUT"
  assert_equals 1 "$(printf '%s\n' "$OUT" | grep -c .)" "a malformed pointer should stop the launch with one line"$'\n'"$OUT"
  assert_contains "$OUT" "error: cortex-spawn-hook: launch of $id stopped: " "the message should say the launch stopped"
  assert_contains "$OUT" "$pointer" "the message should name the pointer file"
  assert_nothing_started "$id" "malformed pointer"

  # So are a malformed rule and a task text that declares two levels.
  make_private "$p" 'default auto'
  printf '%s\n' 'urgent word bad-class anything' > "$p/quality-rules"
  make_case bad "$id" local-only "$STANDARD_TASK"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a malformed rule did not stop the launch"$'\n'"$OUT"
  assert_contains "$OUT" "error: cortex-spawn-hook: launch of $id stopped: " "the message should say the launch stopped"
  assert_contains "$OUT" "$p/quality-rules" "the message should name the rules file"
  assert_contains "$OUT" 'urgent' "the message should name the word at fault"
  assert_nothing_started "$id" "malformed rule"
  rm -f "$p/quality-rules"
  make_case bad "$id" local-only "$STANDARD_TASK"$'\n''Quality: low - wording only'$'\n''Quality: high - or not'
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  [ "$STATUS" -ne 0 ] || fail "a task text with two Quality: lines did not stop the launch"$'\n'"$OUT"
  assert_contains "$OUT" "error: cortex-spawn-hook: launch of $id stopped: " "the message should say the launch stopped"
  assert_contains "$OUT" "$BRIEF_FILE" "the message should name the instruction file whose task text is at fault"
  assert_nothing_started "$id" "two declarations"
  pass "malformed setting, pointer, rule or declaration: the launch stops with one clear message and starts nothing"
}

test_strict_refuses_high_risk_outside_the_pipeline() {
  local p="$TMP_ROOT/private-strict" id mode
  make_private "$p" 'default auto' 'project project strict'
  for mode in local-only direct-PR; do
    id="$ID_PREFIX-strict-$mode"
    make_case "strict-$mode" "$id" "$mode" "$HIGH_TASK"
    launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode "$mode" --yolo off
    [ "$STATUS" -ne 0 ] || fail "strict launched a high-risk task in $mode"$'\n'"$OUT"
    assert_equals 1 "$(printf '%s\n' "$OUT" | grep -c .)" "strict ($mode): the refusal should be one line"$'\n'"$OUT"
    assert_contains "$OUT" "error: cortex-spawn-hook: launch of $id stopped: quality mode strict (project project) refuses a high-risk task in delivery mode $mode, which does not run the validation pipeline" \
      "strict ($mode): the refusal should give the mode, its source and the delivery mode"
    assert_contains "$OUT" "this task is high because its task text matches the high rule migration: migration" \
      "strict ($mode): the refusal should say why the task is high"
    assert_nothing_started "$id" "strict refusal in $mode"
  done

  # The same task goes through under the pipeline, with the high text.
  id="$ID_PREFIX-strict-pipeline"
  make_case strict-pipeline "$id" no-mistakes "$HIGH_TASK"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode no-mistakes --yolo off
  expect_code 0 "$STATUS" "strict: a high-risk task in no-mistakes should launch"$'\n'"$OUT"
  assert_equals 1 "$(quality_headings "$LAUNCH_FILE")" "strict: quality sections in the pipeline launch file"
  assert_grep '# Quality: high' "$LAUNCH_FILE" "strict: the pipeline launch file lacks the high section"

  # A task that is not high launches in a mode without the pipeline, at
  # strict's minimum of standard even when its words say low.
  id="$ID_PREFIX-strict-low"
  make_case strict-low "$id" local-only "$LOW_TASK"
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "strict: a low-risk task in local-only should launch"$'\n'"$OUT"
  assert_grep '# Quality: standard' "$LAUNCH_FILE" "strict: the minimum of standard was not applied"
  assert_grep 'floor=low' "$RECORD" "strict: the record should keep the level the words implied"

  # A reasoned declaration corrects the level, and the launch goes through.
  id="$ID_PREFIX-strict-declared"
  make_case strict-declared "$id" local-only "$HIGH_TASK"$'\n''Quality: standard - the table is a scratch copy nobody reads'
  launch "$ROOT" "$p" "$id" "$PROJECT_DIR" --mode local-only --yolo off
  expect_code 0 "$STATUS" "strict: a reasoned lower level should launch"$'\n'"$OUT"
  assert_grep '# Quality: standard' "$LAUNCH_FILE" "strict: the declared level was not rendered"
  assert_grep 'reason=the table is a scratch copy nobody reads' "$RECORD" "strict: the record should keep the reason"
  pass "strict: a high-risk task in local-only or direct-PR is refused with the reason and starts nothing; no-mistakes, a lower level and a reasoned declaration launch"
}

# --- the hook on its own ---------------------------------------------------

test_a_second_first_launch_keeps_the_section() {
  local p="$TMP_ROOT/private-again"
  make_private "$p" 'default auto'
  unit_case again "$STANDARD_TASK"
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
  unit_case again-strict "$LOW_TASK"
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
  pass "a first launch tried again: the section already there stands, nothing is rewritten, and strict still refuses a high one outside the pipeline"
}

test_unwritable_task_data_stops_the_launch() {
  local p="$TMP_ROOT/private-record"
  make_private "$p" 'default auto'
  unit_case record "$STANDARD_TASK"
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
  assert_contains "$ERR" "error: cortex-spawn-hook: launch of unit-task stopped: " "the message should say the launch stopped"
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
  assert_contains "$ERR" "error: cortex-spawn-hook: launch of unit-task stopped: the section # Quality: standard was added to $UNIT_FILE, but $UNIT_DATA/quality.record could not be written" \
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
    unit_case "record-$kind" "$STANDARD_TASK"
    if [ "$kind" = folder ]; then
      mkdir "$UNIT_DATA/quality.record"
    else
      mkdir "$TMP_ROOT/unit/record-$kind/elsewhere"
      ln -s "$TMP_ROOT/unit/record-$kind/elsewhere" "$UNIT_DATA/quality.record"
    fi
    run_hook_as "$p" ship 0 local-only
    expect_code 1 "$STATUS" "a $kind where the record belongs should stop the launch"
    assert_equals "1|" "$(printf '%s\n' "$ERR" | grep -c .)|$OUT" "$kind: the stop should be one line and nothing else"$'\n'"$ERR"
    assert_contains "$ERR" "error: cortex-spawn-hook: launch of unit-task stopped: '$UNIT_DATA/quality.record', where the quality record belongs, is a folder" \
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
  unit_case lines "$STANDARD_TASK"
  run_hook_as "$p" ship 0 no-mistakes
  expect_code 0 "$STATUS" "the main home's line should apply: $ERR"
  assert_contains "$OUT" 'quality level standard added to the instructions of unit-task (mode auto from home main)' \
    "the main home should resolve through its home line"
  assert_grep 'project=payments' "$UNIT_DATA/quality.record" "the record should name the project folder's last component"

  # A second mate's home is known by the id in its marker.
  unit_case lines-mate "$STANDARD_TASK"
  printf 'docs-mate\n' > "$UNIT_HOME/.fm-secondmate-home"
  run_hook_as "$p" ship 0 no-mistakes
  expect_code 0 "$STATUS" "the second mate's line should apply: $ERR"
  assert_contains "$OUT" 'quality level high added to the instructions of unit-task (mode strict from home docs-mate): the minimum for home docs-mate is high' \
    "a second mate's home should resolve through its own line"
  assert_grep 'home=docs-mate' "$UNIT_DATA/quality.record" "the record should name the second mate's home id"

  # A marker that cannot be trusted stops the launch only when a quality.conf
  # exists, because only then can a home line apply.
  unit_case lines-broken "$STANDARD_TASK"
  printf '../escape\n' > "$UNIT_HOME/.fm-secondmate-home"
  run_hook_as "$p" ship 0 no-mistakes
  expect_code 1 "$STATUS" "an unusable home marker should stop the launch when a quality.conf exists"
  assert_contains "$ERR" "error: cortex-spawn-hook: launch of unit-task stopped: " "the message should say the launch stopped"
  assert_contains "$ERR" "$UNIT_HOME/.fm-secondmate-home" "the message should name the marker"
  cmp -s "$TMP_ROOT/unit/lines-broken/brief.before" "$UNIT_FILE" || fail "the stopped run changed the instruction file"
  run_hook_as - ship 0 no-mistakes
  assert_equals "0||" "$STATUS|$OUT|$ERR" "with no private layer an unusable home marker changes nothing"

  # The pointer in the home's own config folder is the one a real home uses.
  unit_case lines-pointer "$STANDARD_TASK"
  mkdir -p "$TMP_ROOT/unit/lines-pointer/pointer-config"
  printf '%s\n' "$p" > "$TMP_ROOT/unit/lines-pointer/pointer-config/cortex-private"
  OUT=$(FM_HOME="$UNIT_HOME" FM_CONFIG_OVERRIDE="$TMP_ROOT/unit/lines-pointer/pointer-config" \
    "$BASH" "$HOOK" --kind ship --relaunch 0 --task unit-task --instructions "$UNIT_FILE" \
    --task-data "$UNIT_DATA" --mode no-mistakes --project /projects/payments 2>&1)
  STATUS=$?
  expect_code 0 "$STATUS" "a pointer in the config folder should be followed: $OUT"
  assert_contains "$OUT" '(mode auto from home main)' "the pointer in the config folder was not followed"
  pass "the home line for main or for a second mate's id, and the project folder's name, select the mode; an unusable home marker stops the launch only when a quality.conf exists"
}

test_usage() {
  unit_case usage "$STANDARD_TASK"
  run_hook - --help
  expect_code 0 "$STATUS" "--help should exit 0"
  assert_contains "$OUT" 'Usage: cortex-spawn-hook.sh --kind <kind> --relaunch <0|1> --task <id>' "--help should print the usage"
  assert_equals '# cortex-spawn-hook.sh - adds the quality section to a ship worker'"'"'s instructions when the worker is first launched.' \
    "$(sed -n '2p' "$HOOK")" "line 2 should be the one-sentence summary the launcher prints"
  run_hook - --kind ship --relaunch 0
  expect_code 2 "$STATUS" "a missing option should be a usage error"
  assert_contains "$ERR" 'cortex-spawn-hook: --task is required' "a missing option should be named"
  run_hook - --kind ship --relaunch maybe --task t --instructions "$UNIT_FILE" --task-data "$UNIT_DATA" --mode local-only --project /p
  expect_code 2 "$STATUS" "a bad --relaunch value should be a usage error"
  run_hook - --kind ship --relaunch 0 --task t --instructions "$UNIT_FILE" --task-data relative/dir --mode local-only --project /p
  expect_code 2 "$STATUS" "a relative --task-data should be a usage error"
  cmp -s "$TMP_ROOT/unit/usage/brief.before" "$UNIT_FILE" || fail "a usage error changed the instruction file"
  pass "usage: --help prints the header, and a missing or malformed option is refused with status 2"
}

# use_template <template>: the launching cases that follow run with it. A
# change of template empties the work folder first, so a case never meets what
# the same case left under the template before; the code copy and the launch
# script without its Cortex line are kept.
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
  test_cortex_file_absent_behaves_as_upstream
  test_auto_adds_one_section_at_the_script_level
  test_auto_named_high_risk_path_gets_the_high_text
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
  test_every_named_path_is_inside_the_task_data
  test_a_second_first_launch_keeps_the_section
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
