#!/usr/bin/env bash
# cortex/tests/workflows.test.sh - offline checks on the three Cortex workflow
# files, and on the one rule every inherited workflow is held to.
#
# Usage: bash cortex/tests/workflows.test.sh
#
# Environment:
#   CORTEX_TEST_REQUIRE_TOOLS  set to 1 (Cortex CI does) to fail, rather than
#                              skip, the two cases that need a linter on PATH:
#                              one needs shellcheck, the other actionlint at
#                              upstream's pinned version
#
# Nothing here talks to GitHub, so nothing here shows what GitHub does with
# these files; cortex/docs/workflows.md lists what only a live run can show.
# Each workflow is parsed as YAML, so the cases are about what the file says
# and not how it is spelled. Each case carries one label:
#
#   automated          a real tool gives the verdict: the YAML parser,
#                      bash -n, actionlint, shellcheck
#   static inspection  a fact read from the parsed file: triggers,
#                      permissions, action references, step order
#   simulated          this test stands in for GitHub: a condition is resolved
#                      by the evaluator below against a made-up event, or a
#                      step's script is run as the runner runs it
#                      (bash --noprofile --norc -eo pipefail) in a temporary
#                      folder where the sync script, the publish check, git,
#                      gh and shellcheck are recording stand-ins, and the test
#                      runner is the real one
#
# Needs ruby (for YAML, as upstream's tests/fm-ci-workflow.test.sh does), jq
# and git. Prints one "ok" or "not ok" line per case and exits non-zero on any
# failure.

set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
WF_DIR=$ROOT/.github/workflows
FIRSTMATE=$WF_DIR/cortex-sync-firstmate.yml
PSTACK=$WF_DIR/cortex-sync-pstack.yml
CI=$WF_DIR/cortex-ci.yml
TMP=$(mktemp -d "${TMPDIR:-/tmp}/cortex-workflows-test.XXXXXX")
trap 'rm -rf "${TMP:?}"' EXIT

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0
export HOME=$TMP/home
unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_REPO GH_ENTERPRISE_TOKEN
mkdir -p "$HOME"
: >"$TMP/wf.err"

# --- cases --------------------------------------------------------------------

failures=0
CASE_OK=1
CASE_NOTES=''

note() {  # <text>: a line shown under the case when it fails
  CASE_NOTES="$CASE_NOTES#   $1"$'\n'
}

expect() {  # <what> <command...>: one assertion of the current case
  local what=$1
  shift
  if ! "$@"; then
    CASE_OK=0
    note "failed: $what"
  fi
}

finish() {  # <label> <case name>
  if [ "$CASE_OK" -eq 1 ]; then
    printf 'ok - %s [%s]\n' "$2" "$1"
  else
    printf 'not ok - %s [%s]\n' "$2" "$1"
    printf '%s' "$CASE_NOTES"
    sed 's/^/#   evaluator: /' "$TMP/wf.err"
    failures=$((failures + 1))
  fi
  CASE_OK=1
  CASE_NOTES=''
  : >"$TMP/wf.err"
}

skip() {  # <case name> <reason>: a case that needs a tool this machine lacks
  if [ "${CORTEX_TEST_REQUIRE_TOOLS:-}" = 1 ]; then
    printf 'not ok - %s [CORTEX_TEST_REQUIRE_TOOLS is set and %s]\n' "$1" "$2"
    failures=$((failures + 1))
  else
    printf 'ok - %s # SKIP %s\n' "$1" "$2"
  fi
  CASE_OK=1
  CASE_NOTES=''
}

equal() {  # <actual> <expected>
  [ "$1" = "$2" ] && return 0
  note "  expected: $2"
  note "  actual:   $1"
  return 1
}

differ() { [ "$1" != "$2" ]; }
status_is() { equal "$STATUS" "$1"; }
contains() { grep -qF -- "$2" "$1"; }  # <file> <text>
lacks() { ! grep -qF -- "$2" "$1"; }  # <file> <text>
has_text() { case $1 in *"$2"*) return 0 ;; esac; return 1; }  # <string> <text>
line_of() { grep -n -F -e "$2" "$1" | head -n 1 | cut -d: -f1; }  # <file> <text>: the number of its first line holding the text
line_holds() {  # <file> <text>...: one line of the file holds every text
  local file=$1 line text found
  shift
  while IFS= read -r line; do
    found=1
    for text in "$@"; do
      case $line in *"$text"*) ;; *) found=0 ;; esac
    done
    [ "$found" -eq 0 ] || return 0
  done <"$file"
  return 1
}
is_true() { jq -e "${@:2}" "$1" >/dev/null 2>&1; }  # <doc> <jq options and filter...>

none_contains() {  # <text> <file>...
  local text=$1 file
  shift
  for file in "$@"; do
    [ ! -e "$file" ] || ! grep -qF -- "$text" "$file" || return 1
  done
}

# --- reading a workflow ---------------------------------------------------------

command -v ruby >/dev/null 2>&1 || { echo "not ok - ruby is required to parse the workflows as YAML"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "not ok - jq is required"; exit 1; }

# wf.rb json <file>                 the workflow as JSON
# wf.rb cond <expression> [K=V]...  true or false: whether GitHub would take
#                                   the condition as met
# wf.rb text <text> [K=V]...        the text with each ${{ }} resolved
#
# The evaluator covers the part of GitHub's expression language these files
# use: string literals, true, false and null, context lookups, !, ==, !=, &&,
# || and parentheses, with GitHub's precedence, its case-insensitive string
# comparison, and && and || returning an operand rather than a boolean.
# Anything else, a function call included, is an error, and so is a context
# name the case did not supply: a misspelled name can never read as empty.
cat >"$TMP/wf.rb" <<'RUBY'
require "yaml"
require "json"
require "strscan"

class Expression
  def self.evaluate(source, context)
    parser = new(source, context)
    value = parser.parse_or
    raise "unexpected #{parser.tokens.first.inspect} in: #{source}" unless parser.tokens.empty?
    value
  end

  def self.truthy?(value)
    value != false && !value.nil? && value != ""
  end

  attr_reader :tokens

  def initialize(source, context)
    @context = context
    @tokens = []
    scanner = StringScanner.new(source)
    until scanner.eos?
      next if scanner.skip(/\s+/)
      if scanner.scan(/'((?:[^']|'')*)'/) then @tokens << [:string, scanner[1].gsub("''", "'")]
      elsif scanner.scan(/\|\||&&|==|!=|[()!]/) then @tokens << [:operator, scanner.matched]
      elsif scanner.scan(/[A-Za-z_][\w.\-]*/) then @tokens << [:name, scanner.matched]
      else raise "unsupported expression syntax at: #{scanner.rest}"
      end
    end
  end

  def take?(operator)
    return false unless @tokens.first == [:operator, operator]
    @tokens.shift
    true
  end

  def parse_or
    left = parse_and
    while take?("||")
      right = parse_and
      left = Expression.truthy?(left) ? left : right
    end
    left
  end

  def parse_and
    left = parse_comparison
    while take?("&&")
      right = parse_comparison
      left = Expression.truthy?(left) ? right : left
    end
    left
  end

  def parse_comparison
    left = parse_unary
    loop do
      operator = ["==", "!="].find { |candidate| take?(candidate) } or break
      right = parse_unary
      unless left.class == right.class
        raise "only operands of one type are compared: #{left.inspect} #{operator} #{right.inspect}"
      end
      same = left.is_a?(String) ? left.casecmp?(right) : left == right
      left = operator == "==" ? same : !same
    end
    left
  end

  def parse_unary
    return !Expression.truthy?(parse_unary) if take?("!")
    parse_primary
  end

  def parse_primary
    if take?("(")
      inner = parse_or
      raise "missing closing parenthesis" unless take?(")")
      return inner
    end
    kind, value = @tokens.shift
    raise "expected an operand, got #{kind.inspect}" unless kind == :string || kind == :name
    return value if kind == :string
    return true if value == "true"
    return false if value == "false"
    return nil if value == "null"
    raise "the case supplies no value for #{value}" unless @context.key?(value)
    @context.fetch(value)
  end
end

def context(pairs)
  pairs.each_with_object({}) do |pair, result|
    key, value = pair.split("=", 2)
    result[key] = value.to_s
  end
end

case ARGV.shift
when "json"
  doc = YAML.load_file(ARGV.fetch(0))
  raise "the file is not a YAML mapping" unless doc.is_a?(Hash)
  # Psych reads the bare key `on` as true.
  doc["on"] = doc.delete(true) if doc.key?(true)
  puts JSON.generate(doc)
when "cond"
  source = ARGV.shift.to_s.strip
  source = Regexp.last_match(1) if source =~ /\A\$\{\{(.*)\}\}\z/m
  puts Expression.truthy?(Expression.evaluate(source, context(ARGV)))
when "text"
  source = ARGV.shift.to_s
  values = context(ARGV)
  puts source.gsub(/\$\{\{(.+?)\}\}/m) { Expression.evaluate(Regexp.last_match(1), values).to_s }
else
  abort "wf.rb: json <file> | cond <expression> [K=V]... | text <text> [K=V]..."
end
RUBY

wf() { ruby "$TMP/wf.rb" "$@" 2>>"$TMP/wf.err"; }

# condition <expression> [K=V]...: true or false; a missing condition is met.
# An expression the evaluator cannot resolve prints nothing, so it equals
# neither.
condition() {
  if [ -z "$1" ]; then echo true; else wf cond "$@"; fi
}

job_if() {  # <doc> <job> [K=V]...
  condition "$(jq -r --arg j "$2" '.jobs[$j].if // ""' "$1")" "${@:3}"
}

step_if() {  # <doc> <job> <step id> [K=V]...
  condition "$(jq -r --arg j "$2" --arg s "$3" '.jobs[$j].steps[] | select(.id == $s) | .if // ""' "$1")" "${@:4}"
}

# The files as JSON. Nothing else can be checked when one does not parse.
NAMES=(firstmate pstack ci)
FILES=("$FIRSTMATE" "$PSTACK" "$CI")
i=0
while [ "$i" -lt "${#FILES[@]}" ]; do
  file=${FILES[i]}
  shown=${file#"$ROOT"/}
  doc=$TMP/${NAMES[i]}.json
  expect "$shown exists" test -f "$file"
  expect "$shown parses as a YAML mapping" wf json "$file" >"$doc"
  expect "$shown has a name" is_true "$doc" '.name | type == "string" and length > 0'
  expect "$shown has triggers" is_true "$doc" '.on | type == "object" and length > 0'
  expect "$shown has jobs, each with a runner and steps" is_true "$doc" \
    '.jobs | type == "object" and length > 0
      and all(.[]; (."runs-on" | type == "string") and (.steps | type == "array" and length > 0))'
  expect "$shown gives every step exactly one of run and uses" is_true "$doc" \
    'all(.jobs[].steps[]; (has("run") and (has("uses") | not)) or (has("uses") and (has("run") | not)))'
  expect "$shown runs every script under bash" is_true "$doc" '.defaults.run.shell == "bash"'
  i=$((i + 1))
done
parsed=$CASE_OK
finish automated "each Cortex workflow file is YAML with a name, triggers, and jobs made of steps"
[ "$parsed" -eq 1 ] || exit 1
FM=$TMP/firstmate.json
PS=$TMP/pstack.json
CIJ=$TMP/ci.json

# --- syntax, as GitHub's own rules have it --------------------------------------

# bin/fm-lint-workflows.sh is upstream's owner of workflow lint: actionlint at
# one pinned version, with its shell and Python sub-linters off. Given paths,
# it lints exactly those files. It covers workflow keys and their types, the
# expression syntax, which context each key may read, permission scope names,
# cron syntax and runner labels. It does not lint the shell inside run steps;
# the next two cases do.
name="upstream's workflow lint (bin/fm-lint-workflows.sh) accepts the three files"
pin=$(bash "$ROOT/bin/fm-lint-workflows.sh" --required-version 2>/dev/null || true)
if [ -z "$pin" ]; then
  expect "bin/fm-lint-workflows.sh names its pinned actionlint version" false
  finish automated "$name"
elif ! command -v actionlint >/dev/null 2>&1; then
  skip "$name" "actionlint $pin is not on PATH"
elif [ "$(actionlint -version 2>/dev/null | awk 'NR == 1 { print; exit }')" != "$pin" ]; then
  skip "$name" "the actionlint on PATH is not the pinned $pin"
else
  expect "actionlint $pin finds nothing" \
    bash "$ROOT/bin/fm-lint-workflows.sh" "$FIRSTMATE" "$PSTACK" "$CI" >"$TMP/actionlint.out" 2>&1
  [ "$CASE_OK" -eq 1 ] || note "$(tr '\n' ' ' <"$TMP/actionlint.out")"
  finish automated "$name"
fi

# Every run step, written out as the script the runner would be handed.
mkdir -p "$TMP/run"
n_run=0
for name in "${NAMES[@]}"; do
  count=$(jq '[.jobs[].steps[] | select(has("run"))] | length' "$TMP/$name.json")
  i=0
  while [ "$i" -lt "$count" ]; do
    jq -r --argjson i "$i" '[.jobs[].steps[] | select(has("run"))][$i].run' "$TMP/$name.json" \
      >"$TMP/run/$name-$i.sh"
    n_run=$((n_run + 1))
    i=$((i + 1))
  done
done

expect "there are run steps to check" test "$n_run" -gt 0
for script in "$TMP"/run/*.sh; do
  expect "${script##*/} parses as bash" bash -n "$script"
  # A ${{ }} inside a script is pasted in before the shell reads it; values
  # reach these scripts only as environment variables.
  # shellcheck disable=SC2016 # The text searched for is GitHub's syntax, not a shell expansion.
  expect "${script##*/} holds no expression" lacks "$script" '${{'
done
finish "automated bash -n, static inspection" "all $n_run run steps parse as bash, and none pastes an expression into its script"

name="all $n_run run steps are shellcheck clean"
if ! command -v shellcheck >/dev/null 2>&1; then
  skip "$name" "shellcheck is not on PATH"
else
  : >"$TMP/shellcheck.out"
  for script in "$TMP"/run/*.sh; do
    expect "${script##*/}" shellcheck --shell=bash "$script" >>"$TMP/shellcheck.out" 2>&1
  done
  [ "$CASE_OK" -eq 1 ] || note "$(tr '\n' ' ' <"$TMP/shellcheck.out")"
  finish automated "$name"
fi

# --- the two sync workflows: triggers, guard, independence -----------------------

cron_is_daily_off_the_hour() {  # <cron>: one fixed minute other than 0, one fixed hour, every day
  local fields
  set -f
  # shellcheck disable=SC2206 # Word splitting is the point; globbing is off.
  fields=($1)
  set +f
  [ "${#fields[@]}" -eq 5 ] || return 1
  [[ ${fields[0]} =~ ^[0-9]{1,2}$ ]] && [ "${fields[0]}" -ge 1 ] && [ "${fields[0]}" -le 59 ] || return 1
  [[ ${fields[1]} =~ ^[0-9]{1,2}$ ]] && [ "${fields[1]}" -le 23 ] || return 1
  [ "${fields[2]}${fields[3]}${fields[4]}" = '***' ]
}

for name in firstmate pstack; do
  doc=$TMP/$name.json
  expect "$name: a schedule and a manual trigger, and no other trigger" \
    equal "$(jq -c '.on | keys' "$doc")" '["schedule","workflow_dispatch"]'
  expect "$name: one schedule" is_true "$doc" '.on.schedule | type == "array" and length == 1'
  expect "$name: daily, at a minute away from the top of the hour" \
    cron_is_daily_off_the_hour "$(jq -r '.on.schedule[0].cron // ""' "$doc")"
  expect "$name: the manual trigger takes no input" is_true "$doc" '.on.workflow_dispatch == null'
done
expect "the two run at different times" differ \
  "$(jq -r '.on.schedule[0].cron' "$FM")" "$(jq -r '.on.schedule[0].cron' "$PS")"
finish "static inspection" "each sync workflow starts daily at an off-hour minute and by hand, and from nothing else"

for name in firstmate pstack; do
  doc=$TMP/$name.json
  for job in $(jq -r '.jobs | keys[]' "$doc"); do
    # shellcheck disable=SC2016 # A jq program: jq expands these, not the shell.
    expect "$name/$job has a condition" is_true "$doc" --arg j "$job" '.jobs[$j].if | type == "string" and length > 0'
    expect "$name/$job runs with CORTEX_SYNC=on" equal "$(job_if "$doc" "$job" vars.CORTEX_SYNC=on)" true
    # GitHub compares strings without regard to case.
    expect "$name/$job runs with CORTEX_SYNC=ON" equal "$(job_if "$doc" "$job" vars.CORTEX_SYNC=ON)" true
    for value in '' off true 1 yes online; do
      expect "$name/$job is skipped with CORTEX_SYNC='$value'" \
        equal "$(job_if "$doc" "$job" "vars.CORTEX_SYNC=$value")" false
    done
  done
  title=$(jq -r '."run-name" // ""' "$doc")
  expect "$name: the run's title says the variable is off" \
    has_text "$(wf text "$title" vars.CORTEX_SYNC=)" "repository variable CORTEX_SYNC is not on"
  expect "$name: the run's title is the workflow's name when it is on" \
    equal "$(wf text "$title" vars.CORTEX_SYNC=on)" "$(jq -r .name "$doc")"
done
finish simulated "every sync job is skipped unless the repository variable CORTEX_SYNC is on, and the run's title says so"

for name in firstmate pstack; do
  doc=$TMP/$name.json
  expect "$name: a concurrency group" is_true "$doc" '.concurrency.group | type == "string" and length > 0'
  expect "$name: a waiting run is never cancelled" is_true "$doc" '.concurrency."cancel-in-progress" == false'
  expect "$name: one job, depending on no other" is_true "$doc" '.jobs | length == 1 and all(.[]; has("needs") | not)'
  expect "$name: no job calls another workflow" is_true "$doc" 'all(.jobs[]; has("uses") | not)'
done
expect "the two concurrency groups differ" differ \
  "$(wf text "$(jq -r .concurrency.group "$FM")")" "$(wf text "$(jq -r .concurrency.group "$PS")")"
finish "static inspection" "the two sync workflows share no concurrency group, no trigger and no job dependency"

# --- permissions, credentials, actions -------------------------------------------

# A job's permissions are its own, or the workflow's when it names none.
# shellcheck disable=SC2016 # A jq program: jq expands these, not the shell.
PERMISSIONS='(.permissions) as $top | .jobs | map_values(.permissions // $top)'

expect "cortex-sync-firstmate.yml" equal "$(jq -cS "$PERMISSIONS" "$FM")" \
  '{"sync":{"contents":"read","pull-requests":"write"}}'
expect "cortex-sync-pstack.yml" equal "$(jq -cS "$PERMISSIONS" "$PS")" \
  '{"sync":{"contents":"write","pull-requests":"write"}}'
expect "cortex-ci.yml" equal "$(jq -cS "$PERMISSIONS" "$CIJ")" \
  '{"lint":{"contents":"read"},"publish-check":{"contents":"read"},"tests":{"contents":"read"}}'
for name in "${NAMES[@]}"; do
  expect "$name: a job added without permissions of its own would get none" \
    is_true "$TMP/$name.json" '.permissions == {}'
done
finish "static inspection" "every job holds exactly its listed permissions, and a job added without any would get none"

secret_references() {  # <file>: each reference to a secret other than the built-in token
  grep -o -i -E 'secrets[[:space:]]*(\.[A-Za-z0-9_]+|\[[^]]*\])' "$1" | grep -v -i -x 'secrets\.GITHUB_TOKEN' || true
}

for file in "${FILES[@]}"; do
  expect "${file##*/} references no secret" equal "$(secret_references "$file")" ""
done
for name in "${NAMES[@]}"; do
  expect "$name: no job passes secrets on" is_true "$TMP/$name.json" 'all(.jobs[]; has("secrets") | not)'
done
finish "static inspection" "no secret is referenced: the run's built-in token is the only credential"

USES='[.jobs[] | (.uses // empty), (.steps // [] | .[] | .uses // empty)] | unique | .[]'

full_commit_id() { [[ $1 =~ ^[A-Za-z0-9._/-]+@[0-9a-f]{40}$ ]]; }  # <action reference>

pinned() {  # <action reference>: a full commit id, a first-party action at a version tag, or a file of this repository
  full_commit_id "$1" || [[ $1 =~ ^(actions|github)/[A-Za-z0-9._/-]+@v[0-9]+(\.[0-9]+){0,2}$ ]] || [[ $1 == ./* ]]
}

n_uses=0
for name in "${NAMES[@]}"; do
  while IFS= read -r reference; do
    [ -n "$reference" ] || continue
    n_uses=$((n_uses + 1))
    expect "$name: $reference is a full commit id" full_commit_id "$reference"
  done < <(jq -r "$USES" "$TMP/$name.json")
done
expect "there are action references to check" test "$n_uses" -gt 0
finish "static inspection" "every action reference in the Cortex workflows is a full commit id"

CHECKOUTS='.steps[] | select((.uses // "") | startswith("actions/checkout@"))'
for name in "${NAMES[@]}"; do
  doc=$TMP/$name.json
  expect "$name: every checkout says whether it keeps the token" is_true "$doc" \
    "all(.jobs[] | $CHECKOUTS; .with.\"persist-credentials\" | type == \"boolean\")"
  expect "$name: a checkout keeps the token exactly when its job may push" is_true "$doc" \
    "(.permissions) as \$top
      | all(.jobs[]; ((.permissions // \$top) | type == \"object\" and .contents == \"write\") as \$pushes
        | all($CHECKOUTS; .with.\"persist-credentials\" == \$pushes))"
done
finish "static inspection" "only the job that pushes keeps the built-in token in git's configuration"

# actionlint checks an action's inputs only when the reference is a version
# tag it knows. Pinned to a commit, a misspelled input passes it unnoticed and
# the action falls back to its default: a shallow checkout, for one.
for name in "${NAMES[@]}"; do
  expect "$name: every checkout input is fetch-depth or persist-credentials" is_true "$TMP/$name.json" \
    "all(.jobs[] | $CHECKOUTS; (.with // {}) | keys - [\"fetch-depth\", \"persist-credentials\"] == [])"
done
FULL_HISTORY="[.jobs | to_entries[] | select(.value | [$CHECKOUTS | .with.\"fetch-depth\" == 0] | any) | .key]"
expect "firstmate: the sync script compares histories" equal "$(jq -c "$FULL_HISTORY" "$FM")" '["sync"]'
expect "pstack: the sync script compares histories" equal "$(jq -c "$FULL_HISTORY" "$PS")" '["sync"]'
expect "ci: the tests and the publish check read history; lint does not" \
  equal "$(jq -c "$FULL_HISTORY" "$CIJ")" '["tests","publish-check"]'
finish "static inspection" "every checkout uses only the two inputs these files need, and each job that reads history checks out all of it"

for name in "${NAMES[@]}"; do
  expect "$name" is_true "$TMP/$name.json" 'all(.jobs[]; ."timeout-minutes" | type == "number" and . > 0 and . <= 60)'
done
finish "static inspection" "every job has a timeout of at most an hour"

# --- running a step as the runner would -------------------------------------------

CONTEXT=()
N_SANDBOX=0

# run_step <doc> <job> <step id> <dir> [NAME=VALUE]...: runs the step's script
# in <dir> with the step's own env, each value resolved against CONTEXT, and
# the given variables on top. <dir>/bin comes first on PATH. Leaves the output
# in <dir>/step.out and step.err, the job summary in <dir>/summary.md, and the
# exit status in STATUS.
run_step() {
  local doc=$1 job=$2 step=$3 dir=$4 key value
  shift 4
  mkdir -p "$dir/bin" "$dir/runner-temp"
  jq -r --arg j "$job" --arg s "$step" '.jobs[$j].steps[] | select(.id == $s) | .run' "$doc" >"$dir/step.sh"
  : >"$dir/step.env"
  while IFS=$'\t' read -r key value; do
    [ -n "$key" ] || continue
    printf '%s=%s\n' "$key" "$(wf text "$value" ${CONTEXT[@]+"${CONTEXT[@]}"})" >>"$dir/step.env"
  done < <(jq -r --arg j "$job" --arg s "$step" \
    '.jobs[$j].steps[] | select(.id == $s) | (.env // {}) | to_entries[] | "\(.key)\t\(.value)"' "$doc")
  : >"$dir/summary.md"
  (
    cd "$dir" || exit 97
    export SANDBOX=$dir GITHUB_STEP_SUMMARY=$dir/summary.md RUNNER_TEMP=$dir/runner-temp GITHUB_PATH=$dir/github-path
    export GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=example/cortex GITHUB_REF_NAME=main
    while IFS= read -r value; do
      # shellcheck disable=SC2163 # Each line is NAME=VALUE.
      export "$value"
    done <"$dir/step.env"
    for value in "$@"; do
      # shellcheck disable=SC2163 # Each argument is NAME=VALUE.
      export "$value"
    done
    PATH=$dir/bin:$PATH
    exec bash --noprofile --norc -eo pipefail "$dir/step.sh"
  ) >"$dir/step.out" 2>"$dir/step.err"
  STATUS=$?
}

# recorder <dir> <tool>...: stand-ins on the sandbox's PATH that record their
# arguments in <dir>/tool-calls and exit with STUB_TOOL_STATUS, or 0.
recorder() {
  local dir=$1 tool
  shift
  mkdir -p "$dir/bin"
  for tool in "$@"; do
    cat >"$dir/bin/$tool" <<STUB
#!/usr/bin/env bash
printf '%s\n' "$tool \$*" >>"\$SANDBOX/tool-calls"
exit "\${STUB_TOOL_STATUS:-0}"
STUB
    chmod +x "$dir/bin/$tool"
  done
}

# recording_script <path>: a stand-in for a Cortex script that records its
# arguments in the sandbox's script-calls and the CORTEX_SYNC_REPORT it was
# given in script-report, writes STUB_REPORT to that file when both are set,
# then prints and exits as STUB_OUT, STUB_ERR and STUB_STATUS say.
recording_script() {
  mkdir -p "$(dirname "$1")"
  cat >"$1" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SANDBOX/script-calls"
printf '%s\n' "${CORTEX_SYNC_REPORT:-}" >>"$SANDBOX/script-report"
[ -z "${STUB_REPORT:-}" ] || [ -z "${CORTEX_SYNC_REPORT:-}" ] || printf '%s\n' "$STUB_REPORT" >"$CORTEX_SYNC_REPORT"
[ -z "${STUB_OUT:-}" ] || printf '%s\n' "$STUB_OUT"
[ -z "${STUB_ERR:-}" ] || printf '%s\n' "$STUB_ERR" >&2
exit "${STUB_STATUS:-0}"
STUB
}

calls() {  # <file>: the recorded calls, or nothing
  [ ! -f "$1" ] || cat "$1"
}

# sandbox: a new stand-in checkout holding a provenance record. Sets S.
sandbox() {
  N_SANDBOX=$((N_SANDBOX + 1))
  S=$TMP/sandbox-$N_SANDBOX
  mkdir -p "$S/cortex/provenance"
  jq -n '{schema: 1, original: {repository: "github.com/example/firstmate", branch: "main"},
          cortex: {repository: "github.com/example/cortex", branch: "main"}}' >"$S/cortex/provenance/firstmate.json"
}

sync_sandbox() {  # a sandbox with a recording sync script and recording network tools
  sandbox
  recording_script "$S/cortex/bin/cortex-sync.sh"
  recorder "$S" git gh curl wget
}

# --- a job that can write ----------------------------------------------------------

# shellcheck disable=SC2016 # A jq program: jq expands these, not the shell.
WRITERS='(.permissions) as $top | [.jobs | to_entries[]
  | select((.value.permissions // $top)
      | (type == "string" and . != "read-all") or (type == "object" and any(.[]; . == "write")))
  | .key]'

expect "the firstmate job can write" equal "$(jq -c "$WRITERS" "$FM")" '["sync"]'
expect "the pstack job can write" equal "$(jq -c "$WRITERS" "$PS")" '["sync"]'
expect "no Cortex CI job can write" equal "$(jq -c "$WRITERS" "$CIJ")" '[]'
for name in firstmate pstack; do
  doc=$TMP/$name.json
  # Only this repository's own schedule and its own collaborators start the
  # job; no event carries a branch, a pull request or text from outside.
  expect "$name: started only by the schedule and by hand" \
    equal "$(jq -c '.on | keys' "$doc")" '["schedule","workflow_dispatch"]'
  expect "$name: the steps are the branch guard, one checkout, and the sync step" \
    equal "$(jq -c '[.jobs.sync.steps[] | .id]' "$doc")" '["guard","checkout","sync"]'
  expect "$name: the only action is the checkout" \
    equal "$(jq -c '[.jobs.sync.steps[] | select(has("uses")) | .uses | sub("@.*"; "")]' "$doc")" '["actions/checkout"]'
  # No repository, ref, token or path input: the checkout is this repository
  # at the ref the run was started from, which the guard holds to the default.
  expect "$name: the checkout names no repository, ref, token or path" \
    equal "$(jq -c '.jobs.sync.steps[] | select(.id == "checkout") | .with | keys' "$doc")" \
    '["fetch-depth","persist-credentials"]'
  expect "$name: the checkout takes the full history" is_true "$doc" \
    '.jobs.sync.steps[] | select(.id == "checkout") | .with."fetch-depth" == 0'
  expect "$name: the checkout and the sync step carry no condition of their own" is_true "$doc" \
    '[.jobs.sync.steps[] | select(.id != "guard") | has("if")] | any | not'

  expect "$name: a run by hand from another branch is refused" equal "$(step_if "$doc" sync guard \
    github.event_name=workflow_dispatch github.ref_name=sync/pstack github.event.repository.default_branch=main)" true
  expect "$name: a run by hand from the default branch goes on" equal "$(step_if "$doc" sync guard \
    github.event_name=workflow_dispatch github.ref_name=main github.event.repository.default_branch=main)" false
  # GitHub runs a schedule only on the default branch, whatever the event holds.
  expect "$name: a scheduled run goes on" equal "$(step_if "$doc" sync guard \
    github.event_name=schedule github.ref_name=main github.event.repository.default_branch=)" false

  sandbox
  CONTEXT=(github.event.repository.default_branch=main)
  run_step "$doc" sync guard "$S" GITHUB_REF_NAME=sync/pstack
  expect "$name: the guard fails the job" status_is 1
  expect "$name: the guard says which branch to use" contains "$S/step.out" \
    "::error title=Cortex sync refused::Start this workflow from main, not from sync/pstack"

  sync_sandbox
  CONTEXT=(github.token=test-token)
  run_step "$doc" sync sync "$S" "STUB_OUT=cortex-sync $name: nothing new"
  expect "$name: the sync step ran the sync script once, for its own upstream" equal "$(calls "$S/script-calls")" "$name"
  expect "$name: the sync step itself ran no git, gh, curl or wget" equal "$(calls "$S/tool-calls")" ""
  expect "$name: the token is in no output" none_contains test-token "$S/step.out" "$S/step.err" "$S/summary.md"
done
finish "static inspection, simulated" "a job that can write starts only on schedule or by hand, checks out only this repository at its default branch, and runs only the sync script"

# --- what a sync run reports ---------------------------------------------------------

for name in firstmate pstack; do
  doc=$TMP/$name.json
  CONTEXT=(github.token=test-token)

  sync_sandbox
  line="cortex-sync $name: 3 new upstream commits 0123456789ab..ba9876543210, merges cleanly, ready once its checks pass; sync pull request https://github.com/example/cortex/pull/7 opened"
  run_step "$doc" sync sync "$S" "STUB_OUT=$line"
  expect "$name, done: exit 0" status_is 0
  expect "$name, done: the result is in the log" contains "$S/step.out" "$line"
  expect "$name, done: the result is in the job summary" contains "$S/summary.md" "$line"
  expect "$name, done: no error is raised" lacks "$S/step.out" "::error"

  # The first of the three untested GitHub behaviors, as the script reports it.
  sync_sandbox
  line="cortex-sync $name: cannot open a pull request on github.com/example/cortex: gh: Resource not accessible by integration (HTTP 403)"
  run_step "$doc" sync sync "$S" "STUB_ERR=$line" STUB_STATUS=1
  expect "$name, refused request: exit 1" status_is 1
  expect "$name, refused request: the script's line is the error, with where to look" contains "$S/step.out" \
    "::error title=Cortex sync $name failed::$line See cortex/docs/workflows.md, \"When a run fails\"."
  expect "$name, refused request: the line is in the log" contains "$S/step.err" "$line"
  expect "$name, refused request: the line is in the job summary" contains "$S/summary.md" "$line"
  expect "$name, refused request: the summary says where to look" contains "$S/summary.md" \
    'cortex/docs/workflows.md, "When a run fails"'
  expect "$name, refused request: the script ran once and was not retried" equal "$(calls "$S/script-calls")" "$name"

  # The report file: named for the script, and in the summary only when the
  # script failed after writing it.
  report_text='## A computed report'
  expect "$name, refused request: the script was given a report file in the runner's temporary folder" \
    grep -q "^$S/runner-temp/." "$S/script-report"
  expect "$name, refused request: no report written, none in the summary" lacks "$S/summary.md" "The report the run computed"

  sync_sandbox
  line="cortex-sync $name: cannot open a pull request on github.com/example/cortex: gh: refused (HTTP 403)"
  run_step "$doc" sync sync "$S" "STUB_ERR=$line" STUB_STATUS=1 "STUB_REPORT=$report_text"
  expect "$name, refused after the report: exit 1" status_is 1
  expect "$name, refused after the report: the error is still the script's line" contains "$S/step.out" \
    "::error title=Cortex sync $name failed::$line"
  expect "$name, refused after the report: the report is in the job summary" contains "$S/summary.md" "$report_text"
  expect "$name, refused after the report: after the failure line" \
    [ "$(line_of "$S/summary.md" "$report_text")" -gt "$(line_of "$S/summary.md" "$line")" ]
  expect "$name, refused after the report: the report is not in the log" lacks "$S/step.out" "$report_text"

  sync_sandbox
  line="cortex-sync $name: 1 new upstream commit; sync pull request https://github.com/example/cortex/pull/7 opened"
  run_step "$doc" sync sync "$S" "STUB_OUT=$line" "STUB_REPORT=$report_text"
  expect "$name, done with a report: exit 0" status_is 0
  expect "$name, done with a report: the summary holds the result" contains "$S/summary.md" "$line"
  expect "$name, done with a report: and not the report, which the pull request holds" lacks "$S/summary.md" "$report_text"

  sync_sandbox
  run_step "$doc" sync sync "$S" "STUB_ERR=cortex-sync: unknown subcommand" STUB_STATUS=2
  expect "$name, usage error: the script's exit status is the step's" status_is 2

  sync_sandbox
  run_step "$doc" sync sync "$S" STUB_STATUS=1
  expect "$name, silent failure: exit 1" status_is 1
  expect "$name, silent failure: still an error with a text" contains "$S/step.out" \
    "::error title=Cortex sync $name failed::no message, exit status 1"

  sync_sandbox
  run_step "$doc" sync sync "$S" "STUB_ERR=cortex-sync $name: 100% refused" STUB_STATUS=1
  expect "$name: a percent sign cannot start an escape in the error" contains "$S/step.out" "100%25 refused"

  # A line that looks like a workflow command is not one once it is indented.
  sync_sandbox
  run_step "$doc" sync sync "$S" "STUB_OUT=::error::from the script"
  expect "$name: no line of the script's output starts a workflow command" \
    equal "$(grep -c '^::' "$S/step.out" || true)" 0

  sync_sandbox
  run_step "$doc" sync sync "$S" GITHUB_REPOSITORY=someone/cortex
  expect "$name, another repository: exit 1" status_is 1
  expect "$name, another repository: says which repository the record names and where the run is" contains "$S/step.out" \
    "::error title=Cortex sync $name refused::cortex/provenance/firstmate.json names 'github.com/example/cortex' as the Cortex repository, but this run is in github.com/someone/cortex."
  expect "$name, another repository: the script never ran" equal "$(calls "$S/script-calls")" ""
  expect "$name, another repository: nothing was fetched or asked" equal "$(calls "$S/tool-calls")" ""

  sync_sandbox
  jq '.cortex.repository = "github.com/example/firstmate"' "$S/cortex/provenance/firstmate.json" >"$S/record.json"
  mv "$S/record.json" "$S/cortex/provenance/firstmate.json"
  run_step "$doc" sync sync "$S"
  expect "$name, a record naming the original as Cortex: exit 1" status_is 1
  expect "$name, a record naming the original as Cortex: the script never ran" equal "$(calls "$S/script-calls")" ""

  sync_sandbox
  mv "$S/cortex/provenance/firstmate.json" "$S/record.aside"
  run_step "$doc" sync sync "$S"
  expect "$name, no record: exit 1" status_is 1
  expect "$name, no record: says so" contains "$S/step.out" "names 'no repository' as the Cortex repository"
  expect "$name, no record: the script never ran" equal "$(calls "$S/script-calls")" ""

  for spelling in https://github.com/example/cortex https://github.com/Example/Cortex.git github.com/example/cortex/; do
    sync_sandbox
    jq --arg r "$spelling" '.cortex.repository = $r' "$S/cortex/provenance/firstmate.json" >"$S/record.json"
    mv "$S/record.json" "$S/cortex/provenance/firstmate.json"
    run_step "$doc" sync sync "$S" "STUB_OUT=cortex-sync $name: nothing new"
    expect "$name: the record may spell this repository $spelling" equal "$STATUS:$(calls "$S/script-calls")" "0:$name"
  done
done
finish simulated "a sync step puts the script's result in the job summary, fails with the script's one line and exit status, adds the report the script computed before failing, and acts only in the repository the record names"

# --- the firstmate step with the real sync script ----------------------------------------

# The stand-in above shows what the step does with a script that behaves as
# documented. Here the step runs the real cortex/bin/cortex-sync.sh, with the
# libraries it loads, in a checkout of a disposable repository that plays the
# Cortex repository, against
# another that plays the original. Git reaches the original through a
# url.<base>.insteadOf rewrite of the address the record names, and
# GIT_ALLOW_PROTOCOL=file stops anything else. gh is a stand-in for GitHub that
# lists no pull request and accepts or refuses the request to open one.

rgit() {  # <dir> <git-args...>: git with a fixed test identity
  git -C "$1" -c user.name=Test -c user.email=test@example.invalid "${@:2}"
}

# real_world <new upstream commits>: sets S to the checkout and REAL_ENV to the
# variables that point git at the stand-in for the original.
real_world() {
  local world work n=$1
  N_SANDBOX=$((N_SANDBOX + 1))
  world=$TMP/real-$N_SANDBOX
  work=$world/work
  mkdir -p "$world"
  git init -q --bare -b main "$world/original.git"
  git init -q --bare -b main "$world/cortex.git"
  git clone -q "$world/original.git" "$world/upstream" 2>/dev/null
  printf 'Upstream.\n' >"$world/upstream/README.md"
  mkdir -p "$world/upstream/bin"
  cp "$ROOT/bin/fm-role-lib.sh" "$world/upstream/bin/fm-role-lib.sh"
  rgit "$world/upstream" add -A
  rgit "$world/upstream" commit -q -m "upstream: initial"
  rgit "$world/upstream" push -q origin HEAD:main

  git clone -q "$world/original.git" "$work" 2>/dev/null
  mkdir -p "$work/cortex/bin" "$work/cortex/provenance"
  cp "$ROOT/cortex/bin/cortex-sync.sh" "$ROOT/cortex/bin/cortex-provenance-lib.sh" "$work/cortex/bin/"
  jq -n '{schema: 1, original: {repository: "github.com/example/firstmate", branch: "main"},
          cortex: {repository: "github.com/example/cortex", branch: "main"}}' >"$work/cortex/provenance/firstmate.json"
  rgit "$work" add -A
  rgit "$work" commit -q -m "feat(cortex): add Cortex"
  rgit "$work" push -q "$world/cortex.git" HEAD:main

  while [ "$n" -gt 0 ]; do
    printf 'Line %s.\n' "$n" >>"$world/upstream/NOTES.md"
    rgit "$world/upstream" add -A
    rgit "$world/upstream" commit -q -m "upstream: change $n"
    n=$((n - 1))
  done
  rgit "$world/upstream" push -q origin HEAD:main

  git clone -q "$world/cortex.git" "$world/checkout" 2>/dev/null
  S=$world/checkout
  CORTEX_GIT=$world/cortex.git
  mkdir -p "$S/bin"
  cat >"$S/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SANDBOX/gh-calls"
case " $* " in
  *" --method GET repos/example/cortex/pulls "*) echo '[]' ;;
  *" --method POST repos/example/cortex/pulls "*)
    if [ -n "${FAKE_GH_REFUSES:-}" ]; then
      echo "gh: Resource not accessible by integration (HTTP 403)" >&2
      exit 1
    fi
    echo '{"number": 1, "html_url": "https://github.com/example/cortex/pull/1"}'
    ;;
  *)
    echo "fake gh: unexpected request: $*" >&2
    exit 1
    ;;
esac
GH
  chmod +x "$S/bin/gh"
  REAL_ENV=(GIT_ALLOW_PROTOCOL=file GIT_CONFIG_COUNT=1
    "GIT_CONFIG_KEY_0=url.file://$world/original.git.insteadOf"
    GIT_CONFIG_VALUE_0=https://github.com/example/firstmate.git)
}

real_state() {  # everything a run could change: the checkout's refs, HEAD and tracked files, and the Cortex repository's refs
  git -C "$S" for-each-ref
  git -C "$S" rev-parse HEAD
  git -C "$S" status --porcelain=v1 --untracked-files=no
  git -C "$CORTEX_GIT" for-each-ref
}

CONTEXT=(github.token=test-token)

# The script's lines are its own; the step owns where they go. So these
# assertions match the script's line by its prefix, "cortex-sync firstmate: ",
# and by what the stand-ins put in it: the pull request's address and
# GitHub's reason.
real_world 2
before=$(real_state)
run_step "$FM" sync sync "$S" "${REAL_ENV[@]}"
expect "new commits, request accepted: exit 0" status_is 0
expect "new commits, request accepted: the summary holds the script's result line, with the pull request's address" \
  grep -q '^cortex-sync firstmate: .*https://github.com/example/cortex/pull/1' "$S/summary.md"
expect "new commits, request accepted: GitHub was asked for the list, then to open one" \
  equal "$(wc -l <"$S/gh-calls" | tr -d ' ')" 2
# A call line names the request file, which the script makes in the temporary
# folder this run was given, so that folder's path is taken out before the
# lines are searched: a word in its name is not a word of the call.
GIVEN_TMP=${TMPDIR:-/tmp}
GH_CALLS=$(cat "$S/gh-calls")
GH_CALLS=${GH_CALLS//"$GIVEN_TMP"/<tmp>}
expect "new commits, request accepted: the pull request is asked of the Cortex repository only" \
  equal "$(grep -c -v 'repos/example/cortex/pulls' <<<"$GH_CALLS" || true)" 0
expect "new commits, request accepted: no ref, branch or tracked file changed" equal "$(real_state)" "$before"
expect "new commits, request accepted: the report is in the pull request, not the summary" \
  lacks "$S/summary.md" "<!-- cortex-sync firstmate "

# What the first untested GitHub behavior looks like if it fails.
real_world 2
before=$(real_state)
run_step "$FM" sync sync "$S" "${REAL_ENV[@]}" FAKE_GH_REFUSES=1
expect "request refused: exit 1" status_is 1
expect "request refused: the script's own line is the error, with GitHub's reason and where to look" \
  line_holds "$S/step.out" '::error title=Cortex sync firstmate failed::cortex-sync firstmate: ' \
  'Resource not accessible by integration (HTTP 403)' ' See cortex/docs/workflows.md, "When a run fails".'
expect "request refused: the same line is in the job summary" \
  grep -q '^cortex-sync firstmate: .*Resource not accessible by integration (HTTP 403)' "$S/summary.md"
expect "request refused: no ref, branch or tracked file changed" equal "$(real_state)" "$before"
# The report's stable lines, as cortex/docs/sync.md states them.
expect "request refused: the whole report the script computed is in the job summary" \
  grep -q '^<!-- cortex-sync firstmate [0-9a-f]\{40\} -->$' "$S/summary.md"
expect "request refused: with its merge result" grep -q '^- Merge: clean\.$' "$S/summary.md"

real_world 0
run_step "$FM" sync sync "$S" "${REAL_ENV[@]}"
expect "nothing new: exit 0" status_is 0
expect "nothing new: the summary says so" contains "$S/summary.md" "cortex-sync firstmate: nothing new"
expect "nothing new: GitHub is not asked anything" test ! -e "$S/gh-calls"
expect "nothing new: no report" lacks "$S/summary.md" "<!-- cortex-sync"

# The original cannot be reached: the address is left unmapped.
real_world 2
before=$(real_state)
run_step "$FM" sync sync "$S" GIT_ALLOW_PROTOCOL=file
expect "original unreachable: exit 1" status_is 1
expect "original unreachable: the error names the original the script could not reach" \
  grep -q '^::error title=Cortex sync firstmate failed::cortex-sync firstmate: .*github.com/example/firstmate' "$S/step.out"
expect "original unreachable: GitHub is not asked anything" test ! -e "$S/gh-calls"
expect "original unreachable: no ref, branch or tracked file changed" equal "$(real_state)" "$before"
expect "original unreachable: no report, since none was computed" lacks "$S/summary.md" "<!-- cortex-sync"
finish "simulated: real script and git, stand-in GitHub" "the firstmate step with the real sync script: an accepted, a refused and an unneeded request, and an unreachable original, each end with a clear line and nothing changed, and the refused one leaves its whole report in the summary"

# --- Cortex CI -----------------------------------------------------------------------

expect "pull requests and pushes, and no other trigger" equal "$(jq -c '.on | keys' "$CIJ")" '["pull_request","push"]'
expect "pushes to main" equal "$(jq -c .on.push "$CIJ")" '{"branches":["main"]}'
expect "pull requests into main" equal "$(jq -c .on.pull_request "$CIJ")" '{"branches":["main"]}'
expect "no job is conditional or waits for another" is_true "$CIJ" 'all(.jobs[]; (has("if") or has("needs")) | not)'
expect "a newer run replaces the older one" is_true "$CIJ" '.concurrency."cancel-in-progress" == true'
group=$(jq -r .concurrency.group "$CIJ")
pr7=$(wf text "$group" github.event.pull_request.number=7 github.ref=refs/pull/7/merge)
pr8=$(wf text "$group" github.event.pull_request.number=8 github.ref=refs/pull/8/merge)
main=$(wf text "$group" github.event.pull_request.number= github.ref=refs/heads/main)
expect "the group resolves" test -n "$pr7"
expect "two pull requests never share a group" differ "$pr7" "$pr8"
expect "a push to main shares no group with a pull request" differ "$main" "$pr7"
finish "static inspection, simulated" "Cortex CI runs on pull requests into main and pushes to main, and a newer run replaces only the older run of the same pull request or branch"

# The test step runs the real cortex/tests/run.sh, copied into the sandbox
# beside stand-in tests. The runner owns its report's wording; the step owns
# where the report goes, its error annotations and its exit status.
runner_sandbox() {  # a sandbox holding the real test runner
  sandbox
  mkdir -p "$S/cortex/tests"
  cp "$ROOT/cortex/tests/run.sh" "$S/cortex/tests/run.sh"
}

expect "the test step runs cortex/tests/run.sh" is_true "$CIJ" \
  '.jobs.tests.steps[] | select(.id == "tests") | .run | test("(^|\n)[^#\n]*bash cortex/tests/run.sh")'
expect "and requires the linters" is_true "$CIJ" \
  '.jobs.tests.steps[] | select(.id == "tests") | .env.CORTEX_TEST_REQUIRE_TOOLS == "1"'

CONTEXT=()
runner_sandbox
printf '#!/usr/bin/env bash\necho "ok - first"\n' >"$S/cortex/tests/passes.test.sh"
printf '#!/usr/bin/env bash\necho "not ok - second"\nexit 3\n' >"$S/cortex/tests/second-fails.test.sh"
# shellcheck disable=SC2016 # The sandboxed test expands these, not this shell.
printf '#!/usr/bin/env bash\nprintf "%%s" "${CORTEX_TEST_REQUIRE_TOOLS:-}" >"$SANDBOX/third-ran"\necho "ok - third"\n' \
  >"$S/cortex/tests/third.test.sh"
printf '#!/usr/bin/env bash\necho "helper ran"\nexit 9\n' >"$S/cortex/tests/helper.sh"
run_step "$CIJ" tests tests "$S"
expect "one failing test: the step fails" status_is 1
expect "one failing test: an error annotation names it" grep -q '^::error title=Cortex test failed::.*second-fails' "$S/step.out"
expect "one failing test: no annotation for a test that passed" lacks "$S/step.out" "::error title=Cortex test failed::ok"
expect "one failing test: one annotation only" equal "$(grep -c '^::error' "$S/step.out")" 1
expect "one failing test: the tests after it still ran" test -f "$S/third-ran"
expect "tests cannot skip their linter cases here" equal "$(calls "$S/third-ran")" 1
expect "a file that is not a *.test.sh is not run" lacks "$S/step.out" "helper ran"
expect "the runner's report is in the log" grep -q 'passes' "$S/step.out"
expect "the summary has the step's heading" contains "$S/summary.md" "### Cortex tests"
expect "the summary holds the runner's report on the passed test" grep -q 'passes' "$S/summary.md"
expect "and on the failed one" grep -q 'second-fails' "$S/summary.md"

runner_sandbox
printf '#!/usr/bin/env bash\necho "ok - a"\n' >"$S/cortex/tests/a.test.sh"
printf '#!/usr/bin/env bash\necho "ok - b"\n' >"$S/cortex/tests/b.test.sh"
run_step "$CIJ" tests tests "$S"
expect "all passing: the step passes" status_is 0
expect "all passing: no error is raised" lacks "$S/step.out" "::error"
expect "all passing: the summary has the runner's report" grep -q 'b' "$S/summary.md"

runner_sandbox
run_step "$CIJ" tests tests "$S"
expect "no test at all: the step fails" status_is 1
expect "no test at all: an error says the runner failed" grep -q '^::error title=Cortex tests::.*run.sh' "$S/step.out"

runner_sandbox
printf '#!/usr/bin/env bash\necho "not ok - wrong"\nexit 1\n' >"$S/cortex/tests/rate-100%%.test.sh"
run_step "$CIJ" tests tests "$S"
expect "a percent sign cannot start an escape in the annotation" grep -q '^::error title=Cortex test failed::.*rate-100%25' "$S/step.out"
finish "static inspection, simulated" "the test step runs every Cortex test through cortex/tests/run.sh with the linters required, puts its report in the job summary, annotates each failed test, and fails when one failed or none was found"

lint_sandbox() {  # a sandbox that is a git repository, with a recording shellcheck
  sandbox
  git init -q "$S"
  recorder "$S" shellcheck
}

lint_sandbox
mkdir -p "$S/cortex/bin" "$S/cortex/hooks" "$S/cortex/tests" "$S/cortex/docs" "$S/other"
printf 'echo "no interpreter line, named .sh"\n' >"$S/cortex/bin/tool.sh"
printf '#!/usr/bin/env bash\necho launcher\n' >"$S/cortex/bin/launcher"
printf '#!/bin/sh\necho hook\n' >"$S/cortex/hooks/pre-push"
printf '#!/usr/bin/env bash\necho test\n' >"$S/cortex/tests/x.test.sh"
printf '#!/usr/bin/env python3\nprint("not shell")\n' >"$S/cortex/bin/report"
printf '#!/usr/bin/env fish\necho not-posix\n' >"$S/cortex/bin/fishy"
# shellcheck disable=SC2016 # Markdown code span, not command substitution.
printf '# Notes\n\nRun `bash x.sh`.\n' >"$S/cortex/docs/notes.md"
printf '{"sh": true}\n' >"$S/cortex/data.json"
printf '#!/usr/bin/env bash\necho outside\n' >"$S/other/outside.sh"
ln -s bin/tool.sh "$S/cortex/link.sh"
git -C "$S" add -A
printf '#!/usr/bin/env bash\necho untracked\n' >"$S/cortex/untracked.sh"
run_step "$CIJ" lint lint "$S"
expect "the step passes when shellcheck does" status_is 0
expect "shellcheck is handed every tracked shell file under cortex/, by name or by interpreter line, and nothing else" \
  equal "$(grep -v -x 'shellcheck --version' "$S/tool-calls")" \
  "shellcheck --external-sources cortex/bin/launcher cortex/bin/tool.sh cortex/hooks/pre-push cortex/tests/x.test.sh"

lint_sandbox
mkdir -p "$S/cortex/bin"
printf '#!/usr/bin/env bash\necho tool\n' >"$S/cortex/bin/tool.sh"
git -C "$S" add -A
run_step "$CIJ" lint lint "$S" STUB_TOOL_STATUS=1
expect "the step fails when shellcheck does" differ "$STATUS" 0

lint_sandbox
mkdir -p "$S/cortex/docs"
printf '# Notes\n' >"$S/cortex/docs/notes.md"
git -C "$S" add -A
run_step "$CIJ" lint lint "$S"
expect "no shell file: the step fails" status_is 1
expect "no shell file: it says so" contains "$S/step.out" "::error title=Cortex lint::No shell file was found under cortex/."
expect "no shell file: shellcheck is not run on nothing" equal "$(calls "$S/tool-calls")" ""
finish simulated "the lint step hands shellcheck every tracked shell file under cortex/ and nothing else, and fails when shellcheck does or when it finds no file"

publish_sandbox() {  # a sandbox with a recording publish check and a recording git
  sandbox
  recording_script "$S/cortex/bin/cortex-publish-check.sh"
  recorder "$S" git
}

BASE_SHA=1111111111111111111111111111111111111111
HEAD_SHA=2222222222222222222222222222222222222222
MERGE_SHA=3333333333333333333333333333333333333333
BEFORE_SHA=4444444444444444444444444444444444444444
ZERO_SHA=0000000000000000000000000000000000000000
FETCH="git fetch --quiet --no-tags https://github.com/example/firstmate.git +refs/heads/main:refs/cortex-ci/original"
CHECK="--public --upstream refs/cortex-ci/original --"
pull_request=(github.event_name=pull_request "github.event.pull_request.base.sha=$BASE_SHA"
  "github.event.pull_request.head.sha=$HEAD_SHA" github.event.before= "github.sha=$MERGE_SHA")

publish_sandbox
CONTEXT=("${pull_request[@]}")
run_step "$CIJ" publish-check publish "$S"
expect "pull request: the step passes when the check does" status_is 0
expect "pull request: the original's branch is fetched by the address the record names" equal "$(calls "$S/tool-calls")" "$FETCH"
expect "pull request: the commits its head has and its base lacks, public rules, the original left out" \
  equal "$(calls "$S/script-calls")" "$CHECK $BASE_SHA..$HEAD_SHA"

publish_sandbox
CONTEXT=(github.event_name=push github.event.pull_request.base.sha= github.event.pull_request.head.sha=
  "github.event.before=$BEFORE_SHA" "github.sha=$HEAD_SHA")
run_step "$CIJ" publish-check publish "$S"
expect "push: the commits the push added" equal "$STATUS:$(calls "$S/script-calls")" "0:$CHECK $BEFORE_SHA..$HEAD_SHA"

publish_sandbox
CONTEXT=(github.event_name=push github.event.pull_request.base.sha= github.event.pull_request.head.sha=
  "github.event.before=$ZERO_SHA" "github.sha=$HEAD_SHA")
run_step "$CIJ" publish-check publish "$S"
expect "push that creates the branch: everything the original lacks" \
  equal "$STATUS:$(calls "$S/script-calls")" "0:$CHECK $HEAD_SHA"

publish_sandbox
CONTEXT=("${pull_request[@]}")
run_step "$CIJ" publish-check publish "$S" STUB_STATUS=1
expect "a refused commit fails the step" status_is 1

publish_sandbox
run_step "$CIJ" publish-check publish "$S" STUB_TOOL_STATUS=1
expect "a failed fetch fails the step" differ "$STATUS" 0
expect "a failed fetch: nothing is checked against a missing history" equal "$(calls "$S/script-calls")" ""

publish_sandbox
jq 'del(.original)' "$S/cortex/provenance/firstmate.json" >"$S/record.json"
mv "$S/record.json" "$S/cortex/provenance/firstmate.json"
run_step "$CIJ" publish-check publish "$S"
expect "a record without the original: the step fails" status_is 1
expect "a record without the original: it says so" contains "$S/step.out" \
  "::error title=Cortex publish check::cortex/provenance/firstmate.json does not name the original repository and its branch."
expect "a record without the original: nothing is fetched or checked" \
  equal "$(calls "$S/tool-calls")$(calls "$S/script-calls")" ""
finish simulated "the publish check step checks the commits a pull request or a push adds, with the public rules only and the original's own history left out"

# --- the inherited workflows ----------------------------------------------------------

# cortex/docs/workflows.md owns the audit of the inherited workflows. This
# case keeps its conclusion true as upstream changes them: a workflow that
# arrives with a sync, or changes in one, fails here when it could write, reads
# a secret, leaves its permissions to the repository's default, or runs
# third-party code that is not pinned to a commit.
# shellcheck disable=SC2016 # A jq program: jq expands these, not the shell.
INHERITED_PROBLEMS='(.permissions) as $top
  | (.jobs // {}) | to_entries[]
  | .key as $job | .value as $j
  | (($j.permissions // $top) as $p
      | if $p == null then "job \($job) names no permissions, so it holds whatever the repository grants by default"
        elif ($p | type) == "string" then (if $p == "read-all" then empty else "job \($job) holds \($p)" end)
        else ($p | to_entries[] | select(.value != "read" and .value != "none") | "job \($job) holds \(.key): \(.value)")
        end),
    (if ($j | has("secrets")) then "job \($job) passes secrets to another workflow" else empty end)'

n_inherited=0
problems=''
for file in "$WF_DIR"/*.yml "$WF_DIR"/*.yaml; do
  [ -f "$file" ] || continue
  base=${file##*/}
  case $base in
    cortex-*) continue ;;
  esac
  n_inherited=$((n_inherited + 1))
  doc=$TMP/inherited-$n_inherited.json
  if ! wf json "$file" >"$doc"; then
    problems="$problems$base: cannot be parsed as YAML"$'\n'
    continue
  fi
  while IFS= read -r line; do
    [ -z "$line" ] || problems="$problems$base: $line"$'\n'
  done < <(jq -r "$INHERITED_PROBLEMS" "$doc")
  while IFS= read -r line; do
    [ -z "$line" ] || problems="$problems$base: references $line"$'\n'
  done < <(secret_references "$file")
  while IFS= read -r reference; do
    [ -z "$reference" ] || pinned "$reference" ||
      problems="$problems$base: runs $reference, which is neither a full commit id nor a first-party action at a version tag"$'\n'
  done < <(jq -r "$USES" "$doc")
done
while IFS= read -r line; do
  [ -z "$line" ] || note "$line"
done <<EOF
$problems
EOF
expect "no inherited workflow can write, reads a secret, or runs unpinned third-party code" test -z "$problems"
finish "static inspection" "all $n_inherited inherited workflows are read-only and secret-free, and pin their third-party actions to a commit"

[ "$failures" -eq 0 ]
