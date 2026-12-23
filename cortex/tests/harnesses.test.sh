#!/usr/bin/env bash
# cortex/tests/harnesses.test.sh - cortex/docs/harnesses.md labels every part Cortex holds for each harness, and claims no live run that is not listed.
#
# Run from the repository root: bash cortex/tests/harnesses.test.sh
# Offline. It reads the page and runs none of the parts.
#
# The page holds labelled tables: a table with the columns Claude Code, Pi
# and Codex CLI, whose first column names the row, and whose Evidence column
# says where the claim comes from. The checks:
#   - shape: every labelled table has all three harness columns and an
#     Evidence column, every row has as many cells as its header, and a row's
#     name is lowercase letters, digits and dashes, used once on the page;
#   - labels: each harness cell is exactly one of the five labels, followed
#     by at most one of the three words, as `<label>` or `<label>, <word>`;
#   - parts: the Parts column links every file under cortex/bin/,
#     cortex/hooks/, cortex/quality/ and cortex/integration-points/, and
#     every workflow and skill on PARITY_OUTSIDE (cortex/tests/parity-lib.sh),
#     the one list of the files Cortex adds outside cortex/, so a part cannot
#     be added without a row;
#   - evidence: a row with an `automated test` or `simulated test` cell
#     links, in its Evidence column, a test file that exists;
#   - live runs: the page has one table of live runs, each with a harness, a
#     version, a date and the rows it showed, and a `live test` cell is
#     accepted only when a run names its harness and its row.
# Each check then runs on a page or a tree broken in one way, to show that it
# rejects what it guards. The page's links are not checked here: upstream's
# documentation check does that for every classified page, and
# cortex/tests/documentation-inventory.test.sh runs it.
# Prints one line per case and exits non-zero when any case fails.

# shellcheck disable=SC2016 # The sed programs and fixture lines hold literal backticks.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
# shellcheck source=cortex/tests/parity-lib.sh
. "$ROOT/cortex/tests/parity-lib.sh"
PAGE=$ROOT/cortex/docs/harnesses.md

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cortex-harnesses-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

LABELS='automated test|simulated test|static inspection|live test|untested assumption'
WORDS='enforced|advisory|absent'
HARNESSES='Claude Code|Pi|Codex CLI'

FAILURES=0
pass() { printf 'ok - %s\n' "$1"; }
fail() { printf 'not ok - %s: %s\n' "$1" "$2"; FAILURES=$((FAILURES + 1)); }

# --- reading the page ---------------------------------------------------------

# parse <page>: one record per line, fields separated by `|`, which no table
# cell can hold:
#   row|<line>|<name>|<Claude Code cell>|<Pi cell>|<Codex CLI cell>|<Evidence cell>|<Parts cell>
#   live|<line>|<harness>|<version>|<date>|<rows>
#   livetable|<line>
#   error|<line>|<what is wrong with the table>
parse() {
  awk '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function header(n,    i, h) {
      c1 = c2 = c3 = ev = parts = lh = lv = ld = lr = 0
      for (i = 2; i < n; i++) {
        h = trim(cell[i])
        if (h == "Claude Code") c1 = i
        else if (h == "Pi") c2 = i
        else if (h == "Codex CLI") c3 = i
        else if (h == "Evidence") ev = i
        else if (h == "Parts") parts = i
        else if (h == "Harness") lh = i
        else if (h == "Version") lv = i
        else if (h == "Date") ld = i
        else if (h == "Rows") lr = i
      }
      kind = ""
      width = n
      if (c1 || c2 || c3) {
        kind = "labelled"
        if (!c1) print "error|" NR "|a labelled table has no Claude Code column"
        if (!c2) print "error|" NR "|a labelled table has no Pi column"
        if (!c3) print "error|" NR "|a labelled table has no Codex CLI column"
        if (!ev) print "error|" NR "|a labelled table has no Evidence column"
      } else if (lh && lv && ld && lr) {
        kind = "live"
        print "livetable|" NR
      }
    }
    /^\|/ {
      n = split($0, cell, "|")
      if (state == 0) { header(n); state = 1; next }
      if (state == 1) { state = 2; next }
      if (kind != "" && n != width) {
        print "error|" NR "|a row has " (n - 2) " cells and its header " (width - 2)
        next
      }
      if (kind == "labelled") {
        name = trim(cell[2])
        gsub(/`/, "", name)
        print "row|" NR "|" name "|" (c1 ? trim(cell[c1]) : "") "|" (c2 ? trim(cell[c2]) : "") "|" \
          (c3 ? trim(cell[c3]) : "") "|" (ev ? trim(cell[ev]) : "") "|" (parts ? trim(cell[parts]) : "")
      } else if (kind == "live") {
        print "live|" NR "|" trim(cell[lh]) "|" trim(cell[lv]) "|" trim(cell[ld]) "|" trim(cell[lr])
      }
      next
    }
    { state = 0 }
  ' "$1"
}

# link_targets: the targets of the markdown links on standard input, as paths
# from the repository root. The page lives in cortex/docs/, so `../x` is
# cortex/x and `../../x` is x. A link to a heading alone is dropped.
link_targets() {
  grep -o -E '\]\([^)]+\)' | sed -e 's/^](//' -e 's/)$//' -e 's/#.*$//' | while IFS= read -r target; do
    case $target in
      '' | *://*) ;;
      ../../*) printf '%s\n' "${target#../../}" ;;
      ../*) printf 'cortex/%s\n' "${target#../}" ;;
      *) printf 'cortex/docs/%s\n' "$target" ;;
    esac
  done
}

# --- the checks: each prints what is wrong, one line per problem ---------------

# check_shape <page>
check_shape() {
  parse "$1" | awk -F'|' '
    $1 == "error" { printf "line %s: %s\n", $2, $3 }
    $1 == "row" {
      rows++
      if ($3 !~ /^[a-z0-9][a-z0-9-]*$/) printf "line %s: \"%s\" is not a row name\n", $2, $3
      else if ($3 in seen) printf "line %s: the row name %s is used twice\n", $2, $3
      seen[$3] = 1
    }
    END { if (!rows) print "the page has no labelled table" }'
}

# check_labels <page>
check_labels() {
  parse "$1" | awk -F'|' -v labels="$LABELS" -v words="$WORDS" '
    BEGIN { cell_re = "^(" labels ")(, (" words "))?$"; h[4] = "Claude Code"; h[5] = "Pi"; h[6] = "Codex CLI" }
    $1 == "row" {
      for (i = 4; i <= 6; i++)
        if ($i !~ cell_re) printf "row %s, %s: \"%s\" is not one label with at most one of the words\n", $3, h[i], $i
    }'
}

# required_parts <root> <outside-list>: every part that must have a row, as
# a path from the root.
required_parts() {
  local root=$1 outside=$2 part
  for part in "$root"/cortex/bin/* "$root"/cortex/hooks/* "$root"/cortex/quality/* \
    "$root"/cortex/integration-points/*; do
    [ -f "$part" ] || continue
    printf '%s\n' "${part#"$root"/}"
  done
  while IFS= read -r part; do
    case $part in
      .github/workflows/* | .agents/skills/*) ;;
      *) continue ;;
    esac
    [ -f "$root/$part" ] && printf '%s\n' "$part"
  done <<EOF
$outside
EOF
}

# check_parts <page> [<root> [<outside-list>]]
check_parts() {
  local page=$1 root=${2:-$ROOT} outside=${3-$PARITY_OUTSIDE} linked part
  linked=$(parse "$page" | awk -F'|' '$1 == "row" { print $8 }' | link_targets | sort -u)
  [ -n "$(required_parts "$root" "$outside")" ] || { printf 'no part of Cortex was found under %s\n' "$root"; return; }
  while IFS= read -r part; do
    printf '%s\n' "$linked" | grep -q -x -F -e "$part" || printf '%s has no row\n' "$part"
  done <<EOF
$(required_parts "$root" "$outside")
EOF
}

# check_evidence <page> [<root>]
check_evidence() {
  local page=$1 root=${2:-$ROOT} name cells evidence found target
  while IFS='|' read -r name cells evidence; do
    [ -n "$name" ] || continue
    found=0
    while IFS= read -r target; do
      case $target in
        *.test.sh) [ -f "$root/$target" ] && found=1 ;;
      esac
    done <<EOF
$(printf '%s\n' "$evidence" | link_targets)
EOF
    [ "$found" -eq 1 ] || printf 'row %s is labelled %s and its Evidence column names no test that exists\n' "$name" "$cells"
  done <<EOF
$(parse "$page" | awk -F'|' '
    $1 == "row" {
      tested = ""
      for (i = 4; i <= 6; i++) if ($i ~ /^(automated|simulated) test/) tested = $i
      if (tested != "") { sub(/,.*/, "", tested); print $3 "|" tested "|" $7 }
    }')
EOF
}

# check_live <page>
check_live() {
  parse "$1" | awk -F'|' -v harnesses="$HARNESSES" '
    BEGIN { h[4] = "Claude Code"; h[5] = "Pi"; h[6] = "Codex CLI" }
    $1 == "row" { known[$3] = 1; for (i = 4; i <= 6; i++) if ($i ~ /^live test/) { nwant++; want_row[nwant] = $3; want_h[nwant] = h[i] } }
    $1 == "livetable" { tables++ }
    $1 == "live" { nlive++; lline[nlive] = $2; lh[nlive] = $3; lv[nlive] = $4; ld[nlive] = $5; lr[nlive] = $6 }
    END {
      if (tables != 1) printf "the page has %d tables of live runs, and must have one\n", tables
      for (k = 1; k <= nlive; k++) {
        if (lh[k] !~ ("^(" harnesses ")$")) printf "line %s: \"%s\" is not a harness this page has a column for\n", lline[k], lh[k]
        if (lv[k] == "") printf "line %s: a live run has no version\n", lline[k]
        d = ld[k]
        if (d !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ || substr(d, 6, 2) + 0 < 1 || substr(d, 6, 2) + 0 > 12 \
          || substr(d, 9, 2) + 0 < 1 || substr(d, 9, 2) + 0 > 31)
          printf "line %s: \"%s\" is not a date as YYYY-MM-DD\n", lline[k], d
        m = split(lr[k], word, /[ ,]+/)
        named = 0
        for (j = 1; j <= m; j++) {
          w = word[j]
          gsub(/`/, "", w)
          if (w == "") continue
          named++
          if (!(w in known)) printf "line %s: a live run names the row %s, which the page does not have\n", lline[k], w
          covers[lh[k] SUBSEP w] = 1
        }
        if (!named) printf "line %s: a live run names no row\n", lline[k]
      }
      for (k = 1; k <= nwant; k++)
        if (!((want_h[k] SUBSEP want_row[k]) in covers))
          printf "row %s, %s: labelled live test, and no live run of %s names that row\n", want_row[k], want_h[k], want_h[k]
    }'
}

# --- running a check on the page and on broken copies ------------------------

# expect_clean <case> <check> [args...]
expect_clean() {
  local name=$1 out
  shift
  out=$("$@")
  if [ -z "$out" ]; then pass "$name"; else fail "$name" "$(printf '%s' "$out" | tr '\n' ';')"; fi
}

# rejects <case> <expected text> <check> [args...]: the check reports that.
rejects() {
  local name=$1 expected=$2 out
  shift 2
  out=$("$@")
  case "$out" in
    *"$expected"*) pass "$name" ;;
    '') fail "$name" "accepted" ;;
    *) fail "$name" "wrong reason: $(printf '%s' "$out" | tr '\n' ';')" ;;
  esac
}

COPIES=0
# edited <sed program>...: a copy of the page with those changes; sets COPY.
edited() {
  local program
  local -a args=()
  for program in "$@"; do args+=(-e "$program"); done
  COPIES=$((COPIES + 1))
  COPY=$TMP_ROOT/page-$COPIES.md
  sed "${args[@]}" "$PAGE" > "$COPY"
  if cmp -s "$PAGE" "$COPY"; then fail "fixture $COPIES" "the edit changed nothing: $*"; fi
}

# with_live_run <page> <line>: a copy of that page whose list of live runs
# gains the line; sets COPY.
with_live_run() {
  COPIES=$((COPIES + 1))
  COPY=$TMP_ROOT/page-$COPIES.md
  awk -v line="$2" '
    { print }
    /^\| Harness \| Version \| Date \| Rows \|$/ { if ((getline next_line) > 0) print next_line; print line; added = 1 }
    END { if (!added) exit 3 }' "$1" > "$COPY" || fail "fixture $COPIES" "the page has no list of live runs to add to"
}

# --- the page as it is ------------------------------------------------------------

[ -f "$PAGE" ] || { fail "the page exists" "cortex/docs/harnesses.md is missing"; printf '1 case(s) failed\n'; exit 1; }

expect_clean "every labelled table has the three harness columns, an Evidence column and one name per row" check_shape "$PAGE"
expect_clean "every harness cell holds one label and at most one of the three words" check_labels "$PAGE"
expect_clean "every script, hook, quality file, integration point, workflow and skill Cortex holds has a row" check_parts "$PAGE"
expect_clean "every row labelled as tested names a test that exists" check_evidence "$PAGE"
expect_clean "every cell labelled live test has a live run that names its harness and its row" check_live "$PAGE"

# --- parts: a part cannot exist without a row ------------------------------------

edited '/^| `doctor` /d'
rejects "a script whose row is removed is rejected" "cortex/bin/cortex-doctor.sh has no row" check_parts "$COPY"
edited 's| \[`bin/cortex-provenance-lib.sh`\]([^)]*)||'
rejects "a sourced library left out of its row is rejected" "cortex/bin/cortex-provenance-lib.sh has no row" check_parts "$COPY"
edited 's|\[`integration-points/IP5`\]([^)]*)|its integration point|'
rejects "an integration point named without its link is rejected" "cortex/integration-points/IP5 has no row" check_parts "$COPY"
edited 's|, \[`cortex-sync-pstack.yml`\]([^)]*)||'
rejects "a workflow left out is rejected" ".github/workflows/cortex-sync-pstack.yml has no row" check_parts "$COPY"

# A tree that holds one new part of each kind beside nothing else: the page
# as it is has no row for any of them.
NEW=$TMP_ROOT/new-parts
mkdir -p "$NEW/cortex/bin" "$NEW/cortex/hooks" "$NEW/cortex/quality" "$NEW/cortex/integration-points" \
  "$NEW/.github/workflows" "$NEW/.agents/skills/newskill" "$NEW/cortex/docs"
: > "$NEW/cortex/bin/cortex-new.sh"
: > "$NEW/cortex/bin/cortex-new-lib.sh"
: > "$NEW/cortex/hooks/post-merge"
: > "$NEW/cortex/quality/extra.md"
: > "$NEW/cortex/integration-points/IP9"
: > "$NEW/.github/workflows/cortex-new.yml"
: > "$NEW/.agents/skills/newskill/SKILL.md"
: > "$NEW/.github/NOTES.md"
NEW_OUTSIDE='.agents/skills/newskill/SKILL.md
.github/NOTES.md
.github/workflows/cortex-new.yml'
rejects "a new script without a row is rejected" "cortex/bin/cortex-new.sh has no row" check_parts "$PAGE" "$NEW" "$NEW_OUTSIDE"
rejects "a new sourced library without a row is rejected" "cortex/bin/cortex-new-lib.sh has no row" check_parts "$PAGE" "$NEW" "$NEW_OUTSIDE"
rejects "a new hook without a row is rejected" "cortex/hooks/post-merge has no row" check_parts "$PAGE" "$NEW" "$NEW_OUTSIDE"
rejects "a new quality file without a row is rejected" "cortex/quality/extra.md has no row" check_parts "$PAGE" "$NEW" "$NEW_OUTSIDE"
rejects "a new integration point without a row is rejected" "cortex/integration-points/IP9 has no row" check_parts "$PAGE" "$NEW" "$NEW_OUTSIDE"
rejects "a new workflow without a row is rejected" ".github/workflows/cortex-new.yml has no row" check_parts "$PAGE" "$NEW" "$NEW_OUTSIDE"
rejects "a new skill without a row is rejected" ".agents/skills/newskill/SKILL.md has no row" check_parts "$PAGE" "$NEW" "$NEW_OUTSIDE"
case "$(check_parts "$PAGE" "$NEW" "$NEW_OUTSIDE")" in
  *NOTES.md*) fail "a new prose file outside cortex/ needs no row" "it was asked for" ;;
  *) pass "a new prose file outside cortex/ needs no row" ;;
esac

# A page that gives each of those a row is accepted for that tree.
FIXTURE_PAGE=$TMP_ROOT/fixture-page.md
cat > "$FIXTURE_PAGE" <<'EOF'
| Row | Parts | Claude Code | Pi | Codex CLI | Evidence |
| --- | --- | --- | --- | --- | --- |
| `scripts` | [a](../bin/cortex-new.sh), [b](../bin/cortex-new-lib.sh), [c](../hooks/post-merge) | automated test | automated test | automated test | [t](../tests/new.test.sh) |
| `rest` | [d](../quality/extra.md), [e](../integration-points/IP9), [f](../../.github/workflows/cortex-new.yml), [g](../../.agents/skills/newskill/SKILL.md) | static inspection | static inspection, absent | untested assumption, advisory | the code |

| Harness | Version | Date | Rows |
| --- | --- | --- | --- |
EOF
mkdir -p "$NEW/cortex/tests"
: > "$NEW/cortex/tests/new.test.sh"
expect_clean "a page that links every part of a tree is accepted for it" check_parts "$FIXTURE_PAGE" "$NEW" "$NEW_OUTSIDE"
rejects "a tree with no part of Cortex is not taken for a complete page" "no part of Cortex was found" \
  check_parts "$FIXTURE_PAGE" "$TMP_ROOT/nowhere" ''

# --- labels: one of the five, and at most one of the three words ------------------

expect_clean "the fixture page's cells are accepted" check_labels "$FIXTURE_PAGE"
edited '/^| `doctor` /s/automated test/verified/'
rejects "a label outside the five is rejected" 'row doctor, Claude Code: "verified"' check_labels "$COPY"
edited '/^| `status` /s/| automated test | automated test | automated test |/| automated test | works | automated test |/'
rejects "a label outside the five in the Pi column is rejected" 'row status, Pi: "works"' check_labels "$COPY"
edited '/^| `sync` /s/| automated test | automated test | automated test |/| automated test | automated test | not run |/'
rejects "a label outside the five in the Codex CLI column is rejected" 'row sync, Codex CLI: "not run"' check_labels "$COPY"
edited '/^| `error-pause` /s/simulated test, enforced/simulated test, static inspection/'
rejects "a cell with two labels is rejected" 'row error-pause, Claude Code: "simulated test, static inspection"' check_labels "$COPY"
edited '/^| `identity` /s/static inspection, advisory/static inspection, optional/'
rejects "a word outside the three is rejected" 'row identity, Claude Code: "static inspection, optional"' check_labels "$COPY"
edited '/^| `launcher` /s/simulated test, enforced/simulated test, enforced, advisory/'
rejects "a cell with two of the words is rejected" 'row launcher, Claude Code: "simulated test, enforced, advisory"' check_labels "$COPY"
edited '/^| `doctor` /s/| automated test | automated test | automated test |/| automated test |  | automated test |/'
rejects "an empty cell is rejected" 'row doctor, Pi: ""' check_labels "$COPY"
edited '/^| `status` /s/automated test/Automated test/'
rejects "a label in another letter case is rejected" 'row status, Claude Code: "Automated test"' check_labels "$COPY"
edited '/^| `stop-hooks` /s/static inspection, absent/static inspection (absent)/'
rejects "a cell of the second table is held to the same words" 'row stop-hooks, Pi: "static inspection (absent)"' check_labels "$COPY"
edited '/^| `sync` /s/automated test/automated test: see below/'
rejects "a label followed by other text is rejected" 'row sync, Claude Code: "automated test: see below"' check_labels "$COPY"

# --- shape ---------------------------------------------------------------------------

SHAPE_PAGE=$TMP_ROOT/shape-page.md
cat > "$SHAPE_PAGE" <<'EOF'
| Row | Parts | Claude Code | Codex CLI | Evidence |
| --- | --- | --- | --- | --- |
| `one` | a part | automated test | automated test | [t](../tests/new.test.sh) |
EOF
rejects "a labelled table without a Pi column is rejected" "a labelled table has no Pi column" check_shape "$SHAPE_PAGE"
cat > "$SHAPE_PAGE" <<'EOF'
| Row | Parts | Claude Code | Pi | Codex CLI |
| --- | --- | --- | --- | --- |
| `one` | a part | automated test | automated test | automated test |
EOF
rejects "a labelled table without an Evidence column is rejected" "a labelled table has no Evidence column" check_shape "$SHAPE_PAGE"
cat > "$SHAPE_PAGE" <<'EOF'
A page with prose and one table that labels nothing.

| Label | Meaning |
| --- | --- |
| `automated test` | a test |
EOF
rejects "a page with no labelled table is rejected" "the page has no labelled table" check_shape "$SHAPE_PAGE"
edited '/^| `doctor` /s/^| `doctor` /| `launcher` /'
rejects "a row name used twice is rejected" "the row name launcher is used twice" check_shape "$COPY"
edited '/^| `doctor` /s/^| `doctor` /| The doctor /'
rejects "a row without a name is rejected" '"The doctor" is not a row name' check_shape "$COPY"
edited '/^| `status` /s/| automated test | automated test | automated test |/| automated test | automated test |/'
rejects "a row with a cell missing is rejected" "a row has 6 cells and its header 7" check_shape "$COPY"
edited '/^| `status` /s/starts nothing/starts nothing | and more/'
rejects "a row with a cell too many is rejected" "a row has 8 cells and its header 7" check_shape "$COPY"

# --- evidence: a tested label names its test ---------------------------------------

edited '/^| `doctor` /s|\[`tests/doctor.test.sh`\](\.\./tests/doctor.test.sh)|its own cases|'
rejects "a row labelled automated test that names no test is rejected" \
  "row doctor is labelled automated test and its Evidence column names no test that exists" check_evidence "$COPY"
edited '/^| `launcher` /s|(\.\./tests/launcher.test.sh)|(../tests/gone.test.sh)|'
rejects "a row labelled simulated test that names a test which does not exist is rejected" \
  "row launcher is labelled simulated test and its Evidence column names no test that exists" check_evidence "$COPY"
edited '/^| `session-ownership` /s|\[`tests/launcher.test.sh`\](\.\./tests/launcher.test.sh), ||'
rejects "a tested row of the second table is held to it too" \
  "row session-ownership is labelled simulated test" check_evidence "$COPY"
edited '/^| `evidence-check` /s/| static inspection, advisory | static inspection, advisory | static inspection, advisory |/| static inspection, advisory | static inspection, advisory | simulated test, advisory |/'
rejects "a row that gains one tested cell must name a test" \
  "row evidence-check is labelled simulated test" check_evidence "$COPY"
expect_clean "a row labelled only as read or as assumed needs no test" check_evidence "$FIXTURE_PAGE" "$NEW"

# --- live runs: a live test cell needs a run of that harness that names its row -----

edited '/^| `launch-hook` /s/automated test, enforced/live test, enforced/'
LIVE_PAGE=$COPY
rejects "a cell labelled live test with no live run listed is rejected" \
  "row launch-hook, Claude Code: labelled live test, and no live run of Claude Code names that row" check_live "$LIVE_PAGE"
with_live_run "$LIVE_PAGE" '| Pi | 0.82.0 | 2027-01-02 | `launch-hook` |'
rejects "a live run of another harness does not cover the cell" \
  "row launch-hook, Claude Code: labelled live test" check_live "$COPY"
with_live_run "$LIVE_PAGE" '| Claude Code | 9.9.9 | 2027-01-02 | `launcher`, `doctor` |'
rejects "a live run that names other rows does not cover the cell" \
  "row launch-hook, Claude Code: labelled live test" check_live "$COPY"
with_live_run "$LIVE_PAGE" '| Claude Code | 9.9.9 | 2027-01-02 | `launcher`, `launch-hook` |'
expect_clean "a live run of that harness that names the row covers the cell" check_live "$COPY"
expect_clean "and the label live test is one of the five" check_labels "$COPY"
with_live_run "$LIVE_PAGE" '| Claude Code |  | 2027-01-02 | `launch-hook` |'
rejects "a live run without a version is rejected" "a live run has no version" check_live "$COPY"
with_live_run "$LIVE_PAGE" '| Claude Code | 9.9.9 | January 2027 | `launch-hook` |'
rejects "a live run without a date as YYYY-MM-DD is rejected" '"January 2027" is not a date as YYYY-MM-DD' check_live "$COPY"
with_live_run "$LIVE_PAGE" '| Claude Code | 9.9.9 | 2027-13-02 | `launch-hook` |'
rejects "a live run dated in a month that does not exist is rejected" '"2027-13-02" is not a date as YYYY-MM-DD' check_live "$COPY"
with_live_run "$LIVE_PAGE" '| claude | 9.9.9 | 2027-01-02 | `launch-hook` |'
rejects "a live run of a harness the page has no column for is rejected" '"claude" is not a harness this page has a column for' check_live "$COPY"
with_live_run "$LIVE_PAGE" '| Claude Code | 9.9.9 | 2027-01-02 | `launch-hook`, `no-such-row` |'
rejects "a live run that names a row the page does not have is rejected" \
  "a live run names the row no-such-row, which the page does not have" check_live "$COPY"
with_live_run "$LIVE_PAGE" '| Claude Code | 9.9.9 | 2027-01-02 |  |'
rejects "a live run that names no row is rejected" "a live run names no row" check_live "$COPY"
edited '/^| `error-pause` /s/static inspection, absent | static inspection, absent/static inspection, absent | live test, absent/'
with_live_run "$COPY" '| Pi | 0.82.0 | 2027-01-02 | `error-pause` |'
rejects "a live run of Pi does not cover a Codex CLI cell" \
  "row error-pause, Codex CLI: labelled live test, and no live run of Codex CLI names that row" check_live "$COPY"
edited '/^| Harness | Version | Date | Rows |$/,/^| --- | --- | --- | --- |$/d'
rejects "a page without its list of live runs is rejected" "the page has 0 tables of live runs" check_live "$COPY"

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
