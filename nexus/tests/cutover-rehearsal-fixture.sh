# shellcheck shell=bash
# nexus/tests/cutover-rehearsal-fixture.sh - the disposable installation the cutover rehearsal runs against.
#
# Usage: . nexus/tests/cutover-rehearsal-fixture.sh
#        Source it with ROOT set to the repository root and WORLD set to an
#        empty temporary folder. Everything is written under WORLD, and the only
#        thing read outside it is ROOT's committed history. The one exception
#        is a WORLD whose path holds a blank: the provenance record then names
#        the stand-ins through a link to WORLD from a folder under /tmp, as
#        nexus/tests/address-lib.sh explains, and the caller removes that
#        folder, TEST_ADDRESS_LINK, with WORLD.
#
# Sourcing isolates the shell first. It clears every variable that could point
# a script at a real home, settings file, terminal session or git repository, gives git a
# configuration of its own, moves HOME and the pool root into WORLD, and puts
# stubs for the terminal-session tools, the agents and the network clients
# first on PATH. A stub fails and records its call in $WORLD/stub-calls, so a
# rehearsal can show that nothing reached for a live session.
#
# The code under rehearsal is ROOT's committed HEAD. Three commits of ROOT's
# history stand for the original repository's past:
#   REHEARSAL_BASE       the original commit Nexus is built on, as
#                        nexus/tests/parity-lib.sh finds it.
#   REHEARSAL_INSTALLED  the commit the installed home is on. Set
#                        NEXUS_REHEARSAL_INSTALLED to choose it; the default
#                        is ten commits before the base.
#   REHEARSAL_LAGGING    the older commit a clone-kind second-mate home is
#                        still on. Set NEXUS_REHEARSAL_LAGGING to choose it;
#                        the default is five commits before the installed one.
#
# rehearsal_build_world builds, once:
#   $WORLD/original.git  bare stand-in for the original repository, main at the base
#   $WORLD/nexus.git     bare stand-in for the Nexus repository: ROOT's HEAD
#                        plus one commit whose provenance record names the two
#                        stand-ins, so nexus doctor can compare addresses
#   $WORLD/oseed, cseed  working clones that advance each stand-in
#
# rehearsal_build_installation <name> builds one installation under
# $WORLD/<name>, shaped like a home that has run for a while:
#   firstmate/                        the primary: a clone of the original on
#                                     main at the installed commit
#   homes/linked/firstmate/           a second-mate home that is a linked copy
#                                     of the primary's repository, detached
#   homes/clone/firstmate/            a second-mate home that is a separate
#                                     clone whose origin is the primary's path,
#                                     on main at the lagging commit
#   pool/.treehouse/<pool>/3/firstmate/
#                                     a second-mate home in a worker pool slot:
#                                     a linked copy under the pool root, detached
# Every home carries config/, data/, state/ and projects/ with content, the
# mates carry their identity markers and a charter, and the primary carries
# the registry, the charter copies, the model pins and a watched-tools entry
# for its own repository. No home has a live terminal session or a task in
# flight.
#
# rehearsal_build_cloned_installation <name> builds one of the same shape whose
# primary never was a Firstmate home: a clone of the Nexus stand-in, as git
# clone leaves it, so its origin is Nexus. Every home of it is on Nexus's
# head.
#
# rehearsal_build_private builds, once, $WORLD/private: a private folder
# outside every working copy, as an owner would keep one, holding one skill,
# the map that gives it to the primary and the three kinds of second-mate
# home, and the list of switches chosen for each home id. It holds no
# quality.conf, so the quality layer starts as it does in a real home: absent.
#
# rehearsal_build_review builds, once, what a person reviewing an update works
# in: $WORLD/review-original.git and $WORLD/review-nexus.git, copies of the
# two stand-ins as they are at that moment, and $WORLD/review, a development
# copy whose origin is the second. A review moves only these, so no
# installation sees it. review_commit adds one commit to a branch of either.

: "${ROOT:?set ROOT to the repository root before sourcing}"
: "${WORLD:?set WORLD to an empty temporary folder before sourcing}"

# Whole families go, not a list of known names: a variable this file has never
# heard of is exactly the one that would reach a real home.
while IFS= read -r rehearsal_name; do
  unset "$rehearsal_name"
done < <(compgen -v | grep -E '^(FM_|GIT_|HERDR_|TMUX|ZELLIJ|REX_|TREEHOUSE_|TASKS_AXI_|TERM_PROGRAM|WEZTERM_|XDG_CONFIG_HOME$|CLAUDE_CONFIG_DIR$)')
unset rehearsal_name

export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL=$WORLD/gitconfig
export GIT_TERMINAL_PROMPT=0
export HOME=$WORLD/user-home
export TREEHOUSE_ROOT=$WORLD/user-pool
export TREEHOUSE_NO_UPDATE_CHECK=1
mkdir -p "$HOME" "$TREEHOUSE_ROOT"
git config --file "$GIT_CONFIG_GLOBAL" user.name nexus-rehearsal
git config --file "$GIT_CONFIG_GLOBAL" user.email nexus-rehearsal@example.invalid
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch main
git config --file "$GIT_CONFIG_GLOBAL" advice.detachedHead false

# shellcheck source=nexus/tests/address-lib.sh
. "$ROOT/nexus/tests/address-lib.sh"
test_address_root "$WORLD" || return 1

REHEARSAL_STUB_CALLS=$WORLD/stub-calls
REHEARSAL_STUBS=$WORLD/stubs
mkdir -p "$REHEARSAL_STUBS"
for rehearsal_tool in tmux herdr zellij cmux orca paseo rex tern hc gh ssh curl claude codex pi no-mistakes; do
  printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >> "%s"\nexit 1\n' "$rehearsal_tool" "$REHEARSAL_STUB_CALLS" \
    > "$REHEARSAL_STUBS/$rehearsal_tool"
  chmod +x "$REHEARSAL_STUBS/$rehearsal_tool"
done
unset rehearsal_tool
export PATH=$REHEARSAL_STUBS:$PATH

# shellcheck source=nexus/tests/parity-lib.sh
. "$ROOT/nexus/tests/parity-lib.sh"

head_of() {  # <repository> [<revision>]
  git -C "$1" rev-parse "${2:-HEAD}"
}

rehearsal_commit() {  # <revision>: its commit id in ROOT, or nothing
  git -C "$ROOT" rev-parse --verify --quiet "$1^{commit}" 2>/dev/null
}

# Choose the three commits described in the header. Prints the reason and
# returns 1 when ROOT's history cannot supply them.
rehearsal_choose_commits() {
  REHEARSAL_NEXUS_CODE=$(rehearsal_commit HEAD) || {
    echo "cutover rehearsal: $ROOT has no commit to rehearse" >&2
    return 1
  }
  if ! parity_original_base "$ROOT"; then
    echo "cutover rehearsal: $PARITY_REASON" >&2
    return 1
  fi
  REHEARSAL_BASE=$PARITY_BASE
  REHEARSAL_INSTALLED=$(rehearsal_commit "${NEXUS_REHEARSAL_INSTALLED:-$REHEARSAL_BASE~10}") \
    || REHEARSAL_INSTALLED=
  if [ -z "$REHEARSAL_INSTALLED" ] && [ -z "${NEXUS_REHEARSAL_INSTALLED:-}" ]; then
    REHEARSAL_INSTALLED=$REHEARSAL_BASE
  fi
  if [ -z "$REHEARSAL_INSTALLED" ] \
    || ! git -C "$ROOT" merge-base --is-ancestor "$REHEARSAL_INSTALLED" "$REHEARSAL_BASE"; then
    echo "cutover rehearsal: NEXUS_REHEARSAL_INSTALLED must name an ancestor of the base ${REHEARSAL_BASE:0:12}" >&2
    return 1
  fi
  REHEARSAL_LAGGING=$(rehearsal_commit "${NEXUS_REHEARSAL_LAGGING:-$REHEARSAL_INSTALLED~5}") \
    || REHEARSAL_LAGGING=
  if [ -z "$REHEARSAL_LAGGING" ] && [ -z "${NEXUS_REHEARSAL_LAGGING:-}" ]; then
    REHEARSAL_LAGGING=$REHEARSAL_INSTALLED
  fi
  if [ -z "$REHEARSAL_LAGGING" ] \
    || ! git -C "$ROOT" merge-base --is-ancestor "$REHEARSAL_LAGGING" "$REHEARSAL_INSTALLED"; then
    echo "cutover rehearsal: NEXUS_REHEARSAL_LAGGING must name an ancestor of the installed commit ${REHEARSAL_INSTALLED:0:12}" >&2
    return 1
  fi
}

rehearsal_build_world() {
  git init -q --bare "$WORLD/original.git"
  git -C "$WORLD/original.git" symbolic-ref HEAD refs/heads/main
  git -C "$WORLD/original.git" fetch -q --no-tags "$ROOT" "$REHEARSAL_BASE"
  git -C "$WORLD/original.git" update-ref refs/heads/main "$REHEARSAL_BASE"
  git clone -q "$WORLD/original.git" "$WORLD/oseed"

  git clone -q --bare "$WORLD/original.git" "$WORLD/nexus.git"
  git -C "$WORLD/nexus.git" remote remove origin
  git -C "$WORLD/nexus.git" fetch -q --no-tags "$ROOT" "$REHEARSAL_NEXUS_CODE"
  git -C "$WORLD/nexus.git" update-ref refs/heads/main "$REHEARSAL_NEXUS_CODE"
  git clone -q "$WORLD/nexus.git" "$WORLD/cseed"
  mkdir -p "$WORLD/cseed/nexus/provenance"
  cat > "$WORLD/cseed/nexus/provenance/firstmate.json" <<EOF
{
  "schema": 1,
  "original": { "repository": "$TEST_ADDRESS_ROOT/original.git", "branch": "main" },
  "nexus": { "repository": "$TEST_ADDRESS_ROOT/nexus.git", "branch": "main" }
}
EOF
  git -C "$WORLD/cseed" add -A
  git -C "$WORLD/cseed" commit -qm "rehearsal: point the provenance record at the stand-ins"
  git -C "$WORLD/cseed" push -q origin main
}

rehearsal_build_private() {
  local private=$WORLD/private
  mkdir -p "$private/skills/sample-skill"
  printf -- '---\nname: sample-skill\ndescription: A private sample skill.\n---\n\n# sample-skill\n' \
    > "$private/skills/sample-skill/SKILL.md"
  {
    printf '# home id, then the skills that home gets\n'
    printf 'main sample-skill\nlinked sample-skill\nclone sample-skill\nslot sample-skill\n'
  } > "$private/skills.map"
  {
    printf '# home id, then the switches chosen for that home\n'
    printf 'main nexus-update-notice-dedupe nexus-error-pause\n'
    printf 'linked nexus-error-pause\n'
    printf 'slot supervision-handoff-ack nexus-error-pause\n'
  } > "$private/flags"
}

rehearsal_build_review() {
  local name
  for name in original nexus; do
    git clone -q --bare "$WORLD/$name.git" "$WORLD/review-$name.git"
    git -C "$WORLD/review-$name.git" remote remove origin
  done
  git clone -q "$WORLD/review-nexus.git" "$WORLD/review"
}

# Add one commit to a branch of a review stand-in, creating the branch from
# main when it is new. The command runs in a checkout of the branch and makes
# the change.
review_commit() {  # <repository> <branch> <message> <command>...
  local seed=$WORLD/review-seed
  rm -rf "$seed"
  git clone -q "$1" "$seed"
  git -C "$seed" switch -q "$2" 2>/dev/null || git -C "$seed" switch -q -c "$2"
  (cd "$seed" && "${@:4}")
  git -C "$seed" add -A
  git -C "$seed" commit -qm "$3"
  git -C "$seed" push -q origin "$2"
  rm -rf "$seed"
}

# Add one commit to a stand-in, as its own project would.
advance_original() {  # <message>
  git -C "$WORLD/oseed" pull -q origin main
  printf '%s\n' "$1" >> "$WORLD/oseed/README.md"
  git -C "$WORLD/oseed" commit -qam "$1"
  git -C "$WORLD/oseed" push -q origin main
}

advance_nexus() {  # <message>
  git -C "$WORLD/cseed" pull -q origin main
  mkdir -p "$WORLD/cseed/nexus"
  printf '%s\n' "$1" >> "$WORLD/cseed/nexus/rehearsal-notes"
  git -C "$WORLD/cseed" add -A
  git -C "$WORLD/cseed" commit -qm "$1"
  git -C "$WORLD/cseed" push -q origin main
}

revert_nexus_head() {
  git -C "$WORLD/cseed" pull -q origin main
  git -C "$WORLD/cseed" revert --no-edit HEAD >/dev/null
  git -C "$WORLD/cseed" push -q origin main
}

# The folder name the worker pool gives a repository: its own folder name and
# the first six hex digits of the sha256 of its origin address.
pool_name() {  # <repository>
  local url digest
  url=$(git -C "$1" remote get-url origin) || return 1
  if command -v shasum >/dev/null 2>&1; then
    digest=$(printf '%s' "$url" | shasum -a 256)
  else
    digest=$(printf '%s' "$url" | sha256sum)
  fi
  printf '%s-%s\n' "$(basename "$1")" "${digest:0:6}"
}

primary_of() { printf '%s\n' "$WORLD/$1/firstmate"; }  # <installation>

# The slot home is found where it was built, not from the pool name of the
# moment, so a step that changed the origin address cannot hide it.
mate_home() {  # <installation> <linked|clone|slot>
  local home
  case "$2" in
    linked | clone) printf '%s\n' "$WORLD/$1/homes/$2/firstmate" ;;
    slot)
      for home in "$WORLD/$1"/pool/.treehouse/*/3/firstmate; do
        printf '%s\n' "$home"
      done
      ;;
  esac
}

REHEARSAL_MATES="linked clone slot"

# The private folders of one home, with content a cutover must leave alone.
rehearsal_seed_private() {  # <home> <label>
  local home=$1 label=$2
  mkdir -p "$home/config" "$home/data" "$home/state/$label.inbox/handled" "$home/projects"
  printf 'setting of %s\n' "$label" > "$home/config/sample-setting"
  printf '# Backlog of %s\n\n## Queued\n\n- sample-item - a queued item\n' "$label" > "$home/data/backlog.md"
  printf '# Learnings of %s\n\n- A fact worth keeping.\n' "$label" > "$home/data/learnings.md"
  printf 'done [at=1700000000]: sample work finished\n' > "$home/state/$label.status"
  printf 'a handled instruction\n' > "$home/state/$label.inbox/handled/1.msg"
  # A project clone with a commit, a branch that exists nowhere else and a file
  # nobody committed.
  git init -q --template= "$home/projects/sample"
  printf 'project of %s\n' "$label" > "$home/projects/sample/README.md"
  git -C "$home/projects/sample" add -A
  git -C "$home/projects/sample" commit -qm "sample project"
  git -C "$home/projects/sample" branch unlanded-work
  printf 'not committed\n' > "$home/projects/sample/notes.txt"
}

rehearsal_build_installation() {  # <name>
  local primary
  primary=$(primary_of "$1")
  mkdir -p "$WORLD/$1/homes/linked" "$WORLD/$1/homes/clone"
  # The primary as first installed, the clone-kind home made from it then, and
  # the primary moved on since without the clone.
  git clone -q --no-checkout "$WORLD/original.git" "$primary"
  git -C "$primary" reset -q --hard "$REHEARSAL_LAGGING"
  git clone -q "$primary" "$(mate_home "$1" clone)"
  git -C "$primary" merge -q --ff-only "$REHEARSAL_INSTALLED"
  rehearsal_furnish_installation "$1"
}

rehearsal_build_cloned_installation() {  # <name>
  local primary
  primary=$(primary_of "$1")
  mkdir -p "$WORLD/$1/homes/linked" "$WORLD/$1/homes/clone"
  git clone -q "$WORLD/nexus.git" "$primary"
  git clone -q "$primary" "$(mate_home "$1" clone)"
  rehearsal_furnish_installation "$1"
}

# What both kinds of installation share once the primary and the clone-kind
# home are there: the two homes linked to the primary's repository, every
# home's private folders and the mates' records.
rehearsal_furnish_installation() {  # <name>
  local inst=$WORLD/$1 primary slot id home
  primary=$(primary_of "$1")
  git -C "$primary" worktree add -q --detach "$(mate_home "$1" linked)" main
  slot=$inst/pool/.treehouse/$(pool_name "$primary")/3/firstmate
  mkdir -p "$(dirname "$slot")"
  git -C "$primary" worktree add -q --detach "$slot" main

  rehearsal_seed_private "$primary" primary
  : > "$primary/data/secondmates.md"
  {
    printf '# Second-mate harness: default, then one pin per mate.\n'
    printf 'claude model-a high\n'
  } > "$primary/config/secondmate-harness"
  for id in $REHEARSAL_MATES; do
    home=$(mate_home "$1" "$id")
    rehearsal_seed_private "$home" "$id"
    printf '%s\n' "$id" > "$home/.fm-secondmate-home"
    printf 'schema=fm-secondmate-parent.v1\nroute=local\nparent_home=%s\n' "$primary" \
      > "$home/.fm-secondmate-parent"
    printf '# Charter of %s\n\nLook after sample work and stay inside it.\n' "$id" > "$home/data/charter.md"
    mkdir -p "$primary/data/$id"
    cp "$home/data/charter.md" "$primary/data/$id/brief.md"
    printf -- '- %s - Sample mate of the %s kind (home: %s; scope: sample work; projects: sample; added 2026-01-01)\n' \
      "$id" "$id" "$home" >> "$primary/data/secondmates.md"
    printf 'mate %s: claude model-b high\n' "$id" >> "$primary/config/secondmate-harness"
  done
  jq -n --arg repo "$primary" '{tools: [{name: "firstmate", git: {repo: $repo}}]}' \
    > "$primary/config/watched-tools.json"
}

# One line per entry under a home's private folders and identity markers:
# kind and permissions with the path, then the content hash of every file.
# Two snapshots are equal exactly when nothing was added, removed, retyped,
# re-permissioned or changed by a single byte.
snapshot_home() {  # <label> <home>
  local label=$1 home=$2 files
  (
    cd "$home" || exit 1
    LC_ALL=C find config data state projects .fm-secondmate-home .fm-secondmate-parent \
      \( -type f -o -type d -o -type l \) -exec ls -ldn {} + 2>/dev/null \
      | awk -v label="$label" '{ print label, substr($1, 1, 10), $9, $10, $11 }' | LC_ALL=C sort
    files=$(find config data state projects .fm-secondmate-home .fm-secondmate-parent -type f 2>/dev/null \
      | LC_ALL=C sort)
    printf '%s\n' "$files" | git hash-object --no-filters --stdin-paths \
      | paste -d ' ' - <(printf '%s\n' "$files") | sed "s|^|$label |"
  )
}

snapshot_installation() {  # <installation>
  local id
  snapshot_home primary "$(primary_of "$1")"
  for id in $REHEARSAL_MATES; do
    snapshot_home "$id" "$(mate_home "$1" "$id")"
  done
}

# The commit of every home of an installation, one "<home> <commit>" per line.
installation_heads() {  # <installation>
  local id
  printf 'primary %s\n' "$(head_of "$(primary_of "$1")")"
  for id in $REHEARSAL_MATES; do
    printf '%s %s\n' "$id" "$(head_of "$(mate_home "$1" "$id")")"
  done
}

# True when every home of the installation is on the commit.
all_homes_at() {  # <installation> <commit>
  local line
  while IFS= read -r line; do
    [ "${line#* }" = "$2" ] || return 1
  done < <(installation_heads "$1")
}
