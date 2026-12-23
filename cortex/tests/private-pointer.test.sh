#!/usr/bin/env bash
# cortex/tests/private-pointer.test.sh - every reader of config/cortex-private gives the same answer for the same pointer.
#
# Run from the repository root: bash cortex/tests/private-pointer.test.sh
# Offline. cortex/bin/cortex-private-lib.sh owns what a pointer must hold and
# which folder it may name. The three scripts that read it are run here
# through their command lines against one fake home per case, which is a git
# working copy with the pointer in its ignored config/ folder:
#   cortex-private.sh verify <home>
#   cortex-publish-check.sh -C <home> HEAD
#   cortex-quality.sh resolve, with FM_HOME set to the home
# For an absent pointer each reports no private layer; for a usable one each
# finds the private folder; for each unusable one each refuses with the same
# reason. A pointer is unusable when it is empty, holds two lines, holds a
# relative path, names a folder that does not exist or a file, names a folder
# inside a git working copy, or is a symbolic link. A folder that is the top
# of its own working copy is usable. `cortex-private.sh link` refuses to write
# a pointer to a folder inside a working copy. The library also owns the one
# rule for a home's id, which its function is asked for directly: main without
# a marker, the marker's id, and no id for a marker that cannot be trusted.
# What is matched is the
# library's own: its reason, the folder it found and each reader's exit status.
# How a reader words the line around them belongs to that reader's own test.
# Prints one line per case and exits non-zero when any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
PRIV=$ROOT/cortex/bin/cortex-private.sh
CHECK=$ROOT/cortex/bin/cortex-publish-check.sh
QUALITY=$ROOT/cortex/bin/cortex-quality.sh
LIB=$ROOT/cortex/bin/cortex-private-lib.sh

# Nothing inherited may point a case at a real home, private layer or hooks.
unset FM_HOME FM_ROOT FM_TASK_ID FM_TASK_INBOX FM_CONFIG_OVERRIDE CORTEX_PRIVATE_DIR \
  CORTEX_PRIVATE_POINTER CORTEX_QUALITY_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
for v in $(compgen -v GIT_CONFIG_); do unset "$v"; done
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME='Cortex Tests' GIT_AUTHOR_EMAIL=tests@example.invalid
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL

# Every private folder here must be outside any working copy, the temporary
# folder included, or each would be refused for that reason alone.
base=${TMPDIR:-/tmp}
if [ "$(git -C "$base" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
  base=/tmp
fi
T=$(mktemp -d "$base/cortex-pointer-test.XXXXXX") || exit 1
T=$(CDPATH='' cd -P -- "$T" && pwd -P) || exit 1
trap 'rm -rf "$T"' EXIT

FAILURES=0
CASE_ERRORS=
pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s\n' "$1"; FAILURES=$((FAILURES + 1)); }
expect() {  # <what> <command>...
  "${@:2}" || CASE_ERRORS="$CASE_ERRORS; $1"
}
finish() {  # <case>
  if [ -z "$CASE_ERRORS" ]; then pass "$1"; else fail "$1:${CASE_ERRORS#;}"; fi
  CASE_ERRORS=
}
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

# make_private <dir>: a private folder every reader can use.
make_private() {
  mkdir -p "$1/skills"
  : > "$1/skills.map"
  printf 'default strict\n' > "$1/quality.conf"
  printf 'examplecorp\n' > "$1/publish-denylist"
}

# make_home <name>: a fake home that is a git working copy with one commit and
# an ignored config/ folder. Prints its path.
make_home() {
  local home=$T/$1
  mkdir -p "$home/.agents/skills" "$home/config"
  git init -q -b main "$home"
  printf 'config/\n' > "$home/.gitignore"
  printf 'home\n' > "$home/README.md"
  git -C "$home" add -A && git -C "$home" commit -q -m initial
  printf '%s\n' "$home"
}

PRIVATE=$T/private
make_private "$PRIVATE"

# read_all <home>: run the three readers; set V_RC V_OUT, P_RC P_OUT, Q_RC Q_OUT.
read_all() {
  local home=$1
  V_OUT=$("$PRIV" verify "$home" 2>&1)
  V_RC=$?
  P_OUT=$("$CHECK" -C "$home" HEAD 2>&1)
  P_RC=$?
  Q_OUT=$(FM_HOME=$home "$BASH" "$QUALITY" resolve 2>&1)
  Q_RC=$?
}

case_absent() {
  local home
  home=$(make_home absent)
  read_all "$home"
  expect "verify: exit $V_RC" [ "$V_RC" -eq 0 ]
  expect "verify: no private layer" has "$V_OUT" "no private layer"
  expect "publish check: exit $P_RC" [ "$P_RC" -eq 0 ]
  expect "publish check: no private layer" has "$P_OUT" "no private layer"
  expect "quality: exit $Q_RC" [ "$Q_RC" -eq 0 ]
  expect "quality: no private layer" has "$Q_OUT" "no private layer"
  finish "an absent pointer means no private layer, for every reader"
}

# expect_usable <case> <home> <folder>: every reader finds that private folder.
expect_usable() {
  local name=$1 home=$2 folder=$3
  read_all "$home"
  expect "verify: exit $V_RC" [ "$V_RC" -eq 0 ]
  expect "verify: names the folder" has "$V_OUT" "$folder"
  expect "publish check: exit $P_RC" [ "$P_RC" -eq 0 ]
  expect "publish check: reads the deny list" has "$P_OUT" "$folder/publish-denylist"
  expect "quality: exit $Q_RC" [ "$Q_RC" -eq 0 ]
  expect "quality: reads quality.conf" has "$Q_OUT" "strict"
  finish "$name"
}

case_usable() {
  local home own
  home=$(make_home usable)
  printf '%s\n' "$PRIVATE" > "$home/config/cortex-private"
  expect_usable "a pointer to a private folder is read by every reader" "$home" "$PRIVATE"
  printf '%s\n\n\n' "$PRIVATE" > "$home/config/cortex-private"
  expect_usable "blank lines after the path are allowed" "$home" "$PRIVATE"
  own=$T/own-history
  make_private "$own"
  git init -q -b main "$own"
  printf '%s\n' "$own" > "$home/config/cortex-private"
  expect_usable "a private folder that keeps its own history is usable" "$home" "$own"
}

# expect_refused <case> <home> <reason>: every reader refuses, giving that reason.
expect_refused() {
  local name=$1 home=$2 reason=$3
  read_all "$home"
  expect "verify: exit $V_RC" [ "$V_RC" -eq 1 ]
  expect "verify gives the reason" has "$V_OUT" "$reason"
  expect "publish check: exit $P_RC" [ "$P_RC" -eq 2 ]
  expect "publish check gives the reason" has "$P_OUT" "$reason"
  expect "quality: exit $Q_RC" [ "$Q_RC" -eq 2 ]
  expect "quality gives the reason" has "$Q_OUT" "$reason"
  expect "quality reports no mode" [ "${Q_OUT#*mode=}" = "$Q_OUT" ]
  finish "$name"
}

case_unusable() {
  local home pointer inside
  home=$(make_home unusable)
  pointer=$home/config/cortex-private

  : > "$pointer"
  expect_refused "an empty pointer is refused by every reader" "$home" \
    "$pointer is empty; it must hold the private folder's absolute path"
  printf '   \n' > "$pointer"
  expect_refused "a blank pointer is refused by every reader" "$home" \
    "$pointer is empty; it must hold the private folder's absolute path"
  printf '%s\n%s\n' "$PRIVATE" "$PRIVATE" > "$pointer"
  expect_refused "a pointer with two lines is refused by every reader" "$home" \
    "$pointer must hold one line, the private folder's absolute path"
  printf 'relative/private\n' > "$pointer"
  expect_refused "a relative path is refused by every reader" "$home" \
    "$pointer does not hold an absolute path"
  printf '%s\n' "$T/no-such-folder" > "$pointer"
  expect_refused "a folder that does not exist is refused by every reader" "$home" \
    "$pointer names $T/no-such-folder, which is not a directory"
  printf '%s\n' "$PRIVATE/quality.conf" > "$pointer"
  expect_refused "a file in place of the folder is refused by every reader" "$home" \
    "$pointer names $PRIVATE/quality.conf, which is not a directory"

  inside=$home/private-inside
  make_private "$inside"
  printf '%s\n' "$inside" > "$pointer"
  expect_refused "a folder inside a working copy is refused by every reader" "$home" \
    "$pointer names $inside, which is inside the git repository $home; the private folder must be outside every working copy"

  printf '%s\n' "$PRIVATE" > "$T/real-pointer"
  rm -f "$pointer"
  ln -s "$T/real-pointer" "$pointer"
  expect_refused "a pointer that is a symbolic link is refused by every reader" "$home" \
    "$pointer is not a regular file"
}

case_link_refuses_a_folder_inside_a_working_copy() {
  local home out rc
  home=$(make_home link)
  make_private "$home/private-inside"
  out=$("$PRIV" link "$home" --private "$home/private-inside" 2>&1)
  rc=$?
  expect "exit $rc" [ "$rc" -eq 2 ]
  expect "gives the reason" has "$out" "$home/private-inside is inside the git repository $home"
  expect "no pointer written" [ ! -e "$home/config/cortex-private" ]
  out=$("$PRIV" link "$home" --private "$PRIVATE" 2>&1)
  rc=$?
  expect "a folder outside: exit $rc" [ "$rc" -eq 0 ]
  expect "a folder outside: pointer written" [ "$(cat "$home/config/cortex-private" 2>/dev/null)" = "$PRIVATE" ]
  finish "link refuses to point a home at a folder inside a working copy"
}

# home_id_of <home>: what the library gives for a home, as
# "<status>|<id>|<reason>", asked the way its callers ask, under `set -eu`.
home_id_of() {
  # shellcheck disable=SC2016 # The program text is for the inner shell.
  "$BASH" -euc '. "$1"
    status=0
    cortex_private_home_id "$2" || status=$?
    printf "%s|%s|%s\n" "$status" "$CORTEX_PRIVATE_LIB_HOME_ID" "$CORTEX_PRIVATE_LIB_REASON"' _ "$LIB" "$1" 2>&1
}

case_home_id() {
  local home=$T/id-home marker bad
  marker=$home/.fm-secondmate-home
  mkdir -p "$home"
  expect "no marker" [ "$(home_id_of "$home")" = "0|main|" ]
  printf 'docs-mate\n' > "$marker"
  expect "a second mate's id" [ "$(home_id_of "$home")" = "0|docs-mate|" ]
  printf 'mate.2_b' > "$marker"
  expect "no final newline" [ "$(home_id_of "$home")" = "0|mate.2_b|" ]
  printf '  mate1 \r\nanother line\n' > "$marker"
  expect "blanks removed, first line only" [ "$(home_id_of "$home")" = "0|mate1|" ]
  finish "a home's id is main without a marker, and otherwise the id on the marker's first line"

  for bad in '' '   ' '../escape' '-mate' 'a/b' 'mate!'; do
    printf '%s\n' "$bad" > "$marker"
    expect "'$bad' refused" [ "$(home_id_of "$home")" = "1||$marker does not hold a valid second mate id" ]
  done
  rm -f "$marker"
  printf 'docs-mate\n' > "$T/id-elsewhere"
  ln -s "$T/id-elsewhere" "$marker"
  expect "a symbolic link" [ "$(home_id_of "$home")" = "1||$marker is a symbolic link" ]
  rm -f "$marker"
  mkdir "$marker"
  expect "a folder" [ "$(home_id_of "$home")" = "1||$marker is not a regular file" ]
  rmdir "$marker"
  if [ "$(id -u)" -ne 0 ]; then
    printf 'docs-mate\n' > "$marker"
    chmod 000 "$marker"
    expect "an unreadable marker" [ "$(home_id_of "$home")" = "1||$marker is not readable" ]
    chmod 644 "$marker"
    rm -f "$marker"
  fi
  finish "a marker that cannot be trusted gives no id, with a reason that names it"
}

case_the_library_refuses_to_run() {
  local out rc
  out=$("$ROOT/cortex/bin/cortex-private-lib.sh" 2>&1)
  rc=$?
  expect "run: exit $rc" [ "$rc" -eq 2 ]
  expect "run: says it is sourced" has "$out" "sourced by the Cortex scripts"
  out=$("$ROOT/cortex/bin/cortex-private-lib.sh" --help 2>&1)
  rc=$?
  expect "--help: exit $rc" [ "$rc" -eq 0 ]
  expect "--help: names the pointer" has "$out" "config/cortex-private"
  finish "the library prints its summary and refuses to be run"
}

case_absent
case_usable
case_unusable
case_link_refuses_a_folder_inside_a_working_copy
case_home_id
case_the_library_refuses_to_run

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
