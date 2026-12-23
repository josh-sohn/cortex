#!/usr/bin/env bash
# cortex/tests/quality-texts.test.sh - checks of the five quality texts a worker reads.
#
# Usage: bash cortex/tests/quality-texts.test.sh
#
# Covers cortex/quality/low.md, standard.md and high.md, the level texts the
# quality script appends to worker instructions, and blast-radius.md and
# benchmark.md, the reference files a worker reads by path:
#   - each level text is one section the script can append: its own heading
#     first, no other top-level heading, only the three known placeholders and
#     at most one "Evidence items:" line;
#   - each level text is within its word limit;
#   - each text carries its required items (the table below);
#   - each level text names only quality files that exist, the low text names
#     one file to read, the high text at most two reference files, and each
#     names the quality script by {QUALITY_SCRIPT}, never by a path that
#     depends on where the quality folder sits;
#   - the same raise rule is in all three level texts;
#   - every file the provenance record lists as adapted carries its header.
# A leading HTML comment block, with the blank lines right after it, is not part
# of a level text, so words are counted and phrases looked for after it;
# cortex/docs/quality-script.md owns that rule and the level text contract.
# Words are counted as `wc -w` counts them, which is the count of the appended
# text when the two placeholder paths hold no blank.
# Each check is then run on copies of the texts broken in one way, to show it
# rejects what it guards and names the reason.
#
# Needs bash, jq and the standard POSIX tools. Reads no network.
# Prints one "ok" or "not ok" line per case and exits non-zero on any failure.

# shellcheck disable=SC2016 # The single-quoted texts and sed programs hold literal backticks, braces and $ anchors.
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
QUALITY=$ROOT/cortex/quality
RECORD=$ROOT/cortex/provenance/pstack.json
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# shellcheck source=bin/fm-brief-heading-lib.sh
. "$ROOT/bin/fm-brief-heading-lib.sh"

LEVELS='low standard high'

word_limit() { # <level>
  case $1 in
    low) echo 45 ;;
    standard) echo 125 ;;
    high) echo 255 ;;
  esac
}

# The required items: <file> :: <item> :: <phrase the text must hold on one line>.
ITEMS=$(cat <<'EOF'
low.md :: the one file to read when risk is higher :: follow `{QUALITY}/high.md`
low.md :: where evidence goes :: evidence goes in `{TASK_DATA}/evidence.md`
low.md :: the evidence check script :: `{QUALITY_SCRIPT} check` verifies it
standard.md :: verify the real thing :: Run the changed behavior itself, not a proxy
standard.md :: where evidence goes :: record it in `{TASK_DATA}/evidence.md`
standard.md :: the evidence line format :: `verification | pass | <commit it ran on> | <command>`
standard.md :: an unrun check is not a pass :: an unrun check is `unproven`
standard.md :: failing case first for a bug fix :: A bug fix adds `regression`: the check that failed for the reported reason before the fix
standard.md :: no forced test where none is practical :: or why none is practical and the closest runnable check
standard.md :: the benchmark pointer :: Speed or size claims follow `{QUALITY}/benchmark.md`
standard.md :: the required evidence :: Evidence items: verification
standard.md :: the evidence check before done :: Before `done`, run `{QUALITY_SCRIPT} check {TASK_DATA}/evidence.md --level standard --base <base>` and report what still fails
standard.md :: the diff floor :: if `{QUALITY_SCRIPT} floor --diff <base>...HEAD` prints `level=high`, the rule below applies
high.md :: the required evidence :: Evidence items: blast-radius, safety-fact, verification, twice-run, rollback
high.md :: blast radius before editing :: `blast-radius`: before editing, list what this can break beyond what a search shows
high.md :: the blast radius reference :: Method: `{QUALITY}/blast-radius.md`
high.md :: the safety fact :: `safety-fact`: name the one fact that makes this change safe
high.md :: proof by a run :: prove it by running real code that fails loudly if you are wrong
high.md :: two shapes for a shared surface :: For an interface, schema or type others use, sketch two shapes
high.md :: how to pick the shape :: each piece of state has one owner and callers need to know least
high.md :: existing callers :: existing callers keep working unless the task says otherwise
high.md :: verify the real thing :: `verification`: run the changed behavior itself, not a proxy
high.md :: failing case first for a bug fix :: A bug fix adds `regression`: the check that failed for the reported reason before the fix
high.md :: no forced test where none is practical :: or why none is practical and the closest runnable check
high.md :: run twice and stop halfway :: `twice-run`: run it twice, stop it halfway and rerun
high.md :: racing writers :: race it against another writer
high.md :: the way back :: `rollback`: show it can be turned off or undone
high.md :: the benchmark pointer :: Speed or size claims follow `{QUALITY}/benchmark.md`
high.md :: where evidence goes :: Record each in `{TASK_DATA}/evidence.md`
high.md :: the evidence line format :: `<item> | pass | <commit it ran on> | <command>`
high.md :: an item that does not apply :: `<item> | n/a: <reason>` if it truly does not apply
high.md :: reasoning is not a pass :: `pass` means you ran it; reasoning alone is `unproven`
high.md :: the evidence check before done :: Before `done`, run `{QUALITY_SCRIPT} check {TASK_DATA}/evidence.md --level high --base <base>`
high.md :: stale evidence is rerun :: rerun what it calls stale, and report what still fails
blast-radius.md :: beyond what a search shows :: The job is the breakage a search will not show
blast-radius.md :: the safety fact :: Find the safety fact.
blast-radius.md :: where a search stops :: Look where a search stops.
blast-radius.md :: every path that can create the fault :: list every code path that can create it and check each one
blast-radius.md :: confirmed risks apart from potential ones :: risks a run confirmed, risks you checked and cleared, and risks you could not check
blast-radius.md :: proof by a run :: calls the real code, on the library version the product ships, and fails loudly if you are wrong
blast-radius.md :: how far the proof got :: Say how far the proof got
benchmark.md :: no claim without a measurement :: say "not measured"
benchmark.md :: the baseline :: Treat the baseline as a side
benchmark.md :: the bottleneck :: Name the bottleneck from a profile or counters
benchmark.md :: comparable sides :: Was each side run the way production runs it?
benchmark.md :: results past a limit :: Does it break a limit?
benchmark.md :: errors :: Count failures and check that outputs are correct
benchmark.md :: repeats and variance :: Run each side at least 5 times, alternating, and report the median and the range
benchmark.md :: end-to-end impact :: Measure the path a user waits on
benchmark.md :: the work happened :: Confirm it inside the timed region
benchmark.md :: resource cost and regressions :: Compare memory, CPU and I/O on both sides, and rerun the neighbouring paths
benchmark.md :: verdict first :: Report the verdict first
EOF
)

# header_block <file>: print the leading HTML comment block, which starts on line 1 with "<!--" and
# ends at the first line that ends with "-->". Prints nothing when line 1 does not start one.
header_block() {
  awk 'NR == 1 && !/^<!--/ { exit } { print } /-->$/ { exit }' "$1"
}

# level_text <file>: print the text after the leading comment block and the blank lines right after it.
level_text() {
  awk '
    NR == 1 && /^<!--/ { state = 1 }
    state == 1 { if ($0 ~ /-->$/) state = 2; next }
    state == 2 { if ($0 ~ /^[ \t]*$/) next; state = 0 }
    { print }
  ' "$1"
}

# quality_paths <file>: print each path the text names under {QUALITY}/, without that placeholder.
quality_paths() {
  level_text "$1" | grep -o -E -e '[{]QUALITY[}]/[^[:space:]`]*' | sed -e 's|^{QUALITY}/||' -e 's/[.,;:]*$//' | sort -u
}

check_contract() { # <quality-dir>
  local level file text first rest section unknown count bad=0
  for level in $LEVELS; do
    file=$1/$level.md
    [ -f "$file" ] || { printf '%s.md is missing\n' "$level"; bad=1; continue; }
    text=$(level_text "$file")
    first=$(printf '%s\n' "$text" | sed -n '1p')
    [ "$first" = "# Quality: $level" ] ||
      { printf '%s.md does not start with the line "# Quality: %s"\n' "$level" "$level"; bad=1; continue; }
    rest=$(printf '%s\n' "$text" | sed '1d')
    section=$(printf '%s\n' "$text" | fm_brief_heading_body - "# Quality: $level")
    [ "$section" = "$rest" ] || { printf '%s.md holds a second top-level heading\n' "$level"; bad=1; }
    unknown=$(printf '%s\n' "$text" | grep -o -E -e '[{][A-Z][A-Z_]*[}]' |
      grep -v -x -F -e '{QUALITY}' -e '{QUALITY_SCRIPT}' -e '{TASK_DATA}' | sort -u | tr '\n' ' ')
    [ -z "$unknown" ] || { printf '%s.md holds the unknown placeholder %s\n' "$level" "$unknown"; bad=1; }
    count=$(printf '%s\n' "$text" | grep -c -E -e '^[[:space:]]*([-*+][[:space:]]+)?Evidence items:')
    [ "$count" -le 1 ] || { printf '%s.md has %s "Evidence items:" lines, more than one\n' "$level" "$count"; bad=1; }
  done
  return "$bad"
}

check_words() { # <quality-dir>
  local level words limit bad=0
  for level in $LEVELS; do
    words=$(level_text "$1/$level.md" | wc -w | tr -d ' ')
    limit=$(word_limit "$level")
    [ "$words" -gt 0 ] || { printf '%s.md has no text\n' "$level"; bad=1; }
    [ "$words" -le "$limit" ] ||
      { printf '%s.md has %s words, over its limit of %s\n' "$level" "$words" "$limit"; bad=1; }
  done
  return "$bad"
}

check_items() { # <quality-dir>
  local line file rest item phrase bad=0
  while IFS= read -r line; do
    file=${line%% :: *}
    rest=${line#* :: }
    item=${rest%% :: *}
    phrase=${rest#* :: }
    [ -f "$1/$file" ] || { printf '%s is missing\n' "$file"; bad=1; continue; }
    level_text "$1/$file" | grep -F -q -e "$phrase" ||
      { printf '%s lacks the item "%s": %s\n' "$file" "$item" "$phrase"; bad=1; }
  done <<EOF
$ITEMS
EOF
  return "$bad"
}

check_files() { # <quality-dir>
  local level path names count bad=0
  for level in $LEVELS; do
    while IFS= read -r path; do
      case $path in
        '') ;;
        */* | ..*)
          printf '%s.md names {QUALITY}/%s, which is not a file in the quality folder\n' "$level" "$path"
          bad=1 ;;
        *)
          [ -f "$1/$path" ] ||
            { printf '%s.md names {QUALITY}/%s, which does not exist\n' "$level" "$path"; bad=1; } ;;
      esac
    done <<EOF
$(quality_paths "$1/$level.md")
EOF
  done
  names=$(quality_paths "$1/low.md" | grep -E -e '\.md$' | tr '\n' ' ')
  [ "$names" = 'high.md ' ] ||
    { printf 'low.md must name one file to read, high.md, and names: %s\n' "$names"; bad=1; }
  count=$(quality_paths "$1/high.md" | grep -E -e '\.md$' | grep -c -v -x -F -e 'high.md')
  [ "$count" -le 2 ] || { printf 'high.md names %s reference files, more than two\n' "$count"; bad=1; }
  return "$bad"
}

check_script() { # <quality-dir>
  local level bad=0
  for level in $LEVELS; do
    level_text "$1/$level.md" | grep -q -F -e '{QUALITY_SCRIPT}' ||
      { printf '%s.md does not name the quality script as {QUALITY_SCRIPT}\n' "$level"; bad=1; }
  done
  return "$bad"
}

check_raise() { # <quality-dir>
  local level rule first='' count bad=0
  for level in $LEVELS; do
    count=$(level_text "$1/$level.md" | grep -c -F -e 'quality raised')
    [ "$count" -eq 1 ] || { printf '%s.md has %s raise rule lines, not one\n' "$level" "$count"; bad=1; continue; }
    rule=$(level_text "$1/$level.md" | grep -F -e 'quality raised')
    case $rule in
      *'follow `{QUALITY}/high.md`'*) ;;
      *) printf '%s.md: the raise rule does not send the worker to {QUALITY}/high.md\n' "$level"; bad=1 ;;
    esac
    if [ "$level" = low ]; then
      first=$rule
    elif [ "$rule" != "$first" ]; then
      printf '%s.md: the raise rule differs from the one in low.md\n' "$level"
      bad=1
    fi
  done
  return "$bad"
}

check_headers() { # <quality-dir>
  local notice copyright locals local_file upstream block bad=0
  notice=$(jq -r '.license.notice' "$RECORD") || return 1
  copyright=$(jq -r '.license.copyright' "$RECORD") || return 1
  locals=$(jq -r '[.files[].local[] | select(startswith("cortex/quality/"))] | unique | .[]' "$RECORD") || return 1
  [ -n "$locals" ] || { printf 'the provenance record lists no adapted file under cortex/quality/\n'; return 1; }
  [ -f "$ROOT/$notice" ] || { printf 'the notice file %s is missing\n' "$notice"; bad=1; }
  while IFS= read -r local_file; do
    [ -f "$1/${local_file##*/}" ] || { printf '%s is missing\n' "$local_file"; bad=1; continue; }
    block=$(header_block "$1/${local_file##*/}")
    case $block in
      '<!--'*'-->') ;;
      *) printf '%s has no leading comment header\n' "$local_file"; bad=1; continue ;;
    esac
    while IFS= read -r upstream; do
      case $block in
        *"$upstream"*) ;;
        *) printf '%s: the header does not name %s\n' "$local_file" "$upstream"; bad=1 ;;
      esac
    done <<EOF
$(jq -r --arg l "$local_file" '.files[] | select(.local | index($l)) | .path' "$RECORD")
EOF
    printf '%s\n' "$block" | grep -q -E -e '(^|[^0-9a-f])[0-9a-f]{40}([^0-9a-f]|$)' ||
      { printf '%s: the header names no full commit id\n' "$local_file"; bad=1; }
    case $block in
      *"$copyright"*) ;;
      *) printf '%s: the header lacks the copyright line %s\n' "$local_file" "$copyright"; bad=1 ;;
    esac
    case $block in
      *"$notice"*) ;;
      *) printf '%s: the header does not name the license notice %s\n' "$local_file" "$notice"; bad=1 ;;
    esac
  done <<EOF
$locals
EOF
  return "$bad"
}

failures=0

report() { # <0|1> <case name>
  if [ "$1" -eq 0 ]; then
    printf 'ok - %s\n' "$2"
  else
    printf 'not ok - %s\n' "$2"
    failures=$((failures + 1))
  fi
}

# sub <file> <sed program>: change one text of the copy in $TMP/quality.
sub() {
  sed -e "$2" "$TMP/quality/$1" > "$TMP/changed" && cat "$TMP/changed" > "$TMP/quality/$1"
}

# append <file> <line>: add one line to the end of one text of the copy.
append() {
  printf '%s\n' "$2" >> "$TMP/quality/$1"
}

# changed_copy <change> <file> <argument>: make a fresh copy of the texts and apply one change to it.
changed_copy() {
  rm -rf "$TMP/quality"
  cp -R "$QUALITY" "$TMP/quality" && "$@"
}

# accepts <check> <case name> [<change> <file> <argument>]: the texts, or a copy with one change, pass the check.
accepts() {
  local check=$1 name=$2 target=$QUALITY out
  shift 2
  if [ "$#" -gt 0 ]; then
    changed_copy "$@" || { report 1 "$name (the change failed)"; return; }
    target=$TMP/quality
  fi
  if out=$("$check" "$target" 2>&1); then
    report 0 "$name"
  else
    report 1 "$name"
    printf '%s\n' "$out" | sed 's/^/#   /'
  fi
}

# rejects <check> <expected message part> <case name> <change> <file> <argument>: a copy with that
# change fails the check with that message.
rejects() {
  local check=$1 expected=$2 name=$3 out
  shift 3
  changed_copy "$@" || { report 1 "$name (the change failed)"; return; }
  if out=$("$check" "$TMP/quality" 2>&1); then
    report 1 "$name (accepted)"
    return
  fi
  case $out in
    *"$expected"*) report 0 "$name" ;;
    *) report 1 "$name (wrong reason)"; printf '%s\n' "$out" | sed 's/^/#   /' ;;
  esac
}

accepts check_contract "each level text is one section the quality script can append"
accepts check_words "each level text is within its word limit"
accepts check_items "each text carries its required items"
accepts check_files "each level text names only quality files that exist"
accepts check_script "each level text names the quality script by its placeholder"
accepts check_raise "the same raise rule is in all three level texts"
accepts check_headers "every adapted file carries its header"

accepts check_words "words in the header are not counted" \
  sub standard.md '1s/ -->$/ and a few more words that no worker is sent -->/'
accepts check_contract "a blank line after the header is not part of the level text" sub high.md '1G'

rejects check_contract 'low.md does not start with the line' "a level text without its own heading first is rejected" \
  sub low.md '1s/low/lowest/'
rejects check_contract 'high.md does not start with the line' "a header that never closes leaves no level text" \
  sub high.md '1s/ -->$//'
rejects check_contract 'second top-level heading' "a second top-level heading is rejected" append standard.md '# Notes'
rejects check_contract 'unknown placeholder {ROOT}' "an unknown placeholder is rejected" \
  sub low.md 's|{QUALITY}/high.md|{ROOT}/quality/high.md|'
rejects check_contract 'more than one' "a second evidence items line is rejected" \
  append high.md 'Evidence items: rollback'
rejects check_words 'low.md has 46 words, over its limit of 45' "a low text over 45 words is rejected" \
  sub low.md '$s/$/ extra/'
rejects check_words 'standard.md has 126 words, over its limit of 125' "a standard text over 125 words is rejected" \
  sub standard.md '$s/$/ extra/'
rejects check_words 'high.md has 256 words, over its limit of 255' "a high text over 255 words is rejected" \
  sub high.md '$s/$/ extra/'
rejects check_items 'standard.md lacks the item "the benchmark pointer"' "a standard text without the benchmark pointer is rejected" \
  sub standard.md 's|{QUALITY}/benchmark.md|the benchmark file|'
rejects check_items 'high.md lacks the item "racing writers"' "a high text without a required item is rejected" \
  sub high.md 's/, race it against another writer//'
rejects check_items 'benchmark.md lacks the item "repeats and variance"' "a reference file without a required item is rejected" \
  sub benchmark.md 's/at least 5 times/a few times/'
rejects check_files 'high.md names {QUALITY}/radius.md, which does not exist' "a named file that does not exist is rejected" \
  sub high.md 's|{QUALITY}/blast-radius.md|{QUALITY}/radius.md|'
rejects check_files 'low.md names {QUALITY}/../bin/cortex-quality.sh, which is not a file in the quality folder' \
  "a path that leaves the quality folder is rejected" sub low.md 's|{QUALITY_SCRIPT}|{QUALITY}/../bin/cortex-quality.sh|'
rejects check_script 'low.md does not name the quality script as {QUALITY_SCRIPT}' \
  "a level text that names the script by a path is rejected" sub low.md 's|{QUALITY_SCRIPT}|cortex/bin/cortex-quality.sh|'
rejects check_files 'low.md must name one file to read' "a second file to read in the low text is rejected" \
  append low.md 'See `{QUALITY}/benchmark.md`.'
rejects check_files 'high.md names 3 reference files, more than two' "a third reference file in the high text is rejected" \
  append high.md 'See `{QUALITY}/standard.md`.'
rejects check_raise 'standard.md: the raise rule differs' "a raise rule that differs between levels is rejected" \
  sub standard.md '/quality raised/s/caches, //'
rejects check_raise 'high.md has 0 raise rule lines' "a level text without the raise rule is rejected" \
  sub high.md '/quality raised/d'
rejects check_raise 'does not send the worker to {QUALITY}/high.md' "a raise rule that names no high text is rejected" \
  sub low.md '/quality raised/s|follow `{QUALITY}/high.md`|raise the level|'
rejects check_headers 'cortex/quality/high.md has no leading comment header' "an adapted file without a header is rejected" \
  sub high.md '1d'
rejects check_headers 'cortex/quality/standard.md: the header does not name skills/tdd/SKILL.md' \
  "a header that omits an upstream file is rejected" sub standard.md '1s|skills/tdd/SKILL.md|the tdd skill|'
rejects check_headers 'cortex/quality/benchmark.md: the header names no full commit id' \
  "a header with an abbreviated commit is rejected" \
  sub benchmark.md '1s/aa9d1dfec8a1e0a24e6cd71fb4f85d8ce66e75cb/aa9d1dfec8a1/'
rejects check_headers 'cortex/quality/blast-radius.md: the header lacks the copyright line' \
  "a header without the copyright line is rejected" sub blast-radius.md '1s/Copyright (c) 2026 //'
rejects check_headers 'cortex/quality/blast-radius.md: the header does not name the license notice' \
  "a header without the license notice is rejected" sub blast-radius.md '1s/THIRD_PARTY_NOTICES.md/the notices/'

[ "$failures" -eq 0 ]
