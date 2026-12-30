#!/usr/bin/env bash
# cortex/tests/script-summaries.test.sh - line 2 of every Cortex script is one complete summary sentence.
#
# Run from the repository root: bash cortex/tests/script-summaries.test.sh
# Offline. The launcher's header, cortex/bin/cortex, owns the contract: line 2
# of every file under cortex/bin/ and cortex/hooks/ is `# <file name> -
# <summary>`, the summary is one complete sentence ending with a full stop,
# and line 3 is a bare `#` or ends the comment block. Every file present is
# checked, so a script added later is held to the same line. The launcher's
# help is then checked to print each subcommand's whole summary, and the check
# runs on copies broken in one way each to show it rejects that fault. Prints
# one line per case and exits non-zero when any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cortex-summaries-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

FAILURES=0

pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s: %s\n' "$1" "$2"; FAILURES=$((FAILURES + 1)); }

# summary_fault <file>: print what breaks the contract, or nothing.
summary_fault() {
  local file=$1 name line1 line2 line3 summary
  name=${file##*/}
  line1=$(sed -n '1p' "$file")
  line2=$(sed -n '2p' "$file")
  line3=$(sed -n '3p' "$file")
  case "$line1" in
    '#!'*) ;;
    *) printf 'line 1 is not a #! line\n'; return ;;
  esac
  case "$line2" in
    "# $name - "*) summary=${line2#"# $name - "} ;;
    *) printf "line 2 does not start with '# %s - '\n" "$name"; return ;;
  esac
  case "$summary" in
    '' | ' '*) printf 'line 2 holds no summary\n'; return ;;
    *.) ;;
    *) printf 'the summary does not end with a full stop\n'; return ;;
  esac
  if printf '%s\n' "$summary" | grep -q -E '[.!?][[:space:]]+[A-Z]'; then
    printf 'the summary holds more than one sentence\n'
    return
  fi
  case "$line3" in
    '#') ;;
    '#'*) printf 'the summary continues on line 3\n' ;;
  esac
}

case_every_script_has_a_summary() {
  local dir file fault faults='' count=0
  for dir in "$ROOT/cortex/bin" "$ROOT/cortex/hooks"; do
    for file in "$dir"/*; do
      [ -f "$file" ] || continue
      count=$((count + 1))
      fault=$(summary_fault "$file")
      [ -z "$fault" ] || faults="$faults; ${file#"$ROOT"/}: $fault"
    done
  done
  if [ "$count" -lt 2 ]; then
    fail "every script under cortex/bin/ and cortex/hooks/ has its summary on line 2" "found only $count files"
  elif [ -n "$faults" ]; then
    fail "every script under cortex/bin/ and cortex/hooks/ has its summary on line 2" "${faults#; }"
  else
    pass "every script under cortex/bin/ and cortex/hooks/ has its summary on line 2 ($count files)"
  fi
}

case_help_prints_each_whole_summary() {
  local help script name summary missing=''
  # env reads a first word that holds `=` as an assignment, and the
  # repository's own path may hold one, so the shell is named before it.
  help=$(env -u FM_HOME "$BASH" "$ROOT/cortex/bin/cortex" --help 2>&1)
  for script in "$ROOT"/cortex/bin/cortex-*.sh; do
    case "$script" in *-lib.sh) continue ;; esac
    name=${script##*/cortex-}
    name=${name%.sh}
    summary=$(sed -n '2p' "$script")
    summary=${summary#"# cortex-$name.sh - "}
    summary=${summary%.}
    printf '%s\n' "$help" | grep -E "^ *$name +" | grep -q -F -e " $summary" ||
      missing="$missing $name"
  done
  if [ -n "$missing" ]; then
    fail "the launcher's help prints each subcommand's whole summary" "missing or cut:$missing"
  else
    pass "the launcher's help prints each subcommand's whole summary"
  fi
}

# rejects <case> <expected fault> <line 2> [<line 3>]: a script with that line
# 2 and line 3 is rejected for that fault.
rejects() {
  local name=$1 expected=$2 file=$TMP_ROOT/cortex-sample.sh fault
  printf '#!/usr/bin/env bash\n%s\n%s\nset -u\n' "$3" "${4-#}" > "$file"
  fault=$(summary_fault "$file")
  case "$fault" in
    "$expected"*) pass "$name" ;;
    '') fail "$name" "accepted" ;;
    *) fail "$name" "wrong reason: $fault" ;;
  esac
}

case_accepts_a_correct_summary() {
  local file=$TMP_ROOT/cortex-sample.sh fault
  printf '#!/usr/bin/env bash\n# cortex-sample.sh - check a sample, e.g. this one; it ends here.\n#\n# More text.\n' > "$file"
  fault=$(summary_fault "$file")
  if [ -z "$fault" ]; then pass "a correct summary is accepted"; else fail "a correct summary is accepted" "$fault"; fi
  printf '#!/bin/sh\n# cortex-sample.sh - a one-line header.\nset -u\n' > "$file"
  fault=$(summary_fault "$file")
  if [ -z "$fault" ]; then pass "a summary that ends the comment block is accepted"; else fail "a summary that ends the comment block is accepted" "$fault"; fi
}

case_every_script_has_a_summary
case_help_prints_each_whole_summary
case_accepts_a_correct_summary
rejects "a summary wrapped onto line 3 is rejected" "the summary does not end with a full stop" \
  '# cortex-sample.sh - the first half of a summary' '# and its second half.'
rejects "a paragraph that runs on from line 2 is rejected" "the summary continues on line 3" \
  '# cortex-sample.sh - a summary that ends here.' '# A paragraph that runs on from it.'
rejects "a summary without a full stop is rejected" "the summary does not end with a full stop" \
  '# cortex-sample.sh - the deterministic half of the Cortex quality layer:'
rejects "two sentences on line 2 are rejected" "the summary holds more than one sentence" \
  '# cortex-sample.sh - one sentence. And another one.'
rejects "a summary under another name is rejected" "line 2 does not start with '# cortex-sample.sh - '" \
  '# cortex/bin/cortex-sample.sh - a summary under a path.'
rejects "an empty summary is rejected" "line 2 holds no summary" '# cortex-sample.sh - '

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
