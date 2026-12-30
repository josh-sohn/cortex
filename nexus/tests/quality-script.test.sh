#!/usr/bin/env bash
# quality-script.test.sh - behavior of cortex/bin/cortex-quality.sh through its
# command line: resolve, declared, floor --diff, render and check.
#
# Usage: bash cortex/tests/quality-script.test.sh
#
# Offline and self-contained: every case builds its own settings, rules, level
# texts and git repositories under one temporary folder, and no case reads a
# real home, private layer or project. The script under test runs under the
# same bash as this file, so `/bin/bash cortex/tests/quality-script.test.sh`
# exercises stock macOS Bash 3.2. Prints one line per case; exits non-zero
# when any case fails.
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CQ=$ROOT/cortex/bin/cortex-quality.sh
REAL_RULES=$ROOT/cortex/quality/rules.default
# A private folder inside a git working copy is refused, so the temporary
# folder that holds the fake one must be outside every working copy.
base=${TMPDIR:-/tmp}
if [ "$(git -C "$base" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
  base=/tmp
fi
T=$(mktemp -d "$base/cortex-quality-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

FAILS=0
CASES=0
pass() { CASES=$((CASES + 1)); echo "ok - $1"; }
fail() {  # <case> [detail]
  CASES=$((CASES + 1))
  FAILS=$((FAILS + 1))
  echo "FAIL - $1"
  [ -z "${2:-}" ] || printf '%s\n' "$2" | sed 's/^/    /'
}

# Nothing from the caller's environment may point the script at real material.
unset CORTEX_PRIVATE_DIR CORTEX_QUALITY_DIR FM_CONFIG_OVERRIDE
export FM_HOME=$T/home
mkdir -p "$FM_HOME"
export CORTEX_PRIVATE_POINTER=$T/no-pointer

export GIT_CONFIG_GLOBAL=$T/gitconfig GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
: > "$GIT_CONFIG_GLOBAL"

# Runs the script; sets OUT, ERR and RC.
run() {
  OUT=$("$BASH" "$CQ" "$@" 2> "$T/stderr")
  RC=$?
  ERR=$(cat "$T/stderr")
}

has_line() {  # <text> <exact line>
  printf '%s\n' "$1" | grep -F -x -q -e "$2"
}

# placed <file>...: the files' text with the path of this test's temporary
# folder written as <tmp>. A search for words that must not be there reads
# this text: a rendered text names paths under that folder, and a word in the
# name of a folder the run was given is not a word of the script's.
placed() {
  local text
  text=$(cat "$@") || return 1
  text=${text//"$T"/<tmp>}
  printf '%s\n' "$text"
}

# placed_text <text>: the same for a text already in hand, such as a
# command's output.
placed_text() {
  local text=$1
  text=${text//"$T"/<tmp>}
  printf '%s\n' "$text"
}

value() {  # <text> <key> - the value of the first <key>= line
  printf '%s\n' "$1" | sed -n "s/^$2=//p" | sed -n '1p'
}

g() {  # <repo> <git args...>
  local repo=$1
  shift
  git -C "$repo" -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"
}

new_repo() {  # <dir>
  mkdir -p "$1"
  git init -q "$1"
  g "$1" symbolic-ref HEAD refs/heads/main
}

commit_all() {  # <repo> <message>
  g "$1" add -A
  g "$1" commit -q -m "$2"
}

# --- fixtures --------------------------------------------------------------

Q=$T/quality
mkdir -p "$Q"
cat > "$Q/rules.default" <<'EOF'
# fixture rules
high path migration (^|/)migrations/
high path auth (^|/)auth/
low path docs \.md$
high line ddl drop[[:space:]]+table
EOF
cat > "$Q/low.md" <<'EOF'
# Quality: low
If the code touches more, follow `{QUALITY}/high.md`.
EOF
cat > "$Q/standard.md" <<'EOF'
# Quality: standard
- Verify on the real thing.
- A speed claim follows `{QUALITY}/benchmark.md`.
EOF
cat > "$Q/high.md" <<'EOF'
# Quality: high
- Blast radius first.
- A speed claim follows `{QUALITY}/benchmark.md`.
- Write `{TASK_DATA}/evidence.md`.

Evidence items: blast-radius, safety-fact, rollback
EOF
printf 'benchmark fixture\n' > "$Q/benchmark.md"

# The shipped rules with the fixture texts.
QR=$T/quality-real
mkdir -p "$QR"
cp "$REAL_RULES" "$QR/rules.default"
cp "$Q/low.md" "$Q/standard.md" "$Q/high.md" "$Q/benchmark.md" "$QR/"

export CORTEX_QUALITY_DIR=$Q

P=$T/private
mkdir -p "$P"
cat > "$P/quality.conf" <<'EOF'
# fixture settings
default auto
home docs-mate off
home main auto min=standard
project payments strict
project notes off
project core strict min=high
EOF

text() {  # <file> <line>... - writes a task text
  local file=$1
  shift
  printf '%s\n' "$@" > "$file"
}

# --- resolve ---------------------------------------------------------------

run resolve --home-id main --project payments
if [ "$RC" -eq 0 ] && has_line "$OUT" "mode=off" && has_line "$OUT" "min=none" \
    && has_line "$OUT" "source=none (no private layer)"; then
  pass "resolve: no private layer means off"
else
  fail "resolve: no private layer means off" "$OUT$ERR"
fi

mkdir -p "$T/empty-private"
OUT=$(CORTEX_PRIVATE_DIR=$T/empty-private "$BASH" "$CQ" resolve --project payments 2>&1)
if has_line "$OUT" "mode=off" && has_line "$OUT" "source=none (no quality.conf)"; then
  pass "resolve: a private layer without quality.conf means off"
else
  fail "resolve: a private layer without quality.conf means off" "$OUT"
fi

ok=1 detail=
check_resolve() {  # <home-id> <project> <mode> <min> <source>
  local out
  out=$(CORTEX_PRIVATE_DIR=$P "$BASH" "$CQ" resolve --home-id "$1" --project "$2" 2>&1)
  if ! has_line "$out" "mode=$3" || ! has_line "$out" "min=$4" || ! has_line "$out" "source=$5"; then
    ok=0
    detail="$detail
home=$1 project=$2 expected $3/$4/$5, got:
$out"
  fi
}
check_resolve main payments strict standard "project payments"
check_resolve main other auto standard "home main"
check_resolve docs-mate other off none "home docs-mate"
check_resolve docs-mate core strict high "project core"
check_resolve elsewhere other auto low default
check_resolve elsewhere notes off none "project notes"
if [ "$ok" -eq 1 ]; then
  pass "resolve: a project line wins over a home line, which wins over the default"
else
  fail "resolve: a project line wins over a home line, which wins over the default" "$detail"
fi

mkdir -p "$T/no-default"
printf 'project only auto\n' > "$T/no-default/quality.conf"
OUT=$(CORTEX_PRIVATE_DIR=$T/no-default "$BASH" "$CQ" resolve --project other 2>&1)
if has_line "$OUT" "mode=off" && has_line "$OUT" "source=none (no matching line)"; then
  pass "resolve: no matching line and no default line means off"
else
  fail "resolve: no matching line and no default line means off" "$OUT"
fi

printf '%s\n' "$P" > "$T/pointer"
OUT=$(CORTEX_PRIVATE_POINTER=$T/pointer "$BASH" "$CQ" resolve --project payments 2>&1)
mkdir -p "$T/pointer-config"
printf '%s\n' "$P" > "$T/pointer-config/cortex-private"
OUT2=$(env -u CORTEX_PRIVATE_POINTER FM_CONFIG_OVERRIDE="$T/pointer-config" "$BASH" "$CQ" resolve --project payments 2>&1)
if has_line "$OUT" "mode=strict" && has_line "$OUT2" "mode=strict"; then
  pass "resolve: the pointer file names the private layer, at its override and its default path"
else
  fail "resolve: the pointer file names the private layer, at its override and its default path" "$OUT
$OUT2"
fi

# What a pointer must hold, and every unusable one, are tested once for all
# of its readers in cortex/tests/private-pointer.test.sh.

ok=1 detail=
n=0
while IFS= read -r bad; do
  n=$((n + 1))
  mkdir -p "$T/bad-conf-$n"
  printf 'default auto\n%s\n' "$bad" > "$T/bad-conf-$n/quality.conf"
  out=$(CORTEX_PRIVATE_DIR=$T/bad-conf-$n "$BASH" "$CQ" resolve --project unrelated 2>&1)
  rc=$?
  if [ "$rc" -ne 2 ] || ! printf '%s' "$out" | grep -q "quality.conf:2: "; then
    ok=0
    detail="$detail
'$bad': rc=$rc $out"
  fi
done <<'EOF'
defualt auto
default auto
home x
project p fast
project p auto min=medium
project p off min=high
project p strict min=low
project p auto min=high extra
home main auto standard
EOF
if [ "$ok" -eq 1 ]; then
  pass "resolve: each malformed line is an error naming the file and line"
else
  fail "resolve: each malformed line is an error naming the file and line" "$detail"
fi

# --- declared --------------------------------------------------------------

# The texts below hold words and paths the rules know. None of them may show
# in the output: the declaration line is all of a task text that is read.
text "$T/decl-marker.txt" "Fix the typo in the docs." "- Quality: high - the docs page is generated from the payment schema"
run declared "$T/decl-marker.txt"
OUT_MARKER=$OUT RC_MARKER=$RC
text "$T/decl-plain.txt" "Rename the password field label in src/auth/login.py." "Quality: standard - only the visible label text changes"
run declared "$T/decl-plain.txt"
WANT_MARKER="scope=whole-file
declared=high
reason=the docs page is generated from the payment schema"
WANT_PLAIN="scope=whole-file
declared=standard
reason=only the visible label text changes"
if [ "$RC_MARKER" -eq 0 ] && [ "$OUT_MARKER" = "$WANT_MARKER" ] \
    && [ "$RC" -eq 0 ] && [ "$OUT" = "$WANT_PLAIN" ] && [ -z "$ERR" ]; then
  pass "declared: a Quality: line prints its level and its reason, behind a list marker or bare, and nothing else of the text"
else
  fail "declared: a Quality: line prints its level and its reason, behind a list marker or bare, and nothing else of the text" "rc=$RC_MARKER $OUT_MARKER
rc=$RC $OUT$ERR"
fi

text "$T/decl-bare.txt" "Rename the password field label." "**Quality:** low"
run declared "$T/decl-bare.txt"
OUT_BARE=$OUT RC_BARE=$RC
text "$T/decl-none.txt" "Rename the password field label."
run declared "$T/decl-none.txt"
if [ "$RC_BARE" -eq 0 ] && [ "$OUT_BARE" = "scope=whole-file
declared=low" ] && [ "$RC" -eq 0 ] && [ "$OUT" = "scope=whole-file" ]; then
  pass "declared: a line without a reason prints the level and no reason, and a text without a line prints the scope alone"
else
  fail "declared: a line without a reason prints the level and no reason, and a text without a line prints the scope alone" "rc=$RC_BARE $OUT_BARE
rc=$RC $OUT$ERR"
fi

ok=1 detail=
for decl in "Quality: medium - why" "Quality: high because of auth" "Quality: high -" "Quality:"; do
  text "$T/bad-decl.txt" "Fix a typo." "$decl"
  run declared "$T/bad-decl.txt"
  if [ "$RC" -ne 2 ] || [ -z "$ERR" ] || [ -n "$OUT" ]; then
    ok=0
    detail="$detail
'$decl': rc=$RC $OUT $ERR"
  fi
done
text "$T/bad-decl.txt" "Quality: high - one" "Quality: low - two"
run declared "$T/bad-decl.txt"
if [ "$ok" -eq 1 ] && [ "$RC" -eq 2 ] && [ -z "$OUT" ] && printf '%s' "$ERR" | grep -q "2 Quality: lines"; then
  pass "declared: a malformed or repeated Quality: line is an error that prints no level"
else
  fail "declared: a malformed or repeated Quality: line is an error that prints no level" "$detail
rc=$RC $OUT $ERR"
fi

# A second line under another heading would make two in the whole file, which
# is an error: one level printed shows that the other section was not read.
cat > "$T/scoped.md" <<'EOF'
# Task
## Captain's intent
Fix the typo in the docs.
Quality: low - only a typo is fixed

```
# a shell comment, not a heading
```

## Firstmate spec
Keep it small.

# Rules
Quality: high - a line of another section

# Quality: high
Follow the sign-in checks.
EOF
run declared "$T/scoped.md"
if [ "$RC" -eq 0 ] && [ "$OUT" = "scope=task-section
declared=low
reason=only a typo is fixed" ]; then
  pass "declared: only the # Task section of an instruction file is read"
else
  fail "declared: only the # Task section of an instruction file is read" "rc=$RC $OUT$ERR"
fi
# The same file with its line moved below the fence: a section that ended at
# the heading-like line would hold no declaration.
cat > "$T/scoped2.md" <<'EOF'
# Task
## Captain's intent
Fix the typo in the docs.

```
# a shell comment, not a heading
```

## Firstmate spec
Keep it small.
Quality: low - only a typo is fixed

# Rules
Quality: high - a line of another section
EOF
run declared "$T/scoped2.md"
if [ "$RC" -eq 0 ] && [ "$OUT" = "scope=task-section
declared=low
reason=only a typo is fixed" ]; then
  pass "declared: a heading-like line inside a fence does not end the # Task section"
else
  fail "declared: a heading-like line inside a fence does not end the # Task section" "rc=$RC $OUT$ERR"
fi

# --- floor --diff ----------------------------------------------------------

new_repo "$T/docs-diff"
printf 'line\n' > "$T/docs-diff/app.py"
printf '# Title\n' > "$T/docs-diff/README.md"
mkdir -p "$T/docs-diff/docs"
printf 'guide\n' > "$T/docs-diff/docs/guide.md"
commit_all "$T/docs-diff" base
printf '# Title\n\nMore words.\n' > "$T/docs-diff/README.md"
printf 'guide, revised\n' > "$T/docs-diff/docs/guide.md"
commit_all "$T/docs-diff" docs
OUT_DIFF=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$T/docs-diff" 2>&1)
if has_line "$OUT_DIFF" "level=low" && has_line "$OUT_DIFF" "low-files=2"; then
  pass "floor: a documentation-only diff is low"
else
  fail "floor: a documentation-only diff is low" "$OUT_DIFF"
fi

printf 'print(1)\n' > "$T/docs-diff/app.py"
printf 'guide, revised again\n' > "$T/docs-diff/docs/guide.md"
commit_all "$T/docs-diff" mixed
OUT=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$T/docs-diff" 2>&1)
if has_line "$OUT" "level=standard" && has_line "$OUT" "low-files=1"; then
  pass "floor: a diff that also changes code is not low"
else
  fail "floor: a diff that also changes code is not low" "$OUT"
fi

new_repo "$T/risky-diff"
mkdir -p "$T/risky-diff/db/migrations" "$T/risky-diff/src/auth" "$T/risky-diff/src/app"
printf 'create table users (id int);\n' > "$T/risky-diff/db/migrations/0001.sql"
printf 'def check(): return True\n' > "$T/risky-diff/src/auth/check.py"
printf 'x = 1\n' > "$T/risky-diff/src/app/main.py"
printf 'notes\n' > "$T/risky-diff/src/app/cleanup.sql.txt"
commit_all "$T/risky-diff" base
g "$T/risky-diff" branch base-point
printf 'create table users (id bigint);\n' > "$T/risky-diff/db/migrations/0001.sql"
commit_all "$T/risky-diff" "one line in a migration"
printf 'def check(): return False\n' > "$T/risky-diff/src/auth/check.py"
commit_all "$T/risky-diff" "one line in auth"
printf 'drop table sessions\n' > "$T/risky-diff/src/app/cleanup.sql.txt"
commit_all "$T/risky-diff" "one destructive line"
printf 'notes\n' > "$T/risky-diff/src/app/cleanup.sql.txt"
commit_all "$T/risky-diff" "the destructive line removed"
i=0
while [ "$i" -lt 300 ]; do
  printf 'value_%s = %s\n' "$i" "$i"
  i=$((i + 1))
done > "$T/risky-diff/src/app/main.py"
commit_all "$T/risky-diff" "a large ordinary change"
ok=1 detail=
expect_diff() {  # <range> <level> [match prefix]
  local out
  out=$("$BASH" "$CQ" floor --diff "$1" --repo "$T/risky-diff" 2>&1)
  if ! has_line "$out" "level=$2" || { [ -n "${3:-}" ] && ! printf '%s\n' "$out" | grep -F -q -e "$3"; }; then
    ok=0
    detail="$detail
$1: expected $2 ${3:-}
$out"
  fi
}
expect_diff HEAD~5..HEAD~4 high "match=high path migration: db/migrations/0001.sql"
expect_diff HEAD~4..HEAD~3 high "match=high path auth: src/auth/check.py"
expect_diff HEAD~3..HEAD~2 high "match=high line ddl: src/app/cleanup.sql.txt: drop table sessions"
expect_diff HEAD~2..HEAD~1 high "match=high line ddl: src/app/cleanup.sql.txt: drop table sessions"
expect_diff HEAD~1..HEAD standard
OUT=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --diff HEAD~5..HEAD~4 --repo "$T/risky-diff" 2>&1)
if [ "$ok" -eq 1 ] && has_line "$OUT" "level=high"; then
  pass "floor: a one-line change under a listed path or on a listed line is high; a 300-line ordinary change is not"
else
  fail "floor: a one-line change under a listed path or on a listed line is high; a 300-line ordinary change is not" "$detail
$OUT"
fi

ok=1 detail=
n=0
while IFS='|' read -r path level; do
  n=$((n + 1))
  repo=$T/path-rule-$n
  new_repo "$repo"
  mkdir -p "$(dirname "$repo/$path")"
  printf 'a\n' > "$repo/$path"
  commit_all "$repo" base
  printf 'b\n' > "$repo/$path"
  commit_all "$repo" change
  out=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$repo" 2>&1)
  if ! has_line "$out" "level=$level"; then
    ok=0
    detail="$detail
$path: expected $level
$out"
  fi
done <<'EOF'
db/migrations/0002_add_index.sql|high
.github/workflows/ci.yml|high
src/billing/invoice.py|high
deploy/Dockerfile|high
api/openapi.yaml|high
docs/guide.md|low
README.md|low
AGENTS.md|standard
src/app/view.py|standard
EOF
if [ "$ok" -eq 1 ]; then
  pass "rules.default: its path rules classify one-line changes by path, not size"
else
  fail "rules.default: its path rules classify one-line changes by path, not size" "$detail"
fi

# A file name with no dot and no folder is a path all the same.
ok=1 detail=
n=0
for name in Dockerfile Containerfile Jenkinsfile Procfile; do
  n=$((n + 1))
  repo=$T/bare-$n
  new_repo "$repo"
  printf 'a\n' > "$repo/$name"
  commit_all "$repo" base
  printf 'b\n' > "$repo/$name"
  commit_all "$repo" change
  out=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$repo" 2>&1)
  if ! has_line "$out" "level=high" || ! printf '%s\n' "$out" | grep -q "^match=high path [a-z-]*: $name\$"; then
    ok=0
    detail="$detail
a diff that changes $name:
$out"
  fi
done
if [ "$ok" -eq 1 ]; then
  pass "rules.default: a diff that changes a bare file name its path rules know is high"
else
  fail "rules.default: a diff that changes a bare file name its path rules know is high" "$detail"
fi

# Text a running agent is told changes behavior, so the default rules do not
# call it documentation where its folder or its file name says what it is. A
# name that only resembles one, and a text folder with a name of a project's
# own, stay documentation. Every name here is made up.
ok=1 detail=
n=0
while IFS='|' read -r path level matched; do
  n=$((n + 1))
  repo=$T/agent-text-$n
  new_repo "$repo"
  mkdir -p "$(dirname "$repo/$path")"
  printf 'Answer in one line.\n' > "$repo/$path"
  commit_all "$repo" base
  printf 'Answer in two lines.\n' > "$repo/$path"
  commit_all "$repo" change
  out=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$repo" 2>&1)
  rule_line="match=standard path agent-instructions: $path"
  if ! has_line "$out" "level=$level" \
      || { [ "$matched" = yes ] && ! has_line "$out" "$rule_line"; } \
      || { [ "$matched" = no ] && has_line "$(placed_text "$out")" "$rule_line"; }; then
    ok=0
    detail="$detail
$path: expected $level, agent-instructions match: $matched
$out"
  fi
done <<'EOF'
instructions/session.md|standard|yes
instruction/greeting.md|standard|yes
skills/triage/steps.md|standard|yes
skill/reply/outline.mdx|standard|yes
agents/mail/outline.md|standard|yes
agent/notes.md|standard|yes
prompts/system.md|standard|yes
prompt/assistant.md|standard|yes
config/system-prompt.md|standard|yes
notes/review_instructions.mdx|standard|yes
texts/reply-prompts.txt|standard|yes
src/app/view.py|standard|no
docs/guide.md|low|no
README.md|low|no
guides/skillset/steps.md|low|no
archive-of-prompts/readme.md|low|no
playbooks/renewal.md|low|no
EOF
if [ "$ok" -eq 1 ]; then
  pass "rules.default: a change to text an agent is told, known by its folder or its file name, is standard and never documentation"
else
  fail "rules.default: a change to text an agent is told, known by its folder or its file name, is standard and never documentation" "$detail"
fi

# The last row above is a text folder with a name of one project's own: no
# default rule can know it, and a private path rule names it.
mkdir -p "$T/private-text-rules"
printf 'high path product-text (^|/)playbooks/\n' > "$T/private-text-rules/quality-rules"
OUT_WITH=$(CORTEX_QUALITY_DIR=$QR CORTEX_PRIVATE_DIR=$T/private-text-rules "$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$T/agent-text-$n" 2>&1)
OUT_WITHOUT=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$T/agent-text-$n" 2>&1)
if has_line "$OUT_WITHOUT" "level=low" && has_line "$OUT_WITH" "level=high" \
    && has_line "$OUT_WITH" "match=high path product-text: playbooks/renewal.md"; then
  pass "rules.default: a text folder with a project's own name is documentation until a private path rule names it"
else
  fail "rules.default: a text folder with a project's own name is documentation until a private path rule names it" "$OUT_WITHOUT
$OUT_WITH"
fi

# `drop table` is in the fixture's line rule and inside the word `backdrop
# tables`, which is no match.
new_repo "$T/backdrop"
printf 'body {}\n' > "$T/backdrop/style.css"
commit_all "$T/backdrop" base
printf 'body { backdrop-filter: none; } /* no backdrop tables here */\n' > "$T/backdrop/style.css"
commit_all "$T/backdrop" change
OUT=$("$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$T/backdrop" 2>&1)
if has_line "$OUT" "level=standard" && ! printf '%s\n' "$OUT" | grep -q '^match='; then
  pass "floor: a line rule matches whole words only"
else
  fail "floor: a line rule matches whole words only" "$OUT"
fi

# The two readers of the rule files, each run with one folder named: the
# reading of a task text, which matches no rule, and the reading of a diff.
read_rules() {  # <declared|floor> <variable naming the folder> <folder>
  (
    export "$2=$3"
    case $1 in
      declared) "$BASH" "$CQ" declared "$T/decl-plain.txt" ;;
      floor) "$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$T/backdrop" ;;
    esac
  )
}

# A malformed rule stops both, so that a launch meets it before a worker does.
ok=1 detail=
n=0
while IFS= read -r bad; do
  n=$((n + 1))
  mkdir -p "$T/bad-rules-$n"
  printf 'low path fine [.]txt$\n%s\n' "$bad" > "$T/bad-rules-$n/quality-rules"
  for reader in declared floor; do
    out=$(read_rules "$reader" CORTEX_PRIVATE_DIR "$T/bad-rules-$n" 2>&1)
    rc=$?
    if [ "$rc" -ne 2 ] || ! printf '%s' "$out" | grep -q "quality-rules:2: "; then
      ok=0
      detail="$detail
'$bad' read by $reader: rc=$rc $out"
    fi
  done
done <<'EOF'
urgent path x foo
high phrase x foo
benchmark path x foo
low line x foo
high path Bad_Label foo
high path x
high path x (unbalanced
high path x a?
EOF
if [ "$ok" -eq 1 ]; then
  pass "rules: each malformed rule is an error naming the file and line, for a task text and for a diff"
else
  fail "rules: each malformed rule is an error naming the file and line, for a task text and for a diff" "$detail"
fi

# A word rule was read until the level of a launch became the declared one. A
# file that still holds one is refused by the rule's own line, in the private
# file and in the default one, and nothing is printed as if it had been read.
ok=1 detail=
expect_word_refusal() {  # <reader> <variable naming the folder> <folder> <file:line: 'rule'>
  local out rc err
  out=$(read_rules "$1" "$2" "$3" 2> "$T/word.err")
  rc=$?
  err=$(cat "$T/word.err")
  if [ "$rc" -ne 2 ] || [ -n "$out" ] || [ "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" != 1 ] \
      || [ "${err#"cortex-quality: $4 is a word rule, and word rules are no longer read"}" = "$err" ]; then
    ok=0
    detail="$detail
$4 read by $1: rc=$rc $out $err"
  fi
}
mkdir -p "$T/word-private" "$T/word-default"
printf '# private rules\nhigh path ledger (^|/)ledger/\n\nhigh word internal-ledger ledgers?\n' > "$T/word-private/quality-rules"
cp "$Q/low.md" "$Q/standard.md" "$Q/high.md" "$Q/benchmark.md" "$T/word-default/"
printf 'high path auth (^|/)auth/\nbenchmark word speed faster|latency\n' > "$T/word-default/rules.default"
for reader in declared floor; do
  expect_word_refusal "$reader" CORTEX_PRIVATE_DIR "$T/word-private" "$T/word-private/quality-rules:4: 'high word internal-ledger'"
  expect_word_refusal "$reader" CORTEX_QUALITY_DIR "$T/word-default" "$T/word-default/rules.default:2: 'benchmark word speed'"
done
if [ "$ok" -eq 1 ]; then
  pass "rules: a word rule is refused in one line that names the file and the rule's line and says the form is no longer read"
else
  fail "rules: a word rule is refused in one line that names the file and the rule's line and says the form is no longer read" "$detail"
fi

run floor --diff HEAD..HEAD --repo "$T/risky-diff"
OUT_EMPTY=$OUT
run floor --diff no-such-ref..HEAD --repo "$T/risky-diff"
if has_line "$OUT_EMPTY" "level=standard" && has_line "$OUT_EMPTY" "files=0" && [ "$RC" -eq 2 ]; then
  pass "floor: an empty diff is standard; an unknown range is an error"
else
  fail "floor: an empty diff is standard; an unknown range is an error" "$OUT_EMPTY
rc=$RC $ERR"
fi

# The reading of a task text is `declared` and takes one file. `floor` reads a
# diff and nothing else: the option that read a task text is gone, not kept as
# a word that does nothing.
ok=1 detail=
expect_usage() {  # <args...>
  run "$@"
  if [ "$RC" -ne 2 ] || [ -n "$OUT" ] || ! printf '%s\n' "$ERR" | grep -F -q -e 'usage: cortex-quality.sh resolve|declared|floor|render|check '; then
    ok=0
    detail="$detail
$*: rc=$RC $OUT $ERR"
  fi
}
expect_usage declared
expect_usage declared "$T/decl-plain.txt" "$T/decl-bare.txt"
expect_usage declared --text "$T/decl-plain.txt"
expect_usage floor
expect_usage floor --repo "$T/backdrop"
expect_usage floor --text "$T/decl-plain.txt"
expect_usage floor --text "$T/decl-plain.txt" --diff HEAD~1..HEAD --repo "$T/backdrop"
expect_usage floor --diff HEAD~1..HEAD --diff HEAD..HEAD --repo "$T/backdrop"
run declared "$T/no-such-text.txt"
if [ "$ok" -eq 1 ] && [ "$RC" -eq 2 ] && [ -z "$OUT" ] && printf '%s' "$ERR" | grep -q "is not a readable file"; then
  pass "declared and floor: a missing or surplus argument, and the option that read a task text, are usage errors; a task text that is no file is an error"
else
  fail "declared and floor: a missing or surplus argument, and the option that read a task text, are usage errors; a task text that is no file is an error" "$detail
rc=$RC $OUT $ERR"
fi

# --- render ----------------------------------------------------------------

printf '# Task\nRotate a password.\n' > "$T/high-instr.md"
run render "$T/high-instr.md" high --task-data "$T/data/task-x"
QABS=$(cd "$Q" && pwd)
if [ "$RC" -eq 0 ] && has_line "$OUT" "render=added high" \
    && grep -F -q -e "- Write \`$T/data/task-x/evidence.md\`." "$T/high-instr.md" \
    && grep -F -q -e "\`$QABS/benchmark.md\`" "$T/high-instr.md"; then
  pass "render: a high task gets the high text with its paths filled in"
else
  fail "render: a high task gets the high text with its paths filled in" "$OUT$ERR
$(cat "$T/high-instr.md")"
fi

printf '# Task\nWork.\n\n# Definition of done\nCommit it.' > "$T/off.md"
cp "$T/off.md" "$T/off.orig"
run render "$T/off.md" off
if [ "$RC" -eq 0 ] && has_line "$OUT" "render=off" && cmp -s "$T/off.md" "$T/off.orig"; then
  pass "render: under off the instruction file stays byte-identical"
else
  fail "render: under off the instruction file stays byte-identical" "$OUT$ERR"
fi

printf '# Task\nWork.\n\n# Definition of done\nCommit it.' > "$T/once.md"
run render "$T/once.md" high --task-data "$T/data/once"
FIRST=$OUT
cp "$T/once.md" "$T/once.after-first"
run render "$T/once.md" high --task-data "$T/data/once"
SECOND=$OUT
run render "$T/once.md" low
THIRD=$OUT
COUNT=$(grep -c '^# Quality: ' "$T/once.md")
if has_line "$FIRST" "render=added high" && has_line "$SECOND" "render=present high" \
    && has_line "$THIRD" "render=present high" && [ "$COUNT" -eq 1 ] \
    && cmp -s "$T/once.md" "$T/once.after-first"; then
  pass "render: rendering again, at any level, does not duplicate the section"
else
  fail "render: rendering again, at any level, does not duplicate the section" "$FIRST
$SECOND
$THIRD
count=$COUNT"
fi

EXPECTED="# Task
Work.

# Definition of done
Commit it.

# Quality: high
- Blast radius first.
- A speed claim follows \`$QABS/benchmark.md\`.
- Write \`$T/data/once/evidence.md\`.

Evidence items: blast-radius, safety-fact, rollback"
if [ "$(cat "$T/once.md")" = "$EXPECTED" ] && [ "$(tail -c 1 "$T/once.md" | wc -l | tr -d ' ')" -eq 1 ]; then
  pass "render: the section is appended at the end, after a blank line, with its paths filled in"
else
  fail "render: the section is appended at the end, after a blank line, with its paths filled in" "$(cat "$T/once.md")"
fi

ok=1 detail=
for lvl in low standard high; do
  printf '# Task\nWork.\n' > "$T/each-$lvl.md"
  cp "$T/each-$lvl.md" "$T/each-$lvl.orig"
  run render "$T/each-$lvl.md" "$lvl" --task-data "$T/data/each"
  added=$(tail -n +3 "$T/each-$lvl.md" | sed '1d')
  want=$(sed -e "s|{QUALITY}|$QABS|g" -e "s|{TASK_DATA}|$T/data/each|g" "$Q/$lvl.md")
  if [ "$RC" -ne 0 ] || [ "$added" != "$want" ] || ! head -n 2 "$T/each-$lvl.md" | cmp -s - "$T/each-$lvl.orig"; then
    ok=0
    detail="$detail
$lvl: $(cat "$T/each-$lvl.md")"
  fi
done
if [ "$ok" -eq 1 ]; then
  pass "render: each level appends only that level's text and changes nothing else"
else
  fail "render: each level appends only that level's text and changes nothing else" "$detail"
fi

# {QUALITY_SCRIPT} is the script's own path, whatever folder the texts come
# from: here a quality folder that is not beside the script's bin/.
mkdir -p "$T/elsewhere/texts"
# shellcheck disable=SC2016 # The backticks are Markdown in the level text.
printf '# Quality: low\nRun `{QUALITY_SCRIPT} check` and read `{QUALITY}/high.md`.\n' > "$T/elsewhere/texts/low.md"
printf '# Task\nWork.\n' > "$T/self.md"
OUT=$(CORTEX_QUALITY_DIR=$T/elsewhere/texts "$BASH" "$CQ" render "$T/self.md" low 2>&1)
RC=$?
EXPECTED="Run \`$CQ check\` and read \`$(cd "$T/elsewhere/texts" && pwd)/high.md\`."
if [ "$RC" -eq 0 ] && [ "$(tail -n 1 "$T/self.md")" = "$EXPECTED" ] && [ -f "$CQ" ]; then
  pass "render: {QUALITY_SCRIPT} is the script's own path, wherever the quality folder is"
else
  fail "render: {QUALITY_SCRIPT} is the script's own path, wherever the quality folder is" "$OUT
$(cat "$T/self.md")"
fi

ok=1 detail=
expect_render_error() {  # <label> <quality-dir> <level> [extra args...]
  local label=$1 qdir=$2 lvl=$3 out rc
  shift 3
  printf '# Task\nWork.\n' > "$T/err.md"
  cp "$T/err.md" "$T/err.orig"
  out=$(CORTEX_QUALITY_DIR=$qdir "$BASH" "$CQ" render "$T/err.md" "$lvl" "$@" 2>&1)
  rc=$?
  if [ "$rc" -ne 2 ] || ! cmp -s "$T/err.md" "$T/err.orig"; then
    ok=0
    detail="$detail
$label: rc=$rc $out"
  fi
}
expect_render_error "no --task-data for {TASK_DATA}" "$Q" high
expect_render_error "relative --task-data" "$Q" high --task-data data/x
mkdir -p "$T/q-bad1" "$T/q-bad2" "$T/q-bad3"
printf 'No heading here.\n' > "$T/q-bad1/low.md"
printf '# Quality: low\nText.\n# Another section\n' > "$T/q-bad2/low.md"
printf '# Quality: low\nSee {ROOT}/quality/high.md.\n' > "$T/q-bad3/low.md"
expect_render_error "level text without its heading" "$T/q-bad1" low
expect_render_error "level text with a second top-level section" "$T/q-bad2" low
expect_render_error "unknown placeholder" "$T/q-bad3" low
expect_render_error "missing level text" "$T/q-bad3" standard
expect_render_error "unknown level" "$Q" medium
if [ "$ok" -eq 1 ]; then
  pass "render: a malformed level text or call is an error and leaves the file unchanged"
else
  fail "render: a malformed level text or call is an error and leaves the file unchanged" "$detail"
fi

# --- render: a filled value is never read as a placeholder --------------------

# A path render fills in may itself hold an upper-case word in braces: a home
# or a task data folder under a folder of such a name. The text is read as
# written, so the word comes with the path and is no placeholder of the
# text's. Here the task data and the references folder lie under {QX}, then
# the quality folder does.
BR=$T/'{QX}'
mkdir -p "$BR/data/task" "$BR/quality"
cp "$Q/rules.default" "$Q/low.md" "$Q/standard.md" "$Q/high.md" "$Q/benchmark.md" "$BR/quality/"
BRQ=$(cd "$BR/quality" && pwd)
printf '# Task\nWork.\n' > "$T/braces-data.md"
OUT_DATA=$("$BASH" "$CQ" render "$T/braces-data.md" high --task-data "$BR/data/task" --references "$BR/data/task/quality" 2>&1)
RC_DATA=$?
printf '# Task\nWork.\n' > "$T/braces-quality.md"
OUT_QUALITY=$(CORTEX_QUALITY_DIR=$BR/quality "$BASH" "$CQ" render "$T/braces-quality.md" high --task-data "$T/data/braces" 2>&1)
RC_QUALITY=$?
EXPECTED_DATA="# Task
Work.

# Quality: high
- Blast radius first.
- A speed claim follows \`$BR/data/task/quality/benchmark.md\`.
- Write \`$BR/data/task/evidence.md\`.

Evidence items: blast-radius, safety-fact, rollback"
EXPECTED_QUALITY="# Task
Work.

# Quality: high
- Blast radius first.
- A speed claim follows \`$BRQ/benchmark.md\`.
- Write \`$T/data/braces/evidence.md\`.

Evidence items: blast-radius, safety-fact, rollback"
if [ "$RC_DATA" -eq 0 ] && has_line "$OUT_DATA" "render=added high" && [ "$(cat "$T/braces-data.md")" = "$EXPECTED_DATA" ] \
    && [ "$(sed -n '4p' "$BR/data/task/quality/high.md")" = "- Write \`$BR/data/task/evidence.md\`." ] \
    && [ "$(cat "$BR/data/task/quality/benchmark.md")" = 'benchmark fixture' ] \
    && [ "$RC_QUALITY" -eq 0 ] && [ "$(cat "$T/braces-quality.md")" = "$EXPECTED_QUALITY" ]; then
  pass "render: a task data, references or quality folder whose path holds an upper-case word in braces is filled in as it is, in the section and in the copies"
else
  fail "render: a task data, references or quality folder whose path holds an upper-case word in braces is filled in as it is, in the section and in the copies" "rc=$RC_DATA $OUT_DATA
$(cat "$T/braces-data.md")
rc=$RC_QUALITY $OUT_QUALITY
$(cat "$T/braces-quality.md")"
fi

# A path that holds the name of a placeholder the text knows comes through as
# it is too: what was filled in is not read a second time.
KN=$T/'{TASK_DATA}'
mkdir -p "$KN"
printf '# Task\nWork.\n' > "$T/braces-known.md"
OUT_KNOWN=$("$BASH" "$CQ" render "$T/braces-known.md" high --task-data "$T/data/known" --references "$KN/refs" 2>&1)
RC_KNOWN=$?
if [ "$RC_KNOWN" -eq 0 ] \
    && [ "$(sed -n '6p' "$T/braces-known.md")" = "- A speed claim follows \`$KN/refs/benchmark.md\`." ] \
    && [ "$(sed -n '7p' "$T/braces-known.md")" = "- Write \`$T/data/known/evidence.md\`." ] \
    && [ "$(sed -n '4p' "$KN/refs/high.md")" = "- Write \`$T/data/known/evidence.md\`." ] \
    && [ -f "$KN/refs/benchmark.md" ]; then
  pass "render: a references folder whose path holds the name of a known placeholder is named as it is, and nothing filled in is filled again"
else
  fail "render: a references folder whose path holds the name of a known placeholder is named as it is, and nothing filled in is filled again" "rc=$RC_KNOWN $OUT_KNOWN
$(cat "$T/braces-known.md")"
fi

# What the text itself writes in braces is still judged: a placeholder the
# script does not know is refused by name, in a level text and in a file it names.
printf '# Task\nWork.\n' > "$T/braces-unknown.md"
cp "$T/braces-unknown.md" "$T/braces-unknown.orig"
OUT_UNKNOWN=$(CORTEX_QUALITY_DIR=$T/q-bad3 "$BASH" "$CQ" render "$T/braces-unknown.md" low --task-data "$BR/data/task" 2>&1)
RC_UNKNOWN=$?
if [ "$RC_UNKNOWN" -eq 2 ] && cmp -s "$T/braces-unknown.md" "$T/braces-unknown.orig" \
    && printf '%s' "$OUT_UNKNOWN" | grep -q -F -e "level text '$(cd "$T/q-bad3" && pwd)/low.md' holds the unknown placeholder {ROOT}"; then
  pass "render: a placeholder the text writes and the script does not know is still refused by its name, whatever the paths hold"
else
  fail "render: a placeholder the text writes and the script does not know is still refused by its name, whatever the paths hold" "rc=$RC_UNKNOWN $OUT_UNKNOWN"
fi

# --- render --references -----------------------------------------------------

# The fixture low text names the high text, which names the benchmark file.
REFS=$T/data/refs/quality
printf '# Task\nWork.\n' > "$T/refs.md"
run render "$T/refs.md" low --task-data "$T/data/refs" --references "$REFS"
WANT_OUT="render=added low
reference=$REFS/low.md
reference=$REFS/high.md
reference=$REFS/benchmark.md"
WANT_HIGH=$(sed -e "s|{QUALITY}|$REFS|g" -e "s|{TASK_DATA}|$T/data/refs|g" "$Q/high.md")
WANT_LOW=$(sed -e "s|{QUALITY}|$REFS|g" "$Q/low.md")
if [ "$RC" -eq 0 ] && [ "$OUT" = "$WANT_OUT" ] \
    && [ "$(tail -n 1 "$T/refs.md")" = "If the code touches more, follow \`$REFS/high.md\`." ] \
    && [ "$(cat "$REFS/high.md")" = "$WANT_HIGH" ] && cmp -s "$REFS/benchmark.md" "$Q/benchmark.md" \
    && [ "$(cat "$REFS/low.md")" = "$WANT_LOW" ] \
    && [ "$(find "$REFS" -type f | sort | tr '\n' ' ')" = "$REFS/benchmark.md $REFS/high.md $REFS/low.md " ] \
    && ! grep -q -F -e "$QABS" "$T/refs.md" "$REFS/high.md" "$REFS/low.md"; then
  pass "render: --references copies the files a text names, those they name in turn and the level's own text, filled in, and the section names the copies"
else
  fail "render: --references copies the files a text names, those they name in turn and the level's own text, filled in, and the section names the copies" "rc=$RC
$OUT$ERR
$(cat "$T/refs.md")
$(find "$T/data/refs" -type f 2>/dev/null)"
fi

# A copy left by an earlier run is replaced, and a leading attribution block
# travels with a copy.
mkdir -p "$T/q-ref-header"
cp "$Q/low.md" "$Q/benchmark.md" "$T/q-ref-header/"
{
  printf '%s\n' '<!-- Adapted from upstream/skills/example/SKILL.md' 'License: MIT -->'
  cat "$Q/high.md"
} > "$T/q-ref-header/high.md"
printf '# Task\nWork.\n' > "$T/refs-again.md"
printf 'left by an earlier run\n' > "$REFS/high.md"
OUT=$(CORTEX_QUALITY_DIR=$T/q-ref-header "$BASH" "$CQ" render "$T/refs-again.md" low --task-data "$T/data/refs" --references "$REFS" 2>&1)
RC=$?
if [ "$RC" -eq 0 ] && [ "$(sed -n '1p' "$REFS/high.md")" = '<!-- Adapted from upstream/skills/example/SKILL.md' ] \
    && grep -q -F -x -e "- Write \`$T/data/refs/evidence.md\`." "$REFS/high.md" \
    && ! grep -q -e 'left by an earlier run' -e '[{][A-Z_]*[}]' <<<"$(placed "$REFS/high.md")"; then
  pass "render: a copy replaces one left by an earlier run and keeps the text's leading comment block"
else
  fail "render: a copy replaces one left by an earlier run and keeps the text's leading comment block" "rc=$RC $OUT
$(cat "$REFS/high.md")"
fi

run render "$T/refs.md" high --task-data "$T/data/refs" --references "$T/data/refs-present/quality"
OUT_PRESENT=$OUT
printf '# Task\nWork.\n' > "$T/refs-off.md"
run render "$T/refs-off.md" off --references "$T/data/refs-off/quality"
printf '# Task\nWork.\n' > "$T/refs-none.md"
OUT_NONE=$(CORTEX_QUALITY_DIR=$T/elsewhere/texts "$BASH" "$CQ" render "$T/refs-none.md" low 2>&1)
if has_line "$OUT_PRESENT" "render=present low" && [ ! -e "$T/data/refs-present" ] \
    && has_line "$OUT" "render=off" && [ ! -e "$T/data/refs-off" ] \
    && [ "$OUT_NONE" = "render=added low" ]; then
  pass "render: nothing is copied when a section is already there, under off, or without --references"
else
  fail "render: nothing is copied when a section is already there, under off, or without --references" "$OUT_PRESENT
$OUT
$OUT_NONE"
fi

ok=1 detail=
expect_references_error() {  # <label> <quality-dir> <references> [render args...]
  local label=$1 qdir=$2 refs=$3 out rc
  shift 3
  printf '# Task\nWork.\n' > "$T/refs-err.md"
  cp "$T/refs-err.md" "$T/refs-err.orig"
  out=$(CORTEX_QUALITY_DIR=$qdir "$BASH" "$CQ" render "$T/refs-err.md" low --references "$refs" "$@" 2>&1)
  rc=$?
  if [ "$rc" -ne 2 ] || ! cmp -s "$T/refs-err.md" "$T/refs-err.orig" || [ -e "$T/data/refs-err" ] \
      || ! printf '%s\n' "$out" | grep -q '^cortex-quality: '; then
    ok=0
    detail="$detail
$label: rc=$rc $out $(find "$T/data/refs-err" 2>/dev/null)"
  fi
}
ERR_REFS=$T/data/refs-err/quality
expect_references_error "a relative folder" "$Q" data/refs-err/quality --task-data "$T/data/refs-err"
expect_references_error "{TASK_DATA} in a named file without --task-data" "$Q" "$ERR_REFS"
# shellcheck disable=SC2016 # The backticks and braces are level text.
{
  mkdir -p "$T/q-ref1" "$T/q-ref2" "$T/q-ref3" "$T/q-ref4" "$T/q-ref5"
  cp "$Q/low.md" "$Q/high.md" "$T/q-ref1/"
  printf '# Quality: low\nSee `{QUALITY}/sub/notes.md`.\n' > "$T/q-ref2/low.md"
  printf '# Quality: low\nSee the files in `{QUALITY}`.\n' > "$T/q-ref3/low.md"
  printf '# Quality: low\nSee `{QUALITY}/notes.md`.\n' > "$T/q-ref4/low.md"
  printf 'Read {ROOT}/elsewhere.\n' > "$T/q-ref4/notes.md"
  printf '# Quality: low\nSee `{QUALITY}/.hidden`.\n' > "$T/q-ref5/low.md"
  printf 'hidden\n' > "$T/q-ref5/.hidden"
}
expect_references_error "a file named by a named file is missing" "$T/q-ref1" "$ERR_REFS" --task-data "$T/data/refs-err"
expect_references_error "a name with a folder in it" "$T/q-ref2" "$ERR_REFS"
expect_references_error "{QUALITY} with no file under it" "$T/q-ref3" "$ERR_REFS"
expect_references_error "an unknown placeholder in a named file" "$T/q-ref4" "$ERR_REFS"
expect_references_error "a hidden file" "$T/q-ref5" "$ERR_REFS"
# A folder that is a file, and one that is the quality folder itself, are
# refused too; neither can be checked for "nothing was created".
printf 'a file\n' > "$T/refs-is-a-file"
printf '# Task\nWork.\n' > "$T/refs-err.md"
OUT_FILE=$("$BASH" "$CQ" render "$T/refs-err.md" low --task-data "$T/data/refs" --references "$T/refs-is-a-file" 2>&1)
RC_FILE=$?
OUT_SELF=$("$BASH" "$CQ" render "$T/refs-err.md" low --task-data "$T/data/refs" --references "$Q" 2>&1)
RC_SELF=$?
if [ "$ok" -eq 1 ] && [ "$RC_FILE" -eq 2 ] && [ "$RC_SELF" -eq 2 ] && cmp -s "$T/refs-err.md" "$T/refs-err.orig" \
    && cmp -s "$Q/high.md" "$QR/high.md"; then
  pass "render: a name --references cannot copy is an error that writes nothing"
else
  fail "render: a name --references cannot copy is an error that writes nothing" "$detail
rc=$RC_FILE $OUT_FILE
rc=$RC_SELF $OUT_SELF"
fi

# --- check -----------------------------------------------------------------

R=$T/evidence-repo
new_repo "$R"
printf 'a\nb\nc\nd\ne\nf\ng\nh\ni\nj\n' > "$R/lib.txt"
printf 'one\n' > "$R/other.txt"
commit_all "$R" base
g "$R" checkout -q -b feature
printf 'a\nb\nc\nd\ne\nf\ng\nh\ni\nJ\n' > "$R/lib.txt"
commit_all "$R" "feature change"
C1=$(g "$R" rev-parse HEAD)
# The evidence file sits in a folder of its own: check looks for a copy of the
# level text in quality/ beside it, and here there is none.
mkdir -p "$T/task"
E=$T/task/evidence.md

write_evidence() {  # <commit> [extra lines...]
  local c=$1
  shift
  {
    echo "# Evidence"
    echo "blast-radius | pass | $c | grep -rn lib.txt ."
    echo "- safety-fact | pass | $c | bash tests/lib.test.sh | tee out.log"
    echo "rollback | n/a: nothing to roll back, the change is a text edit"
    for line in "$@"; do
      echo "$line"
    done
  } > "$E"
}

write_evidence "$C1"
run check "$E" --level high --base main --repo "$R"
if [ "$RC" -eq 0 ] && has_line "$OUT" "item=blast-radius fresh at $C1" \
    && has_line "$OUT" "item=rollback n/a: nothing to roll back, the change is a text edit" \
    && has_line "$OUT" "verdict=pass: 2 fresh, 1 n/a"; then
  pass "check: fresh evidence for every required item passes, and n/a passes"
else
  fail "check: fresh evidence for every required item passes, and n/a passes" "rc=$RC
$OUT$ERR"
fi

write_evidence "$C1" "twice-run | fail | $C1 | bash tests/twice.test.sh"
run check "$E" --level high --base main --repo "$R"
OUT_FAIL=$OUT RC_FAIL=$RC
write_evidence "$C1" "twice-run | unproven | $C1 | not run: no second database"
run check "$E" --level high --base main --repo "$R"
if [ "$RC_FAIL" -eq 1 ] && has_line "$OUT_FAIL" "item=twice-run failed at $C1: bash tests/twice.test.sh" \
    && printf '%s\n' "$OUT_FAIL" | grep -q '^verdict=fail: 1 failed' \
    && [ "$RC" -eq 1 ] && has_line "$OUT" "item=twice-run unproven at $C1: not run: no second database"; then
  pass "check: a failed or unproven item is reported and the exit status is non-zero"
else
  fail "check: a failed or unproven item is reported and the exit status is non-zero" "rc=$RC_FAIL
$OUT_FAIL
rc=$RC
$OUT"
fi

write_evidence "$C1"
printf 'a\nb\nc\nd\ne\nf\ng\nh\nI\nJ\n' > "$R/lib.txt"
commit_all "$R" "a later change"
C2=$(g "$R" rev-parse HEAD)
run check "$E" --level high --base main --repo "$R"
OUT_STALE=$OUT RC_STALE=$RC
write_evidence "$C1" "blast-radius | pass | $C2 | grep -rn lib.txt ." "safety-fact | pass | $C2 | bash tests/lib.test.sh"
run check "$E" --level high --base main --repo "$R"
if [ "$RC_STALE" -eq 1 ] \
    && has_line "$OUT_STALE" "item=blast-radius stale at $C1: the branch diff changed since this commit" \
    && has_line "$OUT_STALE" "item=safety-fact stale at $C1: the branch diff changed since this commit" \
    && [ "$RC" -eq 0 ] && has_line "$OUT" "item=blast-radius fresh at $C2"; then
  pass "check: a later commit makes earlier evidence stale; a rerun line after it is fresh"
else
  fail "check: a later commit makes earlier evidence stale; a rerun line after it is fresh" "rc=$RC_STALE
$OUT_STALE
rc=$RC
$OUT"
fi

write_evidence "$C2"
g "$R" checkout -q main
printf 'two\n' > "$R/other.txt"
commit_all "$R" "main moves on"
g "$R" checkout -q feature
g "$R" rebase -q main
C3=$(g "$R" rev-parse HEAD)
run check "$E" --level high --base main --repo "$R"
if [ "$C3" != "$C2" ] && [ "$RC" -eq 0 ] && has_line "$OUT" "item=safety-fact fresh at $C2"; then
  pass "check: the same patch after a rebase is still fresh"
else
  fail "check: the same patch after a rebase is still fresh" "rc=$RC
$OUT$ERR"
fi

ok=1 detail=
for extra in "blast-radius | stale | $C2 | grep -rn lib.txt ." "blast-radius | pass | 0123456789abcdef0123456789abcdef01234567 | grep -rn lib.txt ."; do
  write_evidence "$C3" "$extra"
  run check "$E" --level high --base main --repo "$R"
  if [ "$RC" -ne 1 ] || ! printf '%s\n' "$OUT" | grep -q '^item=blast-radius stale at '; then
    ok=0
    detail="$detail
$extra: rc=$RC $OUT"
  fi
done
if [ "$ok" -eq 1 ]; then
  pass "check: evidence marked stale, or at a commit that does not exist, is stale"
else
  fail "check: evidence marked stale, or at a commit that does not exist, is stale" "$detail"
fi

{
  echo "blast-radius | pass | $C3 | grep -rn lib.txt ."
} > "$E"
run check "$E" --level high --base main --repo "$R"
OUT_MISS=$OUT RC_MISS=$RC
run check "$T/task/no-evidence.md" --level high --base main --repo "$R"
OUT_ABSENT=$OUT RC_ABSENT=$RC
run check "$T/task/no-evidence.md" --level standard --base main --repo "$R"
if [ "$RC_MISS" -eq 1 ] && has_line "$OUT_MISS" "item=safety-fact missing" \
    && has_line "$OUT_MISS" "item=rollback missing" \
    && printf '%s\n' "$OUT_MISS" | grep -q '^verdict=fail: .* 2 missing' \
    && [ "$RC_ABSENT" -eq 1 ] && has_line "$OUT_ABSENT" "item=blast-radius missing" \
    && [ "$RC" -eq 0 ] && has_line "$OUT" "verdict=pass: no evidence required at standard and no evidence file"; then
  pass "check: a required item without a line, or no evidence file, is reported missing"
else
  fail "check: a required item without a line, or no evidence file, is reported missing" "rc=$RC_MISS
$OUT_MISS
rc=$RC_ABSENT
$OUT_ABSENT
rc=$RC
$OUT"
fi

ok=1 detail=
while IFS= read -r bad; do
  write_evidence "$C3" "$bad"
  run check "$E" --level high --base main --repo "$R"
  if [ "$RC" -ne 1 ] || ! printf '%s\n' "$OUT" | grep -q '^line=[0-9]* unreadable: '; then
    ok=0
    detail="$detail
'$bad': rc=$RC $OUT"
  fi
done <<'EOF'
All checks passed.
twice-run | ok | 0123456789abcdef | ran it
twice-run | pass | HEAD | ran it
twice-run | pass | abc | ran it
twice-run | pass | 0123456789abcdef |
twice-run | pass
shape | n/a:
EOF
if [ "$ok" -eq 1 ]; then
  pass "check: an unreadable evidence line is reported and fails the check, never counted as passed"
else
  fail "check: an unreadable evidence line is reported and fails the check, never counted as passed" "$detail"
fi

ok=1 detail=
for args in "--level high --repo $R" "--base main --repo $R" "--level high --base no-such-ref --repo $R" "--level high --base main --repo $T/not-a-repo"; do
  # shellcheck disable=SC2086 # Deliberate split of the argument list.
  run check "$E" $args
  if [ "$RC" -ne 2 ]; then
    ok=0
    detail="$detail
$args: rc=$RC $OUT$ERR"
  fi
done
if [ "$ok" -eq 1 ]; then
  pass "check: a missing level or base, an unknown base or a non-repository is a usage error"
else
  fail "check: a missing level or base, an unknown base or a non-repository is a usage error" "$detail"
fi

# --- check: the text the worker was given -------------------------------------

# A task's data folder as a launch leaves it: render --references has put the
# level's text and the files it names into quality/ beside the evidence file.
given_task() {  # <name> <level> <quality-dir> - sets TD
  TD=$T/data/$1
  mkdir -p "$TD"
  printf '# Task\nWork.\n' > "$TD/brief.md"
  CORTEX_QUALITY_DIR=$3 "$BASH" "$CQ" render "$TD/brief.md" "$2" --task-data "$TD" --references "$TD/quality" > "$TD/render.out" 2>&1
}
check_given() {  # <quality-dir> <level> [evidence file] - sets OUT and RC
  OUT=$(CORTEX_QUALITY_DIR=$1 "$BASH" "$CQ" check "${3:-$TD/evidence.md}" --level "$2" --base main --repo "$R" 2>&1)
  RC=$?
}

# After the launch the stored high text asks for one more item.
QL=$T/quality-later
mkdir -p "$QL"
cp "$Q/rules.default" "$Q/low.md" "$Q/standard.md" "$Q/benchmark.md" "$QL/"
sed 's/^Evidence items: .*/Evidence items: blast-radius, safety-fact, rollback, twice-run/' "$Q/high.md" > "$QL/high.md"
QLABS=$(cd "$QL" && pwd)

given_task given high "$Q"
{
  echo "blast-radius | pass | $C3 | grep -rn lib.txt ."
  echo "safety-fact | pass | $C3 | bash tests/lib.test.sh"
  echo "rollback | n/a: nothing to roll back"
} > "$TD/evidence.md"
cp "$TD/evidence.md" "$E"
check_given "$Q" high
OUT_SAME=$OUT RC_SAME=$RC
check_given "$QL" high
OUT_COPY=$OUT RC_COPY=$RC
check_given "$QL" high "$E"
if [ "$RC_SAME" -eq 0 ] && has_line "$OUT_SAME" "text=$TD/quality/high.md" && ! printf '%s\n' "$OUT_SAME" | grep -q '^note=' \
    && [ "$RC_COPY" -eq 0 ] && has_line "$OUT_COPY" "text=$TD/quality/high.md" \
    && has_line "$OUT_COPY" "verdict=pass: 2 fresh, 1 n/a" && ! has_line "$OUT_COPY" "item=twice-run missing" \
    && [ "$RC" -eq 1 ] && has_line "$OUT" "text=$QLABS/high.md" && has_line "$OUT" "item=twice-run missing"; then
  pass "check: the required items are read from the copy of the level text beside the evidence file, and the text read is named; without a copy the stored text is read"
else
  fail "check: the required items are read from the copy of the level text beside the evidence file, and the text read is named; without a copy the stored text is read" "rc=$RC_SAME
$OUT_SAME
rc=$RC_COPY
$OUT_COPY
rc=$RC
$OUT"
fi

if has_line "$OUT_COPY" "note=the stored text for high names other evidence items (blast-radius safety-fact rollback twice-run) than this copy (blast-radius safety-fact rollback)"; then
  pass "check: when the stored text names other items than the copy, that is said and the copy still judges"
else
  fail "check: when the stored text names other items than the copy, that is said and the copy still judges" "$OUT_COPY"
fi

# The level a task is launched at has a copy too: here standard, whose stored
# text later asks for more.
QS=$T/quality-standard
mkdir -p "$QS" "$T/quality-standard-later"
cp "$Q/rules.default" "$Q/low.md" "$Q/high.md" "$Q/benchmark.md" "$QS/"
cp "$Q/rules.default" "$Q/low.md" "$Q/high.md" "$Q/benchmark.md" "$T/quality-standard-later/"
{ cat "$Q/standard.md"; echo "Evidence items: verification"; } > "$QS/standard.md"
{ cat "$Q/standard.md"; echo "Evidence items: verification, regression"; } > "$T/quality-standard-later/standard.md"
given_task given-standard standard "$QS"
echo "verification | pass | $C3 | bash tests/lib.test.sh" > "$TD/evidence.md"
check_given "$T/quality-standard-later" standard
if grep -q -F -x -e "reference=$TD/quality/standard.md" "$TD/render.out" \
    && [ "$RC" -eq 0 ] && has_line "$OUT" "text=$TD/quality/standard.md" && has_line "$OUT" "verdict=pass: 1 fresh, 0 n/a" \
    && has_line "$OUT" "note=the stored text for standard names other evidence items (verification regression) than this copy (verification)"; then
  pass "check: the level a task was launched at is copied too, so a task launched at standard is judged by its own text"
else
  fail "check: the level a task was launched at is copied too, so a task launched at standard is judged by its own text" "$(cat "$TD/render.out")
rc=$RC
$OUT"
fi

# An edited copy cannot be told from an older text: it is read as it stands,
# and the difference from the stored text is reported.
given_task given-edited high "$Q"
sed 's/^Evidence items: .*/Evidence items: blast-radius/' "$TD/quality/high.md" > "$TD/high.edited"
mv "$TD/high.edited" "$TD/quality/high.md"
echo "blast-radius | pass | $C3 | grep -rn lib.txt ." > "$TD/evidence.md"
check_given "$Q" high
if [ "$RC" -eq 0 ] && has_line "$OUT" "verdict=pass: 1 fresh, 0 n/a" \
    && has_line "$OUT" "note=the stored text for high names other evidence items (blast-radius safety-fact rollback) than this copy (blast-radius)"; then
  pass "check: an edited copy is read as it stands, and the report says that the stored text names other items"
else
  fail "check: an edited copy is read as it stands, and the report says that the stored text names other items" "rc=$RC
$OUT"
fi

# A copy that is no longer a level text, or is not a regular file, is an
# error: the verdict is never handed to another list in silence.
ok=1 detail=
given_task given-broken high "$Q"
cp "$E" "$TD/evidence.md"
sed '1d' "$TD/quality/high.md" > "$TD/high.broken"
mv "$TD/high.broken" "$TD/quality/high.md"
check_given "$Q" high
{ [ "$RC" -eq 2 ] && printf '%s' "$OUT" | grep -q -F -e "$TD/quality/high.md"; } || { ok=0; detail="no heading: rc=$RC $OUT"; }
rm -f "$TD/quality/high.md"
mkdir "$TD/quality/high.md"
check_given "$Q" high
{ [ "$RC" -eq 2 ] && printf '%s' "$OUT" | grep -q -F -e "'$TD/quality/high.md', where the copy of the level text belongs, is not a regular file"; } \
  || { ok=0; detail="$detail
a folder: rc=$RC $OUT"; }
rmdir "$TD/quality/high.md"
ln -s "$Q/high.md" "$TD/quality/high.md"
check_given "$Q" high
{ [ "$RC" -eq 2 ] && printf '%s' "$OUT" | grep -q -F -e "is not a regular file"; } || { ok=0; detail="$detail
a link: rc=$RC $OUT"; }
if [ "$ok" -eq 1 ]; then
  pass "check: a copy that is no longer a level text, a folder or a link in its place, is an error, not a fall back to the stored text"
else
  fail "check: a copy that is no longer a level text, a folder or a link in its place, is an error, not a fall back to the stored text" "$detail"
fi

# With a copy, the stored text is not needed at all.
given_task given-alone high "$Q"
cp "$E" "$TD/evidence.md"
check_given "$T/no-such-quality-folder" high
OUT_ALONE=$OUT RC_ALONE=$RC
check_given "$T/no-such-quality-folder" high "$E"
if [ "$RC_ALONE" -eq 0 ] && has_line "$OUT_ALONE" "verdict=pass: 2 fresh, 1 n/a" && ! printf '%s\n' "$OUT_ALONE" | grep -q '^note=' \
    && [ "$RC" -eq 2 ]; then
  pass "check: with a copy, a stored text that cannot be read changes nothing; without one it is an error"
else
  fail "check: with a copy, a stored text that cannot be read changes nothing; without one it is an error" "rc=$RC_ALONE
$OUT_ALONE
rc=$RC
$OUT"
fi

# --- check: a level the worker raised -----------------------------------------

# A worker that meets riskier code than its level expected writes one line,
# `raised | <reason>`, into its evidence file. check then judges the file by
# the high text, whatever level its caller names. The fixture's low text names
# the high text, so a task launched at low has a copy of it.
given_task raised low "$Q"
echo "blast-radius | pass | $C3 | grep -rn lib.txt ." > "$TD/evidence.md"
check_given "$Q" low
OUT_BEFORE=$OUT RC_BEFORE=$RC
{
  echo "blast-radius | pass | $C3 | grep -rn lib.txt ."
  echo "raised | the change rewrites the sign-in redirect"
} > "$TD/evidence.md"
check_given "$Q" low
OUT_RAISED=$OUT RC_RAISED=$RC
{
  echo "blast-radius | pass | $C3 | grep -rn lib.txt ."
  echo "- Raised | the change rewrites the sign-in redirect"
  echo "safety-fact | pass | $C3 | bash tests/lib.test.sh"
  echo "rollback | n/a: nothing to roll back"
} > "$TD/evidence.md"
check_given "$Q" low
if [ "$RC_BEFORE" -eq 0 ] && has_line "$OUT_BEFORE" "text=$TD/quality/low.md" \
    && ! grep -q '^raised=' <<<"$(placed_text "$OUT_BEFORE")" \
    && [ "$RC_RAISED" -eq 1 ] && has_line "$OUT_RAISED" "raised=the change rewrites the sign-in redirect" \
    && has_line "$OUT_RAISED" "text=$TD/quality/high.md" && has_line "$OUT_RAISED" "item=safety-fact missing" \
    && has_line "$OUT_RAISED" "item=rollback missing" \
    && [ "$RC" -eq 0 ] && has_line "$OUT" "text=$TD/quality/high.md" \
    && [ "$(printf '%s\n' "$OUT" | sed -n '3p')" = "raised=the change rewrites the sign-in redirect" ] \
    && has_line "$OUT" "verdict=pass: 2 fresh, 1 n/a" \
    && ! grep -q -e '^item=raised' -e '^line=' <<<"$(placed_text "$OUT")"; then
  pass "check: a raise line in the evidence file makes the file a high task's whatever level is named: the high text's items are required, and the line is printed and is no item"
else
  fail "check: a raise line in the evidence file makes the file a high task's whatever level is named: the high text's items are required, and the line is printed and is no item" "rc=$RC_BEFORE
$OUT_BEFORE
rc=$RC_RAISED
$OUT_RAISED
rc=$RC
$OUT"
fi

# The fixture's standard text does not name the high text, so a task launched
# at standard has no copy of it, and after a raise the stored high text is read.
QSABS=$(cd "$QS" && pwd)
given_task raised-standard standard "$QS"
{
  echo "verification | pass | $C3 | bash tests/lib.test.sh"
  echo "raised | the retry loop can send twice"
} > "$TD/evidence.md"
check_given "$QS" standard
OUT_STORED=$OUT RC_STORED=$RC
check_given "$QS" high
if [ ! -e "$TD/quality/high.md" ] && [ "$RC_STORED" -eq 1 ] \
    && has_line "$OUT_STORED" "raised=the retry loop can send twice" \
    && has_line "$OUT_STORED" "text=$QSABS/high.md" && has_line "$OUT_STORED" "item=blast-radius missing" \
    && has_line "$OUT_STORED" "item=verification fresh at $C3" \
    && [ "$OUT" = "$OUT_STORED" ]; then
  pass "check: after a raise with no copy of the high text beside the evidence file the stored high text is read, and naming high gives the same lines"
else
  fail "check: after a raise with no copy of the high text beside the evidence file the stored high text is read, and naming high gives the same lines" "rc=$RC_STORED
$OUT_STORED
rc=$RC
$OUT"
fi

# A raise needs its reason. One without is unreadable, and the file is still
# judged as high; of several, the last reason given is the one printed.
{
  echo "raised | first thought"
  echo "raised |"
  echo "verification | pass | $C3 | bash tests/lib.test.sh"
} > "$TD/evidence.md"
check_given "$QS" standard
OUT_EMPTY=$OUT RC_EMPTY=$RC
echo "raised |   " > "$TD/evidence.md"
check_given "$QS" standard
OUT_NONE=$OUT RC_NONE=$RC
{
  echo "raised | first thought"
  echo "verification | pass | $C3 | bash tests/lib.test.sh"
  echo "raised | the retry loop can send twice"
} > "$TD/evidence.md"
check_given "$QS" standard
if [ "$RC_EMPTY" -eq 1 ] && has_line "$OUT_EMPTY" "raised=first thought" \
    && has_line "$OUT_EMPTY" "line=2 unreadable: a raise needs a reason, as in 'raised | <reason>'" \
    && [ "$RC_NONE" -eq 1 ] && has_line "$OUT_NONE" "raised=(no reason given)" && has_line "$OUT_NONE" "text=$QSABS/high.md" \
    && has_line "$OUT_NONE" "line=1 unreadable: a raise needs a reason, as in 'raised | <reason>'" \
    && has_line "$OUT" "raised=the retry loop can send twice" && ! grep -q '^line=' <<<"$(placed_text "$OUT")"; then
  pass "check: a raise line needs a reason, one without is unreadable and still makes the file a high task's, and the last reason given is the one printed"
else
  fail "check: a raise line needs a reason, one without is unreadable and still makes the file a high task's, and the last reason given is the one printed" "rc=$RC_EMPTY
$OUT_EMPTY
rc=$RC_NONE
$OUT_NONE
$OUT"
fi

# A sentence about a raise is prose like any other: unreadable, and no raise.
{
  echo "verification | pass | $C3 | bash tests/lib.test.sh"
  echo "raised the level because the retry loop can send twice"
} > "$TD/evidence.md"
check_given "$QS" standard
if [ "$RC" -eq 1 ] && has_line "$OUT" "text=$TD/quality/standard.md" && ! grep -q '^raised=' <<<"$(placed_text "$OUT")" \
    && printf '%s\n' "$OUT" | grep -q '^line=2 unreadable: expected '; then
  pass "check: a sentence that starts with the word is not a raise line: it is unreadable and the level stays"
else
  fail "check: a sentence that starts with the word is not a raise line: it is unreadable and the level stays" "rc=$RC
$OUT"
fi

# The word is the raise line's, so no level text may name an item by it.
QRV=$T/quality-reserved
mkdir -p "$QRV"
cp "$Q/rules.default" "$Q/low.md" "$Q/standard.md" "$Q/benchmark.md" "$QRV/"
sed 's/^Evidence items: .*/Evidence items: blast-radius, raised/' "$Q/high.md" > "$QRV/high.md"
check_given "$QRV" high "$E"
if [ "$RC" -eq 2 ] && printf '%s' "$OUT" | grep -q -F -e "'raised' is the word of a raise line"; then
  pass "check: a level text that names raised as an evidence item is refused"
else
  fail "check: a level text that names raised as an evidence item is refused" "rc=$RC
$OUT"
fi
write_evidence "$C3"

# --- level texts with a leading attribution block ---------------------------

QH=$T/quality-header
mkdir -p "$QH"
cp "$Q/rules.default" "$Q/low.md" "$Q/standard.md" "$Q/high.md" "$Q/benchmark.md" "$QH/"
ok=1 detail=
render_with() {  # <level> <instruction file> - renders from $QH
  printf '# Task\nWork.\n' > "$2"
  CORTEX_QUALITY_DIR=$QH "$BASH" "$CQ" render "$2" "$1" --task-data "$T/data/hdr" > /dev/null 2>&1
}
render_with high "$T/hdr-without.md"
{
  printf '%s\n' '<!-- Adapted from upstream/skills/example/SKILL.md' \
    '# not a heading, inside the comment' \
    'Evidence items: bogus' \
    'License: MIT -->' '' '   '
  cat "$Q/high.md"
} > "$QH/high.md"
render_with high "$T/hdr-with.md"
cp "$Q/low.md" "$QH/low.md"
render_with low "$T/hdr-low-without.md"
{
  printf '%s\n' '<!-- Adapted from upstream/skills/example/SKILL.md, MIT -->'
  cat "$Q/low.md"
} > "$QH/low.md"
render_with low "$T/hdr-low-with.md"
if ! cmp -s "$T/hdr-without.md" "$T/hdr-with.md" || ! cmp -s "$T/hdr-low-without.md" "$T/hdr-low-with.md" \
    || grep -q -e 'Adapted from' -e 'bogus' <<<"$(placed "$T/hdr-with.md" "$T/hdr-low-with.md")"; then
  ok=0
  detail="$(cat "$T/hdr-with.md")
$(cat "$T/hdr-low-with.md")"
fi
OUT=$(CORTEX_QUALITY_DIR=$QH "$BASH" "$CQ" check "$T/task/no-evidence.md" --level high --base main --repo "$R" 2>&1)
OUT_PLACED=${OUT//"$T"/<tmp>}
if [ "$ok" -eq 1 ] && has_line "$OUT" "item=blast-radius missing" && has_line "$OUT" "item=rollback missing" \
    && ! grep -q 'bogus' <<<"$OUT_PLACED"; then
  pass "render: a leading comment block is skipped, so the section is the same as without it"
else
  fail "render: a leading comment block is skipped, so the section is the same as without it" "$detail
$OUT"
fi

mkdir -p "$T/quality-open"
{
  printf '%s\n' '<!-- Adapted from upstream/skills/example/SKILL.md' 'License: MIT'
  cat "$Q/low.md"
} > "$T/quality-open/low.md"
printf '# Task\nWork.\n' > "$T/open.md"
cp "$T/open.md" "$T/open.orig"
run_open=$(CORTEX_QUALITY_DIR=$T/quality-open "$BASH" "$CQ" render "$T/open.md" low 2>&1)
rc_open=$?
if [ "$rc_open" -eq 2 ] && cmp -s "$T/open.md" "$T/open.orig" \
    && printf '%s' "$run_open" | grep -q "opens a comment on line 1 that no line closes with '-->'"; then
  pass "render: a leading comment that never closes is refused with a clear message"
else
  fail "render: a leading comment that never closes is refused with a clear message" "rc=$rc_open $run_open"
fi

# --- no model, agent or network program is started --------------------------

STUBS=$T/stubs
mkdir -p "$STUBS"
: > "$T/stub.log"
for name in claude codex opencode pi omp gemini cursor-agent cursor grok kimi agy muse rovo acli devin commandcode polytoken cortex kiro kiro-cli hermes abacusai no-mistakes gh gh-axi curl wget ssh nc python3 node; do
  printf '#!/bin/sh\necho %s >> "%s"\nexit 1\n' "$name" "$T/stub.log" > "$STUBS/$name"
  chmod +x "$STUBS/$name"
done
printf '# Task\nRotate a password.\n' > "$T/no-start.md"
write_evidence "$C3"
(
  PATH=$STUBS:$PATH
  export PATH CORTEX_PRIVATE_DIR=$P
  "$BASH" "$CQ" resolve --home-id main --project core
  "$BASH" "$CQ" declared "$T/no-start.md"
  "$BASH" "$CQ" floor --diff main..feature --repo "$R"
  "$BASH" "$CQ" render "$T/no-start.md" off
  "$BASH" "$CQ" render "$T/no-start.md" high --task-data "$T/data/no-start"
  "$BASH" "$CQ" render "$T/no-start.md" low
  "$BASH" "$CQ" check "$E" --level high --base main --repo "$R"
  "$BASH" "$CQ" --help
) > "$T/no-start.out" 2>&1
if [ ! -s "$T/stub.log" ] && grep -q '^verdict=pass' "$T/no-start.out"; then
  pass "no subcommand starts a model, an agent or a network program"
else
  fail "no subcommand starts a model, an agent or a network program" "started: $(tr '\n' ' ' < "$T/stub.log")
$(cat "$T/no-start.out")"
fi

run --help
if [ "$RC" -eq 0 ] && printf '%s\n' "$OUT" | grep -q '^Usage: cortex-quality.sh resolve'; then
  pass "help: --help prints the usage"
else
  fail "help: --help prints the usage" "$OUT$ERR"
fi

# The provenance record maps pstack files to this script; its header, which
# --help prints, names each of them with a full commit id, the copyright line
# and the notice file, as the record's own texts do.
record=$ROOT/cortex/provenance/pstack.json
detail=
upstreams=$(jq -r '.files[] | select(.local | index("cortex/bin/cortex-quality.sh")) | .path' "$record")
[ -n "$upstreams" ] || detail="the provenance record maps no pstack file to the script"
for want in $upstreams "$(jq -r .license.copyright "$record")" "$(jq -r .license.notice "$record")"; do
  printf '%s\n' "$OUT" | grep -q -F -e "$want" || detail="$detail
the header does not name: $want"
done
printf '%s\n' "$OUT" | grep -q -E '(^|[^0-9a-f])[0-9a-f]{40}([^0-9a-f]|$)' || detail="$detail
the header names no full commit id"
if [ "$RC" -eq 0 ] && [ -z "$detail" ]; then
  pass "help: the header names the pstack material the provenance record maps to the script"
else
  fail "help: the header names the pstack material the provenance record maps to the script" "$detail"
fi

echo "$((CASES - FAILS)) of $CASES cases passed"
[ "$FAILS" -eq 0 ]
