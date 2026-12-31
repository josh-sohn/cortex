#!/usr/bin/env bash
# nexus/tests/axi-update.test.sh - nexus axi-update: which version is chosen, that it starts, and the way back when it does not.
#
# Run from the repository root: bash nexus/tests/axi-update.test.sh
#
# Every case has a temporary home and a temporary npm folder with the five
# tools in it. npm is a stand-in that answers `view` from one JSON file per
# package and installs by writing a small tool of the asked version; gh is a
# stand-in that answers with a date. No case reaches the registry, GitHub or a
# tool of this machine. All cases are simulated tests for npm and GitHub; the
# files written and the tools started are real.
# Prints one "ok" or "not ok" line per case and exits non-zero on any failure.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
SCRIPT=$ROOT/nexus/bin/nexus-axi-update.sh
unset FM_HOME FM_ROOT FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE
for v in $(compgen -v npm_config_) $(compgen -v NPM_CONFIG_); do unset "$v"; done

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-axi-update-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT
# The system's own folders and jq, so that no tool of this machine is found.
BASE_PATH=/usr/bin:/bin:/usr/sbin:/sbin
TOOLS='gh-axi tasks-axi quota-axi lavish-axi chrome-devtools-axi'

STAND=$TMP_ROOT/stand
mkdir -p "$STAND"
cat >"$STAND/npm" <<'NPM'
#!/usr/bin/env bash
# Stand-in for npm, over $FAKE_NPM. Logs each call in calls.
#   registry/<pkg>.json   what `view` answers; absent: the registry is down
#   broken/<pkg>@<v>      that version is installed but does not start
#   refuse/<pkg>@<v>      npm fails to install it and leaves what was there
#   wreck/<pkg>@<v>       npm fails to install it and leaves nothing that starts
#   on-install            run once before the next install
set -u
d=${FAKE_NPM:?}
printf '%s\n' "$*" >>"$d/calls"
case $1 in
  prefix) echo "$d/prefix" ;;
  view)
    cat "$d/registry/$2.json" 2>/dev/null && exit 0
    printf 'npm error code ECONNREFUSED\nnpm error connect refused by the test\n' >&2
    exit 1
    ;;
  install)
    [ ! -x "$d/on-install" ] || { mv "$d/on-install" "$d/ran-install"; "$d/ran-install"; }
    spec=${!#}
    pkg=${spec%@*} v=${spec##*@}
    if [ -e "$d/refuse/$spec" ]; then
      printf 'npm error code ETARGET\nnpm error refused by the test\n' >&2
      exit 1
    fi
    "$d/put" "$pkg" "$v"
    [ ! -e "$d/broken/$spec" ] || printf '#!/bin/sh\nexit 7\n' >"$d/prefix/lib/node_modules/$pkg/tool"
    [ ! -e "$d/wreck/$spec" ] || { printf '#!/bin/sh\nexit 7\n' >"$d/prefix/lib/node_modules/$pkg/tool"; exit 1; }
    ;;
  *) echo "npm stand-in: unexpected $1" >&2; exit 2 ;;
esac
NPM
cat >"$STAND/gh" <<'GH'
#!/usr/bin/env bash
# Stand-in for gh: only the request for GitHub's date.
[ "$*" = "api --include --method GET rate_limit" ] || { echo "gh stand-in: unexpected $*" >&2; exit 2; }
[ -s "$FAKE_NPM/date" ] || exit 1
printf 'HTTP/2.0 200 OK\r\nDate: %s\r\n\r\n{}\n' "$(cat "$FAKE_NPM/date")"
GH
# put <pkg> <version>: a tool of that version in the npm folder.
cat >"$STAND/put" <<'PUT'
#!/usr/bin/env bash
d=${FAKE_NPM:?} p=$FAKE_NPM/prefix/lib/node_modules/$1
rm -rf "${p:?}"
mkdir -p "$p" "$d/prefix/bin"
printf '{"name":"%s","version":"%s","bin":{"%s":"tool"}}\n' "$1" "$2" "$1" >"$p/package.json"
printf '#!/bin/sh\n[ "$1" = --help ] && { echo help; exit 0; }\necho "%s"\n' "$2" >"$p/tool"
chmod +x "$p/tool"
ln -sf "../lib/node_modules/$1/tool" "$d/prefix/bin/$1"
PUT
chmod +x "$STAND"/*
ln -s "$(command -v jq)" "$STAND/jq"

# list <pkg> <version>=<published>...: what the registry lists; the last one is latest.
list() {
  local pkg=$1 pair
  shift
  for pair in "$@"; do printf '%s\t%s\n' "${pair%%=*}" "${pair#*=}"; done |
    jq -Rn '[inputs | split("\t")] as $all
      | {time: ($all | map({key: .[0], value: .[1]}) | from_entries), versions: ($all | map(.[0])),
         "dist-tags": {latest: $all[-1][0]}}' >"$FAKE_NPM/registry/$pkg.json"
}

# world <name>: the five tools at 1.0.0, all current, and GitHub's date at
# noon on 10 January.
world() {
  local t
  W=$TMP_ROOT/$1
  mkdir -p "$W/home" "$W/npm/registry" "$W/npm/broken" "$W/npm/refuse" "$W/npm/wreck"
  export FAKE_NPM=$W/npm FM_HOME=$W/home
  cp "$STAND/put" "$FAKE_NPM/put"
  PATH=$STAND:$FAKE_NPM/prefix/bin:$BASE_PATH
  echo 'Sun, 10 Jan 2027 12:00:00 GMT' >"$FAKE_NPM/date"
  for t in $TOOLS; do
    "$STAND/put" "$t" 1.0.0
    list "$t" 1.0.0=2027-01-01T00:00:00.000Z
  done
}

run() {  # [<arg>...]
  STATUS=0
  OUT=$("$BASH" "$SCRIPT" "$@" 2>"$W/err" </dev/null) || STATUS=$?
}

FAILURES=0
NOTES=
expect() {  # <what> <command>...
  "${@:2}" || NOTES="$NOTES#   failed: $1"$'\n'
}
finish() {  # <case>
  if [ -z "$NOTES" ]; then
    printf 'ok - %s\n' "$1"
  else
    printf 'not ok - %s\n%s' "$1" "$NOTES"
    printf '%s\n' "$OUT" | sed 's/^/#   out: /'
    sed 's/^/#   err: /' "$W/err"
    FAILURES=$((FAILURES + 1))
  fi
  NOTES=
}
says() { grep -qxF -- "$1" <<<"$OUT"; }
says_part() { grep -qF -- "$1" <<<"$OUT"; }
status() { [ "$STATUS" -eq "$1" ]; }
at_version() { [ "$("$FAKE_NPM/prefix/bin/$1" --version 2>/dev/null)" = "$2" ]; }
installs() { grep -c '^install ' "$FAKE_NPM/calls" || true; }
log_lines() { cat "$FM_HOME/data/nexus-tool-updates.log" 2>/dev/null; }
is() { [ "$1" = "$2" ]; }
no_open() { [ "$(jq -r 'has("open")' "$FM_HOME/state/.nexus-axi-update.json" 2>/dev/null || echo false)" = false ]; }

world current
run
expect "exit 0" status 0
expect "each tool is named current" is "$(printf '%s\n' "$OUT" | grep -c ': current: 1.0.0$')" 5
expect "nothing installed" is "$(installs)" 0
expect "no log" is "$(log_lines)" ''
finish "five current tools: one line each, nothing installed and nothing recorded"

world newer
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z 1.2.0=2027-01-08T11:59:59.000Z
list tasks-axi 1.0.0=2027-01-01T00:00:00.000Z 1.0.9=2027-01-02T00:00:00.000Z 1.0.10=2027-01-03T00:00:00.000Z
run
expect "exit 0" status 0
expect "the newest one, exactly two days old, is installed" says "gh-axi: updated: 1.0.0 -> 1.2.0"
expect "numbers are compared as numbers" says "tasks-axi: updated: 1.0.0 -> 1.0.10"
expect "both start" at_version gh-axi 1.2.0
expect "two installs" is "$(installs)" 2
expect "exact version, public registry, no scripts, old dependencies" grep -qxF -- \
  "install --global --registry https://registry.npmjs.org/ --before 2027-01-08T12:00:00Z --ignore-scripts --no-audit --no-fund --loglevel error gh-axi@1.2.0" "$FAKE_NPM/calls"
expect "one line of record each" is "$(log_lines | cut -d' ' -f2-)" $'gh-axi 1.0.0 -> 1.2.0\ntasks-axi 1.0.0 -> 1.0.10'
expect "nothing left open" no_open
run
expect "a second run installs nothing" is "$(installs)" 2
finish "a newer version that is two days old is installed under its exact number and gets one line of record"

world young
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-07T00:00:00.000Z 1.2.0=2027-01-08T12:00:01.000Z
list quota-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-10T00:00:00.000Z
run
expect "the newest one old enough" says "gh-axi: updated: 1.0.0 -> 1.1.0"
expect "one that is too young waits" says "quota-axi: current: 1.0.0; 1.1.0 waits until it is two days old"
finish "a version younger than two days waits, and an older new one is taken meanwhile"

world odd
jq -n '{time: {"1.0.0": "2027-01-01T00:00:00.000Z", "1.1.0-beta.1": "2027-01-02T00:00:00.000Z", "2.0.0": "2027-01-02T00:00:00.000Z",
  "1.5.0": "2027-01-02T00:00:00.000Z", "1.0.1": "2027-01-02T00:00:00.000Z"},
  versions: ["1.0.0", "1.0.1", "1.1.0-beta.1", "2.0.0"], "dist-tags": {latest: "1.0.1"}}' >"$FAKE_NPM/registry/gh-axi.json"
"$STAND/put" tasks-axi 1.4.0
echo '{"nothing": true}' >"$FAKE_NPM/registry/quota-axi.json"
run
expect "neither a prerelease, nor a withdrawn one, nor one above latest" says "gh-axi: updated: 1.0.0 -> 1.0.1"
expect "never an older version" says "tasks-axi: current: 1.4.0"
expect "an answer without versions is not read as nothing new" says "quota-axi: unchecked: 1.0.0; the registry's answer names no version"
expect "exit 3" status 3
finish "prereleases, withdrawn versions, versions above the latest tag and older versions are never installed"

world bad
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
: >"$FAKE_NPM/broken/gh-axi@1.1.0"
run
expect "exit 1" status 1
expect "says it is back" says_part "gh-axi: failed: 1.0.0; 1.1.0 did not start (--version ended with status 7), so 1.0.0 is back"
expect "the version before works" at_version gh-axi 1.0.0
expect "the other tools were still checked" says "chrome-devtools-axi: current: 1.0.0"
expect "one line of record" is "$(log_lines | cut -d' ' -f2-)" "gh-axi 1.0.0 -> 1.1.0 did not start (--version ended with status 7); 1.0.0 is back"
run
expect "the bad version is not tried again" is "$(installs)" 2
expect "and is named" says "gh-axi: current: 1.0.0; 1.1.0 did not start and is not tried again"
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z 1.1.1=2027-01-06T00:00:00.000Z
run
expect "the one after it is taken" says "gh-axi: updated: 1.0.0 -> 1.1.1"
finish "a published version that does not start is replaced by the one before, remembered, and passed over until a newer one comes"

world wrecked
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
: >"$FAKE_NPM/wreck/gh-axi@1.1.0"
run
expect "put back" at_version gh-axi 1.0.0
expect "says so" says_part "so 1.0.0 is back"
finish "an install that fails and leaves a broken tool behind is undone"

world stuck
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
: >"$FAKE_NPM/broken/gh-axi@1.1.0"
: >"$FAKE_NPM/refuse/gh-axi@1.0.0"
run
expect "exit 1" status 1
expect "says that neither starts and how to repair it" says_part "put it back with: npm install --global gh-axi@1.0.0"
rm "$FAKE_NPM/refuse/gh-axi@1.0.0"
run
expect "the next run puts it back" at_version gh-axi 1.0.0
expect "nothing left open" no_open
finish "a version that cannot be put back is named with the command, and the next run tries again"

world refused
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
: >"$FAKE_NPM/refuse/gh-axi@1.1.0"
run
expect "exit 3" status 3
expect "the reason, and the old version still there" says "gh-axi: unchecked: 1.0.0; npm could not install 1.1.0: refused by the test"
expect "still works" at_version gh-axi 1.0.0
expect "nothing left open" no_open
finish "an install npm refuses leaves the old version, and is tried again another time"

world cut-off
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
# npm and the run are killed while the tool is half replaced.
cat >"$FAKE_NPM/on-install" <<HOOK
#!/bin/sh
printf '#!/bin/sh\nexit 7\n' >"$FAKE_NPM/prefix/lib/node_modules/gh-axi/tool"
kill -KILL "\$(cat "$W/pid")" "\$PPID"
HOOK
chmod +x "$FAKE_NPM/on-install"
# shellcheck disable=SC2016 # The inner shell expands them.
( "$BASH" -c 'echo $$ >"$1"; exec "$BASH" "$2"' _ "$W/pid" "$SCRIPT" </dev/null; : ) >/dev/null 2>&1
expect "the change is on record" is "$(jq -c .open "$FM_HOME/state/.nexus-axi-update.json")" '{"tool":"gh-axi","from":"1.0.0","to":"1.1.0"}'
expect "the tool does not start" is "$("$FAKE_NPM/prefix/bin/gh-axi" --version; echo $?)" 7
run
expect "the next run puts the version before back" at_version gh-axi 1.0.0
expect "nothing left open" no_open
finish "a run killed in the middle of an install is undone by the next one"

world silent
rm "$FAKE_NPM/registry/gh-axi.json"
run
expect "exit 3" status 3
expect "says why" says "gh-axi: unchecked: 1.0.0; the registry did not answer: connect refused by the test"
expect "the others were checked" says "tasks-axi: current: 1.0.0"
finish "a registry that does not answer: that tool is not checked, and nothing else changes"

world no-date
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
: >"$FAKE_NPM/date"
run
expect "nothing installed" is "$(installs)" 0
expect "exit 3" status 3
expect "says why" says "gh-axi: unchecked: 1.0.0; GitHub gave no date to count a version's age from"
echo 'Sun, 03 Jan 2027 12:00:00 GMT' >"$FAKE_NPM/date"
run
expect "the age is counted from GitHub's date and not from this machine's clock" \
  says "gh-axi: current: 1.0.0; 1.1.0 waits until it is two days old"
finish "a version's age never rests on this machine's clock: without GitHub's date nothing is installed"

world elsewhere
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
mkdir "$W/first"
printf '#!/bin/sh\necho 1.0.0\n' >"$W/first/gh-axi"
chmod +x "$W/first/gh-axi"
rm "$FAKE_NPM/prefix/bin/tasks-axi"
PATH=$W/first:$PATH run
expect "exit 1" status 1
expect "a copy npm did not install is left alone" says "gh-axi: failed: left alone: $W/first/gh-axi is not the copy npm keeps in $FAKE_NPM/prefix/lib/node_modules"
expect "a missing tool is named" says "tasks-axi: failed: not on the PATH; install it with: npm install --global tasks-axi"
expect "nothing installed" is "$(installs)" 0
finish "a copy that is not npm's, and a missing tool, are named and left alone"

world read-only
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
chmod a-w "$FAKE_NPM/prefix/lib/node_modules"
run
chmod u+w "$FAKE_NPM/prefix/lib/node_modules"
if [ "$(id -u)" = 0 ]; then
  echo "ok - a folder this user cannot write is left alone # SKIP root can write every folder"
  NOTES=
else
  expect "exit 1" status 1
  expect "says so" says_part "gh-axi: failed: 1.0.0; 1.1.0 is not installed, because"
  expect "nothing installed" is "$(installs)" 0
  finish "a folder this user cannot write is left alone"
fi

world dry
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
run --dry-run
expect "exit 0" status 0
expect "says what it would do" says "gh-axi: would-update: 1.0.0 -> 1.1.0"
expect "nothing installed" is "$(installs)" 0
finish "--dry-run says what would be installed and installs nothing"

world two-at-once
list gh-axi 1.0.0=2027-01-01T00:00:00.000Z 1.1.0=2027-01-05T00:00:00.000Z
# While npm installs, a second run starts.
printf '#!/bin/sh\n"%s" "%s" >"%s" 2>&1 </dev/null\necho $? >"%s"\n' "$BASH" "$SCRIPT" "$W/second.out" "$W/second.status" >"$FAKE_NPM/on-install"
chmod +x "$FAKE_NPM/on-install"
run
expect "the first one does its work" says "gh-axi: updated: 1.0.0 -> 1.1.0"
expect "the second one stops at once" is "$(cat "$W/second.status")" 3
expect "and says why" grep -q "another run is under way" "$W/second.out"
expect "one install" is "$(installs)" 1
finish "two runs at once: the second does nothing"

world usage
run --help
expect "help" says_part "Usage: nexus-axi-update.sh"
run --nonsense
expect "unknown argument" status 2
finish "help and a usage error"

[ "$FAILURES" -eq 0 ]
