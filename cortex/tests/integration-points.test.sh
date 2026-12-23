#!/usr/bin/env bash
# cortex/tests/integration-points.test.sh - every edit Cortex makes to an
# upstream file is a recorded integration point, and every record is true.
#
# Run from the repository root: bash cortex/tests/integration-points.test.sh
# Offline. Prints one line per case and exits non-zero when any case fails.
#
# A record is a file cortex/integration-points/IP<n> holding exactly one line,
# ended by a newline, of four tab-separated fields, none empty:
#   1. the upstream file: a path inside the repository, outside cortex/, of a
#      file that exists in the original commit;
#   2. the marker text, cortex:IP<n>, which that file carries;
#   3. the purpose;
#   4. the owning test, cortex/tests/<topic>.test.sh, which exists.
# A new record is picked up without a change to this file.
#
# Against the original commit (cortex/tests/parity-lib.sh finds it from
# history alone), the repository cases also require:
#   - every marker text cortex:IP<n> in a tracked file outside cortex/ has its
#     record, and that record names that file (inside cortex/ the text is
#     Cortex's own prose, tests and fixtures, which mention markers freely);
#   - the files of the original that the working tree changes, deletes or
#     retypes are exactly the files the records name;
#   - the files the working tree adds outside cortex/ are on NEW_OUTSIDE below,
#     the short list of files that GitHub or a harness needs in their place.
# Untracked files are not Cortex's yet and are not looked at.
#
# The fixture cases build disposable repositories in a temporary folder and
# show that each check fails on the drift it exists to catch, and that the
# original commit follows a merge of a newer upstream commit.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
# shellcheck source=cortex/tests/parity-lib.sh
. "$ROOT/cortex/tests/parity-lib.sh"

# Files Cortex may add outside cortex/: the ones a tool reads only from that
# place. Adding to this list is a deliberate change to this test.
NEW_OUTSIDE='.agents/skills/updatecortex/SKILL.md
.github/README.md
.github/workflows/cortex-ci.yml
.github/workflows/cortex-sync-firstmate.yml
.github/workflows/cortex-sync-pstack.yml
THIRD_PARTY_NOTICES.md'

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cortex-integration-points-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

# Git reads no configuration of the person running the test.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

FAILURES=0
REASON=
ok() { printf 'ok - %s\n' "$1"; }
not_ok() {
  printf 'not ok - %s: %s\n' "$1" "$2"
  FAILURES=$((FAILURES + 1))
}
# expect <case> <check> [args...]: the check passes.
expect() {
  local name=$1
  shift
  REASON=
  if "$@"; then ok "$name"; else not_ok "$name" "$REASON"; fi
}
# refuse <case> <text> <check> [args...]: the check fails with a reason that
# contains <text>.
refuse() {
  local name=$1 text=$2
  shift 2
  REASON=
  if "$@"; then
    not_ok "$name" "the check passed"
  else
    case $REASON in
      *"$text"*) ok "$name" ;;
      *) not_ok "$name" "it failed for another reason: $REASON" ;;
    esac
  fi
}

# record_fields <record file>: sets F_FILE, F_MARKER, F_PURPOSE and F_TEST
# from a well-formed record, or REASON and returns 1.
record_fields() {
  local path=$1 id content line rest tabs
  id=${path##*/}
  F_FILE='' F_MARKER='' F_PURPOSE='' F_TEST=''
  case $id in
    IP[1-9] | IP[1-9]*[0-9]) ;;
    *) REASON="$id is not named IP<n>"; return 1 ;;
  esac
  case ${id#IP} in *[!0-9]*) REASON="$id is not named IP<n>"; return 1 ;; esac
  if [ -L "$path" ] || [ ! -f "$path" ]; then
    REASON="$id is not a regular file"
    return 1
  fi
  content=$(cat "$path"; printf x)
  content=${content%x}
  line=${content%$'\n'}
  if [ "$line" = "$content" ]; then
    REASON="$id does not end with a newline"
    return 1
  fi
  case $line in
    *$'\n'* | '') REASON="$id does not hold exactly one line"; return 1 ;;
    *$'\r'*) REASON="$id holds a carriage return"; return 1 ;;
  esac
  tabs=${line//[!$'\t']/}
  if [ "${#tabs}" -ne 3 ]; then
    REASON="$id does not hold four tab-separated fields"
    return 1
  fi
  F_FILE=${line%%$'\t'*}
  rest=${line#*$'\t'}
  F_MARKER=${rest%%$'\t'*}
  rest=${rest#*$'\t'}
  F_PURPOSE=${rest%%$'\t'*}
  F_TEST=${rest#*$'\t'}
  if [ -z "$F_FILE" ] || [ -z "$F_MARKER" ] || [ -z "$F_PURPOSE" ] || [ -z "$F_TEST" ]; then
    REASON="$id has an empty field"
    return 1
  fi
  case "/$F_FILE/" in
    *//* | */./* | */../*) REASON="$id names '$F_FILE', which is not a plain path inside the repository"; return 1 ;;
    /cortex/*) REASON="$id names '$F_FILE', which is Cortex's own file, not an upstream one"; return 1 ;;
  esac
  if [ "$F_MARKER" != "cortex:$id" ]; then
    REASON="$id has the marker '$F_MARKER', not cortex:$id"
    return 1
  fi
  case $F_TEST in
    cortex/tests/*/* | cortex/tests/.test.sh) REASON="$id names the test '$F_TEST', not cortex/tests/<topic>.test.sh"; return 1 ;;
    cortex/tests/*.test.sh) ;;
    *) REASON="$id names the test '$F_TEST', not cortex/tests/<topic>.test.sh"; return 1 ;;
  esac
}

# check_record <repo> <base> <record file>: the record is well formed, its
# upstream file is a file of the original that now carries the marker, and
# its owning test exists.
check_record() {
  local repo=$1 base=$2 path=$3 id
  id=${path##*/}
  record_fields "$path" || return 1
  if [ "$(git -C "$repo" cat-file -t "$base:$F_FILE" 2>/dev/null)" != blob ]; then
    REASON="$id names $F_FILE, which is not a file of the original commit ${base:0:12}"
    return 1
  fi
  if [ ! -f "$repo/$F_FILE" ]; then
    REASON="$id names $F_FILE, which is missing"
    return 1
  fi
  if ! grep -qF -- "$F_MARKER" "$repo/$F_FILE"; then
    REASON="$F_FILE no longer carries $F_MARKER"
    return 1
  fi
  if [ ! -f "$repo/$F_TEST" ]; then
    REASON="$id names the owning test $F_TEST, which does not exist"
    return 1
  fi
}

# check_all_records <repo> <base>: check_record for every record.
check_all_records() {
  local repo=$1 base=$2 path problems=
  for path in "$repo"/cortex/integration-points/*; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    check_record "$repo" "$base" "$path" || problems="$problems; $REASON"
  done
  REASON=${problems#; }
  [ -z "$problems" ]
}

# check_markers <repo>: every marker text in a tracked file outside cortex/
# belongs to a record that names that file.
check_markers() {
  local repo=$1 hit file marker id problems=
  while IFS= read -r hit; do
    file=${hit%%:*}
    marker=${hit#*:}
    id=${marker#cortex:}
    if [ ! -e "$repo/cortex/integration-points/$id" ]; then
      problems="$problems; $file carries $marker, which has no record cortex/integration-points/$id"
    elif ! record_fields "$repo/cortex/integration-points/$id"; then
      problems="$problems; $file carries $marker, whose record is malformed: $REASON"
    elif [ "$F_FILE" != "$file" ]; then
      problems="$problems; $file carries $marker, whose record names $F_FILE"
    fi
  done < <(git -C "$repo" -c grep.lineNumber=false -c grep.column=false -c grep.fullName=true \
    grep -I -o -E 'cortex:IP[0-9]+' -- . ':(exclude)cortex' 2>/dev/null | LC_ALL=C sort -u)
  REASON=${problems#; }
  [ -z "$problems" ]
}

# changes <repo> <base> <A|other>: the tracked paths the working tree adds
# (A), or changes, deletes or retypes (other), against <base>, one per line.
changes() {
  local repo=$1 base=$2 want=$3 status path
  git -C "$repo" diff --no-renames --no-ext-diff --name-status -z "$base" -- |
    while IFS= read -r -d '' status && IFS= read -r -d '' path; do
      if [ "$want" = A ] && [ "$status" = A ]; then
        printf '%s\n' "$path"
      elif [ "$want" != A ] && [ "$status" != A ]; then
        printf '%s\n' "$path"
      fi
    done | LC_ALL=C sort -u
}

# check_changed_files <repo> <base>: the original's files the working tree
# changes are exactly the files the records name.
check_changed_files() {
  local repo=$1 base=$2 path line named changed unnamed unchanged
  named=$(
    for path in "$repo"/cortex/integration-points/*; do
      [ -f "$path" ] || continue
      IFS= read -r line <"$path" || [ -n "$line" ] || continue
      printf '%s\n' "${line%%$'\t'*}"
    done | LC_ALL=C sort -u
  )
  changed=$(changes "$repo" "$base" other)
  unnamed=$(LC_ALL=C comm -23 <(printf '%s\n' "$changed" | grep .) <(printf '%s\n' "$named" | grep .) | tr '\n' ' ')
  unchanged=$(LC_ALL=C comm -13 <(printf '%s\n' "$changed" | grep .) <(printf '%s\n' "$named" | grep .) | tr '\n' ' ')
  REASON=
  [ -z "$unnamed" ] || REASON="changed without an integration point: ${unnamed% }"
  [ -z "$unchanged" ] || REASON="${REASON:+$REASON; }named by an integration point but unchanged: ${unchanged% }"
  [ -z "$REASON" ]
}

# check_new_outside <repo> <base>: every file the working tree adds outside
# cortex/ is on NEW_OUTSIDE.
check_new_outside() {
  local repo=$1 base=$2 path extra=
  while IFS= read -r path; do
    case $path in cortex/*) continue ;; esac
    printf '%s\n' "$NEW_OUTSIDE" | grep -qxF -- "$path" || extra="$extra $path"
  done < <(changes "$repo" "$base" A)
  REASON="added outside cortex/ and not on the test's list:$extra"
  [ -z "$extra" ]
}

# all_checks <repo> <base>: every check above, as the repository cases run them.
all_checks() {
  check_all_records "$1" "$2" && check_markers "$1" && check_changed_files "$1" "$2" &&
    check_new_outside "$1" "$2"
}

# find_base <repo>: parity_original_base, reporting through REASON.
find_base() {
  parity_original_base "$1" || { REASON=$PARITY_REASON; return 1; }
}
# base_is <repo> <commit>: the original commit found for <repo> is <commit>.
base_is() {
  find_base "$1" || return 1
  [ "$PARITY_BASE" = "$2" ] || { REASON="found ${PARITY_BASE:0:12}, expected ${2:0:12}"; return 1; }
}

# --- this repository ------------------------------------------------------------

if find_base "$ROOT"; then
  BASE=$PARITY_BASE
  ok "the original commit is found from history alone: ${BASE:0:12}"
  records=0
  for record in "$ROOT"/cortex/integration-points/*; do
    [ -e "$record" ] || [ -L "$record" ] || continue
    records=$((records + 1))
    expect "${record##*/}: well formed; an original file that carries its marker; its owning test exists" \
      check_record "$ROOT" "$BASE" "$record"
  done
  [ "$records" -gt 0 ] || not_ok "at least one integration point is recorded" "cortex/integration-points/ is empty"
  expect "every marker in a tracked file outside cortex/ has its record, naming that file" check_markers "$ROOT"
  expect "the original's files Cortex changes are exactly the files its integration points name" \
    check_changed_files "$ROOT" "$BASE"
  expect "the files Cortex adds outside cortex/ are only the listed ones" check_new_outside "$ROOT" "$BASE"
else
  not_ok "the original commit is found from history alone" "$PARITY_REASON"
fi

# --- fixtures ---------------------------------------------------------------------

fx_git() {
  git -c user.name=fixture -c user.email=fixture@example.invalid -c init.defaultBranch=main \
    -c advice.detachedHead=false "$@"
}
fx_commit() {  # <repo> <message>
  fx_git -C "$1" add -A && fx_git -C "$1" commit -q -m "$2"
}

# An original with two commits, then one Cortex commit: one integration point
# in bin/tool.sh, its test, and a file added outside cortex/ from the list.
FX=$TMP_ROOT/fixture
fx_git init -q "$FX"
mkdir -p "$FX/bin"
printf 'agents\n' >"$FX/AGENTS.md"
printf 'readme\n' >"$FX/README.md"
printf 'echo tool\n' >"$FX/bin/tool.sh"
fx_commit "$FX" "upstream one"
printf 'echo tool, two\n' >"$FX/bin/tool.sh"
fx_commit "$FX" "upstream two"
FX_BASE=$(git -C "$FX" rev-parse HEAD)
fx_git -C "$FX" branch upstream
mkdir -p "$FX/cortex/integration-points" "$FX/cortex/tests"
printf 'bin/tool.sh\tcortex:IP1\tRuns the Cortex hook\tcortex/tests/hook.test.sh\n' >"$FX/cortex/integration-points/IP1"
printf '#!/usr/bin/env bash\n' >"$FX/cortex/tests/hook.test.sh"
printf '# a test fixture may mention cortex:IP9 freely\n' >"$FX/cortex/notes.md"
printf 'echo tool, two\n. cortex/hook.sh # cortex:IP1\n' >"$FX/bin/tool.sh"
printf 'notices\n' >"$FX/THIRD_PARTY_NOTICES.md"
fx_commit "$FX" "cortex one"

fx_clone() {  # <name>: a fresh clone of the fixture; prints its path
  local dir=$TMP_ROOT/$1
  fx_git clone -q "$FX" "$dir" && printf '%s' "$dir"
}

expect "fixture: the original commit is the newest upstream commit" base_is "$FX" "$FX_BASE"
expect "fixture: the unchanged fixture passes every check" all_checks "$FX" "$FX_BASE"

fx=$(fx_clone edited-upstream)
printf 'readme, changed\n' >"$fx/README.md"
refuse "fixture: an upstream file changed without an integration point fails" \
  "changed without an integration point: README.md" check_changed_files "$fx" "$FX_BASE"
fx=$(fx_clone deleted-upstream)
fx_git -C "$fx" rm -q AGENTS.md
refuse "fixture: an upstream file deleted without an integration point fails" \
  "changed without an integration point: AGENTS.md" check_changed_files "$fx" "$FX_BASE"
fx=$(fx_clone retyped-upstream)
chmod +x "$fx/bin/tool.sh"
printf 'echo tool, two\n' >"$fx/bin/tool.sh"
printf 'AGENTS.md\tcortex:IP1\tAn unchanged file\tcortex/tests/hook.test.sh\n' >"$fx/cortex/integration-points/IP1"
refuse "fixture: a record that names an unchanged file fails, and so does a mode change" \
  "changed without an integration point: bin/tool.sh; named by an integration point but unchanged: AGENTS.md" \
  check_changed_files "$fx" "$FX_BASE"

fx=$(fx_clone lost-marker)
printf 'echo tool, two\n. cortex/hook.sh\n' >"$fx/bin/tool.sh"
refuse "fixture: a hook that lost its marker fails" "bin/tool.sh no longer carries cortex:IP1" \
  check_all_records "$fx" "$FX_BASE"
fx=$(fx_clone stray-marker)
printf 'agents\n<!-- cortex:IP2 -->\n' >"$fx/AGENTS.md"
refuse "fixture: a marker without a record fails" "AGENTS.md carries cortex:IP2, which has no record" \
  check_markers "$fx"
fx=$(fx_clone moved-marker)
printf 'agents\n<!-- cortex:IP1 -->\n' >"$fx/AGENTS.md"
refuse "fixture: a marker in a file its record does not name fails" \
  "AGENTS.md carries cortex:IP1, whose record names bin/tool.sh" check_markers "$fx"

fx=$(fx_clone new-outside)
printf 'notes\n' >"$fx/NOTES.md"
fx_git -C "$fx" add NOTES.md
refuse "fixture: a file added outside cortex/ and not on the list fails" \
  "not on the test's list: NOTES.md" check_new_outside "$fx" "$FX_BASE"
fx=$(fx_clone untracked-outside)
printf 'notes\n' >"$fx/NOTES.md"
expect "fixture: an untracked file outside cortex/ is not looked at" check_new_outside "$fx" "$FX_BASE"

BAD=0
bad_record() {  # <case> <text> <record content, printf format>
  BAD=$((BAD + 1))
  fx=$(fx_clone "bad-record-$BAD")
  # shellcheck disable=SC2059 # the content is the format
  printf "$3" >"$fx/cortex/integration-points/IP1"
  refuse "fixture: $1 fails" "$2" check_all_records "$fx" "$FX_BASE"
}
bad_record "a record with two lines" "does not hold exactly one line" \
  'bin/tool.sh\tcortex:IP1\tpurpose\tcortex/tests/hook.test.sh\nmore\n'
bad_record "a record without its final newline" "does not end with a newline" \
  'bin/tool.sh\tcortex:IP1\tpurpose\tcortex/tests/hook.test.sh'
bad_record "a record with three fields" "does not hold four tab-separated fields" \
  'bin/tool.sh\tcortex:IP1\tcortex/tests/hook.test.sh\n'
bad_record "a record with an empty field" "has an empty field" \
  'bin/tool.sh\tcortex:IP1\t\tcortex/tests/hook.test.sh\n'
bad_record "a record with a carriage return" "holds a carriage return" \
  'bin/tool.sh\tcortex:IP1\tpurpose\tcortex/tests/hook.test.sh\r\n'
bad_record "a record whose marker is not its own name" "has the marker 'cortex:IP7', not cortex:IP1" \
  'bin/tool.sh\tcortex:IP7\tpurpose\tcortex/tests/hook.test.sh\n'
bad_record "a record whose path leaves the repository" "not a plain path inside the repository" \
  '../bin/tool.sh\tcortex:IP1\tpurpose\tcortex/tests/hook.test.sh\n'
bad_record "a record that names a Cortex file" "Cortex's own file" \
  'cortex/tests/hook.test.sh\tcortex:IP1\tpurpose\tcortex/tests/hook.test.sh\n'
bad_record "a record whose owning test does not exist" "names the owning test cortex/tests/gone.test.sh" \
  'bin/tool.sh\tcortex:IP1\tpurpose\tcortex/tests/gone.test.sh\n'
bad_record "a record whose owning test is not a cortex test" "not cortex/tests/<topic>.test.sh" \
  'bin/tool.sh\tcortex:IP1\tpurpose\ttests/hook.test.sh\n'
bad_record "a record for a file the original does not have" "THIRD_PARTY_NOTICES.md, which is not a file of the original" \
  'THIRD_PARTY_NOTICES.md\tcortex:IP1\tpurpose\tcortex/tests/hook.test.sh\n'
fx=$(fx_clone badly-named-record)
cp "$fx/cortex/integration-points/IP1" "$fx/cortex/integration-points/README"
refuse "fixture: a file in the records folder not named IP<n> fails" "README is not named IP<n>" \
  check_all_records "$fx" "$FX_BASE"

# A newer upstream commit merged into Cortex becomes the original commit.
fx=$(fx_clone synced)
fx_git -C "$fx" checkout -q -b newer origin/upstream
printf 'readme, three\n' >"$fx/README.md"
fx_commit "$fx" "upstream three"
newer=$(git -C "$fx" rev-parse HEAD)
fx_git -C "$fx" checkout -q main
fx_git -C "$fx" merge -q --no-ff --no-edit newer >/dev/null
expect "fixture: after a newer upstream commit is merged, it is the original commit" base_is "$fx" "$newer"
expect "fixture: after the merge, every check passes against the newer original" all_checks "$fx" "$newer"

fx=$TMP_ROOT/shallow
fx_git clone -q --depth 1 "file://$FX" "$fx"
refuse "fixture: a shallow history is refused" "the history is shallow" find_base "$fx"

fx=$(fx_clone two-originals)
fx_git -C "$fx" checkout -q --orphan other
fx_git -C "$fx" rm -rq --cached . >/dev/null
rm -rf "${fx:?}"/*
printf 'other\n' >"$fx/OTHER.md"
fx_commit "$fx" "an unrelated root"
fx_git -C "$fx" checkout -q main
fx_git -C "$fx" merge -q --no-edit --allow-unrelated-histories other >/dev/null 2>&1
refuse "fixture: two newest original commits are refused" "more than one newest original commit" find_base "$fx"

[ "$FAILURES" -eq 0 ]
