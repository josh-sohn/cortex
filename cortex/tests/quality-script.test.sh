#!/usr/bin/env bash
# quality-script.test.sh - behavior of cortex/bin/cortex-quality.sh through its
# command line: resolve, floor --text, floor --diff, render and check.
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
high word auth sign[ -]?in|passwords?
high word money payments?
high word auth-word auth
standard word code bugs?|crash(es)?
low word docs docs|typos?
benchmark word speed faster|latency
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

# --- floor --text ----------------------------------------------------------

text "$T/docs.txt" "Fix the typo in the docs for the export command."
run floor --text "$T/docs.txt"
OUT_FIX=$OUT
OUT_REAL=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/docs.txt" 2>&1)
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
if has_line "$OUT_FIX" "level=low" && has_line "$OUT_REAL" "level=low" \
    && has_line "$OUT_DIFF" "level=low" && has_line "$OUT_DIFF" "low-files=2"; then
  pass "floor: a documentation task and a documentation-only diff are low"
else
  fail "floor: a documentation task and a documentation-only diff are low" "$OUT_FIX
$OUT_REAL
$OUT_DIFF"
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

text "$T/bug.txt" "Fix the crash in the CSV parser when a row is empty."
run floor --text "$T/bug.txt"
OUT_A=$OUT
text "$T/plain.txt" "Add a column picker to the report view."
run floor --text "$T/plain.txt"
OUT_B=$OUT
text "$T/bug-docs.txt" "Fix the crash in the parser and update the docs."
run floor --text "$T/bug-docs.txt"
OUT_C=$OUT
OUT_D=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/bug-docs.txt" 2>&1)
if has_line "$OUT_A" "level=standard" && has_line "$OUT_B" "level=standard" \
    && has_line "$OUT_C" "level=standard" && has_line "$OUT_D" "level=standard"; then
  pass "floor: an ordinary bug fix, an unmatched task and a fix with a docs update are standard"
else
  fail "floor: an ordinary bug fix, an unmatched task and a fix with a docs update are standard" "$OUT_A
$OUT_B
$OUT_C
$OUT_D"
fi

ok=1 detail=
while IFS='|' read -r label sentence; do
  text "$T/category.txt" "$sentence"
  out=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/category.txt" 2>&1)
  if ! has_line "$out" "level=high" || ! printf '%s\n' "$out" | grep -q "^match=high word $label: "; then
    ok=0
    detail="$detail
$label: $sentence
$out"
  fi
done <<'EOF'
authentication|Rework the sign-in flow for accounts with expired passwords.
authorization|Let editors change permissions on shared folders.
security|Rotate the signing keys used for webhook payloads.
money|Round invoice totals to the minor unit of each currency.
migration|Add a migration that renames the email column.
concurrency|Fix the race condition between the two writers.
retries|Make the delivery idempotent across retries.
caches|Invalidate the profile cache when the avatar changes.
public-contract|Remove a field from the public API response.
shared-infrastructure|Move the queue to the shared database cluster.
deployment|Deploy the new worker to the production servers.
ci-and-deployment-files|Pin the base image named in the Dockerfile.
data-loss|Purge archived records older than the retention window.
EOF
if [ "$ok" -eq 1 ]; then
  pass "rules.default: each high-risk category of its word rules raises a task to high"
else
  fail "rules.default: each high-risk category of its word rules raises a task to high" "$detail"
fi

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

text "$T/speed.txt" "Make the docs search faster; cut its latency in half."
run floor --text "$T/speed.txt"
LEVEL=$(value "$OUT" level)
printf '# Task\nMake it faster.\n' > "$T/speed-instr.md"
run render "$T/speed-instr.md" "$LEVEL" --task-data "$T/data/speed"
OUT_REAL=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/speed.txt" 2>&1)
if [ "$LEVEL" = standard ] && has_line "$OUT_REAL" "benchmark=yes" \
    && grep -F -q -e "$QABS/benchmark.md" "$T/speed-instr.md"; then
  pass "floor: a speed claim sets benchmark=yes and a floor that is never low, and the text of that level carries the benchmark pointer"
else
  fail "floor: a speed claim sets benchmark=yes and a floor that is never low, and the text of that level carries the benchmark pointer" "level=$LEVEL
$OUT_REAL
$(cat "$T/speed-instr.md")"
fi

text "$T/raise.txt" "Fix the typo in the docs." "- Quality: high - the docs page is generated from the payment schema"
run floor --text "$T/raise.txt"
if has_line "$OUT" "level=high" && has_line "$OUT" "floor=low" && has_line "$OUT" "declared=high" \
    && has_line "$OUT" "reason=the docs page is generated from the payment schema" \
    && ! printf '%s\n' "$OUT" | grep -q "^match=high"; then
  pass "floor: a Quality: line raises the level, and its reason never sets the floor"
else
  fail "floor: a Quality: line raises the level, and its reason never sets the floor" "$OUT"
fi

text "$T/lower.txt" "Rename the password field label on the settings page." "Quality: standard - only the visible label text changes"
run floor --text "$T/lower.txt"
if has_line "$OUT" "level=standard" && has_line "$OUT" "floor=high" \
    && has_line "$OUT" "reason=only the visible label text changes"; then
  pass "floor: a Quality: line with a reason lowers the level and records the reason"
else
  fail "floor: a Quality: line with a reason lowers the level and records the reason" "$OUT"
fi

text "$T/lower-bare.txt" "Rename the password field label." "**Quality:** low"
run floor --text "$T/lower-bare.txt"
if has_line "$OUT" "level=high" && has_line "$OUT" "declared=low" \
    && has_line "$OUT" "note=declared low ignored: lowering below the high floor needs a reason"; then
  pass "floor: lowering below the floor without a reason keeps the floor and says so"
else
  fail "floor: lowering below the floor without a reason keeps the floor and says so" "$OUT"
fi

ok=1 detail=
for decl in "Quality: medium - why" "Quality: high because of auth" "Quality: high -" "Quality:"; do
  text "$T/bad-decl.txt" "Fix a typo." "$decl"
  run floor --text "$T/bad-decl.txt"
  if [ "$RC" -ne 2 ] || [ -z "$ERR" ]; then
    ok=0
    detail="$detail
'$decl': rc=$RC $OUT $ERR"
  fi
done
text "$T/bad-decl.txt" "Quality: high - one" "Quality: low - two"
run floor --text "$T/bad-decl.txt"
if [ "$ok" -eq 1 ] && [ "$RC" -eq 2 ] && printf '%s' "$ERR" | grep -q "2 Quality: lines"; then
  pass "floor: a malformed or repeated Quality: line is an error"
else
  fail "floor: a malformed or repeated Quality: line is an error" "$detail
rc=$RC $ERR"
fi

cat > "$T/scoped.md" <<'EOF'
# Task
## Captain's intent
Fix the typo in the docs.

```
# a shell comment, not a heading
```

## Firstmate spec
Keep it small.

# Rules
Never touch a password or a payment.

# Quality: high
Follow the sign-in checks.
EOF
run floor --text "$T/scoped.md"
if has_line "$OUT" "level=low" && has_line "$OUT" "scope=task-section"; then
  pass "floor: only the # Task section of an instruction file counts, fences included"
else
  fail "floor: only the # Task section of an instruction file counts, fences included" "$OUT$ERR"
fi
sed 's/^# a shell comment, not a heading$/# a password, still in the task/' "$T/scoped.md" > "$T/scoped2.md"
run floor --text "$T/scoped2.md"
if has_line "$OUT" "level=high"; then
  pass "floor: a heading-like line inside a fence does not end the # Task section"
else
  fail "floor: a heading-like line inside a fence does not end the # Task section" "$OUT$ERR"
fi

text "$T/author.txt" "Fix a typo in the docs author list."
run floor --text "$T/author.txt"
OUT_A=$OUT
text "$T/auth.txt" "Fix a typo in the auth docs."
run floor --text "$T/auth.txt"
OUT_B=$OUT
new_repo "$T/backdrop"
printf 'body {}\n' > "$T/backdrop/style.css"
commit_all "$T/backdrop" base
printf 'body { backdrop-filter: none; } /* no backdrop tables here */\n' > "$T/backdrop/style.css"
commit_all "$T/backdrop" change
OUT_C=$("$BASH" "$CQ" floor --diff HEAD~1..HEAD --repo "$T/backdrop" 2>&1)
if has_line "$OUT_A" "level=low" && has_line "$OUT_B" "level=high" && has_line "$OUT_C" "level=standard"; then
  pass "floor: word and line rules match whole words only"
else
  fail "floor: word and line rules match whole words only" "$OUT_A
$OUT_B
$OUT_C"
fi

mkdir -p "$T/private-rules"
printf 'high word internal-ledger ledgers?\n' > "$T/private-rules/quality-rules"
text "$T/ledger.txt" "Update the ledger export."
OUT_WITH=$(CORTEX_PRIVATE_DIR=$T/private-rules "$BASH" "$CQ" floor --text "$T/ledger.txt" 2>&1)
run floor --text "$T/ledger.txt"
if has_line "$OUT_WITH" "level=high" && has_line "$OUT_WITH" "match=high word internal-ledger: ledger" \
    && has_line "$OUT" "level=standard"; then
  pass "floor: private quality-rules add to the default rules"
else
  fail "floor: private quality-rules add to the default rules" "$OUT_WITH
$OUT"
fi

# --- floor --text: the bare file names the path rules know -------------------

# A file name with no dot has no path's shape, so a task text that writes one
# is read by a word rule. Each of the four is shown twice: a diff that changes
# a file of that name is high by a path rule, and a text that writes the name
# is high by the word rule and names no path.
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
  lower=$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')
  for written in "$name" "build/$name" "$lower" "${name}s"; do
    text "$T/bare.txt" "Tidy the $written and nothing else."
    out=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/bare.txt" 2>&1)
    if ! has_line "$out" "level=high" || printf '%s\n' "$out" | grep -q ' named-path ' \
        || [ "$(printf '%s\n' "$out" | grep -c '^match=')" != 1 ] \
        || ! printf '%s\n' "$out" | grep -q -i "^match=high word ci-and-deployment-files: ${name}s\\{0,1\\}\$"; then
      ok=0
      detail="$detail
a text that writes $written:
$out"
    fi
  done
done
if [ "$ok" -eq 1 ]; then
  pass "floor: a bare file name the path rules know starts a task high through a word rule"
else
  fail "floor: a bare file name the path rules know starts a task high through a word rule" "$detail"
fi

# The price, and its limit. The name merely mentioned still matches, and a
# reasoned declaration corrects that; a longer word that only holds the name,
# and the ordinary words near it, do not match.
text "$T/bare-mention.txt" "Tidy the list and leave the Dockerfile alone."
OUT_MENTION=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/bare-mention.txt" 2>&1)
text "$T/bare-declared.txt" "Tidy the list and leave the Dockerfile alone." "Quality: standard - the Dockerfile is only mentioned"
OUT_DECLARED=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/bare-declared.txt" 2>&1)
text "$T/bare-not.txt" "Tidy the profile page, the docker notes, the Jenkins list, MyDockerfile2 and the procfile_old entry."
OUT_NOT=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/bare-not.txt" 2>&1)
if has_line "$OUT_MENTION" "level=high" && has_line "$OUT_MENTION" "match=high word ci-and-deployment-files: Dockerfile" \
    && has_line "$OUT_DECLARED" "level=standard" && has_line "$OUT_DECLARED" "floor=high" \
    && has_line "$OUT_NOT" "level=standard" && ! printf '%s\n' "$OUT_NOT" | grep -q '^match='; then
  pass "floor: a bare file name merely mentioned still matches and a reasoned declaration corrects it; a word that only holds the name does not match"
else
  fail "floor: a bare file name merely mentioned still matches and a reasoned declaration corrects it; a word that only holds the name does not match" "$OUT_MENTION
$OUT_DECLARED
$OUT_NOT"
fi

# --- floor: a rule a call does not read costs it no process ------------------

# A traced run prints a line starting `++` for each command run inside a
# command substitution. A task text that names no path reads no path rule, and
# a diff reads no word rule, so twenty-five more rules of that kind must add
# no such line: the loops start nothing for a rule line they only step over.
substitutions() {  # <quality dir> <floor args...>
  local dir=$1
  shift
  CORTEX_QUALITY_DIR=$dir PS4='+ ' "$BASH" -x "$CQ" floor "$@" 2>&1 >/dev/null | grep -c '^++'
}
mkdir -p "$T/more-path" "$T/more-word"
cp "$Q/rules.default" "$T/more-path/rules.default"
cp "$Q/rules.default" "$T/more-word/rules.default"
i=0
while [ "$i" -lt 25 ]; do
  i=$((i + 1))
  printf 'high path extra-%s (^|/)extra-%s/\n' "$i" "$i" >> "$T/more-path/rules.default"
  printf 'high word extra-%s extraword%s\n' "$i" "$i" >> "$T/more-word/rules.default"
done
text "$T/forks.txt" "Tidy the list."
detail=
few=$(substitutions "$Q" --text "$T/forks.txt")
many=$(substitutions "$T/more-path" --text "$T/forks.txt")
[ "$few" -gt 0 ] || detail="the trace shows no command substitution at all, so this case measures nothing"
[ "$few" = "$many" ] || detail="$detail
floor --text: $few traced substitution lines with the fixture rules, $many with 25 more path rules"
few=$(substitutions "$Q" --diff HEAD~1..HEAD --repo "$T/backdrop")
many=$(substitutions "$T/more-word" --diff HEAD~1..HEAD --repo "$T/backdrop")
[ "$few" -gt 0 ] || detail="$detail
floor --diff: the trace shows no command substitution at all"
[ "$few" = "$many" ] || detail="$detail
floor --diff: $few traced substitution lines with the fixture rules, $many with 25 more word rules"
OUT_FEW=$(CORTEX_QUALITY_DIR=$Q "$BASH" "$CQ" floor --text "$T/forks.txt" 2>&1)
OUT_MANY=$(CORTEX_QUALITY_DIR=$T/more-path "$BASH" "$CQ" floor --text "$T/forks.txt" 2>&1)
[ "$OUT_FEW" = "$OUT_MANY" ] && has_line "$OUT_FEW" "level=standard" || detail="$detail
the added rules changed the output: $OUT_MANY"
if [ -z "$detail" ]; then
  pass "floor: a rule a call does not read starts no process"
else
  fail "floor: a rule a call does not read starts no process" "$detail"
fi

# --- floor --text: paths the task text names --------------------------------

# The named-path lines of a floor output, one path per line.
named() {  # <text>
  printf '%s\n' "$1" | sed -n 's/^match=[a-z]* named-path [a-z0-9-]*: //p'
}

WORKFLOW=.github/workflows/release.yml
text "$T/np-bare.txt" "$WORKFLOW"
OUT=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/np-bare.txt" 2>&1)
if has_line "$OUT" "level=high" && has_line "$OUT" "floor=high" \
    && has_line "$OUT" "match=high named-path ci: $WORKFLOW" \
    && ! printf '%s\n' "$OUT" | grep -q '^match=[a-z]* word '; then
  pass "floor: a task text that names a path under a high path rule starts high, with no risky word in it"
else
  fail "floor: a task text that names a path under a high path rule starts high, with no risky word in it" "$OUT"
fi

ok=1 detail=
while IFS= read -r sentence; do
  text "$T/np-sentence.txt" "$sentence"
  out=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/np-sentence.txt" 2>&1)
  if [ "$(named "$out")" != "$WORKFLOW" ] || ! has_line "$out" "level=high"; then
    ok=0
    detail="$detail
$sentence
$out"
  fi
done <<'EOF'
Pin the action in .github/workflows/release.yml.
Pin the action in `.github/workflows/release.yml`.
Pin the action in '.github/workflows/release.yml'.
Pin the action in ".github/workflows/release.yml".
Pin the action (.github/workflows/release.yml).
Pin the action [.github/workflows/release.yml], then stop.
Pin the action <.github/workflows/release.yml>; then stop.
The step is at .github/workflows/release.yml:12, near the end.
**.github/workflows/release.yml** is the file to change.
EOF
if [ "$ok" -eq 1 ]; then
  pass "floor: a named path is found inside a sentence, with a full stop, backticks, quotes or brackets around it"
else
  fail "floor: a named path is found inside a sentence, with a full stop, backticks, quotes or brackets around it" "$detail"
fi

mkdir -p "$T/np-wild"
printf 'high path ledger (^|/)services/ledger/.*[.]ts$\n' > "$T/np-wild/quality-rules"
text "$T/np-wild.txt" "Rename the helper in services/ledger/api/format.ts."
OUT_WITH=$(CORTEX_PRIVATE_DIR=$T/np-wild "$BASH" "$CQ" floor --text "$T/np-wild.txt" 2>&1)
run floor --text "$T/np-wild.txt"
OUT_WITHOUT=$OUT
text "$T/np-glob.txt" "Reformat db/migrations/*.sql and every file under **/auth/**."
run floor --text "$T/np-glob.txt"
if has_line "$OUT_WITH" "level=high" && has_line "$OUT_WITH" "match=high named-path ledger: services/ledger/api/format.ts" \
    && has_line "$OUT_WITHOUT" "level=standard" && [ -z "$(named "$OUT_WITHOUT")" ] \
    && has_line "$OUT" "match=high named-path migration: db/migrations/*.sql" \
    && has_line "$OUT" "match=high named-path auth: /auth/"; then
  pass "floor: a path rule with a wildcard matches a named path, and a glob in the text matches by the folders it names"
else
  fail "floor: a path rule with a wildcard matches a named path, and a glob in the text matches by the folders it names" "$OUT_WITH
$OUT_WITHOUT
$OUT"
fi

# A rule that matches whatever is tested shows exactly which runs of the text
# are taken for paths: its lines alone are read.
mkdir -p "$T/np-any"
printf 'high path any .\n' > "$T/np-any/quality-rules"
named_by_any() {  # <text line>...
  text "$T/np-any.txt" "$@"
  CORTEX_PRIVATE_DIR=$T/np-any "$BASH" "$CQ" floor --text "$T/np-any.txt" 2>&1 \
    | sed -n 's/^match=high named-path any: //p'
}

GOT=$(named_by_any "Handle and/or, input/output and read/write/execute; I/O, n/a, w/o and TCP/IP stay as they are." \
  "Due 2026/12/23 or 12/23, at 24/7, for 1/2 of them, a ratio of 3/4.5." \
  "Ships in 1.2.3, v2.0.1, 3.14, 1.2.3-rc1, 2.0.0rc1 or 2.1.0.dev1; moving from v1.2/v1.3.")
CONTROL=$(named_by_any "Handle and/or in src/app.py.")
text "$T/np-ordinary.txt" "Handle and/or in the input/output parser on 2026/12/23 for 1.2.3."
OUT=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/np-ordinary.txt" 2>&1)
if [ -z "$GOT" ] && [ "$CONTROL" = "src/app.py" ] && has_line "$OUT" "level=standard" && [ -z "$(named "$OUT")" ]; then
  pass "floor: ordinary words with a slash, a date and a version number are never tested as paths"
else
  fail "floor: ordinary words with a slash, a date and a version number are never tested as paths" "tested: $GOT
control: $CONTROL
$OUT"
fi

GOT=$(named_by_any "See https://example.com/blob/main/.github/workflows/release.yml and http://example.com/auth/login.html." \
  "Also www.example.com/billing/plans.html and <https://example.com/deploy/Dockerfile.prod>.")
text "$T/np-web.txt" "See https://example.com/blob/main/.github/workflows/release.yml for the layout."
OUT=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/np-web.txt" 2>&1)
if [ -z "$GOT" ] && has_line "$OUT" "level=standard" && [ -z "$(named "$OUT")" ]; then
  pass "floor: a web address is never tested as a path"
else
  fail "floor: a web address is never tested as a path" "tested: $GOT
$OUT"
fi

GOT=$(named_by_any "Paths: src/auth/login.py, db/migrations/, .github/workflows, ./scripts/deploy, ../shared/schema.sql," \
  "schema.sql, .env, .env.production, Dockerfile.prod and *.pem." \
  "Not paths: src/auth, deploy/Dockerfile, Dockerfile, /login, event.Key, crypto.randomUUID and U.S. are left alone." \
  "Named twice: src/auth/login.py.")
WANT="src/auth/login.py
db/migrations/
.github/workflows
./scripts/deploy
../shared/schema.sql
schema.sql
.env
.env.production
Dockerfile.prod
.pem"
if [ "$GOT" = "$WANT" ]; then
  pass "floor: a run of the text is a path by its shape, and a path named twice is listed once"
else
  fail "floor: a run of the text is a path by its shape, and a path named twice is listed once" "$GOT"
fi

text "$T/np-low.txt" "Fix the typo in docs/guide.md."
run floor --text "$T/np-low.txt"
OUT_LOW=$OUT
text "$T/np-unmatched.txt" "Sort the entries in NOTES.md."
run floor --text "$T/np-unmatched.txt"
OUT_UNMATCHED=$OUT
text "$T/np-raise.txt" "Fix the typo in AGENTS.md."
OUT_RAISE=$(CORTEX_QUALITY_DIR=$QR "$BASH" "$CQ" floor --text "$T/np-raise.txt" 2>&1)
if has_line "$OUT_LOW" "level=low" && [ -z "$(named "$OUT_LOW")" ] \
    && has_line "$OUT_UNMATCHED" "level=standard" && [ -z "$(named "$OUT_UNMATCHED")" ] \
    && has_line "$OUT_RAISE" "level=standard" && has_line "$OUT_RAISE" "match=low word documentation: typo" \
    && has_line "$OUT_RAISE" "match=standard named-path agent-instructions: AGENTS.md"; then
  pass "floor: a named path only raises the level: a low path rule is not read, and a standard one lifts a low task"
else
  fail "floor: a named path only raises the level: a low path rule is not read, and a standard one lifts a low task" "$OUT_LOW
$OUT_UNMATCHED
$OUT_RAISE"
fi

text "$T/np-declared.txt" "Rename a local variable in src/auth/session.ts." "Quality: standard - only a local variable is renamed"
run floor --text "$T/np-declared.txt"
OUT_DECLARED=$OUT
text "$T/np-reason.txt" "Fix the typo in the docs." "Quality: low - db/migrations/0001.sql is only quoted as an example"
run floor --text "$T/np-reason.txt"
if has_line "$OUT_DECLARED" "level=standard" && has_line "$OUT_DECLARED" "floor=high" \
    && has_line "$OUT_DECLARED" "match=high named-path auth: src/auth/session.ts" \
    && has_line "$OUT" "level=low" && has_line "$OUT" "floor=low" && [ -z "$(named "$OUT")" ]; then
  pass "floor: a reasoned Quality: line lowers a named-path floor, and a path in the reason sets none"
else
  fail "floor: a reasoned Quality: line lowers a named-path floor, and a path in the reason sets none" "$OUT_DECLARED
$OUT"
fi

cat > "$T/np-scoped.md" <<'EOF'
# Task
## Captain's intent
Tidy the helper in src/auth/check.py.

## Firstmate spec
Keep src/auth/check.py small.

# Rules
Never edit db/migrations/0001.sql.
EOF
run floor --text "$T/np-scoped.md"
if has_line "$OUT" "level=high" && has_line "$OUT" "scope=task-section" && [ "$(named "$OUT")" = "src/auth/check.py" ]; then
  pass "floor: only paths named in the # Task section count"
else
  fail "floor: only paths named in the # Task section count" "$OUT$ERR"
fi

ok=1 detail=
n=0
while IFS= read -r bad; do
  n=$((n + 1))
  mkdir -p "$T/bad-rules-$n"
  printf 'low word fine docs\n%s\n' "$bad" > "$T/bad-rules-$n/quality-rules"
  out=$(CORTEX_PRIVATE_DIR=$T/bad-rules-$n "$BASH" "$CQ" floor --text "$T/docs.txt" 2>&1)
  rc=$?
  if [ "$rc" -ne 2 ] || ! printf '%s' "$out" | grep -q "quality-rules:2: "; then
    ok=0
    detail="$detail
'$bad': rc=$rc $out"
  fi
done <<'EOF'
urgent word x foo
high phrase x foo
benchmark path x foo
low line x foo
high word Bad_Label foo
high word x
high word x (unbalanced
high word x a?
EOF
if [ "$ok" -eq 1 ]; then
  pass "floor: each malformed rule is an error naming the file and line"
else
  fail "floor: each malformed rule is an error naming the file and line" "$detail"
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

# --- render ----------------------------------------------------------------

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
  "$BASH" "$CQ" floor --text "$T/no-start.md"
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
