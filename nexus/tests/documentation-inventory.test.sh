#!/usr/bin/env bash
# nexus/tests/documentation-inventory.test.sh - integration point IP7: every
# Nexus prose file is classified in upstream's documentation inventory,
# docs/documentation-audiences.json, in one block that Nexus alone owns.
#
# Run from the repository root: bash nexus/tests/documentation-inventory.test.sh
# Offline. Prints one line per case and exits non-zero when any case fails.
# Needs jq, and python3 for upstream's own check.
#
# A Nexus prose file is a tracked file that matches the inventory's
# scope.trackedPatterns and does not exist in the original commit
# (nexus/tests/parity-lib.sh finds it from history alone), so a new prose file
# anywhere is picked up without a change to this file. Nexus's block is the
# lines of the inventory that carry the marker nexus:IP7. The cases require:
#   - upstream's check, bin/fm-doc-audience-check.sh, passes;
#   - every Nexus prose file has exactly one line in the block;
#   - the block is one run of lines that opens the surfaces list, in path
#     order, each exactly
#       {"path": "<path>", "audience": "<audience>", "integrationPoint": "nexus:IP7"},
#     indented by four spaces, for a Nexus prose file;
#   - without the block, the inventory is the original's, byte for byte.
# The audiences are upstream's (docs/documentation-audiences.md); upstream's
# check ignores the marker key.
#
# The fixture cases build disposable repositories in a temporary folder and
# show that each check fails on the drift it exists to catch.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
# shellcheck source=nexus/tests/parity-lib.sh
. "$ROOT/nexus/tests/parity-lib.sh"

INVENTORY=docs/documentation-audiences.json
MARKER=nexus:IP7

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-documentation-inventory-test.XXXXXX")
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
expect() {  # <case> <check> [args...]: the check passes
  local name=$1
  shift
  REASON=
  if "$@"; then ok "$name"; else not_ok "$name" "$REASON"; fi
}
refuse() {  # <case> <text> <check> [args...]: the check fails, for a reason holding <text>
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

# nexus_prose <repo> <base>: the Nexus prose files, one per line, in byte
# order: tracked files in the inventory's scope that the original lacks.
nexus_prose() {
  local repo=$1 base=$2
  local -a patterns=()
  while IFS= read -r pattern; do
    patterns+=("$pattern")
  done < <(jq -r '.scope.trackedPatterns[]' "$repo/$INVENTORY")
  LC_ALL=C comm -23 \
    <(git -C "$repo" ls-files -- "${patterns[@]}" | LC_ALL=C sort -u) \
    <(git -C "$repo" ls-tree -r --name-only "$base" | LC_ALL=C sort -u)
}

# block <repo>: Nexus's block, as "<line number>:<line>" for each marked line.
block() {
  grep -nF -- "$MARKER" "$1/$INVENTORY"
}

# block_paths <repo>: the path each block line classifies, in file order.
block_paths() {
  block "$1" | sed -E 's/^[0-9]+:    \{"path": "([^"]*)".*/\1/'
}

# check_classified <repo> <base>: every Nexus prose file has one block line.
check_classified() {
  local repo=$1 base=$2 path count missing='' twice=''
  while IFS= read -r path; do
    count=$(block_paths "$repo" | grep -cxF -- "$path")
    if [ "$count" -eq 0 ]; then
      missing="$missing $path"
    elif [ "$count" -gt 1 ]; then
      twice="$twice $path"
    fi
  done < <(nexus_prose "$repo" "$base")
  REASON=
  [ -z "$missing" ] || REASON="not classified in Nexus's block:$missing"
  [ -z "$twice" ] || REASON="${REASON:+$REASON; }classified more than once:$twice"
  [ -z "$REASON" ]
}

# check_block <repo> <base>: one run of well-shaped lines, in path order, each
# for a Nexus prose file.
check_block() {
  local repo=$1 base=$2 entry number line previous='' path prose problems=''
  prose=$(nexus_prose "$repo" "$base")
  while IFS= read -r entry; do
    number=${entry%%:*}
    line=${entry#*:}
    if [ -n "$previous" ] && [ "$number" -ne "$((previous + 1))" ]; then
      problems="$problems; line $number is not next to line $previous, so the block is split"
    fi
    previous=$number
    if ! printf '%s\n' "$line" | grep -qE '^    \{"path": "[^"]+", "audience": "[a-z-]+", "integrationPoint": "nexus:IP7"\},$'; then
      problems="$problems; line $number is not one marked surface: $line"
      continue
    fi
    path=$(printf '%s\n' "$line" | sed -E 's/^    \{"path": "([^"]*)".*/\1/')
    printf '%s\n' "$prose" | grep -qxF -- "$path" ||
      problems="$problems; line $number classifies $path, which is not a Nexus prose file"
  done < <(block "$repo")
  if [ -z "$previous" ]; then
    problems="; no line carries $MARKER"
  else
    number=$(block "$repo" | head -n 1 | cut -d: -f1)
    [ "$(sed -n "$((number - 1))p" "$repo/$INVENTORY")" = '  "surfaces": [' ] ||
      problems="$problems; the block does not open the surfaces list"
  fi
  if [ "$(block_paths "$repo")" != "$(block_paths "$repo" | LC_ALL=C sort)" ]; then
    problems="$problems; the block is not in path order"
  fi
  REASON=${problems#; }
  [ -z "$problems" ]
}

# check_rest_is_original <repo> <base>: without the block the inventory is
# the original's, byte for byte.
check_rest_is_original() {
  local repo=$1 base=$2
  if ! git -C "$repo" show "$base:$INVENTORY" >"$TMP_ROOT/original.json" 2>/dev/null; then
    REASON="the original commit ${base:0:12} has no $INVENTORY"
    return 1
  fi
  grep -vF -- "$MARKER" "$repo/$INVENTORY" >"$TMP_ROOT/rest.json"
  if ! cmp -s "$TMP_ROOT/original.json" "$TMP_ROOT/rest.json"; then
    REASON="outside Nexus's block it differs from the original: $(diff "$TMP_ROOT/original.json" "$TMP_ROOT/rest.json" | grep '^[<>]' | head -n 4 | tr '\n' ' ')"
    return 1
  fi
}

# check_upstream <repo>: upstream's own inventory check passes.
check_upstream() {
  local out
  if ! command -v python3 >/dev/null 2>&1; then
    REASON="python3 is not on PATH, so upstream's check cannot run"
    return 1
  fi
  if ! out=$(bash "$1/bin/fm-doc-audience-check.sh" --root "$1" 2>&1); then
    REASON=$out
    return 1
  fi
}

all_checks() {  # <repo> <base>
  check_classified "$1" "$2" && check_block "$1" "$2" && check_rest_is_original "$1" "$2"
}

# --- this repository ----------------------------------------------------------------

if parity_original_base "$ROOT"; then
  BASE=$PARITY_BASE
  ok "the original commit is found from history alone: ${BASE:0:12}"
  expect "upstream's documentation inventory check passes" check_upstream "$ROOT"
  expect "every Nexus prose file is classified once, in Nexus's block ($(nexus_prose "$ROOT" "$BASE" | grep -c .) files)" \
    check_classified "$ROOT" "$BASE"
  expect "Nexus's block opens the surfaces list: one run of one-line marked surfaces for Nexus prose files, in path order" \
    check_block "$ROOT" "$BASE"
  expect "without Nexus's block, the inventory is the original's byte for byte" \
    check_rest_is_original "$ROOT" "$BASE"
else
  not_ok "the original commit is found from history alone" "$PARITY_REASON"
fi

# --- fixtures -----------------------------------------------------------------------

fx_git() {
  git -c user.name=fixture -c user.email=fixture@example.invalid -c init.defaultBranch=main "$@"
}
fx_commit() {  # <repo> <message>
  fx_git -C "$1" add -A && fx_git -C "$1" commit -q -m "$2"
}

# An original with an inventory in upstream's layout, then one Nexus commit
# with two prose files classified in the block.
FX=$TMP_ROOT/fixture
fx_git init -q "$FX"
mkdir -p "$FX/docs"
printf 'readme\n' >"$FX/README.md"
printf 'guide\n' >"$FX/docs/guide.md"
cat >"$FX/$INVENTORY" <<'EOF'
{
  "version": 1,
  "scope": {
    "trackedPatterns": [
      "*.md",
      "*.mdx",
      "*.rst",
      "*.txt",
      "docs/examples/*"
    ]
  },
  "surfaces": [
    {
      "path": "README.md",
      "audience": "public-product"
    },
    {
      "path": "docs/guide.md",
      "audience": "operator-current"
    }
  ]
}
EOF
fx_commit "$FX" "upstream"
FX_BASE=$(git -C "$FX" rev-parse HEAD)
mkdir -p "$FX/nexus" "$FX/.github"
printf 'nexus\n' >"$FX/nexus/README.md"
printf 'landing\n' >"$FX/.github/README.md"

# edit <repo> <before|after|delete|replace> <text> [<lines>]: edits the
# fixture's inventory at every line that contains <text>.
edit() {
  ACTION=$2 MATCH=$3 LINES=${4:-} awk '
    index($0, ENVIRON["MATCH"]) {
      if (ENVIRON["ACTION"] == "before") print ENVIRON["LINES"]
      if (ENVIRON["ACTION"] == "replace") print ENVIRON["LINES"]
      if (ENVIRON["ACTION"] == "before" || ENVIRON["ACTION"] == "after") print
      if (ENVIRON["ACTION"] == "after") print ENVIRON["LINES"]
      next
    }
    { print }' "$1/$INVENTORY" >"$1/$INVENTORY.new" && mv "$1/$INVENTORY.new" "$1/$INVENTORY"
}
GITHUB_LINE='    {"path": ".github/README.md", "audience": "public-product", "integrationPoint": "nexus:IP7"},'
NEXUS_LINE='    {"path": "nexus/README.md", "audience": "operator-current", "integrationPoint": "nexus:IP7"},'
edit "$FX" after '  "surfaces": [' "$GITHUB_LINE
$NEXUS_LINE"
fx_commit "$FX" "nexus"

fx_clone() {  # <name>: a fresh clone of the fixture; prints its path
  local dir=$TMP_ROOT/$1
  fx_git clone -q "$FX" "$dir" && printf '%s' "$dir"
}

expect "fixture: the unchanged fixture passes every check" all_checks "$FX" "$FX_BASE"

fx=$(fx_clone unclassified)
mkdir -p "$fx/nexus/docs"
printf 'new\n' >"$fx/nexus/docs/new.md"
printf 'notes\n' >"$fx/nexus/notes.txt"
fx_git -C "$fx" add -A
refuse "fixture: a new Nexus prose file left unclassified fails, naming it" \
  "not classified in Nexus's block: nexus/docs/new.md nexus/notes.txt" check_classified "$fx" "$FX_BASE"
fx=$(fx_clone unclassified-outside)
printf 'contributing\n' >"$fx/.github/CONTRIBUTING.md"
fx_git -C "$fx" add -A
refuse "fixture: a new prose file outside nexus/ counts as Nexus's too" \
  "not classified in Nexus's block: .github/CONTRIBUTING.md" check_classified "$fx" "$FX_BASE"

fx=$(fx_clone among-upstream)
edit "$fx" delete "$NEXUS_LINE"
edit "$fx" after '    },' '    {
      "path": "nexus/README.md",
      "audience": "operator-current"
    },'
refuse "fixture: a Nexus file classified outside the block fails" \
  "not classified in Nexus's block: nexus/README.md" check_classified "$fx" "$FX_BASE"
refuse "fixture: an upstream line changed outside the block fails" \
  "outside Nexus's block it differs from the original" check_rest_is_original "$fx" "$FX_BASE"

fx=$(fx_clone split)
edit "$fx" delete "$NEXUS_LINE"
edit "$fx" after '    },' "$NEXUS_LINE"
refuse "fixture: a block split in two fails" "so the block is split" check_block "$fx" "$FX_BASE"

fx=$(fx_clone moved)
edit "$fx" delete "$GITHUB_LINE"
edit "$fx" delete "$NEXUS_LINE"
edit "$fx" after '    },' "$GITHUB_LINE
$NEXUS_LINE"
refuse "fixture: a block that does not open the surfaces list fails" "does not open the surfaces list" \
  check_block "$fx" "$FX_BASE"

fx=$(fx_clone unordered)
edit "$fx" delete "$GITHUB_LINE"
edit "$fx" after "$NEXUS_LINE" "$GITHUB_LINE"
refuse "fixture: a block out of path order fails" "not in path order" check_block "$fx" "$FX_BASE"

fx=$(fx_clone not-nexus)
edit "$fx" after "$NEXUS_LINE" \
  '    {"path": "docs/guide.md", "audience": "operator-current", "integrationPoint": "nexus:IP7"},'
refuse "fixture: a block line for an upstream file fails" \
  "classifies docs/guide.md, which is not a Nexus prose file" check_block "$fx" "$FX_BASE"

fx=$(fx_clone multi-line)
edit "$fx" replace "$NEXUS_LINE" '    {"path": "nexus/README.md", "audience": "operator-current",
     "integrationPoint": "nexus:IP7"},'
refuse "fixture: a block entry over two lines fails" "is not one marked surface" check_block "$fx" "$FX_BASE"

fx=$(fx_clone twice)
edit "$fx" after "$NEXUS_LINE" "$NEXUS_LINE"
refuse "fixture: a Nexus file classified twice fails" "classified more than once: nexus/README.md" \
  check_classified "$fx" "$FX_BASE"

fx=$(fx_clone upstream-changed)
edit "$fx" replace '      "audience": "operator-current"' '      "audience": "maintainer-architecture"'
refuse "fixture: an upstream classification changed fails" \
  "outside Nexus's block it differs from the original" check_rest_is_original "$fx" "$FX_BASE"

[ "$FAILURES" -eq 0 ]
