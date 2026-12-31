#!/usr/bin/env bash
# nexus/tests/configuration.test.sh - nexus/docs/configuration.md names every setting a Nexus script reads, and none that nothing reads.
#
# Run from the repository root: bash nexus/tests/configuration.test.sh
# Offline. The page is the list of Nexus's settings, so:
#   - it names, as `config/nexus-<name>`, every file of that form a script
#     names in a home's config folder: the scripts under nexus/bin/ and
#     nexus/hooks/, the upstream scripts the integration point records name,
#     and the documents under nexus/docs/;
#   - it names every NEXUS_ variable read from outside. A script under
#     nexus/bin/ or nexus/hooks/ reads one from outside when it expands it
#     and no such script ever assigns it, or when the one that assigns it takes
#     its own earlier value as the default. A test under nexus/tests/ does
#     when it expands one that neither a test nor a script assigns; the tests
#     set the scripts' variables, so the two are read apart. A workflow Nexus
#     adds does when it reads one as a repository variable;
#   - it names no config/nexus- file and no NEXUS_ variable that fails
#     those tests, so an entry cannot outlive what it describes.
# The test reads the scripts and runs none of them. It reads names, so a
# setting whose name a script builds at run time is beyond it.
# Each check then runs on a broken copy of the page or on a fixture script,
# to show it rejects what it guards. Prints one line per case and exits
# non-zero when any case fails.

# shellcheck disable=SC2016 # The patterns and fixtures hold literal backticks, $ and {.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
NEXUS=$ROOT/nexus
PAGE=$NEXUS/docs/configuration.md

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-configuration-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

FAILURES=0
pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s: %s\n' "$1" "$2"; FAILURES=$((FAILURES + 1)); }

# The scripts that are read are those of two folders, and of FIXTURE_DIR when
# a case names one. A list of files is one path per line throughout, never one
# per word, so the repository may lie under a path that holds a blank.
FIXTURE_DIR=
WORKFLOWS=$ROOT/.github/workflows

# files_in <dir>...: every script in those folders, one path per line.
files_in() {
  local dir file
  for dir in "$@"; do
    for file in "$dir"/*; do
      [ -f "$file" ] || continue
      case "$file" in *.md | *.json) continue ;; esac
      printf '%s\n' "$file"
    done
  done
}

# script_files: the scripts that are read.
script_files() {
  files_in "$NEXUS/bin" "$NEXUS/hooks" ${FIXTURE_DIR:+"$FIXTURE_DIR"}
}

# test_files: the tests, without this one, whose fixtures are script text.
test_files() {
  files_in "$NEXUS/tests" | grep -v -x -F -e "$NEXUS/tests/configuration.test.sh"
}

# code: the lines that are not comments of the files named on standard input,
# one path per line. A file that cannot be read is said, not passed over.
code() {
  local file
  while IFS= read -r file; do
    grep -h -v -E '^[[:space:]]*#' "$file"
  done
}

# integration_files: the upstream files the integration point records name.
integration_files() {
  local record file
  for record in "$NEXUS"/integration-points/*; do
    [ -f "$record" ] || continue
    file=$(cut -f1 "$record" | sed -n '1p')
    [ -n "$file" ] && [ -f "$ROOT/$file" ] && printf '%s\n' "$ROOT/$file"
  done
}

# config_files_read: every config/nexus-<name> a script or a document names.
config_files_read() {
  {
    # A script names the folder through a variable or in words; either way
    # the name follows a text that ends in "config" and whatever closes it.
    script_files
    integration_files
    printf '%s\n' "$NEXUS"/docs/*.md
  } | code | grep -o -E '[Cc][Oo][Nn][Ff][Ii][Gg][^/[:space:]]*/nexus-[a-z0-9-]*[a-z0-9]' | sed 's|.*/|config/|' | sort -u
}

# expanded <file>: the NEXUS_ variables its text expands, or takes out of
# Python's os.environ, one per line.
expanded() {
  grep -o -E "([$][{]?|environ([.]get[(]|[[])[\"'])NEXUS_[A-Z0-9_]+" "$1" | grep -o -E 'NEXUS_[A-Z0-9_]+' | sort -u
}

# assigned <file>: the NEXUS_ variables its text assigns: NAME=, NAME+=, or a
# name that a local, read, for, export, declare or readonly line declares.
assigned() {
  {
    grep -o -E '(^|[^A-Za-z0-9_${])NEXUS_[A-Z0-9_]+\+?=' "$1"
    grep -E '(^|[^A-Za-z0-9_])(local|read|for|export|declare|readonly)[[:space:]]' "$1" |
      grep -o -E '(^|[^A-Za-z0-9_${])NEXUS_[A-Z0-9_]+'
  } | grep -o -E 'NEXUS_[A-Z0-9_]+' | sort -u
}

# self_defaulted <file>: the variables an assignment gives their own earlier
# value as the default, as in NAME=${NAME:-value}: still read from outside.
self_defaulted() {
  grep -o -E '(^|[^A-Za-z0-9_${])NEXUS_[A-Z0-9_]+="?[$][{]NEXUS_[A-Z0-9_]+[:}-]' "$1" |
    sed -E 's/^[^N]*(NEXUS_[A-Z0-9_]+)="?[$][{](NEXUS_[A-Z0-9_]+).*$/\1 \2/' |
    awk '$1 == $2 { print $1 }' | sort -u
}

# without <file>...: standard input, less the lines those files hold.
without() {
  awk 'BEGIN { for (i = 1; i < ARGC; i++) while ((getline line < ARGV[i]) > 0) skip[line] = 1; ARGC = 1 } !($0 in skip)' "$@"
}

# variables_read: every NEXUS_ variable read from outside.
variables_read() {
  local scripts=$TMP_ROOT/scripts.code tests=$TMP_ROOT/tests.code
  script_files | code > "$scripts"
  test_files | code > "$tests"
  assigned "$scripts" > "$scripts.assigned"
  self_defaulted "$scripts" > "$scripts.self"
  without "$scripts.self" < "$scripts.assigned" > "$scripts.own"
  assigned "$tests" > "$tests.assigned"
  {
    expanded "$scripts" | without "$scripts.own"
    expanded "$tests" | without "$tests.assigned" "$scripts.assigned"
    grep -h -o -E 'vars[.]NEXUS_[A-Z0-9_]+' "$WORKFLOWS"/nexus-*.yml 2>/dev/null | sed 's/^vars[.]//'
  } | sort -u
}

# check_named <page>: print each setting a script reads that the page does not name.
check_named() {
  local page=$1 name
  for name in $(config_files_read) $(variables_read); do
    grep -q -F -e "\`$name\`" "$page" || printf '%s is not named\n' "$name"
  done
}

# check_read <page>: print each setting the page names that nothing reads.
check_read() {
  local page=$1 name read
  read=$(config_files_read; variables_read)
  for name in $(grep -o -E '`(config/nexus-[a-z0-9-]*[a-z0-9]|NEXUS_[A-Z0-9_]+)`' "$page" | tr -d '`' | sort -u); do
    printf '%s\n' "$read" | grep -q -x -F -e "$name" || printf '%s is named, and nothing reads it\n' "$name"
  done
}

# expect_clean <case> <check> <page>
expect_clean() {
  local out
  out=$("$2" "$3")
  if [ -z "$out" ]; then pass "$1"; else fail "$1" "$(printf '%s' "$out" | tr '\n' ';')"; fi
}

# rejects_page <case> <check> <expected> <sed program>: a copy of the page
# with that change is rejected for that reason.
rejects_page() {
  local copy=$TMP_ROOT/page.md out
  sed -e "$4" "$PAGE" > "$copy"
  out=$("$2" "$copy")
  case "$out" in
    *"$3"*) pass "$1" ;;
    '') fail "$1" "accepted" ;;
    *) fail "$1" "wrong reason: $out" ;;
  esac
}

# rejects_script <case> <expected> <script text>: with that script among the
# ones that are read, the real page is rejected for that reason; without it
# the page is accepted again.
rejects_script() {
  local dir=$TMP_ROOT/fixture out
  rm -rf "$dir"
  mkdir -p "$dir"
  printf '%s\n' "$3" > "$dir/nexus-fixture.sh"
  out=$(FIXTURE_DIR=$dir check_named "$PAGE")
  rm -rf "$dir"
  case "$out" in
    *"$2"*) pass "$1" ;;
    '') fail "$1" "accepted" ;;
    *) fail "$1" "wrong reason: $out" ;;
  esac
}

# accepts_script <case> <script text>: such a script adds nothing to name.
accepts_script() {
  local dir=$TMP_ROOT/fixture out
  rm -rf "$dir"
  mkdir -p "$dir"
  printf '%s\n' "$2" > "$dir/nexus-fixture.sh"
  out=$(FIXTURE_DIR=$dir check_named "$PAGE")
  rm -rf "$dir"
  if [ -z "$out" ]; then pass "$1"; else fail "$1" "$(printf '%s' "$out" | tr '\n' ';')"; fi
}

if [ ! -f "$PAGE" ]; then
  fail "the configuration page exists" "nexus/docs/configuration.md is missing"
  exit 1
fi

found=$(config_files_read | tr '\n' ' ')$(variables_read | tr '\n' ' ')
case "$found" in
  *config/nexus-private*NEXUS_PRIVATE_DIR*NEXUS_SYNC\ *) pass "the scan finds settings in the scripts and the workflows" ;;
  *) fail "the scan finds settings in the scripts and the workflows" "it found only: $found" ;;
esac

expect_clean "the page names every config/nexus- file and every NEXUS_ variable a script reads" check_named "$PAGE"
expect_clean "the page names no config/nexus- file and no NEXUS_ variable that nothing reads" check_read "$PAGE"

{
  rejects_page "a config file left out is rejected" check_named "config/nexus-error-pause is not named" \
    's/`config\/nexus-error-pause`/the pause switch/g'
  rejects_page "an environment variable left out is rejected" check_named "NEXUS_ERROR_PAUSE_MAX is not named" \
    's/`NEXUS_ERROR_PAUSE_MAX`/the ceiling/g'
  rejects_page "the repository variable left out is rejected" check_named "NEXUS_SYNC is not named" \
    's/`NEXUS_SYNC`/the switch/g'
  rejects_page "a variable the tests read, left out, is rejected" check_named "NEXUS_REHEARSAL_KEEP is not named" \
    's/`NEXUS_REHEARSAL_KEEP`/a variable/g'
  rejects_page "a config file that nothing reads is rejected" check_read "config/nexus-gone is named, and nothing reads it" \
    '$a\
The setting `config/nexus-gone` does something.'
  rejects_page "a variable that nothing reads is rejected" check_read "NEXUS_GONE is named, and nothing reads it" \
    '$a\
The variable `NEXUS_GONE` does something.'

  rejects_script "a script that reads a new config file through a variable is rejected" "config/nexus-new-flag is not named" \
    '[ -e "$CONFIG/nexus-new-flag" ] && echo on'
  rejects_script "a script that reads a new config file by its path is rejected" "config/nexus-other-flag is not named" \
    'flag="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}/nexus-other-flag"'
  rejects_script "a script that reads a new variable is rejected" "NEXUS_NEW_THING is not named" \
    'limit=${NEXUS_NEW_THING:-10}'
  rejects_script "a script that defaults a variable from its own earlier value is rejected" "NEXUS_SELF_DEFAULT is not named" \
    'NEXUS_SELF_DEFAULT="${NEXUS_SELF_DEFAULT:-5}"'
  rejects_script "a Python script that reads a new variable is rejected" "NEXUS_FROM_PYTHON is not named" \
    'LIMIT = os.environ.get("NEXUS_FROM_PYTHON") or 10'
  accepts_script "a variable a script assigns itself is not a setting" \
    'NEXUS_INTERNAL=1
echo "$NEXUS_INTERNAL"
local NEXUS_LOCAL
read -r NEXUS_FROM_READ < /dev/null
echo "$NEXUS_LOCAL $NEXUS_FROM_READ"'
  accepts_script "a name in a comment is not a read" \
    '# limit=${NEXUS_ONLY_IN_A_COMMENT:-10} and "$CONFIG/nexus-only-in-a-comment"'
}

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
