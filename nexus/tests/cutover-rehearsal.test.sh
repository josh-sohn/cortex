#!/usr/bin/env bash
# nexus/tests/cutover-rehearsal.test.sh - rehearses the cutover to Nexus, every update route after it, the activation steps, the review of an upstream update, and the way back.
#
# Run from the repository root: bash nexus/tests/cutover-rehearsal.test.sh
# Offline, about two minutes. It needs this checkout's full history, because
# the stand-in for the original repository is cut from it.
#
# The rehearsal builds a disposable installation in a temporary folder
# (nexus/tests/cutover-rehearsal-fixture.sh owns its shape and the isolation
# of this shell) and then does what the runbook pages tell a person to do:
# nexus/docs/cutover.md and the pages in PAGES below. Each step is read out
# of its page and run as written, in the primary home's folder unless the
# page says otherwise, by that home's own scripts: the updater a step runs is
# the installed home's bin/fm-update.sh, not this checkout's. A page that
# tells the operator to type its commands with FM_HOME set has every one of
# its blocks run that way, naming the home that page says (FM_HOME_PAGES
# below); every other block runs with the variable unset. The steps of
# the maintenance and upstream review pages run in a development copy of the
# Nexus stand-in instead, where a block that runs nexus/tests/run.sh runs
# the named tests of that copy. The last case fails when a page holds a
# command block the rehearsal did not run. One more block is read and run
# the same way from a reference page, nexus/docs/private-layer.md: the
# command that installs the pre-push hook, which no runbook page repeats.
#
# A command block is the fenced block directly under one of two markers:
#   <!-- rehearsed: <name> -->      run here, as written
#   <!-- not rehearsed: <kind> -->  not run: <kind> is github, for a block
#                                   that asks or changes the hosted
#                                   repository, or pipeline, for one that runs
#                                   the validation pipeline's command or
#                                   changes its settings. The last case holds
#                                   every line of such a block to its kind, so
#                                   the marker cannot excuse anything else.
#
# Installations, all following the same two stand-in repositories:
#   main       the cutover as written, then every route, then the way back
#   control    the same cutover without the git settings of steps 7 and 8, to
#              show that those settings change nothing a script does
#   late       built after the original moved past the commit Nexus is based
#              on: the catch-up is skipped and the update goes straight to Nexus
#   overshoot  the same moment with the catch-up run anyway: the cutover is
#              refused, which is why step 4 checks first
#   plain      a fresh installation taken through the cutover, the doctor, a
#              later update and the way back, beside the next one
#   third      the same with a third remote on its primary, named as the
#              validation pipeline names the one it adds: every step must
#              print and do the same as in plain, and none may touch that
#              remote or its branches
#   cloned     never a Firstmate home: its primary is a clone of the Nexus
#              stand-in, so there is no cutover, and the doctor, the update
#              notice, the update and the status report all follow its origin
#
# The two steps that name the homes' herdr workspaces run against the stand-in
# for herdr of nexus/tests/herdr-lib.sh, put on the PATH for them alone. The two
# that switch the sidebar on and off run against the one of
# nexus/tests/sidebar-lib.sh in the same way. The two of the new laptop's page
# run with a folder of the rehearsal's as the person's own, HOME.
#
# Not rehearsed: restarting live second mates (the installations have none, so
# no terminal session is involved), a second-mate home on another machine, and
# the branch rule on the hosted Nexus repository.
#
# Set NEXUS_REHEARSAL_INSTALLED and NEXUS_REHEARSAL_LAGGING to rehearse from
# chosen commits (the fixture's header owns them), and NEXUS_REHEARSAL_KEEP=1
# to keep the temporary folder. Prints one line per case and exits non-zero
# when any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
# The runbook pages, by file name under nexus/docs/. A step is read from the
# page on_page chose last.
PAGES='cutover activation new-laptop second-mates maintenance upstream-review'
PAGE=cutover
RUNBOOK=$ROOT/nexus/docs/cutover.md

on_page() {  # <page>
  PAGE=$1
  RUNBOOK=$ROOT/nexus/docs/$1.md
}

WORLD=$(mktemp -d "${TMPDIR:-/tmp}/nexus-rehearsal.XXXXXX")
WORLD=$(CDPATH='' cd -P -- "$WORLD" && pwd -P)
# The fixture may add a link folder outside WORLD; it goes or stays with it.
if [ "${NEXUS_REHEARSAL_KEEP:-0}" = 1 ]; then
  trap 'printf "# kept %s\n" "$WORLD" ${TEST_ADDRESS_LINK:+"$TEST_ADDRESS_LINK"}; sidebar_stand_in_stop' EXIT
else
  trap 'rm -rf "$WORLD" ${TEST_ADDRESS_LINK:+"$TEST_ADDRESS_LINK"}; sidebar_stand_in_stop' EXIT
fi

# shellcheck source=nexus/tests/cutover-rehearsal-fixture.sh
. "$ROOT/nexus/tests/cutover-rehearsal-fixture.sh"
# shellcheck source=nexus/tests/herdr-lib.sh
. "$ROOT/nexus/tests/herdr-lib.sh"
# shellcheck source=nexus/tests/sidebar-lib.sh
. "$ROOT/nexus/tests/sidebar-lib.sh"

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
  case $2 in *"$WORLD"*) ;; *) text=${text//"$WORLD"/<tmp>} ;; esac
  ! has "$text" "$2"
}
# line_has <text> <first> <second>: one line of the text holds both. The
# rehearsal owns the runbook, so the lines nexus/docs/cutover.md quotes are
# matched as quoted; any other line of the updater, the doctor or the update
# notice is matched by its check or home and what it names, never by wording.
line_has() { printf '%s\n' "$1" | grep -F -e "$2" | grep -q -F -e "$3"; }
fails() { ! "$@" >/dev/null 2>&1; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
expect() {  # <what> <command>...
  "${@:2}" || CASE_ERRORS="$CASE_ERRORS; $1"
}
finish() {  # <case>
  if [ -z "$CASE_ERRORS" ]; then pass "$1"; else fail "$1:${CASE_ERRORS#;}"; fi
  CASE_ERRORS=
}

OUT=
RC=
RAN=' '

# The pages that tell the operator to type every command with FM_HOME set, as
# a worker's shell has it exported, and each names the home: the primary's
# folder on the cutover and second-mate pages; on the activation page the
# home the command is meant for, which is the home a block is handed as
# ONE_HOME, the home a block is run in, and the primary otherwise. step and
# its callers pass the variable, and RAN_WITHOUT_FM_HOME lists every block of
# such a page that ran without it.
FM_HOME_PAGES='cutover activation second-mates'
RAN_WITHOUT_FM_HOME=

page_asks_for_fm_home() {  # [<page>]
  case " $FM_HOME_PAGES " in *" ${1:-$PAGE} "*) return 0 ;; esac
  return 1
}

# A page asks when it tells the operator to type its commands, all of them,
# with the variable set. One command's own note, as the maintenance page has
# for the status report, is not such a sentence.
page_text_asks_for_fm_home() {  # <page>
  # shellcheck disable=SC2016  # backticks are Markdown here
  grep -q -E 'commands? of this page.*`FM_HOME` set' "$ROOT/nexus/docs/$1.md"
}

# The command block directly under the marker <!-- rehearsed: <name> --> in the runbook.
runbook_block() {  # <name>
  awk -v marker="<!-- rehearsed: $1 -->" '
    $0 == marker { fence = NR + 1; next }
    NR == fence && /^```/ { inside = 1; next }
    inside && /^```/ { exit }
    inside { print }
  ' "$RUNBOOK"
}

# Every command block of the runbook in order: its marker name, NOT:<kind>:<line>
# for a block marked as not rehearsed, or UNMARKED:<line> when no marker stands
# directly above it.
runbook_blocks() {
  awk '
    /^```/ {
      if (inside) { inside = 0 } else { inside = 1; print (name != "" ? name (kind ? ":" NR : "") : "UNMARKED:" NR) }
      name = ""
      kind = 0
      next
    }
    inside { next }
    /^<!-- rehearsed: [a-z-]+ -->$/ { name = $3; kind = 0; next }
    /^<!-- not rehearsed: [a-z]+ -->$/ { name = "NOT:" $4; kind = 1; next }
    { name = ""; kind = 0 }
  ' "$RUNBOOK"
}

# The lines of the command block whose opening fence is on that line.
block_at() {  # <line>
  awk -v fence="$1" 'NR > fence && /^```/ { exit } NR > fence { print }' "$RUNBOOK"
}

# Run one runbook block as written, in a folder.
step_in() {  # <folder> <block> [NAME=value...]
  local block arg named=0
  block=$(runbook_block "$2")
  if [ -z "$block" ]; then
    OUT="the runbook has no block named $2"
    RC=127
    return 0
  fi
  RAN="$RAN$PAGE/$2 "
  for arg in "${@:3}"; do
    case $arg in FM_HOME=?*) named=1 ;; esac
  done
  if page_asks_for_fm_home && [ "$named" -eq 0 ]; then
    RAN_WITHOUT_FM_HOME="$RAN_WITHOUT_FM_HOME $PAGE/$2"
  fi
  OUT=$(cd "$1" && env "${@:3}" bash -euo pipefail -c "$block" 2>&1)
  RC=$?
}

# Run one runbook block as written, in an installation's primary home, with
# FM_HOME naming the home its page says when the page asks for one.
step() {  # <installation> <block> [NAME=value...]
  local primary meant arg
  primary=$(primary_of "$1")
  if ! page_asks_for_fm_home; then
    step_in "$primary" "${@:2}"
    return 0
  fi
  meant=$primary
  if [ "$PAGE" = activation ]; then
    for arg in "${@:3}"; do
      case $arg in ONE_HOME=?*) meant=${arg#ONE_HOME=} ;; esac
    done
  fi
  step_in "$primary" "$2" "FM_HOME=$meant" "${@:3}"
}

# A command typed by hand in a folder.
typed() {  # <folder> <command>...
  OUT=$(cd "$1" && "${@:2}" 2>&1)
  RC=$?
}

# OUT with an installation's own folder replaced, so two installations compare.
normalized() {  # <installation>
  printf '%s\n' "$OUT" | sed "s|$WORLD/$1|<installation>|g"
}

refs_of() {  # <repository>
  git -C "$1" for-each-ref --format='%(refname) %(objectname)'
}

holds() {  # <repository> <commit>: its checkout contains the commit
  git -C "$1" merge-base --is-ancestor "$2" HEAD 2>/dev/null
}

no_home_holds() {  # <installation> <commit>
  local id
  ! holds "$(primary_of "$1")" "$2" || return 1
  for id in $REHEARSAL_MATES; do
    ! holds "$(mate_home "$1" "$id")" "$2" || return 1
  done
}

# "<home> <path>" for every private entry that differs between two snapshots.
changed_paths() {  # <before> <after>
  diff <(printf '%s\n' "$1") <(printf '%s\n' "$2") | awk '/^[<>]/ { print $2, $4 }' | LC_ALL=C sort -u
}

same_entries() {  # <before> <after> <path pattern>
  [ "$(printf '%s\n' "$1" | grep -E "$3")" = "$(printf '%s\n' "$2" | grep -E "$3")" ]
}

# The update notice the watcher runs, asked now instead of on its interval.
notice() {  # <installation>
  typed "$(primary_of "$1")" env FM_TOOL_UPDATE_INTERVAL=0 bin/fm-tool-update-check.sh check
}

# The second-mate sync a session start runs for every live second mate, and a
# relaunch repeats for its own home: follow the primary's commit, fetch nothing.
# A record without a window keeps the sweep to its git half.
mate_sync() {  # <installation>
  local primary id
  primary=$(primary_of "$1")
  for id in $REHEARSAL_MATES; do
    printf 'kind=secondmate\nhome=%s\n' "$(mate_home "$1" "$id")" > "$primary/state/$id.meta"
  done
  # shellcheck disable=SC2016  # the home's own shell expands these, not this one
  typed "$primary" bash -c '
    set -u
    FM_ROOT=$PWD
    FM_HOME=$PWD
    . bin/fm-ff-lib.sh
    commit=$(primary_head_commit "$FM_ROOT") || exit 1
    FF_NUDGE_WINDOWS=""
    FF_SEEN_HOMES=""
    sweep_live_secondmate_metas "$FM_HOME/state" "$commit" yes "$FM_HOME/data/secondmates.md"
  '
  for id in $REHEARSAL_MATES; do
    rm -f "$primary/state/$id.meta"
  done
}

nexus_tip() { head_of "$WORLD/nexus.git" main; }

# --- the installation and its cutover --------------------------------------

test_fixture_is_an_installation_that_has_run_for_a_while() {
  local primary linked clone slot home id
  primary=$(primary_of main)
  linked=$(mate_home main linked)
  clone=$(mate_home main clone)
  slot=$(mate_home main slot)
  expect "the primary is on main" [ "$(git -C "$primary" symbolic-ref --short HEAD)" = main ]
  expect "the primary is at the installed commit" [ "$(head_of "$primary")" = "$REHEARSAL_INSTALLED" ]
  expect "the primary's only remote is origin, the original" \
    [ "$(git -C "$primary" remote):$(git -C "$primary" remote get-url origin)" = "origin:$WORLD/original.git" ]
  expect "the linked copy shares the primary's repository" \
    [ "$(git -C "$linked" rev-parse --path-format=absolute --git-common-dir)" = "$primary/.git" ]
  expect "the linked copy is detached" fails git -C "$linked" symbolic-ref -q HEAD
  expect "the clone has a repository of its own" [ -d "$clone/.git" ]
  expect "the clone's origin is the primary's path" [ "$(git -C "$clone" remote get-url origin)" = "$primary" ]
  expect "the clone is on main at the lagging commit" \
    [ "$(git -C "$clone" symbolic-ref --short HEAD):$(head_of "$clone")" = "main:$REHEARSAL_LAGGING" ]
  expect "the slot home shares the primary's repository" \
    [ "$(git -C "$slot" rev-parse --path-format=absolute --git-common-dir)" = "$primary/.git" ]
  expect "the slot home sits in the pool named after the origin address" \
    [ "$slot" = "$WORLD/main/pool/.treehouse/$POOL_AT_START/3/firstmate" ]
  for id in primary $REHEARSAL_MATES; do
    home=$primary
    [ "$id" = primary ] || home=$(mate_home main "$id")
    expect "$id is a clean checkout" [ -z "$(git -C "$home" status --porcelain)" ]
    expect "$id holds no Nexus code yet" absent "$home/nexus"
    expect "$id has a project clone with unlanded work" [ -f "$home/projects/sample/notes.txt" ]
  done
  expect "Nexus is the original plus Nexus-only commits" \
    git -C "$WORLD/nexus.git" merge-base --is-ancestor "$REHEARSAL_BASE" main
  expect "the original does not hold Nexus" fails git -C "$WORLD/original.git" cat-file -e "$(nexus_tip)"
  finish "the disposable installation has a primary on the original and one second-mate home of each kind: linked copy, clone, pool slot"
}

test_cutover_takes_every_home_to_nexus() {
  local id inst
  for inst in main control; do
    step "$inst" preflight
    expect "$inst step 1: exit $RC" [ "$RC" -eq 0 ]
    step "$inst" add-remote "NEXUS_URL=$WORLD/nexus.git"
    expect "$inst step 2: exit $RC" [ "$RC" -eq 0 ]
    expect "$inst step 2 moved no home" all_homes_at_start "$inst"
    step "$inst" contained
    expect "$inst step 3: Nexus contains the home's commit (exit $RC)" [ "$RC" -eq 0 ]
    step "$inst" catch-up-check
    expect "$inst step 4: the original's head is part of Nexus (exit $RC)" [ "$RC" -eq 0 ]
    step "$inst" catch-up
    expect "$inst step 4: catch-up exit $RC" [ "$RC" -eq 0 ]
    expect "$inst step 4: no home skipped" lacks "$OUT" "skipped"
    expect "$inst step 4: every home on the original's head" all_homes_at "$inst" "$REHEARSAL_BASE"
  done

  step main record
  SETTINGS_AT_START=$OUT
  expect "step 5 shows a plain clone's settings" [ "$OUT" = "$PLAIN_SETTINGS" ]
  for id in settings-file git-settings no-push watched-tools; do
    step main "$id"
    expect "step $id: exit $RC" [ "$RC" -eq 0 ]
  done
  for id in settings-file watched-tools; do
    step control "$id"
    expect "control $id: exit $RC" [ "$RC" -eq 0 ]
  done

  step main update
  MAIN_CUTOVER=$(normalized main)
  expect "step 9: exit $RC" [ "$RC" -eq 0 ]
  expect "step 9 reads the source" has "$OUT" "self-update source: nexus main (config/self-update-source)"
  expect "step 9 moves the primary" has "$OUT" "firstmate: updated "
  for id in $REHEARSAL_MATES; do
    expect "step 9 moves the $id home" has "$OUT" "secondmate $id: updated "
  done
  expect "step 9 skips no home" lacks "$OUT" "skipped"
  expect "every home is on the Nexus commit" all_homes_at main "$(nexus_tip)"
  expect "the primary is still on main" [ "$(git -C "$(primary_of main)" symbolic-ref --short HEAD)" = main ]
  expect "the linked copy is still detached" fails git -C "$(mate_home main linked)" symbolic-ref -q HEAD
  expect "the slot home is still detached" fails git -C "$(mate_home main slot)" symbolic-ref -q HEAD
  expect "the clone is still on main" [ "$(git -C "$(mate_home main clone)" symbolic-ref --short HEAD)" = main ]
  expect "origin is still the original" \
    [ "$(git -C "$(primary_of main)" remote get-url origin)" = "$WORLD/original.git" ]
  expect "the remotes are origin and nexus, with none named upstream" \
    [ "$(git -C "$(primary_of main)" remote | tr '\n' ' ')" = "nexus origin " ]

  step control update
  CONTROL_CUTOVER=$(normalized control)
  expect "control: every home on the Nexus commit" all_homes_at control "$(nexus_tip)"
  finish "cutover steps 1 to 9 as the runbook states them take the primary and all three kinds of second-mate home to the Nexus commit"
}

all_homes_at_start() {  # <installation>
  [ "$(head_of "$(primary_of "$1")")" = "$REHEARSAL_INSTALLED" ] \
    && [ "$(head_of "$(mate_home "$1" linked)")" = "$REHEARSAL_INSTALLED" ] \
    && [ "$(head_of "$(mate_home "$1" slot)")" = "$REHEARSAL_INSTALLED" ] \
    && [ "$(head_of "$(mate_home "$1" clone)")" = "$REHEARSAL_LAGGING" ]
}

test_cutover_leaves_private_folders_alone() {
  local after primary
  primary=$(primary_of main)
  after=$(snapshot_installation main)
  expect "only the two files the cutover writes differ: $(changed_paths "$MAIN_AT_START" "$after" | tr '\n' ',')" \
    [ "$(changed_paths "$MAIN_AT_START" "$after")" = $'primary config/self-update-source\nprimary config/watched-tools.json' ]
  expect "charters unchanged" same_entries "$MAIN_AT_START" "$after" ' data/(charter|[a-z]+/brief)\.md$'
  expect "registry lines unchanged" same_entries "$MAIN_AT_START" "$after" ' data/secondmates\.md$'
  expect "model pins unchanged" same_entries "$MAIN_AT_START" "$after" ' config/secondmate-harness$'
  expect "identity markers unchanged" same_entries "$MAIN_AT_START" "$after" ' \.fm-secondmate-(home|parent)$'
  expect "project clones unchanged" same_entries "$MAIN_AT_START" "$after" ' projects/'
  expect "the update source is the one line" [ "$(cat "$primary/config/self-update-source")" = "nexus main" ]
  expect "the notice entry names nexus and nothing else changed in it" \
    [ "$(jq -c . "$primary/config/watched-tools.json")" = "{\"tools\":[{\"name\":\"firstmate\",\"git\":{\"repo\":\"$primary\",\"remote\":\"nexus\"}}]}" ]
  finish "config/, data/, state/ and projects/ of every home are byte-identical across the cutover, except the two config files it writes"
}

test_pool_name_is_unchanged() {
  expect "the pool name is the one from before the cutover" [ "$(pool_name "$(primary_of main)")" = "$POOL_AT_START" ]
  expect "the slot home is where its registry line says" \
    grep -qF "(home: $WORLD/main/pool/.treehouse/$POOL_AT_START/3/firstmate;" "$(primary_of main)/data/secondmates.md"
  expect "the slot home is on the primary's commit" \
    [ "$(head_of "$(mate_home main slot)")" = "$(head_of "$(primary_of main)")" ]
  typed "$(primary_of main)" git push --dry-run origin main
  expect "a push to origin is refused (exit $RC)" [ "$RC" -ne 0 ]
  typed "$(primary_of main)" git push --dry-run nexus main
  expect "a push to nexus is refused (exit $RC)" [ "$RC" -ne 0 ]
  finish "the worker pool keeps its name, because origin keeps its address, and the installation can no longer push"
}

test_doctor_passes_after_cutover() {
  local id
  step main doctor
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "no failure" lacks "$OUT" "fail "
  expect "the source" has "$OUT" "pass source: "
  expect "not the original" has "$OUT" "pass not-original: "
  expect "on Nexus's line of history" has "$OUT" "pass lineage: "
  for id in $REHEARSAL_MATES; do
    expect "the $id home" has "$OUT" "pass secondmate $id: "
  done
  step control doctor
  expect "control: exit $RC" [ "$RC" -eq 1 ]
  expect "control: names the pull remote" line_has "$OUT" "fail git branch.main.remote: " "'origin'"
  expect "control: names pull.ff" has "$OUT" "fail git pull.ff: "
  finish "nexus doctor passes after the cutover, and names each git setting an installation left out"
}

# --- update routes after the cutover -----------------------------------------

test_update_notice_follows_nexus_and_only_reads() {
  local primary before
  primary=$(primary_of main)
  advance_original "an upstream change made after the cutover"
  ORIGINAL_LATER=$(head_of "$WORLD/original.git" main)
  notice control
  notice main
  expect "silent while the home is current with Nexus, though the original moved: $OUT" [ -z "$OUT" ]
  advance_nexus "a Nexus change made after the cutover"
  before=$(refs_of "$primary")$(head_of "$primary")
  notice control
  CONTROL_NOTICE=$(normalized control)
  notice main
  MAIN_NOTICE=$(normalized main)
  expect "reports the Nexus commit" line_has "$OUT" nexus/main "$(nexus_tip | cut -c1-12)"
  expect "does not mention origin" lacks "$OUT" "origin"
  expect "moved no reference and no checkout" [ "$before" = "$(refs_of "$primary")$(head_of "$primary")" ]
  finish "the watcher's update notice follows the remote named at cutover, reports a new Nexus commit and changes nothing"
}

test_updatenexus_follows_nexus() {
  step main doctor
  expect "the doctor passes first (exit $RC)" [ "$RC" -eq 0 ]
  step main update
  MAIN_UPDATE=$(normalized main)
  expect "the update: exit $RC" [ "$RC" -eq 0 ]
  expect "every home on the new Nexus commit" all_homes_at main "$(nexus_tip)"
  expect "the original's later commit reached no home" no_home_holds main "$ORIGINAL_LATER"
  expect "the original's later commit was not even fetched" \
    fails git -C "$(primary_of main)" cat-file -e "$ORIGINAL_LATER"
  step control update
  CONTROL_UPDATE=$(normalized control)
  finish "updatenexus (the doctor, then the update) takes every home to Nexus and leaves the original's newer commit out"
}

test_session_start_sync_follows_the_primary() {
  local inst primary clone before previous
  advance_nexus "a second Nexus change"
  previous=$(head_of "$(primary_of main)")
  for inst in main control; do
    primary=$(primary_of "$inst")
    clone=$(mate_home "$inst" clone)
    # The primary alone moves ahead, as a pull typed by hand leaves it.
    git -C "$primary" fetch -q --no-tags nexus main
    git -C "$primary" merge -q --ff-only FETCH_HEAD
    before=$(refs_of "$primary")$(refs_of "$clone")
    mate_sync "$inst"
    expect "$inst: no reference fetched or moved" [ "$before" = "$(refs_of "$primary")$(refs_of "$clone")" ]
    expect "$inst: the linked copy follows the primary" [ "$(head_of "$(mate_home "$inst" linked)")" = "$(nexus_tip)" ]
    expect "$inst: the slot home follows the primary" [ "$(head_of "$(mate_home "$inst" slot)")" = "$(nexus_tip)" ]
    expect "$inst: the clone lacks the commit and stays" [ "$(head_of "$clone")" = "$previous" ]
    expect "$inst: the clone is named as skipped" line_has "$OUT" "secondmate clone: skipped" "$(nexus_tip)"
    if [ "$inst" = main ]; then MAIN_SYNC=$(normalized main); else CONTROL_SYNC=$(normalized control); fi
  done
  expect "no home took the original's later commit" no_home_holds main "$ORIGINAL_LATER"
  step main doctor
  expect "the doctor fails (exit $RC)" [ "$RC" -eq 1 ]
  expect "the doctor names the clone" line_has "$OUT" "fail secondmate clone: " "$(printf '%s' "$previous" | cut -c1-12)"
  expect "and the primary's commit" line_has "$OUT" "fail secondmate clone: " "$(nexus_tip | cut -c1-12)"
  expect "the doctor passes the linked copy" has "$OUT" "pass secondmate linked"
  finish "the session-start sync takes linked and pool-slot homes to the primary's commit with no fetch; a clone waits for the update, and the doctor names it"
}

test_updatefirstmate_follows_nexus() {
  step main update
  MAIN_HEAL=$(normalized main)
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "reads the same source" has "$OUT" "self-update source: nexus main (config/self-update-source)"
  expect "the primary was already there" has "$OUT" "firstmate: already current"
  expect "the clone catches up" has "$OUT" "secondmate clone: updated "
  expect "every home on the Nexus commit" all_homes_at main "$(nexus_tip)"
  expect "the original's later commit reached no home" no_home_holds main "$ORIGINAL_LATER"
  step control update
  CONTROL_HEAL=$(normalized control)
  finish "updatefirstmate, the legacy name, is the same update: it follows Nexus and brings the lagging clone along"
}

test_git_settings_change_nothing_a_script_does() {
  local main control
  main=$(primary_of main)
  control=$(primary_of control)
  expect "the cutover update prints the same" [ "$MAIN_CUTOVER" = "$CONTROL_CUTOVER" ]
  expect "the notice prints the same" [ "$MAIN_NOTICE" = "$CONTROL_NOTICE" ]
  expect "the next update prints the same" [ "$MAIN_UPDATE" = "$CONTROL_UPDATE" ]
  expect "the session-start sync prints the same" [ "$MAIN_SYNC" = "$CONTROL_SYNC" ]
  expect "the healing update prints the same" [ "$MAIN_HEAL" = "$CONTROL_HEAL" ]
  expect "every home is on the same commit" [ "$(installation_heads main)" = "$(installation_heads control)" ]
  expect "the primaries hold the same references" [ "$(refs_of "$main")" = "$(refs_of "$control")" ]
  expect "the clones hold the same references" \
    [ "$(refs_of "$(mate_home main clone)")" = "$(refs_of "$(mate_home control clone)")" ]
  expect "the same private files changed" \
    [ "$(changed_paths "$MAIN_AT_START" "$(snapshot_installation main)")" = "$(changed_paths "$CONTROL_AT_START" "$(snapshot_installation control)")" ]
  expect "with the settings a plain pull follows nexus" \
    [ "$(git -C "$main" rev-parse --abbrev-ref 'main@{upstream}')" = nexus/main ]
  expect "without them a plain pull follows origin" \
    [ "$(git -C "$control" rev-parse --abbrev-ref 'main@{upstream}')" = origin/main ]
  finish "an installation without the git settings of steps 7 and 8 behaves identically in every scripted flow; only where a hand-typed pull goes differs"
}

test_removed_settings_file_moves_nothing() {
  local primary before
  primary=$(primary_of main)
  before=$(installation_heads main)
  mv "$primary/config/self-update-source" "$WORLD/held-source"
  printf 'origin main\n' > "$primary/config/self-update-source"
  step main update
  expect "a file naming origin: reported as diverged" line_has "$OUT" "firstmate: skipped" diverged
  expect "a file naming origin: no home moved" [ "$before" = "$(installation_heads main)" ]
  step main doctor
  expect "a file naming origin: the doctor names it" line_has "$OUT" "fail source: " "'origin'"

  rm "$primary/config/self-update-source"
  step main update
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "no source announced" lacks "$OUT" "self-update source:"
  expect "the primary is reported as diverged" line_has "$OUT" "firstmate: skipped" diverged
  expect "the linked copy is reported as diverged" line_has "$OUT" "secondmate linked: skipped" diverged
  expect "the slot home is reported as diverged" line_has "$OUT" "secondmate slot: skipped" diverged
  expect "the clone follows the primary's path, not the original" has "$OUT" "secondmate clone: already current"
  expect "no home moved" [ "$before" = "$(installation_heads main)" ]
  expect "the original's later commit reached no home" no_home_holds main "$ORIGINAL_LATER"
  expect "the linked copy's divergence is recorded" [ -f "$primary/state/.secondmate-update-reconcile/linked.pending" ]
  expect "the slot home's divergence is recorded" [ -f "$primary/state/.secondmate-update-reconcile/slot.pending" ]
  step main doctor
  expect "the doctor fails (exit $RC)" [ "$RC" -eq 1 ]
  expect "the doctor names the missing file" line_has "$OUT" "fail source: " config/self-update-source
  expect "the doctor names the original as the source" line_has "$OUT" "fail not-original: " origin
  finish "with the settings file naming origin, or removed, the update reports every home that shares the primary's repository as diverged and moves nothing"
}

test_update_started_in_a_second_mate_home_moves_nothing() {
  local before id
  before=$(installation_heads main)
  for id in linked slot; do
    typed "$(mate_home main "$id")" bin/fm-update.sh
    expect "in the $id home: skipped, it is not on a branch" line_has "$OUT" "firstmate: skipped" detached
  done
  typed "$(mate_home main clone)" bin/fm-update.sh
  expect "in the clone: its origin is the primary, and it is current" has "$OUT" "firstmate: already current"
  expect "no home moved" [ "$before" = "$(installation_heads main)" ]
  expect "the original's later commit reached no home" no_home_holds main "$ORIGINAL_LATER"
  finish "a second-mate home has no settings file: an update started inside one skips a linked copy or pool-slot home and keeps a clone on the primary's commit"
}

test_malformed_settings_file_stops_the_update() {
  local primary before content label
  primary=$(primary_of main)
  before=$(installation_heads main)
  for content in 'nexus' 'nexus main extra' 'nosuch main' $'nexus main\norigin main' ''; do
    label=${content//$'\n'/\\n}
    printf '%s\n' "$content" > "$primary/config/self-update-source"
    step main update
    expect "'$label': stops (exit $RC)" [ "$RC" -ne 0 ]
    expect "'$label': names the file" has "$OUT" "config/self-update-source"
    expect "'$label': no home moved" [ "$before" = "$(installation_heads main)" ]
    step main doctor
    expect "'$label': the doctor names the file (exit $RC)" has "$OUT" "fail source: config/self-update-source"
  done
  mv "$WORLD/held-source" "$primary/config/self-update-source"
  step main update
  expect "restored: exit $RC" [ "$RC" -eq 0 ]
  expect "restored: every home current" [ "$(printf '%s\n' "$OUT" | grep -c 'already current')" -eq 4 ]
  expect "restored: the divergence records are cleared" absent "$primary/state/.secondmate-update-reconcile/linked.pending"
  expect "restored: the slot record too" absent "$primary/state/.secondmate-update-reconcile/slot.pending"
  step main doctor
  expect "restored: the doctor passes (exit $RC)" [ "$RC" -eq 0 ]
  finish "a malformed settings file stops the update before anything moves and never falls back to origin; restoring the file clears the divergence records"
}

test_plain_pull_lands_on_nexus_or_refuses() {
  local primary linked clone slot before
  primary=$(primary_of main)
  linked=$(mate_home main linked)
  clone=$(mate_home main clone)
  slot=$(mate_home main slot)
  typed "$primary" git pull
  expect "nothing new on Nexus: exit $RC" [ "$RC" -eq 0 ]
  expect "nothing new on Nexus: the primary stays, though the original moved" [ "$(head_of "$primary")" = "$(nexus_tip)" ]

  advance_nexus "a third Nexus change"
  before=$(head_of "$linked")
  typed "$primary" git pull
  expect "Nexus moved: exit $RC" [ "$RC" -eq 0 ]
  expect "Nexus moved: the primary lands on Nexus" [ "$(head_of "$primary")" = "$(nexus_tip)" ]
  expect "the pull moved no second-mate home" [ "$(head_of "$linked"):$(head_of "$clone"):$(head_of "$slot")" = "$before:$before:$before" ]
  step main doctor
  expect "the doctor names the linked copy as behind" has "$OUT" "fail secondmate linked: "
  expect "the doctor names the clone as behind" has "$OUT" "fail secondmate clone: "
  expect "the doctor names the slot home as behind" has "$OUT" "fail secondmate slot: "

  typed "$linked" git pull
  expect "typed in the linked copy: refuses (exit $RC)" [ "$RC" -ne 0 ]
  typed "$slot" git pull
  expect "typed in the slot home: refuses (exit $RC)" [ "$RC" -ne 0 ]
  expect "neither moved" [ "$(head_of "$linked"):$(head_of "$slot")" = "$before:$before" ]
  typed "$clone" git pull
  expect "typed in the clone: lands on the primary's commit" [ "$(head_of "$clone")" = "$(nexus_tip)" ]

  typed "$primary" git pull origin main
  expect "naming origin: refuses (exit $RC)" [ "$RC" -ne 0 ]
  expect "naming origin: the primary stays" [ "$(head_of "$primary")" = "$(nexus_tip)" ]
  git config --file "$GIT_CONFIG_GLOBAL" pull.rebase true
  typed "$primary" git pull origin main
  expect "naming origin under a rebasing user setting: refuses (exit $RC)" [ "$RC" -ne 0 ]
  expect "naming origin under a rebasing user setting: the primary stays" [ "$(head_of "$primary")" = "$(nexus_tip)" ]
  advance_nexus "a fourth Nexus change"
  typed "$primary" git pull
  expect "under a rebasing user setting: still lands on Nexus" [ "$(head_of "$primary")" = "$(nexus_tip)" ]
  git config --file "$GIT_CONFIG_GLOBAL" --unset pull.rebase
  expect "the original's later commit is in no home" no_home_holds main "$ORIGINAL_LATER"

  step main update
  expect "the update heals: every home on the Nexus commit" all_homes_at main "$(nexus_tip)"
  finish "a plain git pull typed in the primary lands on Nexus, naming origin is refused, and in a second-mate home it refuses or follows the primary; never the original"
}

test_overwritten_nexus_branch_is_refused() {
  local primary saved before
  primary=$(primary_of main)
  saved=$(nexus_tip)
  before=$(installation_heads main)
  # What a forced sync of the fork would do: Nexus main becomes the original's head.
  git -C "$WORLD/nexus.git" fetch -q --no-tags "$WORLD/original.git" main
  git -C "$WORLD/nexus.git" update-ref refs/heads/main "$ORIGINAL_LATER"
  step main update
  expect "the update: exit $RC" [ "$RC" -eq 0 ]
  expect "the primary is reported as diverged" line_has "$OUT" "firstmate: skipped" diverged
  typed "$primary" git pull
  expect "a plain pull refuses (exit $RC)" [ "$RC" -ne 0 ]
  expect "no home moved" [ "$before" = "$(installation_heads main)" ]
  expect "the original's commit is in no home" no_home_holds main "$ORIGINAL_LATER"
  step main doctor
  expect "the doctor fails (exit $RC)" [ "$RC" -eq 1 ]
  expect "the doctor names the replaced branch" line_has "$OUT" "fail lineage: " "$(printf '%s' "$ORIGINAL_LATER" | cut -c1-12)"
  expect "as another line of history" line_has "$OUT" "fail lineage: " "line of history"
  git -C "$WORLD/nexus.git" update-ref refs/heads/main "$saved"
  step main update
  expect "with the branch put back, the update is current again" has "$OUT" "firstmate: already current"
  step main doctor
  expect "with the branch put back, the doctor passes (exit $RC)" [ "$RC" -eq 0 ]
  finish "if the Nexus branch is overwritten with the original, as a forced fork sync would, the update reports the primary as diverged, a pull refuses and the doctor names it"
}

test_revert_on_nexus_reaches_every_home() {
  local good
  good=$(nexus_tip)
  advance_nexus "a change that turns out wrong"
  step main update
  expect "the wrong change arrived everywhere" all_homes_at main "$(nexus_tip)"
  revert_nexus_head
  step main doctor
  expect "the doctor passes (exit $RC)" [ "$RC" -eq 0 ]
  step main update
  expect "the update: exit $RC" [ "$RC" -eq 0 ]
  expect "every home on the revert commit" all_homes_at main "$(nexus_tip)"
  expect "the revert is a new commit, not a move backward" \
    git -C "$(primary_of main)" merge-base --is-ancestor "$good" HEAD
  expect "the files are those from before the wrong change" git -C "$(primary_of main)" diff --quiet "$good" HEAD
  finish "a revert commit on Nexus reaches every home by the same update, and the files are back to what they were"
}

test_new_second_mate_is_a_clone_of_the_primary() {
  local primary later
  primary=$(primary_of main)
  later=$WORLD/main/homes/later/firstmate
  typed "$primary" env FM_SECONDMATE_CHARTER='Look after sample work.' FM_SECONDMATE_SCOPE='sample work' \
    bin/fm-home-seed.sh later "$later" --no-projects
  expect "the seed script: exit $RC" [ "$RC" -eq 0 ]
  expect "the new home starts on the Nexus commit" [ "$(head_of "$later")" = "$(nexus_tip)" ]
  expect "its origin is the primary's path" [ "$(git -C "$later" remote get-url origin)" = "$primary" ]
  advance_nexus "a change after the new second mate"
  step main update
  expect "the next update reaches it" has "$OUT" "secondmate later: updated "
  expect "it is on the new Nexus commit" [ "$(head_of "$later")" = "$(nexus_tip)" ]
  expect "so is every other home" all_homes_at main "$(nexus_tip)"
  finish "a second mate created after the cutover as a clone of the primary starts on Nexus and follows every update"
}

test_worker_copy_from_the_pool() {
  local primary copy before
  on_page cutover
  primary=$(primary_of main)
  if ! command -v treehouse >/dev/null 2>&1; then
    pass "a worker copy taken from the pool after the cutover # SKIP needs treehouse on PATH"
    return 0
  fi
  before=$(installation_heads main)
  copy=$(cd "$primary" && treehouse --root "$WORLD/main/pool" get --lease --lease-holder rehearsal 2>/dev/null)
  expect "the pool tool hands out a copy" [ -d "$copy" ]
  expect "the tool's pool folder is the one the slot home lives in" \
    [ "$(dirname "$(dirname "$copy")")" = "$WORLD/main/pool/.treehouse/$POOL_AT_START" ]
  expect "the copy is cut from the original's head, not from Nexus" [ "$(head_of "$copy")" = "$ORIGINAL_LATER" ]
  expect "no home moved" [ "$before" = "$(installation_heads main)" ]
  finish "the installed pool tool still uses the same pool after the cutover, cuts a worker copy from the original's head and moves no home"
}

# --- activation, one step and one home at a time (nexus/docs/activation.md) --

home_of() {  # <installation> <primary|linked|clone|slot>
  if [ "$2" = primary ]; then primary_of "$1"; else mate_home "$1" "$2"; fi
}

test_activation_checks_what_must_exist() {
  local id
  on_page activation
  ACTIVATION_AT_START=$(snapshot_installation main)
  step main published "NEXUS_URL=$WORLD/nexus.git"
  expect "the address answers (exit $RC)" [ "$RC" -eq 0 ]
  expect "it names the branch and the commit the homes are on" line_has "$OUT" refs/heads/main "$(nexus_tip)"
  step main published "NEXUS_URL=$WORLD/no-such-repository.git"
  expect "an address that does not answer fails the check (exit $RC)" [ "$RC" -ne 0 ]
  step main check
  expect "the check after a step: exit $RC" [ "$RC" -eq 0 ]
  expect "the doctor reports no failure" lacks "$OUT" "fail "
  for id in $REHEARSAL_MATES; do
    expect "the doctor passes the $id home" has "$OUT" "pass secondmate $id: "
  done
  expect "the status report reaches its homes line" has "$OUT" "homes: "
  finish "activation step 1 reads the published branch, and the check after each step is the doctor and the offline status report"
}

test_activation_launcher_link() {
  local primary links
  on_page activation
  primary=$(primary_of main)
  links=$WORLD/main/links
  mkdir -p "$links"
  step main launcher-name
  expect "asking what answers to the name: exit $RC" [ "$RC" -eq 0 ]
  step main launcher-link "LINK_DIR=$links" LINK_NAME=nexus-home
  expect "the link: exit $RC" [ "$RC" -eq 0 ]
  expect "it is a link to the primary's launcher" [ "$(readlink "$links/nexus-home")" = "$primary/nexus/bin/nexus" ]
  step_in "$WORLD" launcher-check "FM_HOME=$primary" "LINK_DIR=$links" LINK_NAME=nexus-home
  expect "from another folder the link finds its home (exit $RC)" has "$OUT" "home: $primary"
  step main launcher-unlink "LINK_DIR=$links" LINK_NAME=nexus-home
  expect "the way back removes the link" absent "$links/nexus-home"
  expect "and leaves the launcher" [ -x "$primary/nexus/bin/nexus" ]
  expect "no private folder of any home changed" \
    [ -z "$(changed_paths "$ACTIVATION_AT_START" "$(snapshot_installation main)")" ]
  finish "activation step 3: one link under a name of the owner's choosing starts the primary home from any folder, and removing it is the way back"
}

test_activation_private_layer_home_by_home() {
  local private=$WORLD/private id home first
  on_page activation
  first=$(mate_home main linked)
  step main private-link "ONE_HOME=$first" "PRIVATE_DIR=$private"
  expect "one home first, the linked copy: exit $RC" [ "$RC" -eq 0 ]
  step main private-verify "ONE_HOME=$first"
  expect "verify: exit $RC" [ "$RC" -eq 0 ]
  expect "verify names the skill as linked" line_has "$OUT" sample-skill linked
  expect "git does not see the link" line_has "$OUT" sample-skill hidden
  expect "the skill is found at the home's own path" [ -f "$first/.agents/skills/sample-skill/SKILL.md" ]
  expect "only that home changed, and only by its pointer" \
    [ "$(changed_paths "$ACTIVATION_AT_START" "$(snapshot_installation main)")" = "linked config/nexus-private" ]

  step main private-unlink-skill "ONE_HOME=$first" SKILL=sample-skill
  expect "the way back, the link: exit $RC" [ "$RC" -eq 0 ]
  step main private-unlink-pointer "ONE_HOME=$first"
  expect "the way back, the pointer: exit $RC" [ "$RC" -eq 0 ]
  step main private-verify "ONE_HOME=$first"
  expect "verify then finds no private layer" has "$OUT" "no private layer"
  expect "the home's private folders are as before" \
    [ -z "$(changed_paths "$ACTIVATION_AT_START" "$(snapshot_installation main)")" ]
  expect "the private folder kept the skill" [ -f "$private/skills/sample-skill/SKILL.md" ]

  for id in primary $REHEARSAL_MATES; do
    home=$(home_of main "$id")
    step main private-link "ONE_HOME=$home" "PRIVATE_DIR=$private"
    expect "the $id home: link exit $RC" [ "$RC" -eq 0 ]
    step main private-verify "ONE_HOME=$home"
    expect "the $id home: verify exit $RC" [ "$RC" -eq 0 ]
    expect "the $id home is still a clean checkout" [ -z "$(git -C "$home" status --porcelain)" ]
  done
  expect "every home gained its pointer and nothing else" \
    [ "$(changed_paths "$ACTIVATION_AT_START" "$(snapshot_installation main)")" = \
      $'clone config/nexus-private\nlinked config/nexus-private\nprimary config/nexus-private\nslot config/nexus-private' ]
  step main check
  expect "the check after the step: exit $RC" [ "$RC" -eq 0 ]
  finish "activation step 4 gives one home the private layer, its way back leaves that home as it was, and then each kind of home takes it"
}

test_activation_quality_mode_home_by_home() {
  local private=$WORLD/private linked
  on_page activation
  linked=$(mate_home main linked)
  step main quality-read HOME_ID=main
  expect "before any settings file the mode is off" has "$OUT" "mode=off"
  step main quality-off "PRIVATE_DIR=$private"
  expect "starting at off: exit $RC" [ "$RC" -eq 0 ]
  expect "the file holds the one line" [ "$(cat "$private/quality.conf")" = "default off" ]
  step main quality-off "PRIVATE_DIR=$private"
  expect "run again it refuses to replace the file (exit $RC)" [ "$RC" -ne 0 ]
  step main quality-read HOME_ID=main
  expect "the main home reads off" has "$OUT" "mode=off"
  expect "from the default line" has "$OUT" "source=default"

  step main quality-on "PRIVATE_DIR=$private" HOME_ID=linked
  expect "one home on: exit $RC" [ "$RC" -eq 0 ]
  step_in "$linked" quality-read "FM_HOME=$linked" HOME_ID=linked
  expect "that home, asked in its own folder, reads auto" has "$OUT" "mode=auto"
  expect "from its own line" has "$OUT" "source=home linked"
  step main quality-read HOME_ID=main
  expect "the main home still reads off" has "$OUT" "mode=off"
  step_in "$(mate_home main clone)" quality-read "FM_HOME=$(mate_home main clone)" HOME_ID=clone
  expect "another second mate still reads off" has "$OUT" "mode=off"

  step main quality-back "PRIVATE_DIR=$private" HOME_ID=linked
  expect "the way back: exit $RC" [ "$RC" -eq 0 ]
  expect "the file is the one line again" [ "$(cat "$private/quality.conf")" = "default off" ]
  step_in "$linked" quality-read "FM_HOME=$linked" HOME_ID=linked
  expect "that home reads off again" has "$OUT" "mode=off"
  expect "no home's private folders changed with the mode" \
    [ "$(changed_paths "$ACTIVATION_AT_START" "$(snapshot_installation main)" | grep -c -v ' config/nexus-private$')" -eq 0 ]
  finish "activation step 5 starts the quality layer at off, turns one home on by its id, leaves every other home off, and its way back turns that home off again"
}

# Whether the code under rehearsal carries the change that lets the two paired
# switches share a home; nexus/bin/nexus-private.sh --help owns the rule.
pair_change_in_code() {
  git -C "$(primary_of main)" grep -q -E '^[^#]*FM_SUPERVISION_HANDOFF_RETRY_SECONDS=' -- nexus/bin/nexus-error-pause-lib.sh
}

test_activation_switches_home_by_home() {
  local primary linked slot before
  on_page activation
  primary=$(primary_of main)
  linked=$(mate_home main linked)
  slot=$(mate_home main slot)
  before=$(snapshot_installation main)

  step main switches-dry-run "ONE_HOME=$primary"
  expect "the dry run: exit $RC" [ "$RC" -eq 0 ]
  expect "it would create the update notice switch" line_has "$OUT" "switch nexus-update-notice-dedupe: would create" "$primary/config/"
  expect "and the error pause switch" line_has "$OUT" "switch nexus-error-pause: would create" "$primary/config/"
  expect "the dry run created nothing" [ -z "$(changed_paths "$before" "$(snapshot_installation main)")" ]

  step main switches-apply "ONE_HOME=$primary"
  expect "apply: exit $RC" [ "$RC" -eq 0 ]
  expect "the two files are there and empty" \
    [ -f "$primary/config/nexus-error-pause" ] && [ ! -s "$primary/config/nexus-error-pause" ] \
    && [ -f "$primary/config/nexus-update-notice-dedupe" ] && [ ! -s "$primary/config/nexus-update-notice-dedupe" ]
  # A way back is a command, so its path is printed as a shell quotes it.
  expect "it printed the way back for each" \
    [ "$(printf '%s\n' "$OUT" | grep -c -F -e "way back: rm $(printf '%q' "$primary/config/nexus-")")" -eq 2 ]
  expect "only the main home changed, by those two files" \
    [ "$(changed_paths "$before" "$(snapshot_installation main)")" = \
      $'primary config/nexus-error-pause\nprimary config/nexus-update-notice-dedupe' ]
  step main switches-dry-run "ONE_HOME=$primary"
  expect "the dry run now reads present twice" [ "$(printf '%s\n' "$OUT" | grep -c ': present$')" -eq 2 ]
  before=$(snapshot_installation main)
  step main switches-apply "ONE_HOME=$primary"
  expect "a second apply: exit $RC" [ "$RC" -eq 0 ]
  expect "a second apply changes nothing" [ -z "$(changed_paths "$before" "$(snapshot_installation main)")" ]

  step main switches-apply "ONE_HOME=$linked"
  expect "a second mate, by its own id: exit $RC" [ "$RC" -eq 0 ]
  expect "it got the one switch its line gives it" \
    [ "$(changed_paths "$before" "$(snapshot_installation main)")" = "linked config/nexus-error-pause" ]

  step main switches-dry-run "ONE_HOME=$slot"
  if pair_change_in_code; then
    expect "the code carries the change, so the pair would be created (exit $RC)" [ "$RC" -eq 0 ]
    expect "both of the pair" [ "$(printf '%s\n' "$OUT" | grep -c ': would create ')" -eq 2 ]
  else
    expect "the code lacks the change, so the pair is refused (exit $RC)" [ "$RC" -eq 1 ]
    expect "both of the pair" [ "$(printf '%s\n' "$OUT" | grep -c 'switch [a-z-]*: refused: ')" -eq 2 ]
    expect "the reason names the two switches" line_has "$OUT" supervision-handoff-ack nexus-error-pause
    step main switches-apply "ONE_HOME=$slot"
    expect "and apply creates nothing there (exit $RC)" [ "$RC" -eq 1 ]
    expect "nothing in the slot home" absent "$slot/config/nexus-error-pause"
  fi

  step main switches-back "ONE_HOME=$primary" SWITCH=nexus-update-notice-dedupe
  expect "the way back for one switch: exit $RC" [ "$RC" -eq 0 ]
  expect "that switch is gone" absent "$primary/config/nexus-update-notice-dedupe"
  expect "the other stays" [ -f "$primary/config/nexus-error-pause" ]
  step main check
  expect "the check after the step: exit $RC" [ "$RC" -eq 0 ]
  finish "activation step 6: the dry run creates nothing, apply creates the empty files of one home and prints each way back, a second apply changes nothing, and the pair is judged by the code the home runs"
}

test_activation_daily_updates() {
  local primary before
  on_page activation
  primary=$(primary_of main)
  before=$(snapshot_installation main)
  step main daily-updates-on
  expect "on: exit $RC" [ "$RC" -eq 0 ]
  expect "it adds the switch, the check and its registration, and nothing else" \
    [ "$(changed_paths "$before" "$(snapshot_installation main)")" = \
      $'primary config/nexus-daily-updates\nprimary state/nexus-daily.check-trust\nprimary state/nexus-daily.check.sh' ]
  step main check
  expect "the check after the step: exit $RC" [ "$RC" -eq 0 ]
  expect "the status report says this home checks" line_has "$OUT" "firstmate schedule: " "on: this home checks it"
  step_in "$primary" daily-updates-on "FM_HOME=$(mate_home main linked)"
  expect "a second mate's home is refused (exit $RC)" [ "$RC" -eq 1 ]
  step main daily-updates-off
  expect "off: exit $RC" [ "$RC" -eq 0 ]
  expect "off leaves every home as it was" [ -z "$(changed_paths "$before" "$(snapshot_installation main)")" ]
  finish "activation step 9: the daily updates go on in the primary alone, by a switch and a registered check, and off leaves the home as it was"
}

test_activation_touches_nothing_else_and_can_be_undone() {
  local after id home
  on_page activation
  after=$(snapshot_installation main)
  expect "charters unchanged" same_entries "$ACTIVATION_AT_START" "$after" ' data/(charter|[a-z]+/brief)\.md$'
  expect "registry lines unchanged" same_entries "$ACTIVATION_AT_START" "$after" ' data/secondmates\.md$'
  expect "model pins unchanged" same_entries "$ACTIVATION_AT_START" "$after" ' config/secondmate-harness$'
  expect "identity markers unchanged" same_entries "$ACTIVATION_AT_START" "$after" ' \.fm-secondmate-(home|parent)$'
  expect "backlogs unchanged" same_entries "$ACTIVATION_AT_START" "$after" ' data/backlog\.md$'
  expect "state unchanged" same_entries "$ACTIVATION_AT_START" "$after" ' state/'
  expect "project clones unchanged" same_entries "$ACTIVATION_AT_START" "$after" ' projects/'
  expect "the update source and the notice entry unchanged" \
    same_entries "$ACTIVATION_AT_START" "$after" ' config/(self-update-source|watched-tools\.json)$'

  step main switches-back "ONE_HOME=$(primary_of main)" SWITCH=nexus-error-pause
  step main switches-back "ONE_HOME=$(mate_home main linked)" SWITCH=nexus-error-pause
  for id in primary $REHEARSAL_MATES; do
    home=$(home_of main "$id")
    step main private-unlink-skill "ONE_HOME=$home" SKILL=sample-skill
    step main private-unlink-pointer "ONE_HOME=$home"
    expect "the $id home: the way back of step 4, exit $RC" [ "$RC" -eq 0 ]
    expect "the $id home is a clean checkout" [ -z "$(git -C "$home" status --porcelain)" ]
  done
  expect "with every step undone, every home's private folders are byte for byte as before activation" \
    [ -z "$(changed_paths "$ACTIVATION_AT_START" "$(snapshot_installation main)")" ]
  step main check
  expect "and the doctor still passes (exit $RC)" [ "$RC" -eq 0 ]
  finish "activation changes only the files its steps name, never a charter, registry line, model pin, backlog, state or project, and each step's way back restores the home exactly"
}

# --- second-mate homes after the cutover (nexus/docs/second-mates.md) --------

test_second_mate_homes_are_checked_and_a_lagging_one_catches_up() {
  local primary id
  on_page second-mates
  primary=$(primary_of main)
  for id in $REHEARSAL_MATES; do
    step main home-state "ONE_HOME=$(mate_home main "$id")"
    expect "the $id home prints its id and the primary's commit, and nothing more" \
      [ "$OUT" = "$id"$'\n'"$(head_of "$primary" main)" ]
  done
  step main fleet
  expect "the doctor passes every home (exit $RC)" [ "$RC" -eq 0 ]

  advance_nexus "a change the second-mate homes lag behind"
  typed "$primary" git pull
  step main fleet
  expect "after a pull typed in the primary the doctor fails (exit $RC)" [ "$RC" -eq 1 ]
  for id in $REHEARSAL_MATES; do
    expect "it names the $id home as behind" has "$OUT" "fail secondmate $id: "
  done
  step main update
  expect "the update: exit $RC" [ "$RC" -eq 0 ]
  for id in $REHEARSAL_MATES; do
    expect "it moves the $id home" has "$OUT" "secondmate $id: updated "
  done
  expect "every home is on the primary's commit" all_homes_at main "$(nexus_tip)"
  step main fleet
  expect "and the doctor passes again (exit $RC)" [ "$RC" -eq 0 ]
  finish "a second-mate home is checked by its id, its commit and its clean checkout, and a home left behind by a hand-typed pull catches up at the next update"
}

test_second_mate_home_that_diverged_keeps_its_commits() {
  local primary id home own
  on_page second-mates
  primary=$(primary_of main)
  for id in linked clone; do
    home=$(mate_home main "$id")
    printf 'made in the %s home\n' "$id" > "$home/nexus/made-in-this-home"
    git -C "$home" add nexus/made-in-this-home
    git -C "$home" commit -qm "a change made in the $id home"
    own=$(head_of "$home")
    advance_nexus "a Nexus change after the $id home diverged"
    step main update
    expect "$id: the update skips the home" has "$OUT" "secondmate $id: skipped"
    expect "$id: the home stays on its own commit" [ "$(head_of "$home")" = "$own" ]
    expect "$id: the primary moved on" [ "$(head_of "$primary")" = "$(nexus_tip)" ]

    step main diverged-look "ONE_HOME=$home"
    expect "$id: looking: exit $RC" [ "$RC" -eq 0 ]
    expect "$id: it lists the commit only that home holds" has "$OUT" "a change made in the $id home"
    expect "$id: looking moved nothing" [ "$(head_of "$home")" = "$own" ]

    step main diverged-keep "ONE_HOME=$home" "KEEP_BRANCH=kept-from-$id"
    expect "$id: keeping: exit $RC" [ "$RC" -eq 0 ]
    expect "$id: the branch holds the home's commit" [ "$(head_of "$home" "kept-from-$id")" = "$own" ]
    expect "$id: the checkout is on the primary's commit" [ "$(head_of "$home")" = "$(nexus_tip)" ]
    expect "$id: the checkout is clean" [ -z "$(git -C "$home" status --porcelain)" ]
    step main update
    expect "$id: the next update skips nothing" lacks "$OUT" "skipped"
    expect "$id: no record of the divergence remains" absent "$primary/state/.secondmate-update-reconcile/$id.pending"
  done
  expect "every home is on the primary's commit" all_homes_at main "$(nexus_tip)"
  finish "a second-mate home that holds a commit of its own is skipped by the update, and the page's two blocks keep that commit on a branch and let the home follow the primary again"
}

test_second_mate_home_with_an_uncommitted_edit_is_left_alone() {
  local primary slot before
  on_page second-mates
  primary=$(primary_of main)
  slot=$(mate_home main slot)
  printf 'an edit nobody committed\n' >> "$slot/README.md"
  before=$(head_of "$slot")
  advance_nexus "a Nexus change while a home holds an uncommitted edit"
  step main update
  expect "the update: exit $RC" [ "$RC" -eq 0 ]
  expect "it skips that home and says so" has "$OUT" "secondmate slot: skipped"
  expect "the home did not move" [ "$(head_of "$slot")" = "$before" ]
  expect "the edit is still there" grep -q 'an edit nobody committed' "$slot/README.md"
  expect "the other homes moved" [ "$(head_of "$(mate_home main linked)")" = "$(nexus_tip)" ]
  step main home-state "ONE_HOME=$slot"
  expect "the home's own check shows the edit" has "$OUT" "README.md"
  # The person's decision, taken here as: the edit was a slip.
  git -C "$slot" checkout -q -- README.md
  step main update
  expect "once the checkout is clean the next update moves it" has "$OUT" "secondmate slot: updated "
  expect "every home is on the primary's commit" all_homes_at main "$(nexus_tip)"
  finish "a second-mate home with an uncommitted edit to a tracked file is skipped and named, its edit is untouched, and it follows again once a person has dealt with the edit"
}

test_the_homes_workspaces_get_the_names_herdr_shows() {
  local stand_in=$WORLD/herdr home id before back
  on_page second-mates
  herdr_stand_in "$stand_in"
  herdr_seed "$stand_in" w-primary firstmate
  for id in $REHEARSAL_MATES; do
    herdr_seed "$stand_in" "w-$id" "2ndmate-$id"
  done
  for id in linked primary clone slot; do
    home=$(primary_of main)
    [ "$id" = primary ] || home=$(mate_home main "$id")
    before=$(herdr_shown "$stand_in")
    step main labels-look "ONE_HOME=$home" "PATH=$stand_in/bin:$PATH"
    expect "$id: looking: exit $RC" [ "$RC" -eq 0 ]
    expect "$id: it names the workspace" has "$OUT" "w-$id "
    expect "$id: looking renamed nothing" [ "$(herdr_shown "$stand_in")" = "$before" ]
    step main labels-rename "ONE_HOME=$home" "PATH=$stand_in/bin:$PATH"
    expect "$id: renaming: exit $RC" [ "$RC" -eq 0 ]
    expect "$id: it says so" has "$OUT" "renamed workspace w-$id "
  done
  before=$(herdr_shown "$stand_in")
  expect "every home has its name: $before" \
    [ "$before" = "w-primary=nexus w-linked=archon-linked w-clone=archon-clone w-slot=archon-slot" ]
  back=$(printf '%s\n' "$OUT" | sed -n 's/^way back: //p')
  typed "$home" env "PATH=$stand_in/bin:$PATH" bash -c "$back"
  expect "the way back it printed gives the last one its old label" \
    [ "$(herdr_shown "$stand_in")" = "${before/archon-slot/2ndmate-slot}" ]
  finish "the page's two blocks name the workspace of the primary and of every kind of second-mate home, looking first changes nothing, and the printed way back undoes it"
}

test_the_sidebar_is_switched_on_and_off() {
  local stand_in=$WORLD/sidebar home settings with
  on_page second-mates
  home=$(primary_of main)
  settings=$stand_in/config.toml
  if ! sidebar_stand_in "$stand_in"; then
    sidebar_stand_in_stop
    expect "the stand-in for herdr's socket started" false
    finish "the page's two blocks switch the sidebar on and off"
    return 0
  fi
  sidebar_world "$stand_in/world"
  printf '[ui]\nsidebar_width = 44\n' > "$settings"
  cp "$settings" "$settings.before"
  with=("HERDR_SETTINGS=$settings" "FAKE_WORLD=$stand_in/world" "CLAUDE_CONFIG_DIR=$stand_in/claude" "PATH=$stand_in/bin:$PATH")
  step main sidebar-on "${with[@]}"
  expect "on: exit $RC: $OUT" [ "$RC" -eq 0 ]
  expect "herdr's settings have the rows" grep -q '^\[ui.sidebar.spaces\]' "$settings"
  expect "new tasks open in tabs" [ "$(cat "$home/config/herdr-presentation-spaces")" = off ]
  expect "herdr has the window of the Nexus and the one of the probes" \
    [ "$(jq -r '[.workspaces[].label] | join(" ")' "$stand_in/world/model.json")" = "nexus-base probes" ]
  expect "herdr read its settings again, last" [ "$(tail -n 1 "$stand_in/world/calls")" = "server reload-config" ]
  step main sidebar-off "${with[@]}"
  expect "off: exit $RC: $OUT" [ "$RC" -eq 0 ]
  expect "the switch is gone" absent "$home/config/nexus-sidebar"
  expect "herdr's settings are as they were" cmp -s "$settings.before" "$settings"
  expect "herdr has neither window" [ "$(jq '.workspaces | length' "$stand_in/world/model.json")" -eq 0 ]
  expect "the home keeps no file of it" [ -z "$(find "$home/state" -name 'nexus-sidebar*' 2>/dev/null)" ]
  rm -f "$home/config/herdr-presentation-spaces"
  sidebar_stand_in_stop
  finish "the page's two blocks switch the sidebar on and off again: its windows come and go, and herdr's settings are as they were"
}

test_the_board_is_switched_on_and_off() {
  local stand_in=$WORLD/board home settings with
  on_page second-mates
  home=$(primary_of main)
  settings=$stand_in/config.toml
  mkdir -p "$stand_in/bin"
  printf '#!/bin/sh\necho "$*" >> "%s/calls"\n' "$stand_in" > "$stand_in/bin/herdr"
  chmod +x "$stand_in/bin/herdr"
  printf '[ui]\nsidebar_width = 44\n' > "$settings"
  cp "$settings" "$settings.before"
  with=("HERDR_SETTINGS=$settings" "PATH=$stand_in/bin:$PATH")
  step main board-on "${with[@]}"
  expect "on: exit $RC: $OUT" [ "$RC" -eq 0 ]
  expect "herdr's settings have the keys, for this home" grep -q "^command = .*FM_HOME=$home .*nexus-board.sh" "$settings"
  expect "the switch is there" [ -e "$home/config/nexus-board" ]
  step main board-off "${with[@]}"
  expect "off: exit $RC: $OUT" [ "$RC" -eq 0 ]
  expect "the switch is gone" absent "$home/config/nexus-board"
  expect "herdr's settings are as they were" cmp -s "$settings.before" "$settings"
  expect "herdr read its settings each time and was asked nothing else" \
    [ "$(cat "$stand_in/calls")" = "$(printf 'server reload-config\nserver reload-config')" ]
  finish "the page's two blocks switch the Observatory on and off again, and herdr's settings are as they were"
}

test_a_new_laptop_gets_the_recommended_settings() {
  local person=$WORLD/person home back outside
  on_page new-laptop
  home=$(primary_of main)
  mkdir -p "$person"
  step main look "HOME=$person"
  expect "the look: exit $RC: $OUT" [ "$RC" -eq 0 ]
  expect "the look makes no file" [ -z "$(find "$person" -type f)" ]
  expect "nor a switch" absent "$home/config/nexus-theme"
  # The change is made only when every file it would write is the rehearsal's.
  outside=$(printf '%s\n' "$OUT" | sed -n 's/^would [a-z]*: //p' | grep -v "^$WORLD/")
  if [ -n "$outside" ] || ! has "$OUT" "would make: $person/"; then
    expect "the look names only files of the rehearsal, so the change was not made: $OUT" false
    RAN="$RAN$PAGE/apply "
    finish "the page's two blocks show and make the recommended settings of a new laptop"
    return 0
  fi
  step main apply "HOME=$person"
  expect "the change: exit $RC: $OUT" [ "$RC" -eq 0 ]
  expect "WezTerm's file has no transparency" grep -q '^config.window_background_opacity = 1.0$' "$person/.config/wezterm/wezterm.lua"
  expect "herdr's file has the colors" grep -q '^\[theme.custom\]' "$person/.config/herdr/config.toml"
  expect "and the rows of the sidebar" grep -q '^\[ui.sidebar.spaces\]' "$person/.config/herdr/config.toml"
  expect "the home has the theme" [ "$(cat "$home/config/nexus-theme" 2>/dev/null)" = protoss ]
  back=$(printf '%s\n' "$OUT" | sed -n '/^to go back:$/,/^$/s/^  //p')
  typed "$home" bash -euc "$back"
  expect "the way back: exit $RC: $OUT" [ "$RC" -eq 0 ]
  expect "it leaves no file" [ -z "$(find "$person" -type f)" ]
  expect "and no switch" absent "$home/config/nexus-theme"
  finish "the page's two blocks show and make the recommended settings of a new laptop, and the printed way back removes them"
}

# --- maintenance and an upstream update, in a development copy ----------------
# (nexus/docs/maintenance.md and nexus/docs/upstream-review.md)

# A new document, and a new script that reads a new setting, as a change
# would add them before any of their lines is written.
add_sample_part() {  # <development copy>
  printf '# A sample page\n\nIt says one thing.\n' > "$1/nexus/docs/sample-part.md"
  # shellcheck disable=SC2016  # the sample script expands this, not this shell
  printf '%s\n' '#!/usr/bin/env bash' \
    '# nexus-sample.sh - reads one sample setting and does nothing else.' \
    '#' \
    '# Usage: nexus-sample.sh' \
    '[ -e "${FM_HOME:-.}/config/nexus-sample" ]' > "$1/nexus/bin/nexus-sample.sh"
  chmod +x "$1/nexus/bin/nexus-sample.sh"
}

# The lines the page's table asks for and the registry tests of its block
# hold, each written in the form of a neighbour's line and placed next to it.
register_sample_part() {  # <development copy>
  local file
  file=$1/nexus/README.md
  # shellcheck disable=SC2016  # backticks are Markdown here
  awk '
    index($0, "- [`docs/second-mates.md`]") == 1 { print "- [`docs/sample-part.md`](docs/sample-part.md): a sample page." }
    index($0, "| [`bin/nexus-status.sh`]") == 1 { print "| [`bin/nexus-sample.sh`](bin/nexus-sample.sh) | `nexus sample` |" }
    { print }
  ' "$file" > "$file.new" && mv "$file.new" "$file"
  file=$1/docs/documentation-audiences.json
  awk '
    index($0, "\"nexus/docs/second-mates.md\"") { line = $0; sub(/second-mates/, "sample-part", line); print line }
    { print }
  ' "$file" > "$file.new" && mv "$file.new" "$file"
  # shellcheck disable=SC2016  # backticks are Markdown here
  printf '\nA sample setting: `config/nexus-sample`.\n' >> "$1/nexus/docs/configuration.md"
  file=$1/nexus/docs/harnesses.md
  # shellcheck disable=SC2016  # backticks are Markdown here
  awk '
    index($0, "| `status` |") == 1 { print "| `sample` | [`bin/nexus-sample.sh`](../bin/nexus-sample.sh) | It reads one sample setting and starts nothing | static inspection | static inspection | static inspection | The script itself |" }
    { print }
  ' "$file" > "$file.new" && mv "$file.new" "$file"
}

test_a_new_part_is_held_to_its_lines_by_the_registry_tests() {
  local copy=$WORLD/review
  on_page maintenance
  git -C "$copy" switch -q -c a-new-part "$REHEARSAL_NEXUS_CODE"
  add_sample_part "$copy"
  git -C "$copy" add -A
  step_in "$copy" registries
  expect "without its lines the registry tests fail (exit $RC)" [ "$RC" -ne 0 ]
  expect "the index names the document" has "$OUT" "docs/sample-part.md is not linked"
  expect "the index names the script" has "$OUT" "bin/nexus-sample.sh is not linked"
  expect "the documentation inventory names the document" \
    line_has "$OUT" "not classified in Nexus's block" "nexus/docs/sample-part.md"
  expect "the configuration reference names the setting" has "$OUT" "config/nexus-sample is not named"
  expect "the harness page names the script" line_has "$OUT" "nexus/bin/nexus-sample.sh" "has no row"

  register_sample_part "$copy"
  git -C "$copy" add -A
  step_in "$copy" registries
  expect "with its lines they pass (exit $RC)" [ "$RC" -eq 0 ]
  expect "all six of them" has "$OUT" "total: 6 of 6 test files passed"
  git -C "$copy" commit -qm "a sample part with its lines"
  git -C "$copy" switch -q main
  finish "maintenance: a new document, script and setting without their lines fail the registry tests by name, and pass once the lines the page lists are written"
}

test_a_clean_update_from_the_original_is_merged_locally_and_tested() {
  local copy=$WORLD/review nexus_before merged
  on_page upstream-review
  nexus_before=$(head_of "$WORLD/review-nexus.git" main)
  step_in "$copy" merge-locally "ORIGINAL_URL=$WORLD/review-original.git" "TESTS=identity integration-points"
  expect "the merge and the tests: exit $RC" [ "$RC" -eq 0 ]
  merged=$(head_of "$copy")
  # The block merges the commit it kept in TESTED, so the second parent is
  # that commit: this is what holds TESTED to the original's fetched head.
  expect "the result merges Nexus's branch with the original's" \
    [ "$(head_of "$copy" 'HEAD^1'):$(head_of "$copy" 'HEAD^2')" = "$nexus_before:$ORIGINAL_LATER" ]
  expect "the merge commit is on no branch" fails git -C "$copy" symbolic-ref -q HEAD
  expect "the named tests ran on the merged files and passed" has "$OUT" "total: 2 of 2 test files passed"
  step_in "$copy" leave-local-merge
  expect "going back: exit $RC" [ "$RC" -eq 0 ]
  expect "the copy is on main, where main was" \
    [ "$(git -C "$copy" symbolic-ref --short HEAD):$(head_of "$copy")" = "main:$nexus_before" ]
  expect "no branch holds the merge" [ -z "$(git -C "$copy" branch --all --contains "$merged")" ]
  expect "Nexus's branch did not move" [ "$(head_of "$WORLD/review-nexus.git" main)" = "$nexus_before" ]
  finish "upstream review: the original's new commits merge into a detached copy of Nexus's branch, the named tests run on the result, and leaving it moves no branch"
}

# The hosted merge of step 5 cannot run here, so its block is read: a merge
# that does not name the commit the local merge kept would take whatever the
# pull request holds by then, and one that runs with the name unset would too.
test_the_hosted_merge_names_the_commit_that_was_tested() {
  local block line merges=0
  on_page upstream-review
  block=$(runbook_block merge-locally)
  # shellcheck disable=SC2016  # the page's own text, which the operator's shell expands
  expect "the local merge keeps the commit it fetched" has "$block" 'TESTED=$(git rev-parse FETCH_HEAD)'
  # shellcheck disable=SC2016
  expect "the local merge merges the commit it kept" has "$block" 'git merge --no-ff --no-edit "$TESTED"'
  while IFS= read -r line; do
    merges=$((merges + 1))
    # shellcheck disable=SC2016
    expect "the merge at line ${line%%:*} does not name the tested commit, or runs without one" \
      has "$line" ' --match-head-commit "${TESTED:?'
  done < <(awk '/^```/ { inside = !inside; next } inside && /gh pr merge/ { print NR ": " $0 }' "$RUNBOOK")
  expect "the page has a hosted merge to hold" [ "$merges" -gt 0 ]
  finish "upstream review: the page's hosted merge names the commit its local merge block kept, merged and tested, and stops when that name is unset (the page is read; the hosted merge is not run)"
}

review_original_adds_a_section_at_the_end() {
  printf '\n## A section the original added\n\nIts text.\n' >> AGENTS.md
}

test_a_conflicting_update_is_resolved_on_a_branch_of_its_own() {
  local copy=$WORLD/review nexus_before upstream
  on_page upstream-review
  review_commit "$WORLD/review-original.git" main "an upstream change at the end of AGENTS.md" \
    review_original_adds_a_section_at_the_end
  upstream=$(head_of "$WORLD/review-original.git" main)
  nexus_before=$(head_of "$WORLD/review-nexus.git" main)
  step_in "$copy" resolution-branch "ORIGINAL_URL=$WORLD/review-original.git" RESOLUTION_BRANCH=take-the-original
  expect "the block ends without an error though the merge stopped (exit $RC)" [ "$RC" -eq 0 ]
  expect "it lists the conflicting file" has "$OUT" "UU AGENTS.md"
  expect "the copy is on the new branch" [ "$(git -C "$copy" symbolic-ref --short HEAD)" = take-the-original ]
  # The resolution the page gives for this integration point: upstream's text
  # byte for byte, then the Nexus section.
  {
    git -C "$copy" show FETCH_HEAD:AGENTS.md
    printf '\n'
    git -C "$copy" show origin/main:AGENTS.md | awk 'found || /^<!-- nexus:IP2 / { found = 1; print }'
  } > "$copy/AGENTS.md"
  step_in "$copy" resolution-add RESOLVED_FILE=AGENTS.md
  expect "marking the file: exit $RC" [ "$RC" -eq 0 ]
  expect "no conflict is left" [ -z "$(git -C "$copy" diff --name-only --diff-filter=U)" ]
  step_in "$copy" resolution-commit "TESTS=identity integration-points"
  expect "concluding the merge and the tests: exit $RC" [ "$RC" -eq 0 ]
  expect "the branch holds a merge of Nexus's branch with the original's" \
    [ "$(head_of "$copy" 'take-the-original^1'):$(head_of "$copy" 'take-the-original^2')" = "$nexus_before:$upstream" ]
  expect "the file holds the original's new section" grep -q -x '## A section the original added' "$copy/AGENTS.md"
  expect "the identity and integration point tests pass on it" has "$OUT" "total: 2 of 2 test files passed"
  expect "the checkout is clean" [ -z "$(git -C "$copy" status --porcelain)" ]
  expect "Nexus's branch did not move" [ "$(head_of "$WORLD/review-nexus.git" main)" = "$nexus_before" ]
  git -C "$copy" switch -q main
  finish "upstream review: an update that conflicts at an integration point is merged on a branch of its own, resolved as upstream's text plus the Nexus lines, and passes that point's tests"
}

# What the sync's detection commits onto the proposal branch: the inventory
# and the record's last_detected, and nothing else. The inventory is written
# by hand here, in the format nexus/docs/sync.md states;
# nexus/tests/sync.test.sh owns the sync's own writing of it.
review_proposal_records_a_detection() {
  local record=nexus/provenance/pstack.json
  jq '{
    format: 1, repository, directory,
    from: {commit: .last_reviewed.commit, tree: .last_detected.tree},
    to: {commit: ("1a" * 20), tree: ("2b" * 20)},
    license: "unchanged",
    skills: [{name: "sample-new", kind: "skill", change: "added", previous_name: null, status: "new", class: null}],
    adopted_files: [], dependencies: [], other_files: []
  }' "$record" > nexus/provenance/pstack-inventory.json
  jq '.last_detected = {commit: ("1a" * 20), tree: ("2b" * 20)}' "$record" > "$record.new" && mv "$record.new" "$record"
}

test_a_pstack_proposal_is_read_and_checked_on_its_branch() {
  local copy=$WORLD/review nexus_before
  on_page upstream-review
  nexus_before=$(head_of "$WORLD/review-nexus.git" main)
  review_commit "$WORLD/review-nexus.git" sync/pstack "a pstack detection" review_proposal_records_a_detection
  step_in "$copy" pstack-read
  expect "reading the proposal: exit $RC" [ "$RC" -eq 0 ]
  expect "the copy is on the proposal's commit" \
    [ "$(head_of "$copy")" = "$(head_of "$WORLD/review-nexus.git" sync/pstack)" ]
  expect "it prints the inventory's new skill" has "$OUT" '"name": "sample-new"'
  expect "as new to Nexus" has "$OUT" '"status": "new"'
  step_in "$copy" pstack-check
  expect "the record's and the texts' tests on the proposal: exit $RC" [ "$RC" -eq 0 ]
  expect "both ran" has "$OUT" "total: 2 of 2 test files passed"
  expect "Nexus's branch did not move" [ "$(head_of "$WORLD/review-nexus.git" main)" = "$nexus_before" ]
  git -C "$copy" switch -q main
  finish "upstream review: a pstack proposal is read on its own branch, where its inventory names what changed, and the record's and the texts' tests run there"
}

# The one command of nexus/docs/private-layer.md that no runbook page
# repeats, run in the same development copy.
test_the_pre_push_hook_is_installed_once_and_never_overwritten() {
  local copy=$WORLD/review hook
  on_page private-layer
  hook=$copy/.git/hooks/pre-push
  expect "a fresh development copy has no pre-push hook" absent "$hook"
  step_in "$copy" hook-install
  expect "installing: exit $RC" [ "$RC" -eq 0 ]
  expect "the hook is the sample, byte for byte" cmp -s "$copy/nexus/hooks/pre-push" "$hook"
  expect "it is executable" [ -x "$hook" ]
  printf '#!/bin/sh\n# a hook of the copy itself\n' > "$hook"
  step_in "$copy" hook-install
  expect "run again over another hook: exit $RC" [ "$RC" -eq 0 ]
  expect "it says a hook is there" has "$OUT" "a pre-push hook already exists"
  expect "and leaves that hook as it is" grep -q -x '# a hook of the copy itself' "$hook"
  rm -f "$hook"
  finish "private layer: the install command puts the sample pre-push hook into a development copy, and never overwrites a hook that is already there"
}

# --- the catch-up of step 4 -------------------------------------------------

test_original_past_the_base_goes_straight_to_nexus() {
  local name
  rehearsal_build_installation late
  for name in preflight add-remote contained; do
    step late "$name" "NEXUS_URL=$WORLD/nexus.git"
    expect "step $name: exit $RC" [ "$RC" -eq 0 ]
  done
  step late catch-up-check
  expect "step 4 answers no: the original's head is not part of Nexus (exit $RC)" [ "$RC" -ne 0 ]
  for name in record settings-file git-settings no-push watched-tools update; do
    step late "$name"
    expect "step $name: exit $RC" [ "$RC" -eq 0 ]
  done
  expect "the update moved the primary" has "$OUT" "firstmate: updated "
  expect "the update moved the lagging clone" has "$OUT" "secondmate clone: updated "
  expect "every home on the Nexus commit" all_homes_at late "$(nexus_tip)"
  expect "the original's later commit reached no home" no_home_holds late "$ORIGINAL_LATER"
  step late doctor
  expect "the doctor passes (exit $RC)" [ "$RC" -eq 0 ]
  finish "when the original has moved past the commit Nexus is built on, step 4 says to skip the catch-up and one update takes every home from its old commit to Nexus"
}

test_catch_up_past_the_base_blocks_the_cutover() {
  rehearsal_build_installation overshoot
  step overshoot add-remote "NEXUS_URL=$WORLD/nexus.git"
  step overshoot catch-up
  expect "the catch-up put every home on the original's head" all_homes_at overshoot "$ORIGINAL_LATER"
  step overshoot contained
  expect "step 3 now fails (exit $RC)" [ "$RC" -ne 0 ]
  step overshoot settings-file
  step overshoot update
  expect "the update: exit $RC" [ "$RC" -eq 0 ]
  expect "the primary is reported as diverged" line_has "$OUT" "firstmate: skipped" diverged
  expect "no home adopted Nexus" all_homes_at overshoot "$ORIGINAL_LATER"
  finish "a catch-up run although the original is past Nexus's base leaves every home ahead of Nexus, and the cutover update is refused until Nexus contains that commit"
}

# --- the way back ----------------------------------------------------------

test_leaving_nexus_by_hand() {
  local primary later before original home id
  primary=$(primary_of main)
  later=$WORLD/main/homes/later/firstmate
  before=$(snapshot_installation main)
  step main exit-commit
  original=${OUT##*$'\n'}
  expect "the commit to return to is the one Nexus was built on" [ "$original" = "$REHEARSAL_BASE" ]
  step main exit-settings-file
  expect "removing the update source: exit $RC" [ "$RC" -eq 0 ]
  for id in primary $REHEARSAL_MATES later; do
    case "$id" in
      primary) home=$primary ;;
      later) home=$later ;;
      *) home=$(mate_home main "$id") ;;
    esac
    step main exit-home "ONE_HOME=$home" "ORIGINAL_COMMIT=$original"
    expect "moving the $id home back: exit $RC" [ "$RC" -eq 0 ]
    expect "the $id home is clean" [ -z "$(git -C "$home" status --porcelain)" ]
    expect "the $id home holds no Nexus code" absent "$home/nexus"
  done
  step main exit-git-settings
  expect "restoring the git settings: exit $RC" [ "$RC" -eq 0 ]
  step main exit-watched-tools
  expect "moving the notice back: exit $RC" [ "$RC" -eq 0 ]
  expect "every home on the original's commit" all_homes_at main "$original"
  expect "the later second mate too" [ "$(head_of "$later")" = "$original" ]
  expect "the primary is on main" [ "$(git -C "$primary" symbolic-ref --short HEAD)" = main ]
  expect "origin is the only remote" [ "$(git -C "$primary" remote)" = origin ]
  step main record
  expect "the settings are those noted in step 5" [ "$OUT" = "$SETTINGS_AT_START" ]
  expect "only the two cutover files differ in the private folders" \
    [ "$(changed_paths "$before" "$(snapshot_installation main)")" = $'primary config/self-update-source\nprimary config/watched-tools.json' ]
  expect "the update source is gone" absent "$primary/config/self-update-source"
  expect "the notice follows origin" [ "$(jq -r '.tools[0].git.remote' "$primary/config/watched-tools.json")" = origin ]

  step main exit-verify
  expect "the plain update: exit $RC" [ "$RC" -eq 0 ]
  expect "it follows origin" lacks "$OUT" "self-update source:"
  expect "nothing is diverged" lacks "$OUT" "diverged"
  expect "nothing is skipped" lacks "$OUT" "skipped"
  expect "every home follows the original again" all_homes_at main "$ORIGINAL_LATER"
  expect "the later second mate too" [ "$(head_of "$later")" = "$ORIGINAL_LATER" ]
  finish "leaving Nexus by hand, as the runbook states it, returns every home to the original's commit with its private folders intact, and a plain update follows the original again"
}

# --- a third remote ----------------------------------------------------------

# The name the validation pipeline gives the remote it adds to a repository.
THIRD_REMOTE=no-mistakes

# Before any rehearsed step, give an installation's primary a third remote: a
# bare repository of its own that holds the primary's branch and one branch
# found nowhere else. After the primary's one fetch the bare repository gains
# a commit, so a fetch of this remote by any later step would show: the
# primary's remote-tracking branch for it would move.
third_remote_at() {  # <installation>
  local primary gate seed
  primary=$(primary_of "$1")
  gate=$WORLD/$1/gate.git
  seed=$WORLD/$1/gate-seed
  git init -q --bare "$gate"
  git -C "$primary" remote add "$THIRD_REMOTE" "$gate"
  git -C "$primary" push -q "$THIRD_REMOTE" main:main main:kept-work
  git -C "$primary" fetch -q "$THIRD_REMOTE"
  git clone -q "$gate" "$seed"
  printf 'made after the primary last fetched\n' > "$seed/gate-notes"
  git -C "$seed" add -A
  git -C "$seed" commit -qm "a commit the primary has not fetched"
  git -C "$seed" push -q origin main
  rm -rf "$seed"
}

# What no step may change about that remote: its settings in the primary, the
# remote-tracking branches the primary holds for it, and the bare repository's
# own branches.
third_remote_state() {  # <installation>
  local primary
  primary=$(primary_of "$1")
  git -C "$primary" config --local --get-regexp "^remote[.]${THIRD_REMOTE}[.]"
  git -C "$primary" for-each-ref --format='%(refname) %(objectname)' "refs/remotes/$THIRD_REMOTE"
  refs_of "$WORLD/$1/gate.git"
}

# Run one block in the installation without the third remote and in the one
# with it: the exit status must be the same and, with each installation's own
# folder replaced, so must the output. OUT and RC are left as the second gave
# them.
with_and_without() {  # <block> [NAME=value...]
  local plain_rc plain_out
  step plain "$@"
  plain_rc=$RC
  plain_out=$(normalized plain)
  step third "$@"
  expect "$1: exit $RC with the third remote, $plain_rc without" [ "$RC" = "$plain_rc" ]
  expect "$1: the output differs with the third remote" [ "$(normalized third)" = "$plain_out" ]
}

test_a_third_remote_changes_nothing() {
  local name id inst home original at_start plain_start third_start plain_rc plain_out primary
  rehearsal_build_installation plain
  rehearsal_build_installation third
  third_remote_at third
  primary=$(primary_of third)
  at_start=$(third_remote_state third)
  plain_start=$(snapshot_installation plain)
  third_start=$(snapshot_installation third)
  expect "the primary has the third remote beside origin" \
    [ "$(git -C "$primary" remote | tr '\n' ' ')" = "$THIRD_REMOTE origin " ]
  expect "it holds a remote-tracking branch for each of that remote's two branches" \
    [ "$(git -C "$primary" for-each-ref --format='%(refname)' "refs/remotes/$THIRD_REMOTE/kept-work" "refs/remotes/$THIRD_REMOTE/main" | tr '\n' ' ')" = \
      "refs/remotes/$THIRD_REMOTE/kept-work refs/remotes/$THIRD_REMOTE/main " ]
  expect "and is one commit behind the remote's own branch, so a fetch of it would show" \
    [ "$(head_of "$primary" "refs/remotes/$THIRD_REMOTE/main")" != "$(head_of "$WORLD/third/gate.git" main)" ]

  # The cutover, as an installation meets it once the original has moved on.
  for name in preflight add-remote contained; do
    with_and_without "$name" "NEXUS_URL=$WORLD/nexus.git"
    expect "step $name: exit $RC" [ "$RC" -eq 0 ]
  done
  with_and_without catch-up-check
  for name in record settings-file git-settings no-push watched-tools update; do
    with_and_without "$name"
    expect "step $name: exit $RC" [ "$RC" -eq 0 ]
  done
  expect "the cutover update moved the primary" has "$OUT" "firstmate: updated "
  expect "every home on the Nexus commit" all_homes_at third "$(nexus_tip)"
  expect "and in the installation without the remote" all_homes_at plain "$(nexus_tip)"
  expect "the remotes are nexus, the third one and origin" \
    [ "$(git -C "$primary" remote | tr '\n' ' ')" = "nexus $THIRD_REMOTE origin " ]
  with_and_without doctor
  expect "the doctor passes (exit $RC)" [ "$RC" -eq 0 ]
  expect "and reports no failure" lacks "$OUT" "fail "

  # A later update.
  advance_nexus "a Nexus change made while one primary has a third remote"
  with_and_without update
  expect "the next update: exit $RC" [ "$RC" -eq 0 ]
  expect "it moved the primary" has "$OUT" "firstmate: updated "
  expect "every home on the new Nexus commit" all_homes_at third "$(nexus_tip)"
  expect "and in the installation without the remote" all_homes_at plain "$(nexus_tip)"
  with_and_without doctor
  expect "the doctor still passes (exit $RC)" [ "$RC" -eq 0 ]

  # The way back.
  with_and_without exit-commit
  original=${OUT##*$'\n'}
  expect "the commit to return to is the one Nexus was built on" [ "$original" = "$REHEARSAL_BASE" ]
  with_and_without exit-settings-file
  expect "removing the update source: exit $RC" [ "$RC" -eq 0 ]
  for id in primary $REHEARSAL_MATES; do
    for inst in plain third; do
      home=$(primary_of "$inst")
      [ "$id" = primary ] || home=$(mate_home "$inst" "$id")
      step "$inst" exit-home "ONE_HOME=$home" "ORIGINAL_COMMIT=$original"
      if [ "$inst" = plain ]; then
        plain_rc=$RC
        plain_out=$(normalized plain)
      fi
    done
    expect "moving the $id home back: exit $RC with the third remote, $plain_rc without" [ "$RC" = "$plain_rc" ]
    expect "moving the $id home back: exit $RC" [ "$RC" -eq 0 ]
    expect "moving the $id home back: the output differs with the third remote" [ "$(normalized third)" = "$plain_out" ]
  done
  for name in exit-git-settings exit-watched-tools record; do
    with_and_without "$name"
    expect "$name: exit $RC" [ "$RC" -eq 0 ]
  done
  expect "the settings are a plain clone's again" [ "$OUT" = "$PLAIN_SETTINGS" ]
  with_and_without exit-verify
  expect "the plain update: exit $RC" [ "$RC" -eq 0 ]
  expect "it follows origin" lacks "$OUT" "self-update source:"
  expect "every home follows the original again" all_homes_at third "$ORIGINAL_LATER"

  expect "every home of the two installations is on the same commit" \
    [ "$(installation_heads plain)" = "$(installation_heads third)" ]
  expect "the two primaries hold the same references, the third remote's apart" \
    [ "$(refs_of "$(primary_of plain)")" = "$(refs_of "$primary" | grep -v "^refs/remotes/$THIRD_REMOTE/")" ]
  expect "the same private files changed in both" \
    [ "$(changed_paths "$plain_start" "$(snapshot_installation plain)")" = "$(changed_paths "$third_start" "$(snapshot_installation third)")" ]
  expect "after the way back the remotes are the third one and origin" \
    [ "$(git -C "$primary" remote | tr '\n' ' ')" = "$THIRD_REMOTE origin " ]
  expect "the third remote's settings, its remote-tracking branches and its own branches are as they were before the first step" \
    [ "$(third_remote_state third)" = "$at_start" ]
  finish "an installation whose primary has a third remote, named as the validation pipeline names its own, goes through the cutover, the doctor, a later update and the way back exactly as one without it, and no step touches that remote or its branches"
}

# --- a home cloned from the Nexus repository --------------------------------

test_a_clone_of_nexus_updates_from_its_origin() {
  local primary start before id original_later
  rehearsal_build_cloned_installation cloned
  primary=$(primary_of cloned)
  expect "its only remote is origin, the Nexus stand-in" \
    [ "$(git -C "$primary" remote):$(git -C "$primary" remote get-url origin)" = "origin:$WORLD/nexus.git" ]
  expect "it has no update source file" absent "$primary/config/self-update-source"
  on_page cutover
  step cloned doctor
  expect "the doctor passes (exit $RC)" [ "$RC" -eq 0 ]
  expect "the doctor names origin as the source" line_has "$OUT" "pass source: " "origin main"
  for id in $REHEARSAL_MATES; do
    expect "the doctor passes the $id home" has "$OUT" "pass secondmate $id: "
  done

  advance_nexus "a Nexus change made after the clone"
  # A commit of the original's own, made after the clone: git clone of a local
  # stand-in copies every object in it, and an earlier case left some of the
  # original's there.
  advance_original "an upstream change made after the clone"
  original_later=$(head_of "$WORLD/original.git" main)
  before=$(refs_of "$primary")$(head_of "$primary")
  notice cloned
  expect "the update notice, its entry left on origin, reports the Nexus commit" \
    line_has "$OUT" origin/main "$(nexus_tip | cut -c1-12)"
  expect "the notice moved nothing" [ "$before" = "$(refs_of "$primary")$(head_of "$primary")" ]

  start=$(snapshot_installation cloned)
  step cloned update
  expect "the update: exit $RC" [ "$RC" -eq 0 ]
  expect "it announces no source of its own" lacks "$OUT" "self-update source:"
  expect "it moves the primary" has "$OUT" "firstmate: updated "
  for id in $REHEARSAL_MATES; do
    expect "it moves the $id home" has "$OUT" "secondmate $id: updated "
  done
  expect "every home is on the new Nexus commit" all_homes_at cloned "$(nexus_tip)"
  expect "the original's later commit was not even fetched" fails git -C "$primary" cat-file -e "$original_later"
  expect "no private folder of any home changed" [ -z "$(changed_paths "$start" "$(snapshot_installation cloned)")" ]

  on_page activation
  step cloned check
  expect "the doctor and the status report: exit $RC" [ "$RC" -eq 0 ]
  expect "no failure" lacks "$OUT" "fail "
  expect "the status report finds Nexus under origin" line_has "$OUT" "nexus repository: " "in origin/main as"
  expect "at the home's commit" line_has "$OUT" "nexus repository: " "the same commit as this home"
  expect "and every home on the primary's commit" has "$OUT" "homes: 4 homes, none on another commit"

  # An update that skips the primary still moves the homes that share its
  # repository, so they are ahead until the next one, as the second-mate page says.
  advance_nexus "a Nexus change made while the primary holds an edit"
  before=$(head_of "$primary")
  printf 'an edit nobody committed\n' >> "$primary/README.md"
  on_page second-mates
  step cloned update
  expect "an edited primary is skipped and stays" [ "$(head_of "$primary")" = "$before" ]
  step cloned fleet
  expect "the doctor names the homes that went ahead" has "$OUT" "fail secondmate linked: "
  git -C "$primary" checkout -q -- README.md
  step cloned update
  expect "once the edit is gone the next update levels every home" all_homes_at cloned "$(nexus_tip)"
  step cloned fleet
  expect "and the doctor passes again (exit $RC)" [ "$RC" -eq 0 ]
  finish "an installation whose primary is a clone of the Nexus repository needs no cutover: the doctor, the update notice, the update and the status report follow its origin, for all three kinds of second-mate home"
}

# The page's own way to such a home, from nothing, in a folder that has no
# private part yet.
test_activation_starts_from_a_clone() {
  local fresh=$WORLD/fresh/some-folder folder
  on_page activation
  mkdir -p "$WORLD/fresh"
  step_in "$WORLD" clone "FM_HOME=$fresh" "NEXUS_URL=$WORLD/nexus.git" "CLONE_DIR=$fresh"
  expect "the clone: exit $RC" [ "$RC" -eq 0 ]
  expect "it is on Nexus's commit" [ "$(head_of "$fresh")" = "$(nexus_tip)" ]
  for folder in config data state projects; do
    expect "it brings no $folder folder" absent "$fresh/$folder"
    expect "git ignores a $folder folder made there" git -C "$fresh" check-ignore -q "$folder/some-file"
  done
  step_in "$WORLD" clone-check "FM_HOME=$fresh" "CLONE_DIR=$fresh"
  expect "before the two settings the doctor passes (exit $RC)" [ "$RC" -eq 0 ]
  expect "and skips pull.ff by name" has "$OUT" "skip git pull.ff: "

  # With the original as a remote named upstream, as gh adds a fork's parent,
  # only the second setting keeps a publishing task on Nexus.
  git -C "$fresh" remote add upstream "$WORLD/original.git"
  expect "without the setting a publishing task would choose the original" \
    [ "$(publication_target "$fresh")" = "path:$WORLD/original.git" ]
  step_in "$WORLD" clone-settings "FM_HOME=$fresh" "CLONE_DIR=$fresh"
  expect "the two settings: exit $RC" [ "$RC" -eq 0 ]
  expect "with it a publishing task chooses Nexus" \
    [ "$(publication_target "$fresh")" = "path:$WORLD/nexus.git" ]
  git -C "$fresh" remote remove upstream

  step_in "$WORLD" clone-watch-list "FM_HOME=$fresh" "CLONE_DIR=$fresh"
  expect "the list of watched tools: exit $RC" [ "$RC" -eq 0 ]
  expect "it watches this folder" \
    [ "$(jq -r '.tools[] | select(.name == "nexus") | .git.repo' "$fresh/config/watched-tools.json")" = "$fresh" ]
  expect "and the watcher will read it" [ -f "$fresh/state/tool-updates.check-trust" ]

  step_in "$WORLD" clone-check "FM_HOME=$fresh" "CLONE_DIR=$fresh"
  expect "after them the doctor passes (exit $RC)" [ "$RC" -eq 0 ]
  expect "every line of it" line_has "$OUT" "summary: " " 0 failed, 0 skipped"
  expect "its lines name origin" line_has "$OUT" "pass address: " "remote origin"
  finish "activation from a clone of the Nexus repository: the clone brings no private folder, the doctor passes in it before and after the page's two settings, with them a publishing task goes to Nexus and not to the original, and the page's list of watched tools leaves the doctor nothing to skip"
}

publication_target() {  # <repository>: where a task that publishes from it goes
  bash -c '. "$1/bin/fm-role-lib.sh" && fm_role_publication_target "$2"' _ "$ROOT" "$1"
}

test_worker_copies_of_a_clone_of_nexus_carry_nexus_work() {
  local primary copy
  primary=$(primary_of cloned)
  typed "$(mate_home cloned linked)" git push --dry-run origin HEAD:refs/heads/some-work
  expect "a copy that shares the primary's settings can push a branch to Nexus (exit $RC)" [ "$RC" -eq 0 ]
  if ! command -v treehouse >/dev/null 2>&1; then
    finish "a worker copy of a clone of Nexus can push its branch there; that a pool copy is cut from Nexus # SKIP needs treehouse on PATH"
    return 0
  fi
  copy=$(cd "$primary" && treehouse --root "$WORLD/cloned/pool" get --lease --lease-holder rehearsal 2>/dev/null)
  expect "the pool tool hands out a copy" [ -d "$copy" ]
  expect "the copy is cut from Nexus" [ "$(head_of "$copy")" = "$(nexus_tip)" ]
  finish "in a clone of the Nexus repository a pool copy is cut from Nexus, and a worker copy can push its branch there"
}

# --- the commits it rehearses from -------------------------------------------

base_order_commit() {  # <repository> <date> <message>: commit everything with that date
  git -C "$1" add -A
  GIT_AUTHOR_DATE=$2 GIT_COMMITTER_DATE=$2 git -C "$1" commit -q -m "$3"
}

# The base is the newest upstream commit Nexus has merged, found by
# nexus/tests/parity-lib.sh, even when a sync merged an upstream commit dated
# before Nexus's own: then the newest commit without nexus/ by date is an
# older one, which is what the rule must not pick.
test_base_follows_a_merge_dated_earlier() {
  local repo=$WORLD/base-order u0 u1 by_date base
  git init -q "$repo"
  printf 'upstream\n' > "$repo/README.md"
  base_order_commit "$repo" 2026-01-01T00:00:00Z "upstream 0"
  u0=$(head_of "$repo")
  git -C "$repo" checkout -q -b upstream
  printf 'notes\n' > "$repo/NOTES.md"
  base_order_commit "$repo" 2025-06-01T00:00:00Z "upstream 1, dated earlier"
  u1=$(head_of "$repo")
  git -C "$repo" checkout -q main
  mkdir -p "$repo/nexus"
  printf 'nexus\n' > "$repo/nexus/README.md"
  base_order_commit "$repo" 2026-01-02T00:00:00Z "nexus 1"
  GIT_COMMITTER_DATE=2026-01-03T00:00:00Z git -C "$repo" merge -q --no-edit upstream
  by_date=$(git -C "$repo" rev-list HEAD | while IFS= read -r c; do
    git -C "$repo" cat-file -e "$c:nexus" 2>/dev/null || { printf '%s' "$c"; break; }
  done)
  expect "the newest commit without nexus/ by date is the older upstream commit" [ "$by_date" = "$u0" ]
  base=$(
    ROOT=$repo
    unset NEXUS_REHEARSAL_INSTALLED NEXUS_REHEARSAL_LAGGING
    rehearsal_choose_commits >/dev/null 2>&1 && printf '%s' "$REHEARSAL_BASE"
  )
  expect "the base is the merged upstream commit" [ "$base" = "$u1" ]
  finish "the rehearsal's base is the newest upstream commit Nexus merged, even one dated before Nexus's own commits"
}

# --- the rehearsal itself ---------------------------------------------------

test_nothing_reached_for_a_live_session() {
  expect "no terminal tool, agent or network client was called: $(cat "$REHEARSAL_STUB_CALLS" 2>/dev/null | tr '\n' ',')" \
    absent "$REHEARSAL_STUB_CALLS"
  finish "no step called a terminal-session tool, an agent, ssh, curl or the GitHub client"
}

# Whether every line of a block that is not rehearsed is of the kind its
# marker claims.
block_is_of_kind() {  # <kind> <line of the fence>
  local line pattern
  case "$1" in
    github) pattern='(^|[[:space:]])gh[[:space:]]|nexus/bin/nexus status' ;;
    pipeline) pattern='no-mistakes|PIPELINE_CONFIG|NM_CHECK' ;;
    *) return 1 ;;
  esac
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    printf '%s\n' "$line" | grep -q -E -e "$pattern" || return 1
  done < <(block_at "$2")
}

test_runbook_and_rehearsal_agree() {
  local page name kind line count unrehearsed=0
  for page in $PAGES; do
    on_page "$page"
    count=0
    while IFS= read -r name; do
      count=$((count + 1))
      case "$name" in
        UNMARKED:*) expect "$page: the block at line ${name#UNMARKED:} has no marker, so the rehearsal cannot run it" false ;;
        NOT:*)
          kind=${name#NOT:}
          line=${kind#*:}
          kind=${kind%%:*}
          unrehearsed=$((unrehearsed + 1))
          expect "$page: the block at line $line is marked '$kind', and one of its lines is not of that kind" \
            block_is_of_kind "$kind" "$line"
          ;;
        *) expect "$page: the block '$name' was never run" has "$RAN" " $page/$name " ;;
      esac
    done < <(runbook_blocks)
    expect "$page has command blocks" [ "$count" -gt 0 ]
    expect "$page says it was never run on a real installation" \
      grep -qF 'Not yet run on any real installation.' "$RUNBOOK"
  done
  finish "every command block of the runbook pages ($PAGES) was run by this rehearsal, exactly as written, except $unrehearsed that only the hosted repository or the validation pipeline can run"
}

test_blocks_run_with_fm_home_where_their_page_asks() {
  local page
  for page in $PAGES; do
    if page_asks_for_fm_home "$page"; then
      expect "$page is run with FM_HOME set, and its text does not ask for that" page_text_asks_for_fm_home "$page"
    else
      expect "$page tells the operator to set FM_HOME for its commands, and its blocks ran without it" \
        fails page_text_asks_for_fm_home "$page"
    fi
  done
  expect "these blocks of a page that asks for FM_HOME ran without it:$RAN_WITHOUT_FM_HOME" [ -z "$RAN_WITHOUT_FM_HOME" ]
  finish "every block of a page that tells the operator to type its commands with FM_HOME set ($FM_HOME_PAGES) ran with it set to the home that page names, and no other page asks"
}

if ! rehearsal_choose_commits; then
  fail "the rehearsal cannot start: this checkout's history does not supply the commits it needs"
  exit 1
fi
printf '# rehearsing Nexus %s on the original %s; installed %s, lagging clone %s\n' \
  "${REHEARSAL_NEXUS_CODE:0:12}" "${REHEARSAL_BASE:0:12}" "${REHEARSAL_INSTALLED:0:12}" "${REHEARSAL_LAGGING:0:12}"

PLAIN_SETTINGS=$'origin\nrefs/heads/main\npull.ff is not set\nremote.origin.pushurl is not set'
SETTINGS_AT_START=
ORIGINAL_LATER=
MAIN_CUTOVER=
CONTROL_CUTOVER=
MAIN_NOTICE=
CONTROL_NOTICE=
MAIN_UPDATE=
CONTROL_UPDATE=
MAIN_SYNC=
CONTROL_SYNC=
MAIN_HEAL=
CONTROL_HEAL=
ACTIVATION_AT_START=

rehearsal_build_world
rehearsal_build_private
rehearsal_build_installation main
rehearsal_build_installation control
POOL_AT_START=$(pool_name "$(primary_of main)")
MAIN_AT_START=$(snapshot_installation main)
CONTROL_AT_START=$(snapshot_installation control)

test_base_follows_a_merge_dated_earlier
test_fixture_is_an_installation_that_has_run_for_a_while
test_cutover_takes_every_home_to_nexus
test_cutover_leaves_private_folders_alone
test_pool_name_is_unchanged
test_doctor_passes_after_cutover
test_update_notice_follows_nexus_and_only_reads
test_updatenexus_follows_nexus
test_session_start_sync_follows_the_primary
test_updatefirstmate_follows_nexus
test_git_settings_change_nothing_a_script_does
test_removed_settings_file_moves_nothing
test_malformed_settings_file_stops_the_update
test_update_started_in_a_second_mate_home_moves_nothing
test_plain_pull_lands_on_nexus_or_refuses
test_overwritten_nexus_branch_is_refused
test_revert_on_nexus_reaches_every_home
test_new_second_mate_is_a_clone_of_the_primary
test_activation_checks_what_must_exist
test_activation_launcher_link
test_activation_private_layer_home_by_home
test_activation_quality_mode_home_by_home
test_activation_switches_home_by_home
test_activation_daily_updates
test_activation_touches_nothing_else_and_can_be_undone
test_second_mate_homes_are_checked_and_a_lagging_one_catches_up
test_second_mate_home_that_diverged_keeps_its_commits
test_second_mate_home_with_an_uncommitted_edit_is_left_alone
test_the_homes_workspaces_get_the_names_herdr_shows
test_the_sidebar_is_switched_on_and_off
test_the_board_is_switched_on_and_off
test_a_new_laptop_gets_the_recommended_settings
rehearsal_build_review
test_a_new_part_is_held_to_its_lines_by_the_registry_tests
test_a_clean_update_from_the_original_is_merged_locally_and_tested
test_the_hosted_merge_names_the_commit_that_was_tested
test_a_conflicting_update_is_resolved_on_a_branch_of_its_own
test_a_pstack_proposal_is_read_and_checked_on_its_branch
test_the_pre_push_hook_is_installed_once_and_never_overwritten
test_worker_copy_from_the_pool
test_original_past_the_base_goes_straight_to_nexus
test_catch_up_past_the_base_blocks_the_cutover
test_leaving_nexus_by_hand
test_a_third_remote_changes_nothing
test_a_clone_of_nexus_updates_from_its_origin
test_activation_starts_from_a_clone
test_worker_copies_of_a_clone_of_nexus_carry_nexus_work
test_nothing_reached_for_a_live_session
test_blocks_run_with_fm_home_where_their_page_asks
test_runbook_and_rehearsal_agree

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
