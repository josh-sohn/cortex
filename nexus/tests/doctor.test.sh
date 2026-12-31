#!/usr/bin/env bash
# nexus/tests/doctor.test.sh - nexus doctor's checks, and where both update commands take a home.
#
# Run from the repository root: bash nexus/tests/doctor.test.sh
# Offline. Every case builds a disposable world in a temporary folder: a bare
# repository standing in for the original, one standing in for Nexus (the
# original plus Nexus-only commits, among them a provenance record naming the
# two stand-ins), a primary checkout that has adopted Nexus the way the
# cutover does or is a clone of the Nexus stand-in, and a separate home
# folder with config/, data/ and state/.
# The doctor runs through the launcher with FM_ROOT_OVERRIDE and FM_HOME
# pointing at that world; the update cases run the real bin/fm-update.sh the
# same way, with tmux and herdr replaced by stubs that do nothing. Prints one
# line per case and exits non-zero when any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
LAUNCHER=$ROOT/nexus/bin/nexus
UPDATE=$ROOT/bin/fm-update.sh

# Nothing from the shell that started the suite may point a case at a real
# home, terminal session or backlog: the same variables upstream's tests/lib.sh
# clears, plus tmux's.
unset FM_HOME FM_ROOT FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE \
  FM_PROJECTS_OVERRIDE FM_TASK_ID FM_TASK_INBOX FM_BACKEND HERDR_ENV HERDR_PANE_ID \
  HERDR_TAB_ID HERDR_WORKSPACE_ID HERDR_SOCKET_PATH HERDR_SESSION HERDR_BIN_PATH \
  TERM_PROGRAM TASKS_AXI_FILE TASKS_AXI_BACKEND TMUX TMUX_PANE
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-doctor-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
# A provenance record names each stand-in by an address that holds no blank,
# whatever the path of this run's folder holds.
# shellcheck source=nexus/tests/address-lib.sh
. "$ROOT/nexus/tests/address-lib.sh"
test_address_root "$TMP_ROOT" || exit 1
trap 'rm -rf "$TMP_ROOT" ${TEST_ADDRESS_LINK:+"$TEST_ADDRESS_LINK"}' EXIT

# Fixture git sees no user or system configuration.
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL=$TMP_ROOT/gitconfig
git config --file "$GIT_CONFIG_GLOBAL" user.name nexus-test
git config --file "$GIT_CONFIG_GLOBAL" user.email nexus-test@example.invalid
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main
git config --file "$GIT_CONFIG_GLOBAL" advice.detachedHead false

# Terminal-session tools are stubs, so nothing here can reach a live session.
FAKEBIN=$TMP_ROOT/fakebin
mkdir -p "$FAKEBIN"
for tool in tmux herdr zellij; do
  printf '#!/bin/sh\nexit 1\n' > "$FAKEBIN/$tool"
  chmod +x "$FAKEBIN/$tool"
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
# line_has <text> <first> <second>: one line of the text holds both. Other
# scripts' lines, the updater's and the provenance library's, are matched by
# what they name, never by their wording.
line_has() { printf '%s\n' "$1" | grep -F -e "$2" | grep -q -F -e "$3"; }
exits() {  # <status> <command>...
  local rc=0
  "${@:2}" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq "$1" ]
}
expect() {  # <what> <command>...
  "${@:2}" || CASE_ERRORS="$CASE_ERRORS; $1"
}
finish() {  # <case>
  if [ -z "$CASE_ERRORS" ]; then pass "$1"; else fail "$1:${CASE_ERRORS#;}"; fi
  CASE_ERRORS=
}

commit_all() {  # <repo> <message>
  git -C "$1" add -A
  git -C "$1" commit -qm "$2"
}

# Build a world that has adopted Nexus. Echoes its folder. Layout:
#   original.git  the original's stand-in
#   nexus.git     the Nexus stand-in: original's main plus one Nexus commit
#   useed, cseed  working clones used to advance each stand-in
#   main          the primary checkout: origin = original.git, nexus = nexus.git
#   home          FM_HOME, with config/self-update-source = "nexus main"
new_world() {  # <name>
  local w=$TMP_ROOT/$1 address=$TEST_ADDRESS_ROOT/$1
  mkdir -p "$w"
  git init -q --bare "$w/original.git"
  git -C "$w/original.git" symbolic-ref HEAD refs/heads/main
  git init -q --bare "$w/nexus.git"
  git -C "$w/nexus.git" symbolic-ref HEAD refs/heads/main

  git clone -q "$w/original.git" "$w/useed" 2>/dev/null
  printf 'upstream instructions\n' > "$w/useed/AGENTS.md"
  mkdir -p "$w/useed/bin"
  printf 'echo upstream\n' > "$w/useed/bin/tool.sh"
  commit_all "$w/useed" "upstream c1"
  git -C "$w/useed" push -q origin main

  git clone -q "$w/original.git" "$w/cseed" 2>/dev/null
  git -C "$w/cseed" remote set-url --push origin no-push
  git -C "$w/cseed" remote add nexus "$w/nexus.git"
  printf 'nexus integration marker\n' >> "$w/cseed/AGENTS.md"
  mkdir -p "$w/cseed/nexus/provenance" "$w/cseed/nexus/integration-points"
  cat > "$w/cseed/nexus/provenance/firstmate.json" <<EOF
{
  "schema": 1,
  "original": { "repository": "$address/original.git", "branch": "main" },
  "nexus": { "repository": "$address/nexus.git", "branch": "main" }
}
EOF
  printf 'AGENTS.md\tnexus integration marker\ttest identity line\tnexus/tests/doctor.test.sh\n' \
    > "$w/cseed/nexus/integration-points/IPT"
  commit_all "$w/cseed" "nexus c1"
  git -C "$w/cseed" push -q nexus main

  git clone -q "$w/original.git" "$w/main" 2>/dev/null
  git -C "$w/main" remote add nexus "$w/nexus.git"
  git -C "$w/main" fetch -q nexus
  git -C "$w/main" merge -q --ff-only nexus/main
  git -C "$w/main" config branch.main.remote nexus
  git -C "$w/main" config branch.main.merge refs/heads/main
  git -C "$w/main" config pull.ff only

  mkdir -p "$w/home/config" "$w/home/data" "$w/home/state"
  printf 'nexus main\n' > "$w/home/config/self-update-source"
  # A fresh watcher beacon keeps the updater's guard quiet.
  touch "$w/home/state/.last-watcher-beat"
  printf '%s\n' "$w"
}

# Build a world whose primary is a clone of the Nexus stand-in, as git clone
# leaves it: origin is Nexus, there is no other remote, no setting beyond the
# clone's own, and the home holds no config/self-update-source.
new_cloned_world() {  # <name>
  local w
  w=$(new_world "$1")
  rm -rf "$w/main"
  git clone -q "$w/nexus.git" "$w/main"
  rm "$w/home/config/self-update-source"
  printf '%s\n' "$w"
}

# Advance a stand-in by one commit through its seed clone.
advance() {  # <world> <useed|cseed> <message>
  local seed=$1/$2 remote=origin
  [ "$2" = cseed ] && remote=nexus
  printf '%s\n' "$3" >> "$seed/bin/tool.sh"
  commit_all "$seed" "$3"
  git -C "$seed" push -q "$remote" main
}

register_local() {  # <world> <id> <home>
  printf -- '- %s - Test mate (home: %s; scope: test work; projects: none; added 2026-12-22)\n' \
    "$2" "$3" >> "$1/home/data/secondmates.md"
}

# The PATH without Grok, whose one line the doctor adds where Grok is installed:
# a folder that holds it is replaced by links to everything else in it.
PLAIN_PATH=
IFS=: read -r -a path_folders <<< "$PATH"
for folder in "${path_folders[@]}"; do
  if [ -x "$folder/grok" ]; then
    links=$(mktemp -d "$TMP_ROOT/links.XXXXXX")
    ln -s "$folder"/* "$links/"
    rm "$links/grok"
    folder=$links
  fi
  PLAIN_PATH=$PLAIN_PATH:$folder
done

OUT=
RC=

# What the doctor says, whole, of a home that does not update from Nexus.
NOT_ADOPTED='not adopted: this home has no config/self-update-source and its repository has no remote named nexus, so its updates do not come from Nexus; nexus/docs/launcher.md describes what adoption adds'

doctor() {  # <world> [<further folder of programs>]
  OUT=$(PATH="$FAKEBIN${2:+:$2}$PLAIN_PATH" GROK_HOME="$1/grok" FM_ROOT_OVERRIDE="$1/main" FM_HOME="$1/home" "$LAUNCHER" doctor 2>&1)
  RC=$?
}

update() {  # <world>
  OUT=$(PATH="$FAKEBIN:$PATH" FM_ROOT_OVERRIDE="$1/main" FM_HOME="$1/home" "$UPDATE" 2>&1)
  RC=$?
}

head_of() { git -C "$1" rev-parse "${2:-HEAD}"; }

# Every path under a world with its mode, size and modification time, then
# every file's checksum.
snapshot() {  # <world>
  find "$1" -exec ls -ld {} + | sort
  find "$1" -type f -exec cksum {} + | sort
}

test_adopted_world_passes_every_check() {
  local w
  w=$(new_world pass)
  git -C "$w/main" worktree add -q --detach "$w/sm1" main
  register_local "$w" sm1 "$w/sm1"
  printf -- '- far - Remote mate (host: build-box; root: /srv/fm; home: /srv/fm-home; scope: remote work; projects: none; added 2026-12-22)\n' \
    >> "$w/home/data/secondmates.md"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "provenance" has "$OUT" "pass provenance: original path:$w/original.git main, Nexus path:$w/nexus.git main"
  expect "source" has "$OUT" "pass source: config/self-update-source follows nexus main"
  expect "address" has "$OUT" "pass address: remote nexus is path:$w/nexus.git, as recorded"
  expect "not-original" has "$OUT" "pass not-original: the update source, remote nexus"
  expect "lineage" has "$OUT" "pass lineage: the primary is at refs/remotes/nexus/main"
  expect "branch remote" has "$OUT" "pass git branch.main.remote: nexus"
  expect "branch merge" has "$OUT" "pass git branch.main.merge: refs/heads/main"
  expect "pull.ff" has "$OUT" "pass git pull.ff: only"
  expect "local mate" has "$OUT" "pass secondmate sm1: at the primary's commit"
  expect "remote mate skipped" has "$OUT" "skip secondmate far: remote home on build-box"
  expect "integration point" has "$OUT" "pass integration IPT: AGENTS.md carries its marker"
  expect "no failure" lacks "$OUT" "fail "
  expect "what nexus starts" has "$OUT" $'\nstarts: claude\n'
  expect "no warning" lacks "$OUT" "warn"
  expect "no list of watched tools" has "$OUT" "skip tools: there is no config/watched-tools.json"
  expect "summary" has "$OUT" "summary: 10 passed, 0 failed, 2 skipped"
  finish "an adopted home passes every doctor check, skipping only a remote second-mate home and the list of watched tools it does not have"
}

test_not_adopted_home_says_so_once() {
  local w
  w=$(new_world plain)
  git -C "$w/main" remote remove nexus
  rm "$w/home/config/self-update-source"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 3 ]
  expect "the one line" [ "$(printf '%s\n' "$OUT" | sed 1d)" = "$NOT_ADOPTED" ]

  # The original's own code, which holds no provenance record to compare with.
  git -C "$w/main" reset -q --hard origin/main
  doctor "$w"
  expect "without Nexus code: exit $RC" [ "$RC" -eq 3 ]
  expect "without Nexus code: the same line" [ "$(printf '%s\n' "$OUT" | sed 1d)" = "$NOT_ADOPTED" ]
  finish "a clone of the original that has not adopted Nexus gets one plain line and exit 3, not a list of failures, whether or not it holds Nexus's code"
}

# --- a home cloned from the Nexus repository --------------------------------

test_cloned_home_passes_every_check() {
  local w
  w=$(new_cloned_world cloned)
  git -C "$w/main" worktree add -q --detach "$w/sm1" main
  register_local "$w" sm1 "$w/sm1"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "provenance" has "$OUT" "pass provenance: original path:$w/original.git main, Nexus path:$w/nexus.git main"
  expect "source" has "$OUT" "pass source: config/self-update-source is absent, so the updater follows origin main, and origin is Nexus"
  expect "address" has "$OUT" "pass address: remote origin is path:$w/nexus.git, as recorded"
  expect "not-original" has "$OUT" "pass not-original: the update source, remote origin, is path:$w/nexus.git, not the original"
  expect "lineage" has "$OUT" "pass lineage: the primary is at refs/remotes/origin/main"
  expect "branch remote" has "$OUT" "pass git branch.main.remote: origin"
  expect "branch merge" has "$OUT" "pass git branch.main.merge: refs/heads/main"
  expect "pull.ff, which the cutover sets, is skipped by name" has "$OUT" "skip git pull.ff: unset, as git clone leaves it"
  expect "local mate" has "$OUT" "pass secondmate sm1: at the primary's commit"
  expect "integration point" has "$OUT" "pass integration IPT: AGENTS.md carries its marker"
  expect "no failure" lacks "$OUT" "fail "
  expect "summary" has "$OUT" "summary: 9 passed, 0 failed, 2 skipped"

  git -C "$w/main" config pull.ff only
  doctor "$w"
  expect "pull.ff set: passes" has "$OUT" "pass git pull.ff: only"
  expect "pull.ff set: summary" has "$OUT" "summary: 10 passed, 0 failed, 1 skipped"
  # A remote for the original beside origin is not what the updater follows.
  git -C "$w/main" remote add upstream "$w/original.git"
  doctor "$w"
  expect "with the original as a second remote: exit $RC" [ "$RC" -eq 0 ]
  finish "a home cloned from the Nexus repository passes every doctor check on its remote origin, and the one setting only the cutover makes is skipped by name until it is set"
}

test_cloned_home_checks_fail() {
  local w
  w=$(new_cloned_world cloned-faults)
  git -C "$w/main" config branch.main.remote elsewhere
  git -C "$w/main" config branch.main.merge refs/heads/other
  git -C "$w/main" config pull.ff false
  doctor "$w"
  expect "settings: exit $RC" [ "$RC" -eq 1 ]
  expect "branch remote" has "$OUT" "fail git branch.main.remote: is 'elsewhere', expected 'origin'"
  expect "branch merge" has "$OUT" "fail git branch.main.merge: is 'refs/heads/other', expected 'refs/heads/main'"
  expect "a pull.ff of another value" has "$OUT" "fail git pull.ff: is 'false', expected 'only'"

  w=$(new_cloned_world cloned-branch)
  git -C "$w/main" push -q origin main:dev
  git -C "$w/main" switch -q -c dev
  git -C "$w/main" fetch -q origin
  git -C "$w/main" remote set-head origin dev
  doctor "$w"
  expect "other default branch: exit $RC" [ "$RC" -eq 1 ]
  expect "other default branch: named" has "$OUT" "follows origin dev, but Nexus's recorded branch is main"

  w=$(new_cloned_world cloned-record)
  printf '{"schema": 1, ' > "$w/main/nexus/provenance/firstmate.json"
  doctor "$w"
  expect "unreadable record: exit $RC" [ "$RC" -eq 1 ]
  expect "unreadable record: provenance fails" has "$OUT" "fail provenance: nexus/provenance/firstmate.json"
  expect "unreadable record: the source is not compared" line_has "$OUT" "fail source: " "not compared"
  expect "unreadable record: nor the address" line_has "$OUT" "fail address: remote origin is " "not compared"
  expect "unreadable record: not called unadopted" lacks "$OUT" "not adopted"
  finish "in a home cloned from the Nexus repository a wrong git setting, another default branch and an unreadable provenance record each fail"
}

test_origin_that_is_not_nexus_is_not_a_clone_of_it() {
  local w
  w=$(new_cloned_world cloned-elsewhere)
  git init -q --bare "$w/elsewhere.git"
  git -C "$w/main" remote set-url origin "$w/elsewhere.git"
  doctor "$w"
  expect "another repository: exit $RC" [ "$RC" -eq 3 ]
  expect "another repository: not adopted" has "$OUT" "$NOT_ADOPTED"
  git -C "$w/main" remote set-url origin "$w/nexus.git"
  git -C "$w/main" config "url.$w/original.git.insteadOf" "$w/nexus.git"
  doctor "$w"
  expect "insteadOf rewrite to the original: exit $RC" [ "$RC" -eq 3 ]
  expect "insteadOf rewrite to the original: not adopted" has "$OUT" "$NOT_ADOPTED"
  finish "a clone whose origin is another repository, or is rewritten to the original, is not taken for a clone of Nexus"
}

test_cloned_home_lineage() {
  local w before
  w=$(new_cloned_world cloned-lineage)
  advance "$w" cseed "nexus c2"
  git -C "$w/main" fetch -q origin
  doctor "$w"
  expect "ahead: exit $RC" [ "$RC" -eq 0 ]
  expect "ahead: names the distance" has "$OUT" \
    "pass lineage: refs/remotes/origin/main is 1 commit ahead of the primary, so the next update fast-forwards it"
  update "$w"
  # The original has not moved since Nexus forked, so its head is an
  # ancestor of the primary.
  git -C "$w/useed" push -q -f "$w/nexus.git" main:main
  before=$(head_of "$w/main")
  update "$w"
  expect "overwritten: updater reports diverged" line_has "$OUT" diverged origin/main
  expect "overwritten: updater did not move the primary" [ "$(head_of "$w/main")" = "$before" ]
  doctor "$w"
  expect "overwritten: exit $RC" [ "$RC" -eq 1 ]
  expect "overwritten: names the branch going backwards" has "$OUT" \
    "fail lineage: the primary is 2 commits ahead of refs/remotes/origin/main: the Nexus branch went backwards"
  finish "in a home cloned from the Nexus repository lineage is read on origin: it passes when the fetched branch is ahead and fails when the branch was overwritten"
}

test_source_check_fails() {
  local w content label
  w=$(new_world source)
  rm "$w/home/config/self-update-source"
  doctor "$w"
  expect "absent: exit $RC" [ "$RC" -eq 1 ]
  expect "absent: source fails" has "$OUT" "fail source: config/self-update-source is absent"
  expect "absent: origin is the original" has "$OUT" "fail not-original: the update source, remote origin, is the original"
  for content in 'origin main' 'nexus dev' $'nexus main\nnexus main' 'nexus' 'nexus -x'; do
    label=${content//$'\n'/\\n}
    printf '%s\n' "$content" > "$w/home/config/self-update-source"
    doctor "$w"
    expect "'$label': exit $RC" [ "$RC" -eq 1 ]
    expect "'$label': source fails" has "$OUT" "fail source: config/self-update-source"
  done
  printf 'origin main\n' > "$w/home/config/self-update-source"
  doctor "$w"
  expect "origin named: not-original fails too" has "$OUT" "fail not-original: the update source, remote origin, is the original"
  printf 'nexus dev\n' > "$w/home/config/self-update-source"
  doctor "$w"
  expect "other branch: named in the failure" has "$OUT" "follows nexus dev, but Nexus's recorded branch is main"
  finish "the source check fails for an absent, other-remote, other-branch or malformed config/self-update-source"
}

test_address_check_fails() {
  local w
  w=$(new_world address)
  git init -q --bare "$w/elsewhere.git"
  git -C "$w/main" remote set-url nexus "$w/elsewhere.git"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 1 ]
  expect "address fails" has "$OUT" "fail address: remote nexus is path:$w/elsewhere.git, but the provenance record names path:$w/nexus.git"
  expect "not the original still passes" has "$OUT" "pass not-original"
  finish "the address check fails when the nexus remote is not the recorded Nexus repository"
}

test_not_original_check_fails() {
  local w
  w=$(new_world original)
  git -C "$w/main" remote set-url nexus "$w/original.git"
  doctor "$w"
  expect "plain address: not-original fails" has "$OUT" "fail not-original: the update source, remote nexus, is the original path:$w/original.git"
  expect "plain address: address fails" has "$OUT" "fail address"
  expect "plain address: exit $RC" [ "$RC" -eq 1 ]

  w=$(new_world insteadof)
  git -C "$w/main" config "url.$w/original.git.insteadOf" "$w/nexus.git"
  doctor "$w"
  expect "insteadOf rewrite: not-original fails" has "$OUT" "fail not-original: the update source, remote nexus, is the original"

  w=$(new_world mirror)
  git clone -q "$w/original.git" "$w/mirror" 2>/dev/null
  git -C "$w/main" remote set-url nexus "$w/mirror"
  doctor "$w"
  expect "local copy of the original: not-original fails" has "$OUT" "fail not-original: the update source, remote nexus, is the original"
  finish "not-original fails for the original's address, for a url.insteadOf rewrite to it, and for a local copy of it"
}

test_git_settings_fail() {
  local w
  w=$(new_world settings)
  git -C "$w/main" config --unset branch.main.remote
  git -C "$w/main" config branch.main.merge refs/heads/other
  git -C "$w/main" config pull.ff false
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 1 ]
  expect "branch remote" has "$OUT" "fail git branch.main.remote: is 'unset', expected 'nexus'"
  expect "branch merge" has "$OUT" "fail git branch.main.merge: is 'refs/heads/other', expected 'refs/heads/main'"
  expect "pull.ff" has "$OUT" "fail git pull.ff: is 'false', expected 'only'"
  finish "each of the three local git settings fails on its own line when it is missing or wrong"
}

test_secondmate_check_fails() {
  local w
  w=$(new_world mates)
  git -C "$w/main" worktree add -q --detach "$w/old" HEAD~1
  register_local "$w" old "$w/old"
  register_local "$w" gone "$w/gone"
  printf -- '- broken entry without fields\n' >> "$w/home/data/secondmates.md"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 1 ]
  expect "behind" has "$OUT" "fail secondmate old: at $(head_of "$w/old" | cut -c1-12), the primary is at $(head_of "$w/main" | cut -c1-12)"
  expect "missing home" has "$OUT" "fail secondmate gone: home $w/gone is missing"
  expect "malformed entry" has "$OUT" "fail secondmate registry: malformed entry: - broken entry without fields"
  finish "a second-mate home behind the primary, a missing home and a malformed registry entry each fail"
}

test_integration_check_fails() {
  local w
  w=$(new_world points)
  printf 'AGENTS.md\tmarker that is not there\tpurpose\ttest\n' > "$w/main/nexus/integration-points/IPX"
  printf 'bin/missing.sh\tmarker\tpurpose\ttest\n' > "$w/main/nexus/integration-points/IPY"
  printf 'AGENTS.md nexus integration marker without a tab\n' > "$w/main/nexus/integration-points/IPZ"
  printf '../outside\tmarker\tpurpose\ttest\n' > "$w/main/nexus/integration-points/IPW"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 1 ]
  expect "recorded point still passes" has "$OUT" "pass integration IPT"
  expect "missing marker" has "$OUT" "fail integration IPX: AGENTS.md no longer contains its marker: marker that is not there"
  expect "missing file" has "$OUT" "fail integration IPY: upstream file bin/missing.sh is missing"
  expect "no tab" has "$OUT" "fail integration IPZ: must start with an upstream file and its marker text"
  expect "path outside" has "$OUT" "fail integration IPW: upstream file '../outside' must be a path inside the repository"

  w=$(new_world nopoints)
  rm -r "$w/main/nexus/integration-points"
  doctor "$w"
  expect "none recorded: exit $RC" [ "$RC" -eq 0 ]
  expect "none recorded: says so" has "$OUT" "pass integration: no integration points recorded"
  finish "an integration point whose marker or file is gone, or whose line is malformed, fails; none recorded passes"
}

test_what_nexus_starts_is_shown() {
  local w
  w=$(new_world starts)
  printf 'grok\n' > "$w/home/config/nexus-primary"
  printf 'claude\n' > "$w/home/config/crew-harness"
  printf '%s\n' '--trust  --model some-model' > "$w/home/config/nexus-primary-args"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "the tool and its stored arguments" has "$OUT" $'\nstarts: grok --trust --model some-model\n'
  expect "no warning" lacks "$OUT" "warn"
  printf '%s\n' '--model "some model"' > "$w/home/config/nexus-primary-args"
  doctor "$w"
  expect "unusable: it stands in the way of no update, exit $RC" [ "$RC" -eq 0 ]
  expect "unusable: named with the reason" line_has "$OUT" "warn primary: nexus starts nothing in this home: " "config/nexus-primary-args must hold"
  expect "unusable: nothing is shown as started" lacks "$OUT" "starts: "
  expect "unusable: counted" has "$OUT" " skipped, 1 warned"
  finish "the doctor shows the tool nexus starts with its stored arguments, and warns when a settings file stops it"
}

test_workers_that_copy_the_main_tool_are_warned_about() {
  local w crew
  w=$(new_world crew)
  printf 'pi\n' > "$w/home/config/nexus-primary"
  for crew in absent '' default; do
    [ "$crew" = absent ] || printf '%s\n' "$crew" > "$w/home/config/crew-harness"
    doctor "$w"
    expect "'$crew': exit $RC" [ "$RC" -eq 0 ]
    expect "'$crew': warned about" line_has "$OUT" "warn workers: nexus starts pi " "write claude into config/crew-harness"
  done
  printf 'claude\n' > "$w/home/config/crew-harness"
  doctor "$w"
  expect "a tool is named: no warning" lacks "$OUT" "warn"
  rm "$w/home/config/crew-harness" "$w/home/config/nexus-primary"
  doctor "$w"
  expect "the main tool is Claude Code: no warning" lacks "$OUT" "warn"
  finish "a main tool other than Claude Code with no tool named for the workers is warned about, and nothing else is"
}

test_the_row_on_grok_is_named_where_grok_is_used() {
  local w
  w=$(new_world grok)
  doctor "$w"
  expect "neither installed nor started: no line" lacks "$OUT" "grok-row"
  mkdir "$w/programs"
  printf '#!/bin/sh\n' > "$w/programs/grok"
  chmod +x "$w/programs/grok"
  doctor "$w" "$w/programs"
  expect "installed" line_has "$OUT" "skip grok-row: " "nexus grok settings --apply"
  printf 'grok\n' > "$w/home/config/nexus-primary"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "not there" line_has "$OUT" "skip grok-row: " "nexus grok settings --apply"
  mkdir "$w/grok"
  GROK_HOME=$w/grok "$LAUNCHER" grok settings --apply > /dev/null
  doctor "$w"
  expect "there" has "$OUT" "pass grok-row: "
  finish "the doctor says whether Grok's settings show the Nexus row, only where Grok is installed or started"
}

test_allowed_tools_list_is_read_and_reaches_the_homes() {
  local w list id
  w=$(new_world allowed)
  list=$w/home/config/nexus-allowed-tools
  for id in follows own cut; do
    git -C "$w/main" worktree add -q --detach "$w/$id" main
    mkdir -p "$w/$id/config"
    register_local "$w" "$id" "$w/$id"
  done
  printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$w/home" > "$w/follows/.fm-secondmate-parent"
  printf 'notes claude\n' > "$w/own/config/nexus-allowed-tools"
  doctor "$w"
  expect "no list: no line about it" lacks "$OUT" "allowed-tools"
  printf '# our own\nnotes pi/some-provider grok\nwebsite claude\n' > "$list"
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "the list is read" has "$OUT" "pass allowed-tools: config/nexus-allowed-tools names 2 project(s)"
  expect "a home it does not reach is named" has "$OUT" "warn secondmate cut: config/nexus-allowed-tools does not reach this home"
  expect "a home that follows this one is not" lacks "$OUT" "warn secondmate follows"
  expect "a home with a list of its own is not" lacks "$OUT" "warn secondmate own"
  printf 'notes\n' > "$list"
  doctor "$w"
  expect "unusable: exit $RC" [ "$RC" -eq 0 ]
  expect "unusable: named with its line" line_has "$OUT" "warn allowed-tools: " "config/nexus-allowed-tools line 1 names no tool for project notes"
  finish "the doctor reads the list of allowed tools, and names a list it cannot use and a second-mate home the list does not reach"
}

test_watched_tools_without_a_source_are_named() {
  local w list
  w=$(new_world tools)
  list=$w/home/config/watched-tools.json
  cp "$ROOT/nexus/docs/watched-tools.example.json" "$list"
  doctor "$w"
  expect "the example: exit $RC" [ "$RC" -eq 0 ]
  expect "the example passes" has "$OUT" "pass tools: every tool in config/watched-tools.json names where its newest version is published"
  jq 'del(.tools[] | select(.name == "herdr") | .published) | del(.tools[] | select(.name == "claude") | .version_url)
    | del(.tools[] | select(.name == "no-mistakes") | .announce_pattern, .announce_args)' "$list" > "$list.new"
  mv "$list.new" "$list"
  doctor "$w"
  expect "each one without a source is named, and a watched repository needs none" \
    has "$OUT" "skip tools: config/watched-tools.json names no published source for herdr, no-mistakes, claude, so"
  expect "it stands in the way of nothing: exit $RC" [ "$RC" -eq 0 ]
  printf 'not a list\n' > "$list"
  doctor "$w"
  expect "an unreadable list is named" has "$OUT" "skip tools: config/watched-tools.json cannot be read as a list of tools"
  finish "a watched tool that names no published source is named by the doctor, and the example for a new home names one for each"
}

test_provenance_check_fails() {
  local w
  w=$(new_world provenance)
  rm "$w/main/nexus/provenance/firstmate.json"
  doctor "$w"
  expect "missing: exit $RC" [ "$RC" -eq 1 ]
  expect "missing: provenance fails" has "$OUT" "fail provenance: nexus/provenance/firstmate.json"
  expect "missing: address not compared" has "$OUT" "fail address: remote nexus is path:$w/nexus.git; not compared"
  expect "missing: lineage not compared" has "$OUT" "fail lineage: not compared"
  printf '{"original": {"repository": "github.com/example/upstream"}}\n' > "$w/main/nexus/provenance/firstmate.json"
  doctor "$w"
  expect "incomplete: provenance fails" has "$OUT" "fail provenance: nexus/provenance/firstmate.json"
  finish "a missing or incomplete provenance record fails, and the checks that need it say they were not compared"
}

test_lineage_fetched_ahead_passes() {
  local w
  w=$(new_world ahead)
  advance "$w" cseed "nexus c2"
  git -C "$w/main" fetch -q nexus
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "passes, naming the distance" has "$OUT" \
    "pass lineage: refs/remotes/nexus/main is 1 commit ahead of the primary, so the next update fast-forwards it"
  finish "lineage passes when the fetched Nexus branch is ahead of the primary on the same line"
}

# The cutover rehearsal's finding: Nexus's branch force-overwritten with the
# original's head. The updater refuses to move the home; the doctor must fail.
test_lineage_branch_went_backwards_fails() {
  local w before
  w=$(new_world backwards)
  doctor "$w"
  expect "before the overwrite: exit $RC" [ "$RC" -eq 0 ]
  # The original has not moved since Nexus forked, so its head is an
  # ancestor of the primary.
  git -C "$w/useed" push -q -f "$w/nexus.git" main:main
  before=$(head_of "$w/main")
  update "$w"
  expect "updater reports diverged" line_has "$OUT" diverged refs/remotes/nexus/main
  expect "updater did not move the primary" [ "$(head_of "$w/main")" = "$before" ]
  doctor "$w"
  expect "after the overwrite: exit $RC" [ "$RC" -eq 1 ]
  expect "names the branch going backwards" has "$OUT" \
    "fail lineage: the primary is 1 commit ahead of refs/remotes/nexus/main: the Nexus branch went backwards"
  finish "lineage fails when the fetched Nexus branch went backwards behind the primary"
}

test_lineage_replaced_history_fails() {
  local w
  w=$(new_world replaced)
  advance "$w" useed "upstream c2"
  git -C "$w/useed" push -q -f "$w/nexus.git" main:main
  update "$w"
  expect "updater reports diverged" line_has "$OUT" diverged refs/remotes/nexus/main
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 1 ]
  expect "names the unrelated history" has "$OUT" \
    "and refs/remotes/nexus/main ($(head_of "$w/main" refs/remotes/nexus/main | cut -c1-12)) share no line of history"
  expect "no backwards message" lacks "$OUT" "went backwards"
  finish "lineage fails, with its own message, when the fetched Nexus branch shares no line of history with the primary"
}

test_lineage_never_fetched_is_unknown() {
  local w
  w=$(new_world unfetched)
  git -C "$w/main" update-ref -d refs/remotes/nexus/main
  doctor "$w"
  expect "exit $RC" [ "$RC" -eq 0 ]
  expect "reads as unknown" has "$OUT" "skip lineage: unknown: refs/remotes/nexus/main has never been fetched"
  expect "counted as skipped" has "$OUT" "summary: 9 passed, 0 failed, 2 skipped"
  finish "lineage reads as unknown, not as a failure, when the Nexus branch has never been fetched"
}

test_doctor_changes_nothing() {
  local w before after
  w=$(new_world readonly)
  git -C "$w/main" worktree add -q --detach "$w/sm1" main
  register_local "$w" sm1 "$w/sm1"
  before=$(snapshot "$w")
  doctor "$w"
  after=$(snapshot "$w")
  expect "passing run: exit $RC" [ "$RC" -eq 0 ]
  expect "passing run: nothing changed" [ "$before" = "$after" ]
  printf 'origin main\n' > "$w/home/config/self-update-source"
  git -C "$w/main" config --unset pull.ff
  before=$(snapshot "$w")
  doctor "$w"
  after=$(snapshot "$w")
  expect "failing run: exit $RC" [ "$RC" -eq 1 ]
  expect "failing run: nothing changed" [ "$before" = "$after" ]
  finish "the doctor changes no file, folder, git setting or reference, passing or failing"
}

test_doctor_usage() {
  local out rc
  out=$("$LAUNCHER" doctor --help 2>&1)
  rc=$?
  expect "help: exit $rc" [ "$rc" -eq 0 ]
  expect "help: usage line" has "$out" "Usage: nexus-doctor.sh [--help]"
  out=$("$LAUNCHER" doctor extra 2>&1)
  rc=$?
  expect "extra argument: exit $rc" [ "$rc" -eq 2 ]
  finish "nexus doctor --help prints its header and an unknown argument exits 2"
}

# updatenexus is the doctor followed by the
# updatefirstmate procedure, whose mechanical step is bin/fm-update.sh.
test_both_update_commands_end_at_nexus() {
  local w original_new
  w=$(new_world routes)
  advance "$w" cseed "nexus c2"
  advance "$w" useed "upstream c2"
  original_new=$(head_of "$w/original.git" main)

  doctor "$w"
  expect "updatenexus: doctor passes first (exit $RC)" [ "$RC" -eq 0 ]
  update "$w"
  expect "updatenexus: updater exit $RC" [ "$RC" -eq 0 ]
  expect "updatenexus: reads the source" line_has "$OUT" config/self-update-source "nexus main"
  expect "updatenexus: at the Nexus stand-in" [ "$(head_of "$w/main")" = "$(head_of "$w/nexus.git" main)" ]
  # Fetch the original's new commit so the ancestry question has an answer.
  git -C "$w/main" fetch -q origin
  expect "updatenexus: the original's new commit did not come in" \
    exits 1 git -C "$w/main" merge-base --is-ancestor "$original_new" HEAD

  advance "$w" cseed "nexus c3"
  update "$w"
  expect "updatefirstmate: updater exit $RC" [ "$RC" -eq 0 ]
  expect "updatefirstmate: reads the source" line_has "$OUT" config/self-update-source "nexus main"
  expect "updatefirstmate: at the Nexus stand-in" [ "$(head_of "$w/main")" = "$(head_of "$w/nexus.git" main)" ]
  finish "updatenexus and updatefirstmate both take the primary to the Nexus stand-in, not the original"
}

test_both_update_commands_follow_origin_in_a_cloned_home() {
  local w
  w=$(new_cloned_world cloned-routes)
  advance "$w" cseed "nexus c2"
  advance "$w" useed "upstream c2"
  doctor "$w"
  expect "updatenexus: doctor passes first (exit $RC)" [ "$RC" -eq 0 ]
  update "$w"
  expect "updatenexus: updater exit $RC" [ "$RC" -eq 0 ]
  expect "updatenexus: no settings file is read" lacks "$OUT" "config/self-update-source"
  expect "updatenexus: at the Nexus stand-in" [ "$(head_of "$w/main")" = "$(head_of "$w/nexus.git" main)" ]
  expect "updatenexus: the original's new commit was not fetched" \
    exits 128 git -C "$w/main" cat-file -e "$(head_of "$w/original.git" main)^{commit}"
  advance "$w" cseed "nexus c3"
  update "$w"
  expect "updatefirstmate: updater exit $RC" [ "$RC" -eq 0 ]
  expect "updatefirstmate: at the Nexus stand-in" [ "$(head_of "$w/main")" = "$(head_of "$w/nexus.git" main)" ]
  doctor "$w"
  expect "the doctor passes afterwards (exit $RC)" [ "$RC" -eq 0 ]
  finish "in a home cloned from the Nexus repository both update commands follow origin to the Nexus stand-in"
}

test_settings_file_removed_reports_diverged() {
  local w before
  w=$(new_world removed)
  advance "$w" useed "upstream c2"
  rm "$w/home/config/self-update-source"
  before=$(head_of "$w/main")
  update "$w"
  expect "updater exit $RC" [ "$RC" -eq 0 ]
  expect "no source line" lacks "$OUT" "config/self-update-source"
  expect "reported as diverged" line_has "$OUT" diverged origin/main
  expect "not moved" [ "$(head_of "$w/main")" = "$before" ]
  expect "still on main" [ "$(git -C "$w/main" symbolic-ref --short HEAD)" = main ]
  doctor "$w"
  expect "doctor then fails (exit $RC)" [ "$RC" -eq 1 ]
  expect "doctor names the original as the source" has "$OUT" "fail not-original: the update source, remote origin, is the original"
  finish "with the settings file removed, a home holding a Nexus-only commit is reported diverged and left where it is"
}

test_adopted_world_passes_every_check
test_not_adopted_home_says_so_once
test_cloned_home_passes_every_check
test_cloned_home_checks_fail
test_origin_that_is_not_nexus_is_not_a_clone_of_it
test_cloned_home_lineage
test_source_check_fails
test_address_check_fails
test_not_original_check_fails
test_git_settings_fail
test_secondmate_check_fails
test_integration_check_fails
test_what_nexus_starts_is_shown
test_workers_that_copy_the_main_tool_are_warned_about
test_allowed_tools_list_is_read_and_reaches_the_homes
test_the_row_on_grok_is_named_where_grok_is_used
test_watched_tools_without_a_source_are_named
test_provenance_check_fails
test_lineage_fetched_ahead_passes
test_lineage_branch_went_backwards_fails
test_lineage_replaced_history_fails
test_lineage_never_fetched_is_unknown
test_doctor_changes_nothing
test_doctor_usage
test_both_update_commands_end_at_nexus
test_both_update_commands_follow_origin_in_a_cloned_home
test_settings_file_removed_reports_diverged

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
