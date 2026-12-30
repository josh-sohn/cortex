#!/usr/bin/env bash
# cortex/tests/publish-check.test.sh - cortex/bin/cortex-publish-check.sh and
# the sample pre-push hook cortex/hooks/pre-push.
#
# Covers: a clean commit passes; the check refuses each of its four cases (a
# private path, a link upstream does not have, a deny-list word, a secret
# pattern) with one line per finding and never prints a secret; a link and
# history that come from --upstream pass, and a merge is checked only for what
# it adds; history is checked commit by commit; public mode and an absent
# private layer skip the deny list and say so; the private layer is found
# through the pointer of the home that holds a project clone, from a linked
# copy too; a pointer that does not resolve is an error; the sample hook,
# installed with the documented command, refuses a bad push and lets a clean
# one through; Cortex's own files pass the public check.
#
# Every repository and private folder is a fake under a temporary root. Secret
# values are assembled at run time so this file never holds one.
# Run from the repository root: bash cortex/tests/publish-check.test.sh
# Every case runs through run_case by name, which shellcheck cannot follow.
# shellcheck disable=SC2329
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
CHECK="$ROOT/cortex/bin/cortex-publish-check.sh"

# No inherited home, task or git configuration may reach a fixture: an
# inherited core.hooksPath would run another task's hooks in fixture
# repositories and would hide the hook this suite installs.
unset FM_HOME FM_ROOT FM_TASK_ID FM_TASK_INBOX CORTEX_UPSTREAM_REF
for v in $(compgen -v GIT_CONFIG_); do unset "$v"; done
# shellcheck source=tests/git-config-helpers.sh
. "$ROOT/tests/git-config-helpers.sh"
export GIT_AUTHOR_NAME='Cortex Tests' GIT_AUTHOR_EMAIL=tests@example.invalid
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL

base=${TMPDIR:-/tmp}
if [ "$(git -C "$base" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
  base=/tmp
fi
T=$(mktemp -d "$base/cortex-publish-test.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P) || exit 1
trap 'rm -rf "$T"' EXIT

FAILED=0

fail() {
  echo "FAIL: $*"
  exit 1
}

run_case() {
  local name=$1
  mkdir -p "$T/$name"
  if (cd "$T/$name" && "$name") > "$T/$name.log" 2>&1; then
    echo "ok - $name"
  else
    echo "not ok - $name"
    sed 's/^/#   /' "$T/$name.log"
    FAILED=1
  fi
}

# --- fixtures ------------------------------------------------------------------

# make_repo <dir>: a repository with one upstream-shaped commit, tagged base.
make_repo() {
  local d=$1
  git init -q -b main "$d"
  mkdir -p "$d/.agents/skills/tracked-skill" "$d/.claude/mods/a-mod"
  echo tracked > "$d/.agents/skills/tracked-skill/SKILL.md"
  echo mod > "$d/.claude/mods/a-mod/README"
  ln -s ../../.claude/mods/a-mod "$d/.agents/skills/a-mod"
  printf 'config/\ndata/\nstate/\nprojects/\n' > "$d/.gitignore"
  git -C "$d" add -A
  git -C "$d" commit -qm initial
  git -C "$d" tag base
}

# make_private <dir>: a fake private folder with a deny list.
make_private() {
  mkdir -p "$1"
  printf '# private words\nExampleCorp\n\n  project nightjar  \n' > "$1/publish-denylist"
}

# commit_file <repo> <path> <content> [message]
commit_file() {
  mkdir -p "$(dirname "$1/$2")"
  printf '%s\n' "$3" > "$1/$2"
  git -C "$1" add -f -- "$2"
  git -C "$1" commit -qm "${4:-add $2}"
}

# run_check <args>...: run the check, keeping output in out and status in rc.
run_check() {
  "$CHECK" "$@" > out 2>&1
  rc=$?
}

expect_rc() {
  [ "$rc" = "$1" ] || fail "exit $rc, want $1: $(cat out)"
}

# placed: the last run's output with the path of this test's temporary folder
# written as <tmp>. A search for a word that must not be there, or for how
# often one is, reads this text: the check prints the folders it was given,
# and a word in the name of a folder the run lies in is not a finding.
placed() {
  local text
  text=$(cat out) || return 1
  text=${text//"$T"/<tmp>}
  printf '%s\n' "$text"
}

expect_line() {
  grep -q -- "$1" out || fail "no line matching '$1' in: $(cat out)"
}

repeat() {
  local s='' i=0
  while [ "$i" -lt "$2" ]; do
    s="$s$1"
    i=$((i + 1))
  done
  printf '%s' "$s"
}

# --- cases -----------------------------------------------------------------------

clean_commit_passes() {
  make_repo r
  make_private p
  commit_file r docs/notes.md 'an ordinary change, including the word corp and nightjar alone'
  run_check -C r --private p base..HEAD
  expect_rc 0
  expect_line 'deny list: 2 entries from'
  expect_line 'ok: 1 commits checked (paths, links, deny list, secrets)'
}

refuses_private_paths() {
  make_repo r
  for d in config data state projects; do
    mkdir -p "r/$d/sub"
    echo private > "r/$d/sub/file"
  done
  echo private > r/data-not-private.txt
  git -C r add -f -A
  git -C r commit -qm 'add private folders'
  run_check -C r --public base..HEAD
  expect_rc 1
  for d in config data state projects; do
    expect_line "refused: [0-9a-f]\{12\} adds private path $d/sub/file"
  done
  [ "$(grep -c 'refused: [0-9a-f]\{12\} ' <<<"$(placed)")" = 4 ] || fail "want exactly four findings: $(cat out)"
  expect_line 'refused: 4 findings in 1 of 1 commits'
  commit_file r data/sub/file 'changed private content'
  run_check -C r --public HEAD~1..HEAD
  expect_rc 1
  expect_line 'changes private path data/sub/file'
}

refuses_a_link_upstream_lacks() {
  make_repo r
  ln -s /private/folder/skills/hidden r/.agents/skills/hidden
  git -C r add -f .agents/skills/hidden
  git -C r commit -qm 'add a private skill link'
  run_check -C r --public base..HEAD
  expect_rc 1
  expect_line 'adds link .agents/skills/hidden that upstream does not have'
  run_check -C r --public --upstream base base..HEAD
  expect_rc 1
  expect_line 'adds link .agents/skills/hidden that upstream does not have'
  # Upstream's own link, re-pointed by an outgoing commit, is not upstream's.
  git -C r reset -q --hard base
  rm r/.agents/skills/a-mod
  ln -s /elsewhere r/.agents/skills/a-mod
  git -C r commit -qam 're-point a link'
  run_check -C r --public --upstream base base..HEAD
  expect_rc 1
  expect_line 'adds link .agents/skills/a-mod that upstream does not have'
}

upstream_history_and_merges() {
  make_repo r
  make_private p
  git -C r checkout -q -b upstream
  mkdir -p r/.claude/mods/new-mod
  echo mod > r/.claude/mods/new-mod/README
  ln -s ../../.claude/mods/new-mod r/.agents/skills/new-mod
  echo 'upstream happens to mention ExampleCorp' > r/upstream-notes.md
  git -C r add -A
  git -C r commit -qm 'upstream adds a mod link'
  git -C r checkout -q main
  commit_file r cortex.txt 'cortex work'
  git -C r merge -q --no-ff --no-edit upstream
  run_check -C r --private p base..main
  expect_rc 1
  expect_line 'adds link .agents/skills/new-mod that upstream does not have'
  # Upstream's commits are public already, and the merge adds nothing of its own.
  run_check -C r --private p --upstream upstream base..main
  expect_rc 0
  expect_line 'ok: 2 commits checked'
  # A merge that adds material neither parent has is still refused.
  git -C r reset -q --hard HEAD~1
  git -C r merge -q --no-ff --no-commit upstream
  mkdir -p r/state
  echo leaked > r/state/run.log
  git -C r add -f state/run.log
  git -C r commit -qm 'merge upstream'
  run_check -C r --private p --upstream upstream base..main
  expect_rc 1
  expect_line 'adds private path state/run.log'
  [ "$(grep -c 'refused: [0-9a-f]\{12\} ' <<<"$(placed)")" = 1 ] || fail "the merge was blamed for upstream's material: $(cat out)"
  # A cherry-picked upstream link is not reachable from upstream, but upstream has it.
  git -C r reset -q --hard HEAD~1
  git -C r cherry-pick upstream > /dev/null
  run_check -C r --public --upstream upstream base..main
  expect_rc 0
  run_check -C r --public base..main
  expect_rc 1
  expect_line 'adds link .agents/skills/new-mod that upstream does not have'
}

added_lines_are_located_exactly() {
  make_repo r
  aws="AKIA$(repeat Z 16)"
  printf '%s\n' first '++ b/decoy.txt' "$aws" > r/a.txt
  printf '%s\n' one two "$aws" > r/b.txt
  git -C r add -A
  git -C r commit -qm 'two files'
  printf '%s\n' one changed "$aws" four > r/b.txt
  git -C r commit -qam 'edit b'
  run_check -C r --public base..HEAD
  expect_rc 1
  expect_line 'a.txt:3: secret pattern aws-access-key-id'
  expect_line 'b.txt:3: secret pattern aws-access-key-id'
  [ "$(grep -c 'secret pattern' <<<"$(placed)")" = 2 ] || fail "want exactly two findings (the edit adds no secret): $(cat out)"
  ! grep -q decoy <<<"$(placed)" || fail "an added line was read as a file header: $(cat out)"
}

refuses_deny_list_words() {
  make_repo r
  make_private p
  commit_file r docs/a.md "$(printf 'first line\nwe now work at EXAMPLECORP, see below')"
  commit_file r docs/b.md 'harmless' 'start Project  Nightjar work'
  commit_file r docs/b.md 'start Project Nightjar work' 'harmless message'
  commit_file r docs/examplecorp-notes.md 'harmless' 'add notes'
  commit_file r docs/c.md 'examplecorporation and my_examplecorp are other words'
  GIT_AUTHOR_EMAIL=someone@examplecorp.example commit_file r docs/d.md 'harmless' 'harmless'
  run_check -C r --private p base..HEAD
  expect_rc 1
  expect_line "docs/a.md:2: private word 'ExampleCorp' (deny list)"
  expect_line "docs/b.md:1: private word 'project nightjar' (deny list)"
  expect_line "path docs/examplecorp-notes.md: private word 'ExampleCorp'"
  expect_line "commit author: private word 'ExampleCorp'"
  ! grep -q 'docs/c.md' <<<"$(placed)" || fail "a longer word was refused: $(cat out)"
  ! grep -q 'commit message' <<<"$(placed)" || fail "a message with two spaces inside the phrase was refused: $(cat out)"
  [ "$(grep -c 'refused: [0-9a-f]\{12\} ' <<<"$(placed)")" = 4 ] || fail "want exactly four findings: $(cat out)"
  commit_file r docs/e.md 'harmless' 'mention examplecorp in a message'
  run_check -C r --private p HEAD~1..HEAD
  expect_rc 1
  expect_line "commit message line 1: private word 'ExampleCorp'"
}

refuses_secret_patterns() {
  make_repo r
  aws="AKIA$(repeat Q 16)"
  ghp="ghp_$(repeat a 36)"
  ant="sk-ant-api03-$(repeat b 30)"
  key="-----BEGIN OPENSSH PRIV""ATE KEY-----"
  commit_file r conf/settings.txt "$(printf 'id = %s\ntoken: %s\n' "$aws" "$ghp")"
  commit_file r conf/key.txt "$key"
  commit_file r conf/other.txt 'harmless' "rotate $ant"
  run_check -C r --public base..HEAD
  expect_rc 1
  expect_line 'conf/settings.txt:1: secret pattern aws-access-key-id'
  expect_line 'conf/settings.txt:2: secret pattern github-token'
  expect_line 'conf/key.txt:1: secret pattern private-key'
  expect_line 'commit message line 1: secret pattern anthropic-api-key'
  for s in "$aws" "$ghp" "$ant" "$(repeat a 36)"; do
    ! grep -qF -- "$s" <<<"$(placed)" || fail "the output printed a secret value"
  done
  commit_file r conf/near.txt "AKIA$(repeat Q 15) and ghp_short and sk-ant-x"
  run_check -C r --public HEAD~1..HEAD
  expect_rc 0
}

history_is_checked_per_commit() {
  make_repo r
  commit_file r data/x 'private'
  first=$(git -C r rev-parse --short=12 HEAD)
  git -C r rm -q data/x
  git -C r commit -qm 'remove it again'
  run_check -C r --public base..HEAD
  expect_rc 1
  expect_line "refused: $first adds private path data/x"
  expect_line 'refused: 1 findings in 1 of 2 commits'
}

public_mode_skips_the_deny_list() {
  make_repo r
  mkdir -p r/config
  echo /no/such/folder > r/config/cortex-private
  commit_file r docs/a.md 'examplecorp'
  run_check -C r base..HEAD
  expect_rc 2
  # The reason's wording is cortex-private-lib.sh's; private-pointer.test.sh pins it.
  expect_line '/no/such/folder'
  run_check -C r --public base..HEAD
  expect_rc 0
  expect_line 'deny list: skipped (public mode)'
  expect_line 'ok: 1 commits checked (paths, links, secrets)'
}

absent_private_layer_skips_the_deny_list() {
  make_repo r
  commit_file r docs/a.md 'examplecorp'
  run_check -C r base..HEAD
  expect_rc 0
  expect_line 'deny list: skipped (no private layer found)'
  make_private p
  rm p/publish-denylist
  run_check -C r --private p base..HEAD
  expect_rc 0
  expect_line 'has no publish-denylist'
}

finds_the_private_layer_of_the_home() {
  make_private private
  P=$(cd private && pwd -P)
  mkdir -p home/config home/projects pool
  printf '%s\n' "$P" > home/config/cortex-private
  make_repo home/projects/dev
  git -C home/projects/dev worktree add -q --detach "$PWD/pool/slot"
  commit_file pool/slot docs/a.md 'examplecorp'
  run_check -C pool/slot HEAD~1..HEAD
  expect_rc 1
  expect_line "deny list: 2 entries from $P/publish-denylist"
  expect_line "docs/a.md:1: private word 'ExampleCorp'"
  run_check -C home/projects/dev base..base
  expect_rc 0
  expect_line "deny list: 2 entries from $P/publish-denylist"
}

usage_errors() {
  make_repo r
  run_check -C r
  expect_rc 2
  run_check -C r no-such-ref..HEAD
  expect_rc 2
  expect_line 'git rev-list refused the revisions'
  run_check -C r --upstream no-such-ref HEAD
  expect_rc 2
  run_check -C "$PWD/not-a-repo" HEAD
  expect_rc 2
  run_check -C r base..base
  expect_rc 0
  expect_line 'ok: 0 commits checked'
}

sample_hook_guards_a_push() {
  git init -q --bare remote.git
  make_repo dev
  git -C dev remote add origin "$PWD/remote.git"
  # The remote already holds upstream's history, as the fork does.
  git -C dev push -q origin main || fail "seeding the remote"
  mkdir -p dev/cortex/bin dev/cortex/hooks
  cp "$CHECK" "$ROOT/cortex/bin/cortex-private-lib.sh" dev/cortex/bin/
  cp "$ROOT/cortex/hooks/pre-push" dev/cortex/hooks/
  git -C dev add cortex
  git -C dev commit -qm 'add the publish check'
  # The one install command from cortex/docs/private-layer.md, run at the top level.
  (cd dev && hook=$(git rev-parse --git-path hooks/pre-push) &&
    if [ -e "$hook" ]; then echo "a pre-push hook already exists: $hook"; else mkdir -p "$(dirname "$hook")" && install -m 0755 cortex/hooks/pre-push "$hook"; fi) ||
    fail "install command"
  [ -x dev/.git/hooks/pre-push ] || fail "hook not installed"
  git -C dev push -q origin main > out 2>&1 || fail "a clean push was refused: $(cat out)"
  expect_line 'ok: 1 commits checked'
  pushed=$(git -C remote.git rev-parse main)
  commit_file dev data/secret-notes.md 'private'
  git -C dev push -q origin main > out 2>&1 && fail "a push of a private path went through"
  expect_line 'adds private path data/secret-notes.md'
  expect_line 'cortex pre-push: refusing the push'
  [ "$(git -C remote.git rev-parse main)" = "$pushed" ] || fail "the remote moved"
  git -C dev push -q origin HEAD:refs/heads/topic > out 2>&1 && fail "a new branch with a private path went through"
  expect_line 'adds private path data/secret-notes.md'
  git -C dev reset -q --hard HEAD~1
  commit_file dev docs/ok.md 'fine'
  git -C dev push -q origin main HEAD:refs/heads/topic > out 2>&1 || fail "a clean push was refused: $(cat out)"
  expect_line 'ok: 1 commits checked'
  git -C dev push -q origin --delete topic > out 2>&1 || fail "a branch deletion was refused: $(cat out)"
  # The one install covers a linked copy of the development copy too.
  git -C dev worktree add -q --detach "$PWD/slot"
  commit_file slot state/run.log 'private'
  git -C slot push -q origin HEAD:refs/heads/from-slot > out 2>&1 && fail "a push from a linked copy went through"
  expect_line 'adds private path state/run.log'
}

cortex_files_pass_the_public_check() {
  git init -q -b main r
  cp -R "$ROOT/cortex" r/cortex
  git -C r add -A
  git -C r commit -qm 'cortex files'
  run_check -C r --public HEAD
  expect_rc 0
  expect_line 'ok: 1 commits checked'
}

for c in \
  clean_commit_passes \
  refuses_private_paths \
  refuses_a_link_upstream_lacks \
  upstream_history_and_merges \
  added_lines_are_located_exactly \
  refuses_deny_list_words \
  refuses_secret_patterns \
  history_is_checked_per_commit \
  public_mode_skips_the_deny_list \
  absent_private_layer_skips_the_deny_list \
  finds_the_private_layer_of_the_home \
  usage_errors \
  sample_hook_guards_a_push \
  cortex_files_pass_the_public_check; do
  run_case "$c"
done
exit "$FAILED"
