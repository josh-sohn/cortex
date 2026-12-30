#!/usr/bin/env bash
# cortex/tests/fleet.test.sh - the fleet view: the gate on the far side, the
# machine list, `cortex fleet status` and its digest.
#
# Run from the repository root: bash cortex/tests/fleet.test.sh
# Offline. No host is contacted and the real ssh is never run: a stand-in
# named ssh is first on the PATH. It logs every call and answers for an alias
# as that alias's file in the case's folder says. For a `gate` answer it does
# what the real server does with a forced command: it runs that command
# through `/bin/sh -c`, in an empty environment with the server's default
# PATH, and puts the words the caller sent, joined by blanks, in
# SSH_ORIGINAL_COMMAND. Beside it sit guard stubs for scp, sftp, rsync, curl,
# wget, nc, the harnesses, the validation pipeline and the terminal tools;
# every guard call, and every ssh call the stand-in has no answer for, is
# written to the case's guard file, which each case that contacts anything
# checks is empty.
#
# Fixture homes are built as upstream's own tests of these views build theirs
# (tests/fm-inbox.test.sh, tests/fm-fleet-snapshot-contribution-input.test.sh):
# a folder with state/, data/, config/ and projects/, a backlog, task records
# and status files. A `sample` home gets a bin link to this repository's bin/,
# so the gate runs upstream's real views in it. A `fake` home gets a bin/ of
# its own whose two commands print what the case prepared, for the answers no
# real home gives on demand: a failed view, a view past its bound, output the
# gate cannot read, more records than it sends.
#
# Labels: "automated" when every assertion rests on the real gate and
# upstream's real views run on this machine; "simulated" when it rests on the
# stand-in ssh, on a fake home's prepared output or on a text the case itself
# prepared. Prints one "ok" or "not ok" line per case and exits non-zero when
# any case fails.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
GATE=$ROOT/cortex/bin/cortex-fleet-gate.sh
WORD=cortex-fleet-status-1

# Nothing from the shell that started the suite may point a case at a real home.
unset FM_HOME FM_ROOT FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE \
  FM_PROJECTS_OVERRIDE FM_TASK_ID FM_TASK_INBOX FM_BACKEND FM_SUPERVISION_MODEL HERDR_ENV \
  HERDR_PANE_ID HERDR_SOCKET_PATH HERDR_SESSION TMUX TMUX_PANE SSH_ORIGINAL_COMMAND \
  CORTEX_FLEET_CONNECT_SECONDS CORTEX_FLEET_TOTAL_SECONDS
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR

# The gate is installed as a forced command, `<gate> <home>`, which the server
# hands to a shell as it is, and the gate takes a home that is one plain
# absolute path. So this test's homes, and the path it reaches the gate by,
# hold only letters, digits, '.', '_', '-' and '/': when the given temporary
# folder or the repository does not, the folder is made under /tmp and the
# gate is reached through a link from it.
TMP_BASE=${TMPDIR:-/tmp}
case $TMP_BASE in *[!A-Za-z0-9._/-]*) TMP_BASE=/tmp ;; esac
TMP_ROOT=$(mktemp -d "$TMP_BASE/cortex-fleet-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT
case $GATE in
  *[!A-Za-z0-9._/-]*)
    ln -s "$ROOT/cortex/bin" "$TMP_ROOT/cortex-bin"
    GATE=$TMP_ROOT/cortex-bin/cortex-fleet-gate.sh
    ;;
esac

export HOME=$TMP_ROOT/user
mkdir -p "$HOME"

# --- the stand-in ssh and the guard stubs --------------------------------------------

STUBS=$TMP_ROOT/stubs
mkdir -p "$STUBS"
cat > "$STUBS/ssh" << 'SSH'
#!/usr/bin/env bash
# Stand-in for ssh. Logs "<every argument, tab separated>" in $FAKE_SSH_DIR/calls,
# then answers as $FAKE_SSH_DIR/<alias>.answer says:
#   gate <forced command>  what the server does for a key with that forced command
#   down                   no connection: ssh's own error, status 255
#   hang                   never answers
#   noshell                a server whose key has no forced command: its shell runs the words
#   print <status>         prints <alias>.body and ends with that status
set -u
dir=${FAKE_SSH_DIR:?}
{
  printf 'ssh'
  printf '\t%s' "$@"
  printf '\n'
} >> "$dir/calls"
while [ "$#" -gt 0 ]; do
  case $1 in
    --) shift; break ;;
    -T) shift ;;
    -o) shift 2 ;;
    *)
      printf 'ssh stand-in: unexpected argument before the alias: %s\n' "$1" >> "$dir/guard"
      exit 99
      ;;
  esac
done
alias=${1-}
[ "$#" -eq 0 ] || shift
words=$*
if [ ! -f "$dir/$alias.answer" ]; then
  printf 'ssh stand-in: no answer prepared for the alias %s\n' "$alias" >> "$dir/guard"
  exit 99
fi
mode='' rest=''
IFS=' ' read -r mode rest < "$dir/$alias.answer"
case $mode in
  gate)
    exec env -i "HOME=$FAKE_FAR_HOME" USER=far LOGNAME=far SHELL=/bin/sh "PATH=$FAKE_FAR_PATH" \
      "SSH_ORIGINAL_COMMAND=$words" /bin/sh -c "$rest"
    ;;
  down)
    printf 'ssh: connect to host %s port 22: Operation timed out\n' "$alias" >&2
    exit 255
    ;;
  hang)
    printf '%s\n' "$$" > "$dir/$alias.pid"
    exec sleep 600
    ;;
  noshell)
    printf 'sh: %s: command not found\n' "${words%% *}" >&2
    exit 127
    ;;
  print)
    cat "$dir/$alias.body"
    exit "${rest:-0}"
    ;;
esac
printf 'ssh stand-in: unknown answer %s\n' "$mode" >> "$dir/guard"
exit 99
SSH
for tool in scp sftp rsync curl wget nc claude codex pi no-mistakes gh tmux herdr zellij; do
  cat > "$STUBS/$tool" << GUARD
#!/bin/sh
printf '%s was run: %s\n' "$tool" "\$*" >> "\${FAKE_SSH_DIR:-$TMP_ROOT}/guard"
exit 99
GUARD
done
chmod +x "$STUBS"/*
export PATH=$STUBS:$PATH

# What the stand-in's server gives a forced command: an empty environment and
# this PATH. On a host with no bash there, the folder of the bash that runs
# this file is added, and the bare-shell case says so.
FAR_PATH=/usr/bin:/bin:/usr/sbin:/sbin
BARE_BASH=yes
if ! env -i "PATH=$FAR_PATH" /bin/sh -c 'command -v bash' > /dev/null 2>&1; then
  BARE_BASH=no
  FAR_PATH=$FAR_PATH:$(dirname -- "$BASH")
fi
export FAKE_FAR_PATH=$FAR_PATH FAKE_FAR_HOME=$TMP_ROOT/far-user
mkdir -p "$FAKE_FAR_HOME"

# --- assertions ------------------------------------------------------------------

FAILURES=0
CASE_ERRORS=''
OUT='' ERR='' RC=0

expect() {  # <what> <command>...: one assertion of the current case
  "${@:2}" || CASE_ERRORS="$CASE_ERRORS; $1"
}

finish() {  # <label> <case name>
  if [ -z "$CASE_ERRORS" ]; then
    printf 'ok - %s [%s]\n' "$2" "$1"
  else
    printf 'not ok - %s [%s]:%s\n' "$2" "$1" "${CASE_ERRORS#;}"
    printf '%s\n' "$OUT" | cut -c 1-300 | sed 's/^/#   /' | sed -n '1,60p'
    [ -z "$ERR" ] || printf '%s\n' "$ERR" | cut -c 1-300 | sed 's/^/#   stderr: /' | sed -n '1,10p'
    FAILURES=$((FAILURES + 1))
  fi
  CASE_ERRORS=''
}

line() {  # <label>: the value of that line of the last run's output
  printf '%s\n' "$OUT" | awk -v p="$1: " 'index($0, p) == 1 { print substr($0, length(p) + 1); exit }'
}
has() { case $1 in *"$2"*) return 0 ;; esac; return 1; }
# lacks <text> <needle>: the text does not hold the needle. The path of this
# run's temporary folder is taken out of the text first: the scripts print it,
# and a word in the name of a folder the run was given is not a word of
# theirs. A needle that is itself a path under that folder is searched for in
# the text as it is.
lacks() {
  local text=$1
  case $2 in *"$TMP_ROOT"*) ;; *) text=${text//"$TMP_ROOT"/<tmp>} ;; esac
  ! has "$text" "$2"
}
starts() { case $1 in "$2"*) return 0 ;; esac; return 1; }
equal() { [ "$1" = "$2" ]; }
not() { ! "$@"; }
matches() { [[ $1 =~ $2 ]]; }
status_is() { [ "$RC" -eq "$1" ]; }
one_line() { [ "$(printf '%s\n' "$1" | wc -l | tr -d ' ')" -eq 1 ] && [ -n "$1" ]; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
empty_file() { [ ! -s "$1" ]; }
iso_of() { jq -nr --argjson t "$1" '$t | todate'; }

TIME='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'

# The words no counts-level answer may hold: every piece of free text the
# sample home is built with.
SECRETS='zebra-task ibex-task yak-task mate-one live-hold dated-hold QUOKKA NARWHAL OKAPI WOMBAT GAZELLE IMPALA'
SECRETS="$SECRETS direct-PR no-mistakes claude codex"

# no_secret_under <folder> <text> [<home path>]: none of those words in the
# text once every occurrence of the folder's path is taken out of it, and not
# the home's path anywhere in the text as it is. A digest prints the calling
# home's path and the list's, and a word in the name of the folder a run was
# given is not free text from a fixture. Only that exact path is taken out, so
# a word anywhere else, further down such a path included, is still found.
# With no folder, the text is searched as it is.
no_secret_under() {
  local folder=$1 text=$2 word
  [ -z "$folder" ] || text=${text//"$folder"/<tmp>}
  for word in $SECRETS; do
    case $text in *"$word"*) return 1 ;; esac
  done
  [ -z "${3-}" ] || lacks "$2" "$3"
}

no_secret() {  # <text> [<home path>]: the same, for the folder every path of this run lies under
  no_secret_under "$TMP_ROOT" "$@"
}

# tree <folder>: every path under it but the bin link, with each file's
# checksum, so a write anywhere in a home shows.
tree() {
  (
    cd "$1" || exit 1
    find . -path ./bin -prune -o -print | LC_ALL=C sort
    find . -path ./bin -prune -o -type f -print | LC_ALL=C sort | while IFS= read -r file; do
      printf '%s %s\n' "$(cksum < "$file")" "$file"
    done
  )
}

# untouched <folder> <marker file>: nothing under the folder is newer than the marker.
untouched() {
  [ -z "$(find "$1" -path "$1/bin" -prune -o -newer "$2" -print)" ]
}

# --- fixture homes -----------------------------------------------------------------

HOMES=$TMP_ROOT/h
mkdir -p "$HOMES"
case $HOMES in
  *[!A-Za-z0-9._/-]*)
    echo "not ok - this test needs a temporary folder whose path holds only letters, digits, '.', '_', '-' and '/': $HOMES"
    exit 1
    ;;
esac

# sample_home <name>: a home as upstream's tests build theirs, read by
# upstream's real views through a bin link. Prints its path.
sample_home() {
  local home=$HOMES/$1 held
  held=$(jq -nr 'now - 2 * 86400 | todate')
  mkdir -p "$home/state/inbox" "$home/data" "$home/config" "$home/projects"
  ln -s "$ROOT/bin" "$home/bin"
  cat > "$home/data/backlog.md" << EOF
## In flight
- [ ] zebra-task - QUOKKA build the sample thing (repo: sample) (kind: ship) (since 2026-12-20)
- [ ] ibex-task - QUOKKA look into the sample bug (repo: sample) (kind: scout) (since 2026-12-21)

## Queued
- [ ] live-hold - QUOKKA choose a route (repo: sample) (kind: captain) (hold: NARWHAL choose a route) (hold-kind: captain)
  Captain hold set: $held
- [ ] dated-hold - QUOKKA dated call (repo: sample) (kind: captain) (hold: NARWHAL revisit later) (hold-kind: captain) (hold-until: 2099-01-01)
  Captain hold set: 2026-01-01T00:00:00Z
- [ ] blocked-hold - QUOKKA blocked call blocked-by: zebra-task (repo: sample) (kind: captain) (hold: NARWHAL wait for the build) (hold-kind: captain)
  Captain hold set: 2026-01-01T00:00:00Z
- [ ] aged-hold - QUOKKA aged call (repo: sample) (kind: captain) (hold: NARWHAL an old question) (hold-kind: captain)
  Captain hold set: 2026-01-01T00:00:00Z
- [ ] later-work - QUOKKA later work (repo: sample) (kind: ship)

## Done
EOF
  printf 'kind=ship\nharness=claude\nmodel=IMPALA-model\nmode=direct-PR\nproject=sample\nbranch=fm/GAZELLE-branch\npr=https://github.com/example/sample/pull/7\n' \
    > "$home/state/zebra-task.meta"
  printf 'working [at=1790000000]: WOMBAT setup done\ndone [at=1790000600]: PR https://github.com/example/sample/pull/7 ready WOMBAT\n' \
    > "$home/state/zebra-task.status"
  printf 'kind=scout\nharness=codex\nmode=\nproject=sample\n' > "$home/state/ibex-task.meta"
  printf 'needs-decision [key=route] [at=1790000300]: WOMBAT which route\n' > "$home/state/ibex-task.status"
  printf 'kind=ship\nharness=claude\nmode=no-mistakes\nproject=sample\npr=https://gitlab.example.com/group/sub/proj/-/merge_requests/3\n' \
    > "$home/state/yak-task.meta"
  printf 'working [at=1790000100]: WOMBAT pushing\n' > "$home/state/yak-task.status"
  printf 'kind=secondmate\nharness=claude\n' > "$home/state/mate-one.meta"
  printf 'id=1-a\nat=2026-12-23T00:00:00Z\nsource=text\nannounce_marker=1\n--\nOKAPI please look at this\n' \
    > "$home/state/inbox/1-a.note"
  printf 'id=2-b\nat=2026-12-23T00:00:01Z\nsource=text\nannounce_marker=1\n--\nOKAPI and at that\n' \
    > "$home/state/inbox/2-b.note"
  printf '%s\n' "$home"
}

# The records the gate sends for a sample home, at either level.
SAMPLE_RECORDS='view status ok
inbox 2
flight 2
worker scout needs-decision 1790000300
worker secondmate none -
worker ship done 1790000600
worker ship working 1790000100
view ready ok
session no free unknown present
view backlog ok
waiting 1 2
held 1 1 1
queued 5
pr https://github.com/example/sample/pull/7 done 1790000600
pr https://gitlab.example.com/group/sub/proj/-/merge_requests/3 working 1790000100'

# fake_home <name>: a home whose bin/ holds the real bounding library and two
# commands that print what the case prepares beside the home, in
# <home>.views/: <view>.out, and <view>.rc for a status other than 0. Each run
# of a view is logged in <home>.views/ran. Prints the home's path.
fake_home() {
  local home=$HOMES/$1 views=$HOMES/$1.views
  mkdir -p "$home/state" "$home/data" "$home/config" "$home/projects" "$home/bin" "$views"
  cp "$ROOT/bin/fm-timeout-lib.sh" "$home/bin/fm-timeout-lib.sh"
  cat > "$home/bin/fm-inbox.sh" << FAKE
#!/bin/sh
printf 'fm-inbox.sh %s\n' "\$*" >> "$views/ran"
case \${1-} in
  status | ready) ;;
  *) exit 64 ;;
esac
[ ! -f "$views/\$1.out" ] || cat "$views/\$1.out"
[ ! -f "$views/\$1.rc" ] || exit "\$(cat "$views/\$1.rc")"
FAKE
  cat > "$home/bin/fm-fleet-snapshot.sh" << FAKE
#!/bin/sh
printf 'fm-fleet-snapshot.sh %s\n' "\$*" >> "$views/ran"
[ "\${1-}" = --contribution-input ] || exit 64
[ ! -f "$views/backlog.out" ] || cat "$views/backlog.out"
[ ! -f "$views/backlog.rc" ] || exit "\$(cat "$views/backlog.rc")"
FAKE
  chmod +x "$home/bin/fm-inbox.sh" "$home/bin/fm-fleet-snapshot.sh"
  fake_views "$1"
  printf '%s\n' "$home"
}

# fake_views <name>: (re)writes the three views of a fake home as a small,
# readable home prints them.
fake_views() {
  local views=$HOMES/$1.views
  rm -f "$views"/*.out "$views"/*.rc
  cat > "$views/status.out" << 'EOF'
=== firstmate status (read-only, no wake sent) ===
home     /somewhere/else
time     2026-12-01T10:00:00Z
inbox    3 note(s) waiting for firstmate

--- in flight ---
  plain-task - A plain task (repo: sample) (kind: ship)

--- workers ---
  plain-task                                 ship   direct-PR  working [at=1790000100]: started

Note: the last event line is history, not current state.
EOF
  printf '%s\n' '{"schema":"fm-primary-ready.v1","home":"x/y","observed_at":"2026-12-01T10:00:00Z","lock":{"state":"held","pid":4242,"live_harness":true},"wake_consumer":{"state":"healthy","reason":"supervised","beacon_age_seconds":4},"posture":{"state":"present"},"can_receive":true}' \
    > "$views/ready.out"
  jq -n '{backlog: {path: "/somewhere/else/data/backlog.md", present: true, records: [
      {id: "plain-task", structured: true, state: "in_flight", captain_actionable: false, hold_bucket: null,
       hold_age_days: null, title: "A plain task", hold_reason: null}]},
    tasks: [{id: "plain-task", kind: "ship", pr: {url: "", head: ""}, merge_authority: "attended"}]}' \
    > "$views/backlog.out"
}

ran() {  # <fake home name>: the views that ran in it, one per line
  cat "$HOMES/$1.views/ran" 2> /dev/null || true
}

# --- running the gate ----------------------------------------------------------------

# gate <home argument> <request>: the gate as the stand-in's server runs it,
# from a bare shell. An unset request is asked for with the word UNSET.
gate() {
  RC=0
  if [ "$2" = UNSET ]; then
    OUT=$(env -i "HOME=$FAKE_FAR_HOME" "PATH=$FAR_PATH" /bin/sh -c "$GATE $1" 2> "$TMP_ROOT/stderr") || RC=$?
  else
    OUT=$(env -i "HOME=$FAKE_FAR_HOME" "PATH=$FAR_PATH" "SSH_ORIGINAL_COMMAND=$2" /bin/sh -c "$GATE $1" \
      2> "$TMP_ROOT/stderr") || RC=$?
  fi
  ERR=$(cat "$TMP_ROOT/stderr")
}

records() {  # the last answer without its three first lines and its end, and without text
  printf '%s\n' "$OUT" | sed -e '1,3d' -e '/^t /d' -e '/^end$/d'
}

# === the gate ========================================================================

command -v jq > /dev/null 2>&1 || {
  echo "not ok - this test needs jq, which Firstmate needs too"
  exit 1
}

# 1. Help, and the gate's own argument.
RC=0
OUT=$("$BASH" "$GATE" --help 2>&1) || RC=$?
ERR=''
expect "--help: exit 0" status_is 0
expect "--help: the usage" has "$OUT" "cortex-fleet-gate.sh <home>"
expect "--help: the request it serves" has "$OUT" "$WORD <home>"
SAMPLE=$(sample_home sample)
for bad in "relative/home" "$SAMPLE/" "$SAMPLE/../sample" "$SAMPLE/./state" "/tmp//x" "'$HOMES/with space'" "/"; do
  gate "$bad" "$WORD $SAMPLE"
  expect "a home argument like [$bad]: exit 2" status_is 2
  expect "a home argument like [$bad]: one refusal line" one_line "$ERR"
  expect "a home argument like [$bad]: refused" starts "$ERR" "cortex-fleet-gate: refused: "
  expect "a home argument like [$bad]: nothing answered" equal "$OUT" ""
done
gate "$SAMPLE $SAMPLE" "$WORD $SAMPLE"
expect "two arguments: exit 2" status_is 2
expect "two arguments: refused" starts "$ERR" "cortex-fleet-gate: refused: this gate takes one argument"
finish automated "the gate prints its help, and refuses a home argument that is not one plain absolute path"

# 2. A served request at the default level: the records, and no free text.
touch "$TMP_ROOT/marker"
sleep 1
before=$(tree "$SAMPLE")
gate "$SAMPLE" "$WORD $SAMPLE"
expect "exit 0" status_is 0
expect "nothing on standard error" equal "$ERR" ""
expect "the first line" equal "$(printf '%s\n' "$OUT" | sed -n '1p')" "cortex-fleet-reply 1"
expect "the level is counts" equal "$(printf '%s\n' "$OUT" | sed -n '2p')" "level counts"
expect "the far clock" matches "$(printf '%s\n' "$OUT" | sed -n '3p')" "^observed $TIME\$"
expect "the last line" equal "$(printf '%s\n' "$OUT" | tail -n 1)" "end"
expect "exactly the records of the sample home" equal "$(records)" "$SAMPLE_RECORDS"
expect "no task id, title, hold reason, note, status text, branch, model, worker tool, delivery mode or path crosses" \
  no_secret "$OUT" "$SAMPLE"
expect "no text line" lacks "$OUT" "
t "
expect "the home is as it was, file for file" equal "$(tree "$SAMPLE")" "$before"
expect "nothing in the home was written or touched" untouched "$SAMPLE" "$TMP_ROOT/marker"
finish automated "a served request at the default level sends counts, states, times and links, no free text, and writes nothing in the home"

# 3. The text level is the far machine's own switch.
counts_answer=$(records)
touch "$SAMPLE/config/cortex-fleet-text"
touch "$TMP_ROOT/marker"
sleep 1
before=$(tree "$SAMPLE")
gate "$SAMPLE" "$WORD $SAMPLE"
expect "exit 0" status_is 0
expect "the level is text" equal "$(printf '%s\n' "$OUT" | sed -n '2p')" "level text"
expect "the same records as at the counts level" equal "$(records)" "$counts_answer"
status_text=$(printf '%s\n' "$OUT" | sed -n 's/^t status //p')
expect "the status view as it prints, banner first" starts "$status_text" "=== firstmate status (read-only, no wake sent) ==="
expect "the status view names the tasks and their last lines" has "$status_text" "zebra-task"
expect "the status view's text" has "$status_text" "WOMBAT which route"
expect "the readiness view as it prints" has "$(printf '%s\n' "$OUT" | sed -n 's/^t ready //p')" '"schema":"fm-primary-ready.v1"'
expect "the backlog view as it prints, readable as what upstream printed" equal \
  "$(printf '%s\n' "$OUT" | sed -n 's/^t backlog //p' | jq -r '[.backlog.records[] | select(.captain_actionable) | .hold_reason] | join(",")')" \
  "NARWHAL choose a route"
expect "the home is as it was, file for file" equal "$(tree "$SAMPLE")" "$before"
expect "nothing in the home was written or touched" untouched "$SAMPLE" "$TMP_ROOT/marker"
rm "$SAMPLE/config/cortex-fleet-text"
ln -s "$SAMPLE/data/backlog.md" "$SAMPLE/config/cortex-fleet-text"
gate "$SAMPLE" "$WORD $SAMPLE"
expect "a link in the switch's place leaves the level at counts" equal "$(printf '%s\n' "$OUT" | sed -n '2p')" "level counts"
rm "$SAMPLE/config/cortex-fleet-text"
finish automated "with the home's own switch the gate also sends each view as it prints, and writes nothing"

# 4. The caller cannot raise the level.
for request in "$WORD $SAMPLE text" "$WORD $SAMPLE --text" "$WORD --level=text $SAMPLE" "$WORD-text $SAMPLE" \
  "cortex-fleet-status-2 $SAMPLE" "cortex-fleet-text-1 $SAMPLE"; do
  gate "$SAMPLE" "$request"
  expect "[$request]: refused" status_is 2
  expect "[$request]: nothing answered" equal "$OUT" ""
done
RC=0
OUT=$(env -i "HOME=$FAKE_FAR_HOME" "PATH=$FAR_PATH" "SSH_ORIGINAL_COMMAND=$WORD $SAMPLE" LEVEL=text \
  CORTEX_FLEET_LEVEL=text CORTEX_FLEET_TEXT=1 "FM_CONFIG_OVERRIDE=$TMP_ROOT/elsewhere" /bin/sh -c "$GATE $SAMPLE" 2> /dev/null) || RC=$?
expect "variables in the gate's environment change nothing: served" status_is 0
expect "variables in the gate's environment change nothing: counts" equal "$(printf '%s\n' "$OUT" | sed -n '2p')" "level counts"
expect "variables in the gate's environment change nothing: no free text" no_secret "$OUT" "$SAMPLE"
finish automated "no request and no variable of the caller's raises the level"

# 5. Every request but the one form is refused, with one line, before any view
# runs and without any of it being run or printed back.
FAKE=$(fake_home refusals)
OTHER=$(fake_home other)
CANARY=$TMP_ROOT/canary
NL='
'
NOT_SERVED='not the request this gate serves'
NO_REQUEST='no request: this gate answers only as the forced command of an SSH key'
TOO_LONG='the request is too long'
refused() {  # <what> <request> [<reason>]: one fixed line, so nothing of the request is printed back
  rm -f "$CANARY"
  gate "$FAKE" "$2"
  expect "$1: exit 2" status_is 2
  expect "$1: the one fixed line" equal "$ERR" "cortex-fleet-gate: refused: ${3:-$NOT_SERVED}"
  expect "$1: nothing answered" equal "$OUT" ""
  expect "$1: no view ran" equal "$(ran refusals)" ""
  expect "$1: nothing of the request ran" absent "$CANARY"
}
refused "another upstream script" "bin/fm-send.sh fm-task hello"
refused "another upstream script by its path" "$FAKE/bin/fm-spawn.sh task"
refused "fm-inbox.sh note" "fm-inbox.sh note hello from far away"
refused "bin/fm-inbox.sh note" "bin/fm-inbox.sh note --request-id x1 -- hello"
refused "an allowed view asked for by name" "bin/fm-inbox.sh status"
refused "a second command after ;" "$WORD $FAKE; touch $CANARY"
refused "a second command after ; without a blank" "$WORD $FAKE;touch $CANARY"
refused "a second command after &&" "$WORD $FAKE && touch $CANARY"
refused "a second command after |" "$WORD $FAKE | touch $CANARY"
refused "a second command on a new line" "$WORD $FAKE${NL}touch $CANARY"
refused "a new line before the request" "${NL}$WORD $FAKE"
refused "a command substitution" "$WORD \$(touch $CANARY)"
refused "a command substitution after the home" "$WORD $FAKE\$(touch $CANARY)"
refused "backticks" "$WORD \`touch $CANARY\`"
refused "a variable" "$WORD \$HOME"
refused "a redirection" "$WORD $FAKE > $CANARY"
refused ".. after the home" "$WORD $FAKE/.."
refused ".. to another home" "$WORD $FAKE/../other"
refused "an option-like word" "--help"
refused "an option-like word, short" "-h"
refused "an option-like word in place of the home" "$WORD --help"
refused "an option-like word after the home" "$WORD $FAKE --json"
refused "the word without a home" "$WORD"
refused "the word and a blank" "$WORD "
refused "two blanks" "$WORD  $FAKE"
refused "a blank in front" " $WORD $FAKE"
refused "a blank behind" "$WORD $FAKE "
refused "a tab" "$WORD	$FAKE"
refused "another letter case" "CORTEX-FLEET-STATUS-1 $FAKE"
refused "an empty request" "" "$NO_REQUEST"
refused "no request at all" UNSET "$NO_REQUEST"
refused "an over-long request" "$WORD $FAKE$(printf 'x%.0s' $(seq 1 3000))" "$TOO_LONG"
refused "an over-long request of the right start" "$WORD $FAKE $(printf 'a %.0s' $(seq 1 1500))" "$TOO_LONG"
gate "$FAKE" "$WORD $OTHER"
expect "another home: exit 2" status_is 2
expect "another home: said so, in one line" equal "$ERR" \
  "cortex-fleet-gate: refused: the request names another home than the one this key may read"
expect "another home: no view ran in either home" equal "$(ran refusals)$(ran other)" ""
gate "$FAKE" "$WORD $FAKE"
expect "the one form is served" status_is 0
expect "the one form runs the three views, each once, in that home" equal "$(ran refusals)" \
  "fm-inbox.sh status
fm-inbox.sh ready
fm-fleet-snapshot.sh --contribution-input"
expect "and none in the other home" equal "$(ran other)" ""
finish automated "the gate refuses every request but the one form, with one line, runs nothing for it, and runs exactly the three views when it serves"

# 6. A folder that is not a home is refused, and nothing is created in it.
mkdir -p "$HOMES/nohome"
gate "$HOMES/nohome" "$WORD $HOMES/nohome"
expect "no bin: exit 2" status_is 2
expect "no bin: said so" has "$ERR" "holds no bin/fm-inbox.sh"
expect "no bin: nothing created" equal "$(ls -A "$HOMES/nohome")" ""
gate "$HOMES/gone" "$WORD $HOMES/gone"
expect "no folder: exit 2" status_is 2
expect "no folder: said so" has "$ERR" "is not a directory on this machine"
STATELESS=$(fake_home stateless)
rmdir "$STATELESS/state"
gate "$STATELESS" "$WORD $STATELESS"
expect "no state folder: exit 2" status_is 2
expect "no state folder: said so" has "$ERR" "has no state folder"
expect "no state folder: none was created" absent "$STATELESS/state"
expect "no state folder: no view ran" equal "$(ran stateless)" ""
finish automated "a folder that is not a home, or has no state folder, is refused before any view runs and nothing is created"

# 7. From a bare non-interactive shell with a minimal PATH, with nothing of
# the caller's environment reaching a view. The hostile call asks the bounding
# library for the mechanism every host has that needs a scratch file, and
# names a scratch folder that is not there.
TRAP=$TMP_ROOT/trap
mkdir -p "$TRAP"
for tool in jq awk sed date head sort python3 perl timeout env; do
  printf '#!/bin/sh\necho trapped %s >> "%s"\nexit 97\n' "$tool" "$CANARY" > "$TRAP/$tool"
done
chmod +x "$TRAP"/*
rm -f "$CANARY"
RC=0
OUT=$(cd / && env -i "PATH=$FAR_PATH" "SSH_ORIGINAL_COMMAND=$WORD $SAMPLE" /bin/sh -c "$GATE $SAMPLE" 2> "$TMP_ROOT/stderr") || RC=$?
ERR=$(cat "$TMP_ROOT/stderr")
if [ "$BARE_BASH" = no ]; then
  CASE_ERRORS="$CASE_ERRORS; this host has no bash in /usr/bin or /bin, so the bare PATH was extended with the folder of $BASH"
fi
expect "no HOME, PATH $FAR_PATH: exit 0" status_is 0
expect "no HOME, PATH $FAR_PATH: nothing on standard error" equal "$ERR" ""
expect "no HOME, PATH $FAR_PATH: the sample home's records" equal "$(records)" "$SAMPLE_RECORDS"
# A copy of the gate alone in a folder of its own, as on a machine that holds
# no other Cortex file.
mkdir -p "$TMP_ROOT/alone"
cp "$GATE" "$TMP_ROOT/alone/gate.sh"
RC=0
OUT=$(cd / && env -i "PATH=$FAR_PATH" "SSH_ORIGINAL_COMMAND=$WORD $SAMPLE" /bin/sh -c "$TMP_ROOT/alone/gate.sh $SAMPLE" \
  2> "$TMP_ROOT/stderr") || RC=$?
ERR=$(cat "$TMP_ROOT/stderr")
expect "a copy of the gate alone: exit 0" status_is 0
expect "a copy of the gate alone: nothing on standard error" equal "$ERR" ""
expect "a copy of the gate alone: the sample home's records" equal "$(records)" "$SAMPLE_RECORDS"
RC=0
OUT=$(cd / && env -i "HOME=$FAKE_FAR_HOME" "PATH=$FAR_PATH" "SSH_ORIGINAL_COMMAND=$WORD $SAMPLE" \
  "FM_HOME=$HOMES/other" "FM_STATE_OVERRIDE=$HOMES/other/state" "FM_DATA_OVERRIDE=$HOMES/other/data" \
  "FM_ROOT_OVERRIDE=$HOMES/other" FM_SUPERVISION_MODEL=autoarm "TMPDIR=$TMP_ROOT/no-such-folder" \
  FM_TIMEOUT_MECHANISM_OVERRIDE=bash \
  /bin/sh -c "PATH=$TRAP:\$PATH; export PATH; $GATE $SAMPLE" 2> "$TMP_ROOT/stderr") || RC=$?
ERR=$(cat "$TMP_ROOT/stderr")
expect "a hostile environment: exit 0" status_is 0
expect "a hostile environment: still the sample home's records" equal "$(records)" "$SAMPLE_RECORDS"
expect "a hostile environment: no tool of the caller's PATH was used" absent "$CANARY"
expect "a hostile environment: no view ran in the other home" equal "$(ran other)" ""
finish automated "the gate works from a bare non-interactive shell with a minimal PATH, alone in a folder of its own, and gives its views a PATH and a home of its own"

# 7b. The library that bounds the views runs in the gate's own shell, so what
# it could read there is checked by itself, whichever mechanism this host has:
# a stand-in for it writes down the names of the variables a command it starts
# would get.
BOUNDS=$(fake_home bounds)
cat > "$BOUNDS/bin/fm-timeout-lib.sh" << EOF
fm_run_timed() {
  shift
  env | sed 's/=.*//' >> "$HOMES/bounds.views/variables"
  "\$@"
}
EOF
RC=0
OUT=$(env -i "HOME=$FAKE_FAR_HOME" "PATH=$FAR_PATH" "SSH_ORIGINAL_COMMAND=$WORD $BOUNDS" \
  "TMPDIR=$TMP_ROOT/no-such-folder" FM_TIMEOUT_MECHANISM_OVERRIDE=bash PERL5OPT=-MNo::Such::Module \
  "PERL5LIB=$TMP_ROOT/no-such-folder" HOME_DIR=/ VIEW_SECONDS=0 /bin/sh -c "$GATE $BOUNDS" 2> "$TMP_ROOT/stderr") || RC=$?
ERR=$(cat "$TMP_ROOT/stderr")
expect "exit 0" status_is 0
expect "nothing on standard error" equal "$ERR" ""
expect "the three views were read" equal "$(records | grep -c '^view [a-z]* ok$')" 3
expect "only the gate's own variables, the home folder and the request, beside the shell's _" equal \
  "$(LC_ALL=C sort -u "$HOMES/bounds.views/variables" | grep -v '^_$' | tr '\n' ' ')" "HOME LC_ALL PATH SSH_ORIGINAL_COMMAND "
finish simulated "no other variable of the caller's reaches the library that bounds the views"

# 8. The three views themselves never call ssh: with guard stubs first on the
# PATH they are run directly, as the gate runs them but for the PATH.
: > "$TMP_ROOT/guard"
for view in "fm-inbox.sh status" "fm-inbox.sh ready" "fm-fleet-snapshot.sh --contribution-input"; do
  set -f
  # shellcheck disable=SC2086 # The view's script and its one argument.
  set -- $view
  set +f
  RC=0
  OUT=$(env -i "HOME=$FAKE_FAR_HOME" "PATH=$STUBS:$FAR_PATH" "FM_HOME=$SAMPLE" "FAKE_SSH_DIR=$TMP_ROOT" \
    "$BASH" "$SAMPLE/bin/$1" "$2" 2>&1) || RC=$?
  expect "$view: runs" status_is 0
done
expect "no guard stub was run, ssh among them" empty_file "$TMP_ROOT/guard"
expect "and the stand-in logged no call" absent "$TMP_ROOT/calls"
finish automated "upstream's three views, run with guard stubs first on the PATH, call neither ssh nor any other guarded program"

# 9. A view that fails, passes its bound or prints what the gate cannot read
# costs only its own records.
BROKEN=$(fake_home broken)
VIEWS=$HOMES/broken.views
echo 3 > "$VIEWS/ready.rc"
gate "$BROKEN" "$WORD $BROKEN"
expect "a failed view: served" status_is 0
expect "a failed view: said so, the others intact" equal "$(records)" "view status ok
inbox 3
flight 1
worker ship working 1790000100
view ready failed
view backlog ok
waiting 0 -
held 0 0 0
queued 0"
fake_views broken
# The bounding library reports 124 for a view that passed its bound.
cat > "$BROKEN/bin/fm-timeout-lib.sh" << 'EOF'
fm_run_timed() {
  shift
  case " $* " in *" --contribution-input "*) return 124 ;; esac
  "$@"
}
EOF
gate "$BROKEN" "$WORD $BROKEN"
expect "a view past its bound: served" status_is 0
expect "a view past its bound: said so, the others intact" equal "$(records)" "view status ok
inbox 3
flight 1
worker ship working 1790000100
view ready ok
session yes held healthy present
view backlog timeout"
cp "$ROOT/bin/fm-timeout-lib.sh" "$BROKEN/bin/fm-timeout-lib.sh"
printf 'nothing like a status\n\033[2J--- workers ---\n' > "$VIEWS/status.out"
printf 'not json\n' > "$VIEWS/ready.out"
jq -n '{backlog: {present: true, records: [{id: "x", structured: true, state: "queued"}]}, tasks: []}' > "$VIEWS/backlog.out"
gate "$BROKEN" "$WORD $BROKEN"
expect "unreadable views: served" status_is 0
expect "unreadable views: each said so, and nothing guessed" equal "$(records)" "view status unreadable
view ready unreadable
view backlog unreadable"
fake_views broken
echo '#!/bin/sh' > "$BROKEN/bin/fm-timeout-lib.sh"
gate "$BROKEN" "$WORD $BROKEN"
expect "a home whose library cannot bound a view: refused" status_is 2
expect "a home whose library cannot bound a view: said so" has "$ERR" "does not provide fm_run_timed"
finish simulated "a view that fails, passes its bound or cannot be read costs only its own records, and no view runs unbounded"

# 10. What a home holds is data: odd kinds, states, times and links cross only
# as a word from the fixed lists, a number, or not at all.
ODD=$(fake_home odd)
VIEWS=$HOMES/odd.views
ESC=$(printf '\033')
cat > "$VIEWS/status.out" << EOF
=== firstmate status (read-only, no wake sent) ===
inbox    1 note(s) waiting for firstmate

--- in flight ---
  one (kind: ship)
- [x] two, a checked row

--- workers ---
  a-task                                     sh;ip  direct-PR  done [at=1790000600]: fine
  b-task                                     scout  -          ${ESC}[31mshouting [at=1790000700]: ${ESC}]0;title
  c-task                                     ship   -          working [at=99999999999999999999]: too long a time
  d-task                                     ship   -          working: no time, then [at=1790000800] in the text
  e-task                                     ?      -          (no events yet)
  f-task                                     ship   -          --help [at=1790000900]: an option-like word

Note: the last event line is history, not current state.
EOF
jq -n '{backlog: {present: true, records: []}, tasks: [
    {id: "a-task", kind: "ship", pr: {url: "https://git.example.com/team/app/pull/12", head: ""}},
    {id: "b-task", kind: "ship", pr: {url: "javascript:alert(1)", head: ""}},
    {id: "c-task", kind: "ship", pr: {url: "https://git.example.com/team/app/pull/12; touch x", head: ""}},
    {id: "d-task", kind: "ship", pr: {url: "https://git.example.com/team/../other/pull/3", head: ""}},
    {id: "e-task", kind: "ship", pr: {url: "http://git.example.com/team/app/pull/4", head: ""}},
    {id: "f-task", kind: "ship", pr: {url: "https://git.example.com/team/app/pull/5?x=$(id)", head: ""}},
    {id: "g-task", kind: "ship", pr: {url: "https://git.example.com/team/app/pull/6\nworker ship done 1", head: ""}},
    {id: "h-task", kind: "ship", pr: {url: "https://git.example.com/c/team/app/+/77", head: ""}}]}' > "$VIEWS/backlog.out"
gate "$ODD" "$WORD $ODD"
expect "served" status_is 0
expect "kinds, states and times from the fixed lists only; odd links withheld and counted" equal "$(records)" "view status ok
inbox 1
flight 2
worker other done 1790000600
worker other none -
worker scout other 1790000700
worker ship other 1790000900
worker ship working -
worker ship working -
view ready ok
session yes held healthy present
view backlog ok
waiting 0 -
held 0 0 0
queued 0
pr https://git.example.com/c/team/app/+/77 - -
pr https://git.example.com/team/app/pull/12 done 1790000600
prs-withheld 6"
expect "no escape character crosses at the counts level" lacks "$OUT" "$ESC"
finish simulated "an odd kind, state, time or link in a home crosses as a word from the fixed lists, a number, or a count of what was withheld"

# 11. More records than the gate sends are counted, not sent.
MANY=$(fake_home many)
VIEWS=$HOMES/many.views
{
  printf '=== firstmate status (read-only, no wake sent) ===\ninbox    0 note(s) waiting for firstmate\n\n--- workers ---\n'
  for n in $(seq 1 205); do
    printf '  task-%s                                   ship   -          working [at=1790000100]: on it\n' "$n"
  done
} > "$VIEWS/status.out"
jq -n '{backlog: {present: true, records: []},
  tasks: [range(1; 106) | {id: "task-\(.)", kind: "ship", pr: {url: "https://git.example.com/team/app/pull/\(.)", head: ""}}]}' \
  > "$VIEWS/backlog.out"
gate "$MANY" "$WORD $MANY"
expect "served" status_is 0
expect "200 worker records" equal "$(printf '%s\n' "$OUT" | grep -c '^worker ')" 200
expect "and the count of the rest" has "$OUT" "
workers-more 5
"
expect "100 pull request records" equal "$(printf '%s\n' "$OUT" | grep -c '^pr ')" 100
expect "and the count of the rest" has "$OUT" "
prs-more 5
"
touch "$MANY/config/cortex-fleet-text"
head -c 600000 /dev/zero | tr '\0' 'x' > "$VIEWS/ready.out"
STARTED=$SECONDS
gate "$MANY" "$WORD $MANY"
expect "a view over the size limit: served" status_is 0
expect "a view over the size limit: served at once, not after minutes in the shell" [ "$((SECONDS - STARTED))" -lt 30 ]
expect "a view over the size limit: unreadable" has "$OUT" "
view ready unreadable
"
expect "a view over the size limit: its text left out and said so" has "$OUT" "
t-omitted ready
"
expect "a view over the size limit: the answer stays small" [ "${#OUT}" -lt 200000 ]
# A view under the limit as printed, over it as sent: 70000 lines of one
# letter are 140000 bytes, and 770000 with the prefix each line is sent with.
fake_views many
for n in $(seq 1 70000); do echo z; done >> "$VIEWS/status.out"
gate "$MANY" "$WORD $MANY"
expect "many short lines: served" status_is 0
expect "many short lines: the view is read and counted" has "$OUT" "
view status ok
inbox 3
"
expect "many short lines: its text is left out and said so" has "$OUT" "
t-omitted status
"
expect "many short lines: none of its lines is sent" equal "$(printf '%s\n' "$OUT" | grep -c '^t status ')" 0
expect "many short lines: the other views' text is still sent" has "$OUT" "
t ready {"
expect "many short lines: the whole reply is under what a reader takes" [ "${#OUT}" -lt 2097152 ]
finish simulated "task records past 200, links past 100 and a view past its size limit are counted or left out, never sent"

# === cortex fleet status ================================================================

FLEET=$ROOT/cortex/bin/cortex-fleet.sh
LAUNCHER=$ROOT/cortex/bin/cortex
TOTAL=''

# new_world <name> [<folder>]: a calling home with a private layer, and the
# stand-in's folder, under the run's temporary folder or the one given. Sets W,
# CALLER and LIST, the machines file, which is not written yet.
new_world() {
  W=${2:-$TMP_ROOT}/w-$1
  CALLER=$W/caller
  LIST=$W/private/machines
  mkdir -p "$CALLER/state" "$CALLER/config" "$CALLER/data" "$W/private" "$W/ssh" "$W/tmp"
  printf '%s\n' "$W/private" > "$CALLER/config/cortex-private"
  : > "$W/ssh/calls"
  : > "$W/ssh/guard"
  TOTAL=''
}

answer() {  # <alias> <mode> [<rest>]: what the stand-in does for that alias
  printf '%s %s\n' "$2" "${3-}" > "$W/ssh/$1.answer"
}

body() {  # <alias>, with its answer on standard input
  cat > "$W/ssh/$1.body"
}

# fleet [<argument>...]: the command on the current world. Output in OUT,
# standard error in ERR, exit status in RC.
fleet() {
  RC=0
  OUT=$(env "FM_HOME=$CALLER" "FAKE_SSH_DIR=$W/ssh" "TMPDIR=$W/tmp" ${TOTAL:+"CORTEX_FLEET_TOTAL_SECONDS=$TOTAL"} \
    "$BASH" "$FLEET" "$@" 2> "$W/stderr") || RC=$?
  ERR=$(cat "$W/stderr")
}

calls() { cat "$W/ssh/calls"; }
n_calls() { wc -l < "$W/ssh/calls" | tr -d ' '; }
no_guard_hit() { [ ! -s "$W/ssh/guard" ]; }
record() { cat "$CALLER/state/cortex-fleet-reached" 2> /dev/null; }
summary() { printf '%s\n' "$OUT" | tail -n 1; }

# A small, valid answer at the counts level, as a healthy machine's gate sends it.
healthy() {  # <alias>
  answer "$1" print 0
  body "$1" << 'EOF'
cortex-fleet-reply 1
level counts
observed 2026-12-01T10:00:00Z
view status ok
inbox 0
flight 1
worker ship working 1790000100
view ready ok
session yes held healthy present
view backlog ok
waiting 0 -
held 0 0 0
queued 2
end
EOF
}

healthy_lines() {  # <name>: the digest of that answer
  printf '  %s session: can take input now (session lock held, wake consumer healthy, owner present)\n' "$1"
  printf '  %s waiting: nothing on the owner now\n' "$1"
  printf '  %s pull requests: none recorded\n' "$1"
  printf '  %s workers: 1 task record: 1 ship; last reported: 1 working; the newest report at %s\n' "$1" "$(iso_of 1790000100)"
  printf '  %s queue: 0 notes waiting for its primary, 1 row in flight, 2 queued\n' "$1"
}

digest_of() {  # <name>: the indented lines of that machine in the last output
  printf '%s\n' "$OUT" | grep "^  $1 " || true
}

# 12. Nothing listed: one plain line, exit 0, nothing contacted.
LOCAL=$(fake_home local-probe)
new_world no-pointer
rm "$CALLER/config/cortex-private"
fleet status
expect "no pointer: exit 0" status_is 0
expect "no pointer: one line" one_line "$OUT"
expect "no pointer: the line" equal "$OUT" \
  "cortex fleet status: no machine is listed: this home has no private layer; nothing was contacted"
expect "no pointer: nothing on standard error" equal "$ERR" ""
expect "no pointer: the stand-in was never called" equal "$(n_calls)" 0
expect "no pointer: no record written" absent "$CALLER/state/cortex-fleet-reached"
new_world no-file
fleet status
expect "no file: exit 0" status_is 0
expect "no file: the line" equal "$OUT" \
  "cortex fleet status: no machine is listed: $LIST does not exist; nothing was contacted"
expect "no file: the stand-in was never called" equal "$(n_calls)" 0
new_world empty-file
: > "$LIST"
fleet status
expect "an empty file: exit 0" status_is 0
expect "an empty file: the line" equal "$OUT" \
  "cortex fleet status: no machine is listed: $LIST names no machine; nothing was contacted"
printf '\n   \n# desk-1 local %s\n\t# nothing yet\n' "$LOCAL" > "$LIST"
fleet status
expect "only comments and blanks: exit 0" status_is 0
expect "only comments and blanks: one line" one_line "$OUT"
expect "only comments and blanks: the stand-in was never called" equal "$(n_calls)" 0
expect "only comments and blanks: the commented machine was not read" equal "$(ran local-probe)" ""
expect "no scratch folder is left" equal "$(ls -A "$W/tmp")" ""
finish automated "no pointer, no file and an empty file each print one plain line, exit 0 and contact nothing"

# 13. Every malformed line stops the whole run before anything is contacted.
new_world malformed
healthy ok-1
LONG_NAME=$(printf 'n%.0s' $(seq 1 33))
LONG_HOME=/$(printf 'p%.0s' $(seq 1 1024))
CR=$(printf '\r')
malformed() {  # <what> <line>: after a good local machine and a good remote one
  printf 'desk-1 local %s\nok-1 ssh:ok-1 /srv/home\n%s\n' "$LOCAL" "$2" > "$LIST"
  fleet status
  expect "$1: exit 3" status_is 3
  expect "$1: one line" one_line "$OUT"
  expect "$1: broken, naming the file and the line" starts "$OUT" "cortex fleet status: broken: $LIST line 3: "
  expect "$1: says nothing was contacted" has "$OUT" "; nothing was contacted"
  expect "$1: the stand-in was never called" equal "$(n_calls)" 0
  expect "$1: the local machine was not read" equal "$(ran local-probe)" ""
  expect "$1: no record written" absent "$CALLER/state/cortex-fleet-reached"
}
malformed "two fields" "lap-a ssh:lap-a"
malformed "four fields" "lap-a ssh:lap-a /srv/home extra"
malformed "one field" "lap-a"
malformed "a name that starts with a dash" "-lap ssh:lap-a /srv/home"
malformed "a name with a slash" "lap/a ssh:lap-a /srv/home"
malformed "a name with a shell character" "lap\$a ssh:lap-a /srv/home"
malformed "a name that is too long" "$LONG_NAME ssh:lap-a /srv/home"
malformed "a name used twice" "desk-1 ssh:lap-a /srv/home"
malformed "no way to reach it" "lap-a remote /srv/home"
malformed "a bare alias" "lap-a lap-a /srv/home"
malformed "an empty alias" "lap-a ssh: /srv/home"
malformed "an alias that is an option" "lap-a ssh:-oProxyCommand=id /srv/home"
malformed "an alias with a user" "lap-a ssh:me@lap-a /srv/home"
malformed "an alias with a port" "lap-a ssh:lap-a:22 /srv/home"
malformed "an alias with a command substitution" "lap-a ssh:\$(id) /srv/home"
malformed "an alias with a semicolon" "lap-a ssh:lap;id /srv/home"
malformed "an alias with a blank" "lap-a ssh:lap a /srv/home"
malformed "local with an alias" "lap-a local:lap-a /srv/home"
malformed "a relative home" "lap-a ssh:lap-a srv/home"
malformed "a home under ~" "lap-a ssh:lap-a ~/firstmate"
malformed "a home with .." "lap-a ssh:lap-a /srv/../etc"
malformed "a home with ." "lap-a ssh:lap-a /srv/./home"
malformed "a home with an empty component" "lap-a ssh:lap-a /srv//home"
malformed "a home with a trailing slash" "lap-a ssh:lap-a /srv/home/"
malformed "a home with a variable" "lap-a ssh:lap-a /srv/\$HOME"
malformed "a home with a backtick" "lap-a ssh:lap-a /srv/\`id\`"
malformed "a home with a semicolon" "lap-a ssh:lap-a /srv/home;id"
malformed "a home with a quote" "lap-a ssh:lap-a /srv/ho'me"
malformed "a home that is an option" "lap-a ssh:lap-a -/srv/home"
malformed "a home that is too long" "lap-a ssh:lap-a $LONG_HOME"
malformed "a carriage return at the end" "lap-a ssh:lap-a /srv/home$CR"
finish automated "every malformed line stops the run with one broken line naming it, exit 3, before anything is contacted"

# 14. A pointer or a file that cannot be used is the same result.
new_world unusable
printf 'not/an/absolute/path\n' > "$CALLER/config/cortex-private"
fleet status
expect "an unusable pointer: exit 3" status_is 3
expect "an unusable pointer: one broken line" starts "$OUT" "cortex fleet status: broken: $CALLER/config/cortex-private "
printf '%s\n' "$W/private" > "$CALLER/config/cortex-private"
mkdir "$LIST"
fleet status
expect "a folder in the file's place: exit 3" status_is 3
expect "a folder in the file's place: said so" equal "$OUT" \
  "cortex fleet status: broken: $LIST is not a regular file; nothing was contacted"
rmdir "$LIST"
printf 'desk-1 local %s\n' "$LOCAL" > "$W/elsewhere"
ln -s "$W/elsewhere" "$LIST"
fleet status
expect "a link in the file's place: exit 3" status_is 3
expect "a link in the file's place: the machine behind it was not read" equal "$(ran local-probe)" ""
expect "the stand-in was never called" equal "$(n_calls)" 0
finish automated "an unusable pointer, and a folder or a link in the list's place, stop the run the same way"

# 15. Usage: two words, and none for a later stage.
new_world usage
healthy ok-1
printf 'ok-1 ssh:ok-1 /srv/home\n' > "$LIST"
fleet --help
expect "--help: exit 0" status_is 0
expect "--help: the usage" has "$OUT" "Usage: cortex-fleet.sh status"
HELP=$OUT
fleet
expect "no word: exit 2" status_is 2
expect "no word: the usage on standard error" has "$ERR" "usage: cortex fleet status | cortex fleet --help"
expect "no word: nothing on standard output" equal "$OUT" ""
fleet status now
expect "a second argument: exit 2" status_is 2
for word in say send note notes receipts ledger follow watch read list machines push; do
  for target in '' lap-a; do
    fleet "$word" ${target:+"$target"}
    expect "$word $target: exit 2" status_is 2
    expect "$word $target: only the usage, which does not name it" equal "$ERR" \
      "cortex fleet: 'status' and '--help' are the only words, and neither takes an argument
usage: cortex fleet status | cortex fleet --help"
    expect "$word $target: nothing on standard output" equal "$OUT" ""
  done
done
expect "the help names no word of a later stage" lacks "$(printf '%s\n' "$HELP" | tr '[:upper:]' '[:lower:]')" "receipt"
expect "the help names no ledger" lacks "$(printf '%s\n' "$HELP" | tr '[:upper:]' '[:lower:]')" "ledger"
TOTAL=0
fleet status
expect "a bound of 0: exit 2" status_is 2
expect "a bound of 0: said so" has "$ERR" "CORTEX_FLEET_TOTAL_SECONDS must be a whole number of seconds from 1 to 3600"
TOTAL='5; id'
fleet status
expect "a bound that is not a number: exit 2" status_is 2
TOTAL=''
expect "no usage error contacted anything" equal "$(n_calls)" 0
finish automated "status and --help are the only words, a later stage's word or a bad bound gets the plain usage with exit 2, and no usage error contacts anything"

# 15, continued: the launcher reaches the command. The machine listed above
# answers through the stand-in, which is what makes this half simulated.
RC=0
OUT=$(env "FM_HOME=$CALLER" "FAKE_SSH_DIR=$W/ssh" "TMPDIR=$W/tmp" "$BASH" "$LAUNCHER" fleet status 2> "$W/stderr") || RC=$?
ERR=$(cat "$W/stderr")
expect "cortex fleet status, through the launcher: exit 0" status_is 0
expect "cortex fleet status, through the launcher: the digest" equal "$(digest_of ok-1)" "$(healthy_lines ok-1)"
expect "cortex --help lists the command" grep -q -E '^ *fleet +read-only digest of every listed machine' <<< "$("$LAUNCHER" --help)"
finish simulated "the launcher reaches the command: cortex fleet status prints the listed machine's digest, and cortex --help lists it"

# 16. This machine is read without ssh.
new_world local
HERE=$(sample_home here)
printf 'desk-1 local %s\n' "$HERE" > "$LIST"
touch "$W/marker"
sleep 1
before=$(tree "$HERE")
fleet status
expect "exit 0" status_is 0
expect "nothing on standard error" equal "$ERR" ""
expect "the first line names the calling home" equal "$(printf '%s\n' "$OUT" | sed -n '1p')" "cortex fleet status: home $CALLER"
expect "the list" equal "$(line machines)" "1 listed in $LIST"
expect "reached, as this machine, with counts only" matches "$(line 'machine desk-1')" \
  "^reached at $TIME, this machine, counts only; its clock read $TIME\$"
expect "session" equal "$(line '  desk-1 session')" \
  "cannot take input now (session lock free, wake consumer unknown, owner present)"
expect "waiting" equal "$(line '  desk-1 waiting')" \
  "1 on the owner now, the oldest for 2 days; 3 more held and not asking now: 1 blocked, 1 dated, 1 aged"
expect "pull requests, the ready one first" equal "$(line '  desk-1 pull requests')" \
  "1 ready, 1 other: https://github.com/example/sample/pull/7 (its task last reported done at $(iso_of 1790000600)), https://gitlab.example.com/group/sub/proj/-/merge_requests/3 (its task last reported working at $(iso_of 1790000100))"
expect "workers" equal "$(line '  desk-1 workers')" \
  "4 task records: 2 ship, 1 scout, 1 secondmate; last reported: 1 working, 1 done, 1 needs-decision, 1 none; the newest report at $(iso_of 1790000600)"
expect "queue" equal "$(line '  desk-1 queue')" "2 notes waiting for its primary, 2 rows in flight, 5 queued"
expect "summary" equal "$(summary)" "summary: 1 of 1 machine read, 0 not reachable, 0 refused, 0 not understood"
expect "the stand-in was never called" equal "$(n_calls)" 0
expect "no guard stub was run" no_guard_hit
expect "no free text in the digest" no_secret "$OUT" "$HERE"
expect "the record holds the time it was read" matches "$(record)" "^desk-1	$TIME	-\$"
expect "the home read is as it was, file for file" equal "$(tree "$HERE")" "$before"
expect "nothing in the home read was written or touched" untouched "$HERE" "$W/marker"
expect "the calling home gained only the record" equal "$(cd "$CALLER" && find . -type f | LC_ALL=C sort)" \
  "./config/cortex-private
./state/cortex-fleet-reached"
expect "no scratch folder is left" equal "$(ls -A "$W/tmp")" ""
finish automated "a machine listed as local is read without ssh, the digest is exact, and only the calling home's record is written"

# 17. A machine over ssh, at each level.
new_world remote
FAR=$(sample_home far)
answer lap-a gate "$GATE $FAR"
printf '# the fleet\nlap-a ssh:lap-a %s   # a laptop\n' "$FAR" > "$LIST"
touch "$W/marker"
sleep 1
before=$(tree "$FAR")
fleet status
expect "exit 0" status_is 0
expect "reached over its alias" matches "$(line 'machine lap-a')" \
  "^reached at $TIME, over the ssh alias lap-a, counts only; its clock read $TIME\$"
expect "the same digest as the local read of such a home" equal "$(line '  lap-a waiting')" \
  "1 on the owner now, the oldest for 2 days; 3 more held and not asking now: 1 blocked, 1 dated, 1 aged"
expect "five digest lines, no text" equal "$(digest_of lap-a | wc -l | tr -d ' ')" 5
expect "no free text in the digest" no_secret "$OUT" "$FAR"
expect "one ssh call" equal "$(n_calls)" 1
CALL=$(calls)
expect "the words sent are the fixed word and the listed home, after -- and the alias" has "$CALL" \
  "	--	lap-a	$WORD	$FAR"
expect "nothing follows them" equal "${CALL##*	}" "$FAR"
for option in BatchMode=yes StrictHostKeyChecking=yes UpdateHostKeys=no ForwardAgent=no ForwardX11=no \
  ClearAllForwardings=yes PermitLocalCommand=no ControlMaster=no ControlPath=none RequestTTY=no \
  ConnectTimeout=10 ServerAliveInterval=5 ServerAliveCountMax=3; do
  expect "the option $option" has "$CALL" "	-o	$option	"
done
expect "no terminal" has "$CALL" "ssh	-T	"
expect "host key checking is not relaxed" lacks "$CALL" "StrictHostKeyChecking=no"
expect "host key checking is not set to accept a new key" lacks "$CALL" "accept-new"
expect "the known hosts file is the user's own" lacks "$CALL" "KnownHostsFile"
expect "no agent forwarding is asked for" lacks "$CALL" "	-A"
expect "no guard stub was run" no_guard_hit
expect "the home read is as it was, file for file" equal "$(tree "$FAR")" "$before"
expect "nothing in the home read was written or touched" untouched "$FAR" "$W/marker"
touch "$FAR/config/cortex-fleet-text"
touch "$W/marker"
sleep 1
before=$(tree "$FAR")
fleet status
expect "text level: exit 0" status_is 0
expect "text level: said so" matches "$(line 'machine lap-a')" "^reached at $TIME, over the ssh alias lap-a, counts and text; "
expect "text level: the same counts" equal "$(line '  lap-a queue')" "2 notes waiting for its primary, 2 rows in flight, 5 queued"
expect "text level: the status view's lines" has "$OUT" "
  lap-a text:   zebra-task "
expect "text level: a task's last line" has "$OUT" "needs-decision [key=route] [at=1790000300]: WOMBAT which route"
expect "text level: the hold that waits, by id, title and reason" has "$OUT" "
  lap-a hold: live-hold - QUOKKA choose a route (NARWHAL choose a route)"
expect "text level: only the hold that waits now" equal "$(printf '%s\n' "$OUT" | grep -c '^  lap-a hold: ')" 1
expect "text level: the home read is as it was" equal "$(tree "$FAR")" "$before"
expect "text level: nothing in the home read was touched" untouched "$FAR" "$W/marker"
expect "two ssh calls in all" equal "$(n_calls)" 2
finish simulated "a machine over ssh is asked with one bounded, batch-mode call that sends the fixed word and the listed home, at the level its own home sets"

# 18. The machine cannot be made to read another home.
new_world wrong-home
FAR2=$(sample_home far2)
answer lap-a gate "$GATE $FAR"
printf 'lap-a ssh:lap-a %s\n' "$FAR2" > "$LIST"
fleet status
expect "exit 1" status_is 1
expect "refused, with the gate's reason" matches "$(line 'machine lap-a')" \
  "^refused since $TIME \\(never reached from this home\\): the request names another home than the one this key may read\$"
expect "no digest line" equal "$(digest_of lap-a)" ""
expect "summary" equal "$(summary)" "summary: 0 of 1 machine read, 0 not reachable, 1 refused, 0 not understood"
finish simulated "a listed home that is not the one the far key is bound to is refused by the far side, and reported as refused"

# 19. Each machine that does not answer usefully, beside one that does.
new_world mixed
healthy ok-1
healthy ok-2
answer down-1 down
answer slow-1 hang
answer shell-1 noshell
answer junk-1 print 0
body junk-1 << 'EOF'
Last login: Tue Dec  1 10:00:00 2026
hello there
EOF
answer noisy-1 print 0
{
  echo "Welcome to this shell"
  cat "$W/ssh/ok-1.body"
} | body noisy-1
answer newer-1 print 0
sed '1s/.*/cortex-fleet-reply 2/' "$W/ssh/ok-1.body" | body newer-1
answer cut-1 print 0
sed '$d' "$W/ssh/ok-1.body" | body cut-1
answer empty-1 print 0
: | body empty-1
answer fail-1 print 7
: | body fail-1
# A gate that answers, bound to another home than the one the list names.
answer refuse-1 gate "$GATE $FAR"
cat > "$LIST" << EOF
ok-1 ssh:ok-1 /srv/a
down-1 ssh:down-1 /srv/b
slow-1 ssh:slow-1 /srv/c
shell-1 ssh:shell-1 /srv/d
junk-1 ssh:junk-1 /srv/e
noisy-1 ssh:noisy-1 /srv/f
newer-1 ssh:newer-1 /srv/g
cut-1 ssh:cut-1 /srv/h
empty-1 ssh:empty-1 /srv/i
fail-1 ssh:fail-1 /srv/j
refuse-1 ssh:refuse-1 /srv/l
ok-2 ssh:ok-2 /srv/k
EOF
TOTAL=4
fleet status
TOTAL=''
NEVER='\(never reached from this home\)'
expect "exit 1" status_is 1
expect "the first healthy machine is read" equal "$(digest_of ok-1)" "$(healthy_lines ok-1)"
expect "the last healthy machine is read" equal "$(digest_of ok-2)" "$(healthy_lines ok-2)"
expect "one that refuses the connection is not reachable, with ssh's reason" matches "$(line 'machine down-1')" \
  "^not reachable since $TIME $NEVER: ssh: connect to host down-1 port 22: Operation timed out\$"
expect "one that never answers is not reachable, with the bound" matches "$(line 'machine slow-1')" \
  "^not reachable since $TIME $NEVER: no answer within 4 seconds\$"
expect "the call that never answered is not left running" [ -z "$(ps -p "$(cat "$W/ssh/slow-1.pid")" -o pid= 2> /dev/null)" ]
expect "one with no gate" matches "$(line 'machine shell-1')" \
  "^not understood since $TIME $NEVER: no fleet gate answered there \\(exit status 127\\); is it the forced command of that key\\?\$"
expect "one that returns nonsense" matches "$(line 'machine junk-1')" \
  "^not understood since $TIME $NEVER: its answer does not start as a fleet gate's does; "
expect "one whose shell prints before the gate" matches "$(line 'machine noisy-1')" \
  "^not understood since $TIME $NEVER: its answer does not start as a fleet gate's does; "
expect "one that answers in a newer form" matches "$(line 'machine newer-1')" \
  "^not understood since $TIME $NEVER: it answers in a newer form than this command reads\$"
expect "one whose answer is cut off" matches "$(line 'machine cut-1')" \
  "^not understood since $TIME $NEVER: its answer stops before its last record\$"
expect "one that answers nothing" matches "$(line 'machine empty-1')" "^not understood since $TIME $NEVER: it answered nothing\$"
expect "one that ends with an error" matches "$(line 'machine fail-1')" \
  "^not understood since $TIME $NEVER: what answered there ended with status 7\$"
expect "one whose gate refuses the request" matches "$(line 'machine refuse-1')" \
  "^refused since $TIME $NEVER: the request names another home than the one this key may read\$"
# In small letters the folder's path is no longer the one lacks takes out, so
# it is taken out here, before the letters change.
PLACED=${OUT//"$TMP_ROOT"/<tmp>}
expect "no machine is called stopped or dead" lacks "$(printf '%s\n' "$PLACED" | tr '[:upper:]' '[:lower:]')" "dead"
expect "nor stopped" lacks "$(printf '%s\n' "$PLACED" | tr '[:upper:]' '[:lower:]')" "stopped"
expect "only the read machines have digest lines" equal "$(printf '%s\n' "$OUT" | grep -c '^  ')" 10
expect "summary" equal "$(summary)" "summary: 2 of 12 machines read, 2 not reachable, 1 refused, 7 not understood"
expect "one ssh call per machine, in the list's order" equal "$(calls | sed 's/.*	--	\([^	]*\)	.*/\1/' | tr '\n' ' ')" \
  "ok-1 down-1 slow-1 shell-1 junk-1 noisy-1 newer-1 cut-1 empty-1 fail-1 refuse-1 ok-2 "
expect "no guard stub was run" no_guard_hit
expect "no scratch folder is left" equal "$(ls -A "$W/tmp")" ""
finish simulated "a machine that is down, never answers, refuses, has no gate, returns nonsense, a noisy shell, a newer or cut-off answer, nothing or an error is reported as such, and the others are still read"

# 20. Hostile answers: every one is refused whole, none is run, printed raw or
# read as an option.
new_world hostile
healthy ok-1
OK_BODY=$W/ssh/ok-1.body
hostile() {  # <alias> with its answer on standard input: listed after ok-1
  answer "$1" print 0
  body "$1"
  printf '%s ssh:%s /srv/%s\n' "$1" "$1" "$1" >> "$LIST"
}
printf 'ok-1 ssh:ok-1 /srv/ok\n' > "$LIST"
rm -f "$CANARY"
sed "5s/.*/inbox 1${ESC}[2J${ESC}]0;owned/" "$OK_BODY" | hostile esc-1
printf -- '-o ProxyCommand=touch %s\n--help\n-rf /\n' "$CANARY" | hostile opt-1
{
  sed '$d' "$OK_BODY"
  printf -- '--help\nend\n'
} | hostile opt-2
{
  sed '$d' "$OK_BODY"
  # shellcheck disable=SC2016 # The substitutions are the hostile text itself, sent unexpanded.
  printf '$(touch %s)\n`touch %s`\nend\n' "$CANARY" "$CANARY"
} | hostile subst-1
{
  sed '$d' "$OK_BODY"
  head -c 3000000 /dev/zero | tr '\0' 'A'
  printf '\nend\n'
} | hostile long-1
{
  sed '$d' "$OK_BODY"
  for n in $(seq 1 500); do echo "worker ship working $n"; done
  echo end
} | hostile many-1
{
  cat "$OK_BODY"
  echo "worker ship done 1"
} | hostile after-1
sed '5p' "$OK_BODY" | hostile twice-1
sed '4,7d' "$OK_BODY" | hostile holes-1
sed 's/^end$/t status a line of text\nend/' "$OK_BODY" | awk '{ gsub(/\\n/, "\n"); print }' | hostile text-1
{
  sed '$d' "$OK_BODY"
  echo "pr javascript://git.example.com/a/b/pull/1 done 1"
  echo end
} | hostile link-1
{
  sed '$d' "$OK_BODY"
  echo "pr https://git.example.com/a/../b/pull/1 done 1"
  echo end
} | hostile link-2
{
  sed '$d' "$OK_BODY"
  echo "pr https://git.example.com/a/b/pull/1;id done 1"
  echo end
} | hostile link-3
sed 's/^worker ship working .*/worker ship workin9 1/' "$OK_BODY" | hostile word-1
sed 's/^inbox 0$/inbox -1/' "$OK_BODY" | hostile count-1
sed 's/^observed .*/observed yesterday/' "$OK_BODY" | hostile time-1
printf 'cortex-fleet-reply 1\0\nlevel counts\n' | hostile nul-1
fleet status
expect "exit 1" status_is 1
expect "the healthy machine beside them is read" equal "$(digest_of ok-1)" "$(healthy_lines ok-1)"
for name in esc-1 opt-1 opt-2 subst-1 long-1 many-1 after-1 twice-1 holes-1 text-1 link-1 link-2 link-3 word-1 \
  count-1 time-1 nul-1; do
  expect "$name: not understood" starts "$(line "machine $name")" "not understood since "
  expect "$name: no digest line" equal "$(digest_of "$name")" ""
done
expect "a very long answer is named as such" has "$(line 'machine long-1')" "its answer is longer than 2097152 bytes"
expect "too many records are counted before any is read" has "$(line 'machine many-1')" "its answer holds more than 400 records"
expect "an unknown record is named by its number, not quoted" has "$(line 'machine opt-2')" "record 14 of its answer is not one this command knows"
expect "a record after the end" has "$(line 'machine after-1')" "its answer goes on after its last record"
expect "text at the counts level" has "$(line 'machine text-1')" "its answer holds text though it says it sends none"
expect "nothing an answer held was run" absent "$CANARY"
expect "no escape character reaches the output" lacks "$OUT" "$ESC"
expect "no answer's own words reach the output" lacks "$OUT" "ProxyCommand"
expect "nor an option-like line" lacks "$OUT" "--help"
expect "the output stays small" [ "${#OUT}" -lt 20000 ]
expect "one call per machine" equal "$(n_calls)" 18
expect "no guard stub was run" no_guard_hit
finish simulated "an answer with escape sequences, option-like lines, substitutions, a very long body, extra or missing records or a bad link is refused whole: nothing is run and nothing of it is printed"

# 21. Hostile text from a machine that sends text is shown as plain text.
new_world hostile-text
TEXTY=$(fake_home texty)
VIEWS=$HOMES/texty.views
touch "$TEXTY/config/cortex-fleet-text"
{
  cat "$VIEWS/status.out"
  printf '%s[31mred%s[0m and a bell\a and a title %s]0;owned\a\n' "$ESC" "$ESC" "$ESC"
  printf 'a carriage return\rhidden\n'
  printf -- '--help\n'
  printf -- '-o ProxyCommand=touch %s\n' "$CANARY"
  printf 'caf\303\251 \302\233[2J \342\200\256 reversed\n'
  # shellcheck disable=SC2016 # The substitutions are the hostile text itself, sent unexpanded.
  printf '$(touch %s) `touch %s`\n' "$CANARY" "$CANARY"
  printf 'x%.0s' $(seq 1 2000)
  printf '\n'
} > "$VIEWS/status.new"
mv "$VIEWS/status.new" "$VIEWS/status.out"
jq '.backlog.records += [{id: "evil-hold", structured: true, state: "queued", captain_actionable: true, hold_bucket: "live",
    hold_age_days: 1, title: "a \u001b[31mtitle\u0007", hold_reason: "$(touch x) \u009b2J"}]' "$VIEWS/backlog.out" > "$VIEWS/backlog.new"
mv "$VIEWS/backlog.new" "$VIEWS/backlog.out"
answer texty gate "$GATE $TEXTY"
printf 'texty ssh:texty %s\n' "$TEXTY" > "$LIST"
rm -f "$CANARY"
fleet status
expect "exit 0" status_is 0
expect "read, with text" matches "$(line 'machine texty')" "^reached at $TIME, over the ssh alias texty, counts and text; "
expect "the colour sequence is shown without its escape" has "$OUT" "
  texty text: [31mred[0m and a bell and a title ]0;owned
"
expect "the carriage return is gone" has "$OUT" "
  texty text: a carriage returnhidden
"
expect "an option-like line is only text" has "$OUT" "
  texty text: --help
"
expect "bytes that are not printable ASCII are shown as ?" has "$OUT" "
  texty text: caf?? ??[2J ??? reversed
"
# Only the line's start is compared: the canary's path may be longer than a shown line.
expect "a substitution is only text" has "$OUT" "
  texty text: \$(touch /"
# Only the lines of a machine's text are measured: the lines above them print
# the home's path and the list's, which are as long as the folder this run
# was given.
expect "a long line is cut" equal "$(printf '%s\n' "$OUT" | awk '/^  / { if (length($0) > longest) longest = length($0) } END { print longest }')" 254
expect "the hold's text is shown the same way" has "$OUT" "
  texty hold: evil-hold - a [31mtitle (\$(touch x) ??2J)
"
expect "no byte outside printable ASCII and the newline is printed" equal \
  "$(printf '%s' "$OUT" | LC_ALL=C tr -d '\012\040-\176' | wc -c | tr -d ' ')" 0
expect "an empty line of the text is shown without a blank at its end" has "$OUT" "
  texty text:
"
expect "no line of the output ends in a blank" equal "$(printf '%s\n' "$OUT" | grep -c ' $')" 0
expect "nothing of the text was run" absent "$CANARY"
finish simulated "text a machine sends is shown with control characters removed and other bytes as ?, cut to a bounded line, and never run"

# 21b. A view the far machine could not read costs only the lines that needed
# it: they say why, the rest is printed, and the machine counts as read.
new_world partial
answer part-1 print 0
body part-1 << 'EOF'
cortex-fleet-reply 1
level counts
observed 2026-12-01T10:00:00Z
view status ok
inbox 2
flight -
worker ship working 1790000100
view ready failed
view backlog timeout
end
EOF
answer part-2 print 0
body part-2 << 'EOF'
cortex-fleet-reply 1
level counts
observed 2026-12-01T10:00:00Z
missing jq
view status unreadable
view ready unreadable
view backlog ok
waiting 0 -
held 0 0 0
queued 4
end
EOF
printf 'part-1 ssh:part-1 /srv/a\npart-2 ssh:part-2 /srv/b\n' > "$LIST"
fleet status
expect "exit 0: both machines were read" status_is 0
expect "a failed view" equal "$(line '  part-1 session')" "not checked: that machine's readiness view failed"
expect "a view past its bound, on the waiting line" equal "$(line '  part-1 waiting')" \
  "not checked: that machine's backlog view did not finish in time"
expect "and on the pull request line" equal "$(line '  part-1 pull requests')" \
  "not checked: that machine's backlog view did not finish in time"
expect "the view that was read is still shown" equal "$(line '  part-1 workers')" \
  "1 task record: 1 ship; last reported: 1 working; the newest report at $(iso_of 1790000100)"
expect "a home without a backlog, and no queued count without the backlog view" equal "$(line '  part-1 queue')" \
  "2 notes waiting for its primary, no backlog read"
expect "an unreadable view, with the missing tool" equal "$(line '  part-2 session')" \
  "not checked: that machine's gate could not read its readiness view, and its gate found no jq"
expect "an unreadable status view, on the workers line" equal "$(line '  part-2 workers')" \
  "not checked: that machine's gate could not read its status view, and its gate found no jq"
expect "and on the queue line, which keeps the count that was read" equal "$(line '  part-2 queue')" \
  "not checked: that machine's gate could not read its status view, and its gate found no jq, 4 queued"
expect "the view that was read is still shown there too" equal "$(line '  part-2 waiting')" "nothing on the owner now"
expect "five lines each" equal "$(digest_of part-1 | wc -l | tr -d ' ')$(digest_of part-2 | wc -l | tr -d ' ')" 55
expect "summary" equal "$(summary)" "summary: 2 of 2 machines read, 0 not reachable, 0 refused, 0 not understood"
expect "no guard stub was run" no_guard_hit
finish simulated "a view a machine could not read is not checked on the lines that needed it, with the reason, and the rest of that machine is still shown"

# 22. The record: last reached is kept across runs, and so is since.
new_world record
healthy lap-a
healthy lap-b
printf 'lap-a ssh:lap-a /srv/a\nlap-b ssh:lap-b /srv/b\n' > "$LIST"
printf 'lap-a\t2026-01-01T00:00:00Z\t-\nlap-b\tnot-a-time\t2026-02-02T02:02:02Z\ngone-1\t2026-01-01T00:00:00Z\t-\na line that is no record\n' \
  > "$CALLER/state/cortex-fleet-reached"
answer lap-a down
fleet status
expect "exit 1" status_is 1
expect "not reachable since now, with the time it was last reached" matches "$(line 'machine lap-a')" \
  "^not reachable since $TIME \\(last reached 2026-01-01T00:00:00Z\\): ssh: "
expect "the other is reached" matches "$(line 'machine lap-b')" "^reached at $TIME, "
SINCE=$(record | awk -F '\t' '$1 == "lap-a" { print $3 }')
expect "the record keeps when it was last reached, and since when it does not answer" matches "$(record | sed -n '1p')" \
  "^lap-a	2026-01-01T00:00:00Z	$TIME\$"
expect "a machine that answers again has no since" matches "$(record | sed -n '2p')" "^lap-b	$TIME	-\$"
expect "a machine no longer listed, and a line that is no record, are dropped" equal "$(record | wc -l | tr -d ' ')" 2
sleep 1
fleet status
expect "a later run keeps the same since" equal "$(line 'machine lap-a')" \
  "not reachable since $SINCE (last reached 2026-01-01T00:00:00Z): ssh: connect to host lap-a port 22: Operation timed out"
expect "and the same record line" equal "$(record | sed -n '1p')" "lap-a	2026-01-01T00:00:00Z	$SINCE"
healthy lap-a
fleet status
expect "exit 0 once every machine answers" status_is 0
expect "reached again" matches "$(line 'machine lap-a')" "^reached at $TIME, "
expect "since is cleared" matches "$(record | sed -n '1p')" "^lap-a	$TIME	-\$"
rm "$CALLER/state/cortex-fleet-reached"
answer lap-a down
fleet status
expect "without the record a machine that does not answer was never reached from this home" matches "$(line 'machine lap-a')" \
  "^not reachable since $TIME \\(never reached from this home\\): "
rm -rf "$CALLER/state"
fleet status
expect "without a state folder the digest is the same" matches "$(line 'machine lap-b')" "^reached at $TIME, "
expect "without a state folder the summary says the times are not kept" has "$(summary)" \
  "; the times are not kept: $CALLER/state is not a folder"
expect "and no state folder is created" absent "$CALLER/state"
finish simulated "the record keeps when each machine was last reached and since when it has not answered, across runs, and deleting it loses only that"

# 23. The three results a script can tell apart.
new_world results
healthy ok-1
healthy ok-2
printf 'ok-1 ssh:ok-1 /srv/a\nok-2 ssh:ok-2 /srv/b\n' > "$LIST"
fleet status
expect "every listed machine answered: 0" status_is 0
expect "every listed machine answered: the summary" equal "$(summary)" \
  "summary: 2 of 2 machines read, 0 not reachable, 0 refused, 0 not understood"
answer ok-2 down
fleet status
expect "one did not: 1" status_is 1
expect "one did not: the summary" equal "$(summary)" "summary: 1 of 2 machines read, 1 not reachable, 0 refused, 0 not understood"
printf 'ok-1 ssh:ok-1 /srv/a\nok-2 ssh:ok-2\n' > "$LIST"
: > "$W/ssh/calls"
fleet status
expect "the list is unusable: 3" status_is 3
expect "the list is unusable: nothing was contacted" equal "$(n_calls)" 0
finish simulated "every machine answered, some did not and an unusable list end with 0, 1 and 3"

# 24. One home rule on both sides: a path the list takes is a path the gate
# takes as its home, and the reverse.
new_world rule
agree=''
# shellcheck disable=SC2016 # A path holding a dollar sign, as written.
for tried in /srv/home /srv/home.d/a_b-c /a "$LONG_HOME" "${LONG_HOME}x" relative /srv//x /srv/x/ /srv/../x /srv/./x \
  '/srv/x y' '/srv/$x' '/srv/x;y' '/srv/~x' '/srv/x:y' / '' '/srv/x*' "/srv/caf$(printf '\303\251')"; do
  printf 'lap-a ssh:lap-a %s\n' "$tried" > "$LIST"
  in_list=no
  # Under a language whose letter ranges hold more than A to Z, where an
  # older bash reads [A-Z] by that language's order.
  ( LC_ALL=en_US.UTF-8 && . "$ROOT/cortex/bin/cortex-fleet-lib.sh" && cortex_fleet_plain_home "$tried" ) 2> /dev/null &&
    in_list=yes
  RC=0
  ERR=$(env -i "PATH=$FAR_PATH" "SSH_ORIGINAL_COMMAND=$WORD $tried" "$BASH" "$GATE" "$tried" 2>&1 > /dev/null) || RC=$?
  at_gate=yes
  case $ERR in *"is not a plain absolute path"* | *"takes one argument"*) at_gate=no ;; esac
  [ "$in_list" = "$at_gate" ] || agree="$agree [$tried: list $in_list, gate $at_gate]"
done
expect "the list and the gate agree on every path:$agree" equal "$agree" ""
( . "$ROOT/cortex/bin/cortex-fleet-lib.sh" && cortex_fleet_plain_home /srv/home && ! cortex_fleet_plain_home /srv/home/ )
expect "the rule takes a plain path and refuses a trailing slash" [ "$?" -eq 0 ]
RC=0
OUT=$("$BASH" "$ROOT/cortex/bin/cortex-fleet-lib.sh" --help 2>&1) || RC=$?
expect "the library's --help states the format it owns" has "$OUT" "<name> <reach> <home>"
RC=0
OUT=$("$BASH" "$ROOT/cortex/bin/cortex-fleet-lib.sh" 2>&1) || RC=$?
expect "the library is not a command" status_is 2
finish automated "the list and the gate hold a home to one rule, and the library that owns the list's format says so in its help"

# === the cortex status line ==============================================================

STATUS=$ROOT/cortex/bin/cortex-status.sh

# status_report: `cortex status --offline` on the current world's calling
# home, with an empty repository as its code root: the lines about that
# repository are not this test's, only the machines line is.
status_report() {
  RC=0
  OUT=$(env "FM_ROOT_OVERRIDE=$W/root" "FM_HOME=$CALLER" "FAKE_SSH_DIR=$W/ssh" "TMPDIR=$W/tmp" \
    "$BASH" "$STATUS" --offline 2> "$W/stderr") || RC=$?
  ERR=$(cat "$W/stderr")
}

# 25. `cortex status` counts the list `cortex fleet status` reads, names that
# command, and contacts nothing: not the stand-in, and not the home of the
# machine listed as this one.
PROBE=$(fake_home status-probe)
new_world status-line
git -c init.defaultBranch=main init -q "$W/root" 2> /dev/null
status_report
expect "no list: the line" equal "$(line machines)" \
  "none listed, $LIST does not exist; \`cortex fleet status\` reads the machines a list names"
fleet status
expect "no list: the command gives the same reason" equal "$OUT" \
  "cortex fleet status: no machine is listed: $LIST does not exist; nothing was contacted"
printf 'desk-1 local %s\nlap-a ssh:lap-a /srv/cortex\nmini-b ssh:mini-b /srv/cortex\n' "$PROBE" > "$LIST"
healthy lap-a
healthy mini-b
before=$(tree "$CALLER")
status_report
expect "three machines: the line" equal "$(line machines)" \
  "3 machines listed in $LIST; \`cortex fleet status\` reads them, this report contacts none"
expect "three machines: the line is the last before the summary" starts \
  "$(printf '%s\n' "$OUT" | tail -n 2 | sed -n '1p')" "machines: 3 machines listed"
expect "three machines: the stand-in was never called" equal "$(n_calls)" 0
expect "three machines: no view ran in the home listed as this machine" equal "$(ran status-probe)" ""
expect "three machines: no guard stub was run, gh among them" no_guard_hit
expect "three machines: nothing written in the calling home, its record of reached machines included" \
  equal "$(tree "$CALLER")" "$before"
fleet status
expect "the command reads the same three from the same file" equal "$(line machines)" "3 listed in $LIST"
expect "and it is the one that contacts them" equal "$(n_calls)" 2
expect "and reads this machine's home" has "$(ran status-probe)" "fm-inbox.sh status"
printf 'lap-a ssh:lap-a /srv/cortex\nlap-a ssh:other /srv/cortex\n' > "$LIST"
: > "$W/ssh/calls"
status_report
expect "a malformed list: exit 1" status_is 1
expect "a malformed list: broken, naming the line" equal "$(line machines)" \
  "broken: $LIST line 2: the name lap-a is used by an earlier line"
fleet status
expect "a malformed list: the command stops on the same line" equal "$OUT" \
  "cortex fleet status: broken: $LIST line 2: the name lap-a is used by an earlier line; nothing was contacted"
expect "a malformed list: nothing contacted by either" equal "$(n_calls)" 0
expect "no guard stub was run" no_guard_hit
finish simulated "cortex status counts the machines of the same list, names the command that reads them, and contacts nothing"

# 26. Where the temporary folder lies decides nothing: a calling home under a
# folder whose name holds the fixture's own words gives a digest that passes
# the search, and the same digest with a leak added still fails it.
MARKED=$TMP_ROOT/claude.codex.no-mistakes.direct-PR.zebra-task.QUOKKA
new_world marked "$MARKED"
THERE=$(sample_home there)
printf 'desk-1 local %s\n' "$THERE" > "$LIST"
fleet status
expect "exit 0" status_is 0
expect "the digest prints the calling home, whose path holds the words" equal \
  "$(printf '%s\n' "$OUT" | sed -n '1p')" "cortex fleet status: home $MARKED/w-marked/caller"
expect "and the list's path" equal "$(line machines)" "1 listed in $MARKED/w-marked/private/machines"
expect "searched as it is, this digest would be taken for one that holds free text" not no_secret_under "" "$OUT"
expect "with the folder's own path taken out it holds none" no_secret_under "$MARKED" "$OUT" "$THERE"
expect "a fixture's word beside the path is still found" not no_secret_under "$MARKED" "$OUT
  desk-1 note: QUOKKA build the sample thing" "$THERE"
expect "a word the folder's name also holds is still found outside the path" not no_secret_under "$MARKED" "$OUT
  desk-1 worker tool: claude" "$THERE"
expect "a fixture's word further down that path is still found" not no_secret_under "$MARKED" "$OUT
  read $MARKED/w-marked/zebra-task.meta" "$THERE"
expect "the path of the home that was read is still found" not no_secret_under "$MARKED" "$OUT
  read $THERE/state" "$THERE"
expect "and so is the path of a home that lies under that folder, in the text as it is" not no_secret_under "$MARKED" "$OUT
  read $MARKED/h/there/state" "$MARKED/h/there"
expect "no guard stub was run" no_guard_hit
finish simulated "the free-text search does not depend on where the temporary folder lies, and still finds a fixture's words and the read home's path anywhere else"

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
