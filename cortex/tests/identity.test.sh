#!/usr/bin/env bash
# cortex/tests/identity.test.sh - the identity layer: the landing page, the
# compatibility table, an unchanged LICENSE and integration point IP2.
#
# Run from the repository root: bash cortex/tests/identity.test.sh
# Offline. Prints one line per case and exits non-zero when any case fails.
#
# The repository cases check this copy: the landing page and the compatibility
# table exist, LICENSE is byte-identical to upstream's, the IP2 marker line is in
# AGENTS.md exactly once and opens its last section, and everything above it is
# upstream's AGENTS.md unchanged, followed by the one blank line that separates
# the Cortex section.
#
# "Upstream's file" is the file in the newest upstream Firstmate commit this
# history has integrated, found from history alone so no remote is needed.
# Upstream's tree never holds a cortex/ folder and every Cortex commit's tree
# does, so walking back from HEAD through commits that hold cortex/ stops at the
# upstream commits Cortex is built on; the newest of those is the reference.
# Merging a newer upstream commit adds it to that boundary, so the reference
# follows every integration. A shallow clone hides the boundary, and the cases
# that need the reference then fail rather than pass.
#
# The fixture cases build disposable repositories in a temporary folder and show
# that each check fails on the drift it exists to catch, and that the reference
# follows a merge of a newer upstream commit.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
MARKER_TEXT='cortex:IP2'
MARKER_LINE='<!-- cortex:IP2 - keep this section last -->'

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cortex-identity-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

FAILURES=0
REASON=
FOUND=

ok() { printf 'ok - %s\n' "$1"; }
not_ok() {
  printf 'not ok - %s: %s\n' "$1" "$2"
  FAILURES=$((FAILURES + 1))
}

# find_upstream <repo>: set FOUND to the newest integrated upstream commit, or
# set REASON and return 1.
find_upstream() {
  local dir=$1 commit parent heads i=0
  local -a queue=() boundary=()
  local seen=' '
  FOUND=
  if [ "$(git -C "$dir" rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then
    REASON="the history is shallow, so the upstream commits cannot be found; use a full clone"
    return 1
  fi
  if ! commit=$(git -C "$dir" rev-parse --verify -q 'HEAD^{commit}'); then
    REASON="no HEAD commit"
    return 1
  fi
  queue[0]=$commit
  while [ "$i" -lt "${#queue[@]}" ]; do
    commit=${queue[$i]}
    i=$((i + 1))
    case $seen in *" $commit "*) continue ;; esac
    seen="$seen$commit "
    if ! git -C "$dir" cat-file -e "$commit:cortex" 2>/dev/null; then
      boundary[${#boundary[@]}]=$commit
      continue
    fi
    for parent in $(git -C "$dir" rev-parse "$commit^@"); do
      queue[${#queue[@]}]=$parent
    done
  done
  if [ "${#boundary[@]}" -eq 0 ]; then
    REASON="no commit without cortex/ is reachable from HEAD"
    return 1
  fi
  heads=$(git -C "$dir" merge-base --independent "${boundary[@]}") || {
    REASON="git merge-base failed"
    return 1
  }
  if [ "$(printf '%s\n' "$heads" | grep -c .)" -ne 1 ]; then
    REASON="more than one newest upstream commit: $(printf '%s' "$heads" | tr '\n' ' ')"
    return 1
  fi
  FOUND=$heads
}

# check_license <repo> <upstream>: LICENSE is upstream's, byte for byte.
check_license() {
  local dir=$1 upstream=$2
  if ! git -C "$dir" show "$upstream:LICENSE" > "$TMP_ROOT/license.upstream" 2>/dev/null; then
    REASON="upstream commit ${upstream:0:12} has no LICENSE"
    return 1
  fi
  if ! cmp -s "$TMP_ROOT/license.upstream" "$dir/LICENSE"; then
    REASON="LICENSE differs from upstream commit ${upstream:0:12}"
    return 1
  fi
}

# check_marker_once <repo>: the marker text appears on exactly one line of
# AGENTS.md, that line is the whole marker line, and the heading right after it
# opens the file's last top-level or second-level section.
check_marker_once() {
  local agents=$1/AGENTS.md text line number headings
  text=$(grep -cF -- "$MARKER_TEXT" "$agents" 2>/dev/null)
  line=$(grep -cxF -- "$MARKER_LINE" "$agents" 2>/dev/null)
  if [ "$text" != 1 ] || [ "$line" != 1 ]; then
    REASON="AGENTS.md has ${text:-0} line(s) holding $MARKER_TEXT and ${line:-0} exact marker line(s); expected 1 and 1"
    return 1
  fi
  number=$(grep -nxF -- "$MARKER_LINE" "$agents" | cut -d: -f1)
  if ! sed -n "$((number + 1))p" "$agents" | grep -q '^## '; then
    REASON="the line after the marker is not the Cortex section's heading"
    return 1
  fi
  headings=$(tail -n "+$((number + 1))" "$agents" | grep -cE '^##? ')
  if [ "$headings" != 1 ]; then
    REASON="$((headings - 1)) more section heading(s) follow the Cortex section, so it is not last"
    return 1
  fi
}

# check_above_marker <repo> <upstream>: everything above the marker line is
# upstream's AGENTS.md followed by one blank line.
check_above_marker() {
  local dir=$1 upstream=$2 number
  number=$(grep -nxF -- "$MARKER_LINE" "$dir/AGENTS.md" | head -n 1 | cut -d: -f1)
  if [ -z "$number" ]; then
    REASON="AGENTS.md has no marker line"
    return 1
  fi
  if ! { git -C "$dir" show "$upstream:AGENTS.md" && printf '\n'; } > "$TMP_ROOT/agents.upstream" 2>/dev/null; then
    REASON="upstream commit ${upstream:0:12} has no AGENTS.md"
    return 1
  fi
  head -n "$((number - 1))" "$dir/AGENTS.md" > "$TMP_ROOT/agents.above"
  if ! cmp -s "$TMP_ROOT/agents.upstream" "$TMP_ROOT/agents.above"; then
    REASON="the text above the marker differs from upstream commit ${upstream:0:12}: $(diff "$TMP_ROOT/agents.upstream" "$TMP_ROOT/agents.above" | head -n 4 | tr '\n' ' ')"
    return 1
  fi
}

# --- the repository ----------------------------------------------------------

case_landing_page() {
  local name="the landing page exists and points to the Cortex documentation and upstream"
  local page=$ROOT/.github/README.md
  if [ ! -s "$page" ]; then
    not_ok "$name" ".github/README.md is missing or empty"
  elif ! grep -qF '(../cortex/README.md)' "$page"; then
    not_ok "$name" ".github/README.md does not link to cortex/README.md"
  elif ! grep -qF 'https://github.com/kunchenguid/firstmate' "$page"; then
    not_ok "$name" ".github/README.md does not name upstream's repository"
  else
    ok "$name"
  fi
}

case_compatibility_table() {
  local name="the compatibility table exists"
  local doc=$ROOT/cortex/docs/compatibility.md
  if [ ! -s "$doc" ]; then
    not_ok "$name" "cortex/docs/compatibility.md is missing or empty"
  elif ! grep -qx '| Identifier | .* |' "$doc" || ! grep -qx '| --- | --- | --- |' "$doc"; then
    not_ok "$name" "cortex/docs/compatibility.md has no identifier table"
  elif [ "$(grep -c '^| ' "$doc")" -lt 3 ]; then
    not_ok "$name" "the identifier table has no rows"
  else
    ok "$name"
  fi
}

UPSTREAM=
case_upstream_reference() {
  local name="the newest integrated upstream commit is found from history"
  if find_upstream "$ROOT"; then
    UPSTREAM=$FOUND
    ok "$name: ${UPSTREAM:0:12}"
  else
    not_ok "$name" "$REASON"
  fi
}

case_license() {
  local name="LICENSE is byte-identical to upstream's"
  if [ -z "$UPSTREAM" ]; then
    not_ok "$name" "no upstream commit to compare with"
  elif check_license "$ROOT" "$UPSTREAM"; then
    ok "$name"
  else
    not_ok "$name" "$REASON"
  fi
}

case_marker_once() {
  local name="the identity marker is in AGENTS.md exactly once and opens its last section"
  if check_marker_once "$ROOT"; then ok "$name"; else not_ok "$name" "$REASON"; fi
}

case_above_marker() {
  local name="everything above the marker is upstream's AGENTS.md unchanged"
  if [ -z "$UPSTREAM" ]; then
    not_ok "$name" "no upstream commit to compare with"
  elif check_above_marker "$ROOT" "$UPSTREAM"; then
    ok "$name"
  else
    not_ok "$name" "$REASON"
  fi
}

# --- fixtures ------------------------------------------------------------------

# Fixture commits never depend on the host's git settings, hooks or signing.
fgit() {
  local dir=$1
  shift
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    GIT_AUTHOR_NAME=cortex-test GIT_AUTHOR_EMAIL=cortex-test@example.invalid \
    GIT_COMMITTER_NAME=cortex-test GIT_COMMITTER_EMAIL=cortex-test@example.invalid \
    git -C "$dir" -c core.hooksPath=/dev/null "$@"
}

commit_all() {
  fgit "$1" add -A && fgit "$1" commit -q -m "$2"
}

SECTION="
$MARKER_LINE
## Cortex

Fixture identity section."

# make_fixture <name>: upstream commit U0 (AGENTS.md, LICENSE, no cortex/) on
# branch upstream, then one Cortex commit on main that adds cortex/ and appends
# the identity section. Prints the repository path.
make_fixture() {
  local dir=$TMP_ROOT/$1
  mkdir -p "$dir"
  fgit "$dir" init -q -b upstream
  printf 'line 1\nline 2\nline 3\nline 4\nline 5\nline 6\n' > "$dir/AGENTS.md"
  printf 'MIT License\n\nCopyright (c) fixture\n' > "$dir/LICENSE"
  commit_all "$dir" "upstream 0"
  fgit "$dir" checkout -q -b main
  mkdir -p "$dir/cortex"
  printf 'x\n' > "$dir/cortex/README.md"
  printf '%s\n' "$SECTION" >> "$dir/AGENTS.md"
  commit_all "$dir" "cortex 1"
  printf '%s\n' "$dir"
}

# expect_fails <name> <check> <repo> [upstream]: the check must refuse. With
# "upstream" as the fourth word, the repository's reference is found first and
# passed to the check, so a missing reference fails the case instead of passing.
expect_fails() {
  local name=$1 check=$2 dir=$3
  local -a args=("$dir")
  if [ "${4:-}" = upstream ]; then
    if ! find_upstream "$dir"; then
      not_ok "$name" "$REASON"
      return
    fi
    args[1]=$FOUND
  fi
  if "$check" "${args[@]}"; then
    not_ok "$name" "the check passed"
  else
    ok "$name"
  fi
}

case_fixture_passes() {
  local name="fixture: a correct Cortex copy passes every check" dir up
  dir=$(make_fixture pass)
  if ! find_upstream "$dir"; then
    not_ok "$name" "$REASON"
    return
  fi
  up=$FOUND
  if [ "$up" != "$(fgit "$dir" rev-parse upstream)" ]; then
    not_ok "$name" "the reference is ${up:0:12}, not the upstream commit"
  elif ! check_license "$dir" "$up" || ! check_marker_once "$dir" || ! check_above_marker "$dir" "$up"; then
    not_ok "$name" "$REASON"
  else
    ok "$name"
  fi
}

case_fixture_merge_moves_reference() {
  local name="fixture: after a newer upstream commit is merged, the reference is that commit" dir up u1
  dir=$(make_fixture merge)
  fgit "$dir" checkout -q upstream
  printf 'line 1, revised upstream\nline 2\nline 3\nline 4\nline 5\nline 6\n' > "$dir/AGENTS.md"
  commit_all "$dir" "upstream 1"
  u1=$(fgit "$dir" rev-parse HEAD)
  fgit "$dir" checkout -q main
  if ! fgit "$dir" merge -q --no-edit upstream > /dev/null; then
    not_ok "$name" "the fixture merge did not apply cleanly"
    return
  fi
  if ! find_upstream "$dir"; then
    not_ok "$name" "$REASON"
    return
  fi
  up=$FOUND
  if [ "$up" != "$u1" ]; then
    not_ok "$name" "the reference is ${up:0:12}, not the merged upstream commit ${u1:0:12}"
  elif ! check_above_marker "$dir" "$up"; then
    not_ok "$name" "$REASON"
  else
    # A resolution that kept the older upstream text must now fail.
    sed 's/^line 1, revised upstream$/line 1/' "$dir/AGENTS.md" > "$TMP_ROOT/agents.stale"
    cp "$TMP_ROOT/agents.stale" "$dir/AGENTS.md"
    commit_all "$dir" "stale resolution"
    if check_above_marker "$dir" "$up"; then
      not_ok "$name" "a merge that kept the older upstream text passed"
    else
      ok "$name"
    fi
  fi
}

case_fixture_edit_above_marker() {
  local dir
  dir=$(make_fixture edited)
  sed 's/^line 3$/line 3, edited by Cortex/' "$dir/AGENTS.md" > "$TMP_ROOT/agents.edited"
  cp "$TMP_ROOT/agents.edited" "$dir/AGENTS.md"
  commit_all "$dir" "edit upstream text"
  expect_fails "fixture: an edit above the marker is caught" check_above_marker "$dir" upstream
}

case_fixture_section_not_last() {
  local dir
  dir=$(make_fixture not-last)
  printf 'line 7, after the Cortex section\n' >> "$dir/AGENTS.md"
  commit_all "$dir" "text after the section"
  fgit "$dir" checkout -q upstream
  printf 'line 7, after the Cortex section\n' >> "$dir/AGENTS.md"
  commit_all "$dir" "upstream appends"
  fgit "$dir" checkout -q main
  fgit "$dir" merge -q --no-edit -s ours upstream > /dev/null
  expect_fails "fixture: upstream text placed after the Cortex section is caught" check_above_marker "$dir" upstream
}

case_fixture_marker_twice() {
  local dir
  dir=$(make_fixture twice)
  printf '%s\n' "$MARKER_LINE" >> "$dir/AGENTS.md"
  commit_all "$dir" "second marker"
  expect_fails "fixture: a second marker is caught" check_marker_once "$dir"
}

case_fixture_section_after_cortex() {
  local dir
  dir=$(make_fixture after)
  printf '\n## Another section\n' >> "$dir/AGENTS.md"
  commit_all "$dir" "a section after the Cortex section"
  expect_fails "fixture: a section added after the Cortex section is caught" check_marker_once "$dir"
}

case_fixture_license_edit() {
  local dir
  dir=$(make_fixture license)
  printf 'Copyright (c) someone else\n' >> "$dir/LICENSE"
  commit_all "$dir" "edit license"
  expect_fails "fixture: an edited LICENSE is caught" check_license "$dir" upstream
}

case_fixture_shallow() {
  local name="fixture: a shallow clone fails instead of passing" dir shallow
  dir=$(make_fixture deep)
  shallow=$TMP_ROOT/shallow
  if ! fgit "$TMP_ROOT" clone -q --depth 1 --branch main "file://$dir" "$shallow" 2> /dev/null; then
    not_ok "$name" "the shallow fixture clone failed"
  elif find_upstream "$shallow"; then
    not_ok "$name" "a reference was found in a shallow clone"
  else
    ok "$name"
  fi
}

case_landing_page
case_compatibility_table
case_upstream_reference
case_license
case_marker_once
case_above_marker
case_fixture_passes
case_fixture_merge_moves_reference
case_fixture_edit_above_marker
case_fixture_section_not_last
case_fixture_marker_twice
case_fixture_section_after_cortex
case_fixture_license_edit
case_fixture_shallow

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
