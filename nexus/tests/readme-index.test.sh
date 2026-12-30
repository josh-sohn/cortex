#!/usr/bin/env bash
# nexus/tests/readme-index.test.sh - nexus/README.md indexes everything Nexus holds and names nothing that is not there.
#
# Run from the repository root: bash nexus/tests/readme-index.test.sh
# Offline. The page is the index of this copy, so:
#   - every relative link on it reaches a file or folder that exists, and a
#     link's #anchor names a heading of the page it points to;
#   - it links every script under nexus/bin/ and nexus/hooks/, every
#     document under nexus/docs/, every file under nexus/quality/, every
#     integration point under nexus/integration-points/, and every file
#     Nexus owns outside nexus/ that is present, from the one list of them,
#     PARITY_OUTSIDE in nexus/tests/parity-lib.sh;
#   - it names, as `bash nexus/tests/<file>`, every executable file under
#     nexus/tests/ that is not a topic's *.test.sh, such as the runner;
#   - it does not list the settings: nexus/docs/configuration.md owns that
#     list and nexus/tests/configuration.test.sh holds it complete;
#   - it makes no claim that something is planned, which would go stale.
# Each check then runs on a copy of the page broken in one way, to show it
# rejects what it guards. Prints one line per case and exits non-zero when any
# case fails.

# shellcheck disable=SC2016 # The sed programs hold literal backticks and a $ address.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
NEXUS=$ROOT/nexus
# shellcheck source=nexus/tests/parity-lib.sh
. "$ROOT/nexus/tests/parity-lib.sh"
README=$NEXUS/README.md

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-readme-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

FAILURES=0
pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s: %s\n' "$1" "$2"; FAILURES=$((FAILURES + 1)); }

# links <page>: every relative link target on the page, one per line.
links() {
  grep -o -E '\]\([^)]+\)' "$1" | sed -e 's/^](//' -e 's/)$//' | grep -v -E '^[a-z]+:' | sort -u
}

# slug <heading text>: the anchor GitHub gives a heading.
slug() {
  printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9 _-]//g' -e 's/ /-/g'
}

# check_links <page>: print each link that reaches nothing. Links are read
# as the page's own, relative to nexus/, wherever the page under test is.
check_links() {
  local page=$1 link path target anchor heading found
  [ -n "$(links "$page")" ] || { printf 'the page has no links\n'; return; }
  while IFS= read -r link; do
    path=${link%%#*}
    anchor=
    case "$link" in *'#'*) anchor=${link#*#} ;; esac
    target=$NEXUS/$path
    [ -n "$path" ] || target=$page
    if [ ! -e "$target" ]; then
      printf '%s reaches nothing\n' "$link"
      continue
    fi
    [ -n "$anchor" ] || continue
    found=0
    while IFS= read -r heading; do
      [ "$(slug "${heading#"${heading%%[!#]*}"}" | sed 's/^-*//')" = "$anchor" ] && found=1
    done <<EOF
$(grep -E '^#{1,6} ' "$target")
EOF
    [ "$found" -eq 1 ] || printf '%s names no heading of %s\n' "$link" "$path"
  done <<EOF
$(links "$page")
EOF
}

# check_complete <page>: print each Nexus part the page does not link, and
# each file Nexus owns outside nexus/ that is present and not linked.
check_complete() {
  local page=$1 index part
  index=$(links "$page")
  for part in "$NEXUS"/bin/* "$NEXUS"/hooks/* "$NEXUS"/docs/*.md "$NEXUS"/quality/* \
    "$NEXUS"/integration-points/*; do
    [ -f "$part" ] || continue
    part=${part#"$NEXUS"/}
    printf '%s\n' "$index" | grep -q -x -F -e "$part" || printf '%s is not linked\n' "$part"
  done
  while IFS= read -r part; do
    [ -n "$part" ] && [ -f "$ROOT/$part" ] || continue
    printf '%s\n' "$index" | grep -q -x -F -e "../$part" || printf '%s is not linked\n' "$part"
  done <<EOF
$PARITY_OUTSIDE
EOF
}

# check_commands <page>: print each command of the tests the page does not
# name: every executable file under nexus/tests/ but the topics' tests.
check_commands() {
  local page=$1 file name
  for file in "$NEXUS"/tests/*; do
    [ -f "$file" ] && [ -x "$file" ] || continue
    name=${file##*/}
    case "$name" in *.test.sh) continue ;; esac
    grep -q -F -e "\`bash nexus/tests/$name\`" "$page" || printf 'bash nexus/tests/%s is not named\n' "$name"
  done
}

# check_no_plans <page>: print each line that says something is planned.
check_no_plans() {
  grep -n -i -E '(^|[^a-z])planned([^a-z]|$)|not (built|here) yet' "$1" | sed 's/^/a status claim: /'
}

# expect_clean <case> <check> <page>
expect_clean() {
  local out
  out=$("$2" "$3")
  if [ -z "$out" ]; then pass "$1"; else fail "$1" "$(printf '%s' "$out" | tr '\n' ';')"; fi
}

# rejects <case> <check> <expected> <sed program>: a copy of the page with
# that change is rejected for that reason.
rejects() {
  local copy=$TMP_ROOT/page.md out
  sed -e "$4" "$README" > "$copy"
  out=$("$2" "$copy")
  case "$out" in
    *"$3"*) pass "$1" ;;
    '') fail "$1" "accepted" ;;
    *) fail "$1" "wrong reason: $out" ;;
  esac
}

expect_clean "every relative link on the page reaches a path or heading that exists" check_links "$README"
expect_clean "the page links every script, document, quality file, integration point and file Nexus owns outside its folder" \
  check_complete "$README"
expect_clean "the page names every command of the tests, the runner among them" check_commands "$README"
expect_clean "the page makes no claim that something is planned" check_no_plans "$README"

rejects "a link to a missing file is rejected" check_links "docs/gone.md reaches nothing" \
  's|(docs/sync.md)|(docs/gone.md)|'
rejects "an anchor that names no heading is rejected" check_links "names no heading of docs/compatibility.md" \
  's|compatibility.md#the-identity-section-in-agentsmd|compatibility.md#no-such-section|'
rejects "a document left out is rejected" check_complete "docs/sync.md is not linked" '/(docs\/sync.md)/d'
rejects "a script left out is rejected" check_complete "bin/nexus-private-lib.sh is not linked" \
  '/(bin\/nexus-private-lib.sh)/d'
rejects "an integration point left out is rejected" check_complete "integration-points/IP6 is not linked" \
  '/(integration-points\/IP6)/d'
rejects "a quality text left out is rejected" check_complete "quality/benchmark.md is not linked" \
  's| and \[`quality/benchmark.md`\](quality/benchmark.md)||'
rejects "a file Nexus owns outside its folder left out is rejected" check_complete \
  ".github/workflows/nexus-sync-pstack.yml is not linked" 's| and \[`.github/workflows/nexus-sync-pstack.yml`\]([^)]*)||'
rejects "the test runner left out is rejected" check_commands "bash nexus/tests/run.sh is not named" \
  '/`bash nexus\/tests\/run.sh`/d'
rejects "a planned part is rejected" check_no_plans "a status claim" '$a\
Planned: the status command.'

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
