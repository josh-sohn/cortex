#!/usr/bin/env bash
# cortex/tests/private-layer.test.sh - cortex/bin/cortex-private.sh link and verify.
#
# Covers: a fake private skill linked into a temporary home is found at the
# expected path, both in a home that is a linked copy (git worktree) of a
# repository and in a home that is a separate clone; each home gets only the
# skills the map gives its id; git never sees the links; link run twice changes
# nothing; link refuses, before changing anything, to replace what it did not
# make; link re-points its own links after the private folder moves; verify
# reports linked, missing, stale, conflict, VISIBLE, TRACKED and an unresolved
# pointer, and changes nothing; homes outside git, nested homes, a malformed map
# and a symlinked marker are handled.
#
# Every home, repository and private folder is a fake under a temporary root.
# Run from the repository root: bash cortex/tests/private-layer.test.sh
# Every case runs through run_case by name, which shellcheck cannot follow.
# shellcheck disable=SC2329
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
PRIV="$ROOT/cortex/bin/cortex-private.sh"

# No inherited home, task or git configuration may reach a fixture: an
# inherited core.hooksPath would run another task's hooks in fixture
# repositories.
unset FM_HOME FM_ROOT FM_TASK_ID FM_TASK_INBOX
for v in $(compgen -v GIT_CONFIG_); do unset "$v"; done
# shellcheck source=tests/git-config-helpers.sh
. "$ROOT/tests/git-config-helpers.sh"
export GIT_AUTHOR_NAME='Cortex Tests' GIT_AUTHOR_EMAIL=tests@example.invalid
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL

base=${TMPDIR:-/tmp}
if [ "$(git -C "$base" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
  base=/tmp
fi
T=$(mktemp -d "$base/cortex-private-test.XXXXXX") || exit 1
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

# make_repo <dir>: a firstmate-shaped repository with a tracked skill and an
# upstream-style relative link under .agents/skills/.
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
}

# make_private <dir>: a fake private folder with two skills and a map.
make_private() {
  local d=$1
  mkdir -p "$d/skills/alpha" "$d/skills/beta"
  echo 'fake alpha skill' > "$d/skills/alpha/SKILL.md"
  echo 'fake beta skill' > "$d/skills/beta/SKILL.md"
  cat > "$d/skills.map" <<'EOF'
# home id, then the skills that home gets
main alpha
mate1 alpha beta
mate2 beta   # a comment after the fields
EOF
}

# A main home, a linked-copy home (mate1) and a separate-clone home (mate2).
make_fleet() {
  make_repo main
  git -C main worktree add -q --detach ../mate1
  echo mate1 > mate1/.fm-secondmate-home
  git clone -q main mate2
  echo mate2 > mate2/.fm-secondmate-home
  make_private private
  P=$(cd private && pwd -P)
}

exclude_of() {
  local e
  e=$(git -C "$1" rev-parse --git-path info/exclude)
  case "$e" in /*) ;; *) e="$1/$e" ;; esac
  printf '%s\n' "$e"
}

# snapshot <path>...: every entry, link value and file checksum, .git included.
snapshot() {
  find "$@" \( -type l -exec sh -c 'printf "L %s -> %s\n" "$1" "$(readlink "$1")"' _ {} \; \) \
    -o \( -type f -exec cksum {} \; \) -o -print | LC_ALL=C sort
}

git_sees() {
  git -C "$1" status --porcelain --untracked-files=all -- .agents
}

# --- cases -----------------------------------------------------------------------

linked_copy_home_finds_skill() {
  make_fleet
  "$PRIV" link mate1 --private private > out || fail "link exited $?: $(cat out)"
  [ "$(cat mate1/.agents/skills/alpha/SKILL.md)" = 'fake alpha skill' ] || fail "alpha not found at the expected path"
  [ "$(cat mate1/.agents/skills/beta/SKILL.md)" = 'fake beta skill' ] || fail "beta not found at the expected path"
  [ "$(readlink mate1/.agents/skills/beta)" = "$P/skills/beta" ] || fail "beta link value"
  [ "$(cat mate1/config/cortex-private)" = "$P" ] || fail "pointer content"
  [ -z "$(git_sees mate1)" ] || fail "git sees: $(git_sees mate1)"
  grep -qx '/.agents/skills/beta' "$(git -C main rev-parse --path-format=absolute --git-common-dir)/info/exclude" ||
    fail "the exclude line is not in the shared repository store"
}

separate_clone_home_finds_skill() {
  make_fleet
  "$PRIV" link mate2 --private private > out || fail "link exited $?: $(cat out)"
  [ "$(cat mate2/.agents/skills/beta/SKILL.md)" = 'fake beta skill' ] || fail "beta not found at the expected path"
  [ ! -e mate2/.agents/skills/alpha ] || fail "mate2 got alpha, which the map does not give it"
  [ -z "$(git_sees mate2)" ] || fail "git sees: $(git_sees mate2)"
  grep -qx '/.agents/skills/beta' mate2/.git/info/exclude || fail "the clone's own exclude file lacks the line"
  ! grep -q 'beta' main/.git/info/exclude || fail "the clone's link was excluded in another repository"
}

main_home_gets_only_its_skills() {
  make_fleet
  "$PRIV" link main --private private > out || fail "link exited $?: $(cat out)"
  [ -L main/.agents/skills/alpha ] || fail "alpha missing"
  [ ! -e main/.agents/skills/beta ] || fail "main got beta"
  grep -q '(id main)' out || fail "home id not reported: $(cat out)"
  [ -z "$(git_sees main)" ] || fail "git sees: $(git_sees main)"
}

link_twice_changes_nothing() {
  make_fleet
  "$PRIV" link mate1 --private private > /dev/null || fail "first link"
  before=$(snapshot main mate1)
  "$PRIV" link mate1 > out || fail "second link exited $?: $(cat out)"
  "$PRIV" link mate1 --private private >> out || fail "third link exited $?: $(cat out)"
  after=$(snapshot main mate1)
  [ "$before" = "$after" ] || fail "a second run changed: $(diff <(echo "$before") <(echo "$after"))"
  [ "$(grep -c 'already linked; nothing changed' out)" = 2 ] || fail "second runs did not say so: $(cat out)"
}

link_refuses_what_it_did_not_make() {
  make_fleet
  mkdir -p mate1/.agents/skills/beta
  echo mine > mate1/.agents/skills/beta/SKILL.md
  before=$(snapshot main mate1)
  "$PRIV" link mate1 --private private > out
  rc=$?
  [ "$rc" = 1 ] || fail "a real directory: exit $rc, want 1"
  grep -q 'refused: beta: .* exists and was not made by this tool' out || fail "no refusal line: $(cat out)"
  grep -q 'refused: nothing changed' out || fail "no nothing-changed line: $(cat out)"
  [ "$before" = "$(snapshot main mate1)" ] || fail "a refused run changed something"
  rm -rf mate1/.agents/skills/beta
  ln -s /somewhere/else/beta mate1/.agents/skills/beta
  before=$(snapshot main mate1)
  "$PRIV" link mate1 --private private > out
  rc=$?
  [ "$rc" = 1 ] || fail "a foreign link: exit $rc, want 1"
  grep -q 'refused: beta: .* is a link to /somewhere/else/beta' out || fail "no refusal line: $(cat out)"
  [ "$before" = "$(snapshot main mate1)" ] || fail "a refused run changed something"
  [ "$(readlink mate1/.agents/skills/beta)" = /somewhere/else/beta ] || fail "the foreign link was replaced"
}

link_refuses_a_missing_skill_folder() {
  make_fleet
  rm -rf private/skills/beta
  before=$(snapshot main mate1)
  "$PRIV" link mate1 --private private > out
  rc=$?
  [ "$rc" = 1 ] || fail "exit $rc, want 1"
  grep -q 'refused: beta: .* is not a skill folder with a SKILL.md' out || fail "no refusal line: $(cat out)"
  [ "$before" = "$(snapshot main mate1)" ] || fail "a refused run changed something"
}

link_repoints_its_links_after_a_move() {
  make_fleet
  "$PRIV" link mate1 --private private > /dev/null || fail "first link"
  mv private moved
  "$PRIV" link mate1 --private moved > out || fail "relink exited $?: $(cat out)"
  M=$(cd moved && pwd -P)
  [ "$(readlink mate1/.agents/skills/alpha)" = "$M/skills/alpha" ] || fail "alpha not re-pointed"
  [ "$(cat mate1/.agents/skills/beta/SKILL.md)" = 'fake beta skill' ] || fail "beta not found after the move"
  [ "$(cat mate1/config/cortex-private)" = "$M" ] || fail "pointer not updated"
  grep -q 'relinked alpha' out || fail "relink not reported: $(cat out)"
}

verify_reports_linked() {
  make_fleet
  "$PRIV" link mate1 --private private > /dev/null || fail "link"
  "$PRIV" verify mate1 > out || fail "verify exited $?: $(cat out)"
  grep -q "pointer: resolves to $P" out || fail "pointer line: $(cat out)"
  grep -q 'skill alpha: linked' out || fail "alpha line: $(cat out)"
  grep -q 'skill beta: linked' out || fail "beta line: $(cat out)"
  grep -q 'git: .agents/skills/beta hidden' out || fail "git line: $(cat out)"
  grep -qx 'cortex-private.sh: ok' out || fail "summary: $(cat out)"
}

verify_reports_missing() {
  make_fleet
  "$PRIV" link mate1 --private private > /dev/null || fail "link"
  rm mate1/.agents/skills/beta
  "$PRIV" verify mate1 > out
  rc=$?
  [ "$rc" = 1 ] || fail "exit $rc, want 1"
  grep -q 'skill beta: missing' out || fail "missing line: $(cat out)"
  grep -q 'skill alpha: linked' out || fail "alpha line: $(cat out)"
}

verify_reports_stale() {
  make_fleet
  "$PRIV" link mate1 --private private > /dev/null || fail "link"
  printf 'main alpha\nmate1 alpha\n' > private/skills.map
  rm -rf private/skills/alpha
  "$PRIV" verify mate1 > out
  rc=$?
  [ "$rc" = 1 ] || fail "exit $rc, want 1"
  grep -q 'skill alpha: stale (the link target has no SKILL.md)' out || fail "gone-target line: $(cat out)"
  grep -q 'skill beta: stale (links to .*, and the map gives this home no such skill)' out || fail "unmapped line: $(cat out)"
  rm mate1/.agents/skills/alpha
  ln -s /old/folder/skills/alpha mate1/.agents/skills/alpha
  "$PRIV" verify mate1 > out
  grep -q "skill alpha: stale (links to /old/folder/skills/alpha, expected $P/skills/alpha)" out || fail "wrong-target line: $(cat out)"
}

verify_reports_conflict() {
  make_fleet
  mkdir -p mate2/.agents/skills/beta mate2/config
  printf '%s\n' "$P" > mate2/config/cortex-private
  "$PRIV" verify mate2 > out
  rc=$?
  [ "$rc" = 1 ] || fail "exit $rc, want 1"
  grep -q 'skill beta: conflict' out || fail "conflict line: $(cat out)"
}

verify_reports_what_git_sees() {
  make_fleet
  "$PRIV" link mate2 --private private > /dev/null || fail "link"
  sed -i.bak '/^\/.agents\/skills\/beta$/d' mate2/.git/info/exclude
  "$PRIV" verify mate2 > out
  rc=$?
  [ "$rc" = 1 ] || fail "exit $rc, want 1"
  grep -q 'git: .agents/skills/beta VISIBLE' out || fail "visible line: $(cat out)"
  git -C mate2 add -f .agents/skills/beta
  git -C mate2 commit -qm 'force-add a private link'
  "$PRIV" verify mate2 > out
  grep -q 'git: .agents/skills/beta TRACKED' out || fail "tracked line: $(cat out)"
  before=$(snapshot mate2)
  "$PRIV" link mate2 > out
  rc=$?
  [ "$rc" = 1 ] || fail "link over a tracked path: exit $rc, want 1"
  grep -q 'refused: beta: .agents/skills/beta is tracked by git' out || fail "tracked refusal: $(cat out)"
  [ "$before" = "$(snapshot mate2)" ] || fail "a refused run changed something"
}

verify_reports_an_unresolved_pointer() {
  make_fleet
  "$PRIV" link mate1 --private private > /dev/null || fail "link"
  mv private gone
  "$PRIV" verify mate1 > out
  rc=$?
  [ "$rc" = 1 ] || fail "exit $rc, want 1"
  # The reason after the colon is cortex-private-lib.sh's; it names the folder.
  grep -q "pointer: does not resolve: .*$P" out || fail "pointer line: $(cat out)"
  grep -q 'skill alpha: stale' out || fail "dangling links not reported: $(cat out)"
}

verify_changes_nothing() {
  make_fleet
  "$PRIV" link mate1 --private private > /dev/null || fail "link"
  rm mate1/.agents/skills/alpha
  sed -i.bak '/^\/.agents\/skills\/beta$/d' "$(exclude_of mate1)"
  before=$(snapshot main mate1 private)
  "$PRIV" verify mate1 > /dev/null
  "$PRIV" verify main > /dev/null
  [ "$before" = "$(snapshot main mate1 private)" ] || fail "verify changed something"
}

home_without_pointer() {
  make_fleet
  "$PRIV" verify mate2 > out || fail "verify exited $?: $(cat out)"
  grep -q 'pointer: absent; this home has no private layer' out || fail "absent line: $(cat out)"
  "$PRIV" link mate2 > out 2> err
  rc=$?
  [ "$rc" = 2 ] || fail "link without a folder: exit $rc, want 2"
  grep -q 'pass --private' err || fail "no hint: $(cat err)"
  [ ! -e mate2/config/cortex-private ] || fail "a pointer was written"
}

home_outside_git() {
  make_private private
  mkdir -p plain/.agents/skills
  "$PRIV" link plain --private private > out || fail "link exited $?: $(cat out)"
  [ "$(cat plain/.agents/skills/alpha/SKILL.md)" = 'fake alpha skill' ] || fail "alpha not found"
  "$PRIV" verify plain > out || fail "verify exited $?: $(cat out)"
  # The home's path is printed, and a word in the name of the folder the run
  # was given is not a line of the tool's, so that path is taken out first.
  local text
  text=$(cat out)
  text=${text//"$T"/<tmp>}
  ! grep -q 'git:' <<<"$text" || fail "git lines outside git: $(cat out)"
}

nested_home_refused() {
  make_repo outer
  make_private private
  mkdir -p outer/sub/.agents/skills
  before=$(snapshot outer)
  "$PRIV" link outer/sub --private private > out 2> err
  rc=$?
  [ "$rc" = 1 ] || fail "exit $rc, want 1"
  grep -q 'not its top level; refusing' err || fail "no refusal: $(cat err)"
  [ "$before" = "$(snapshot outer)" ] || fail "a refused run changed something"
}

bad_input_refused() {
  make_fleet
  printf 'main alpha\nmate1\n' > private/skills.map
  "$PRIV" link main --private private > out 2> err
  rc=$?
  [ "$rc" = 2 ] || fail "malformed map: exit $rc, want 2"
  grep -q 'skills.map line 2: a home id needs at least one skill' err || fail "map error: $(cat err)"
  printf 'main ../escape\n' > private/skills.map
  "$PRIV" link main --private private > out 2> err
  [ "$?" = 2 ] || fail "path-like skill name accepted"
  make_private private
  rm mate1/.fm-secondmate-home
  ln -s ../mate2/.fm-secondmate-home mate1/.fm-secondmate-home
  "$PRIV" link mate1 --private private > out 2> err
  rc=$?
  [ "$rc" = 2 ] || fail "symlinked marker: exit $rc, want 2"
  [ ! -e mate1/.agents/skills/beta ] || fail "a link was made with a symlinked marker"
  "$PRIV" link /nonexistent/home --private private > out 2> err
  [ "$?" = 2 ] || fail "missing home accepted"
}

for c in \
  linked_copy_home_finds_skill \
  separate_clone_home_finds_skill \
  main_home_gets_only_its_skills \
  link_twice_changes_nothing \
  link_refuses_what_it_did_not_make \
  link_refuses_a_missing_skill_folder \
  link_repoints_its_links_after_a_move \
  verify_reports_linked \
  verify_reports_missing \
  verify_reports_stale \
  verify_reports_conflict \
  verify_reports_what_git_sees \
  verify_reports_an_unresolved_pointer \
  verify_changes_nothing \
  home_without_pointer \
  home_outside_git \
  nested_home_refused \
  bad_input_refused; do
  run_case "$c"
done
exit "$FAILED"
