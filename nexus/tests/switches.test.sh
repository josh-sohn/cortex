#!/usr/bin/env bash
# cortex/tests/switches.test.sh - cortex/bin/cortex-private.sh switches.
#
# Covers: the dry run prints present, would create or refused for each switch
# the flags file gives a home and writes nothing; --apply creates only the
# missing files, empty, prints the way back for each, leaves every other
# home's and every unlisted switch alone and changes nothing on a second run;
# a second mate's home is read by its own id. Each refusal stops the run
# before anything is written: a home without the pointer, a name that is not
# one plain file name, a name the home's code does not test for existence, a
# name the code also opens for its content, a name the primary mirrors into a
# second mate's home, a path that is not an empty regular file, the two
# switches that need a change the home's code does not carry, code that
# differs from its commit, and a home outside git. A test for a regular file
# (-f) counts as a test of existence and a negated test for a symbolic link
# may stand beside one, directly and through a variable; a negated link test
# alone is no test of existence, and every other test of the path (-s, -d, -r,
# -w, -x, a link test that is not negated) is refused.
#
# Every home is a fake repository under a temporary root, and every private
# folder is a fake beside it. The last cases copy this checkout's own bin/ and
# cortex/bin/ into such a repository to show what the rule says of real code.
# Run from the repository root: bash cortex/tests/switches.test.sh
# Every case runs through run_case by name, which shellcheck cannot follow.
# shellcheck disable=SC2329
set -u

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
PRIV="$ROOT/cortex/bin/cortex-private.sh"

# No inherited home, task or git configuration may reach a fixture.
unset FM_HOME FM_ROOT FM_TASK_ID FM_TASK_INBOX FM_CONFIG_OVERRIDE FM_INHERITABLE_CONFIG
for v in $(compgen -v GIT_CONFIG_); do unset "$v"; done
# shellcheck source=tests/git-config-helpers.sh
. "$ROOT/tests/git-config-helpers.sh"
export GIT_AUTHOR_NAME='Cortex Tests' GIT_AUTHOR_EMAIL=tests@example.invalid
export GIT_COMMITTER_NAME=$GIT_AUTHOR_NAME GIT_COMMITTER_EMAIL=$GIT_AUTHOR_EMAIL

base=${TMPDIR:-/tmp}
if [ "$(git -C "$base" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
  base=/tmp
fi
T=$(mktemp -d "$base/cortex-switches-test.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P) || exit 1
trap 'rm -rf "$T"' EXIT

FAILED=0

fail() {
  echo "FAIL: $*"
  exit 1
}

run_case() {
  local name=$1
  mkdir -p "$T/$name"
  if (cd "$T/$name" && "$name") > "$T/$name.log" 2>&1; then
    echo "ok - $name"
  else
    echo "not ok - $name"
    sed 's/^/#   /' "$T/$name.log"
    FAILED=1
  fi
}

# --- fixtures ------------------------------------------------------------------

# The code of a fake home. Each line shows one way a script names a file in
# its config folder; the cases say what the command makes of each.
write_reader() {
  cat > "$1" <<'EOF'
#!/usr/bin/env bash
CONFIG=${FM_CONFIG_OVERRIDE:-$FM_HOME/config}
# A comment is no reader: [ -e "$CONFIG/lab-comment" ]
[ -e "$CONFIG/lab-direct" ] && echo direct
if [ ! -e "${FM_CONFIG_OVERRIDE:-$FM_HOME/config}/lab-negated" ]; then echo negated; fi
LAB_FLAG="${FM_CONFIG_OVERRIDE:-${FM_HOME:-}/config}/lab-by-variable"
[ -e "$LAB_FLAG" ] || exit 0
[ "$record" -ot "$CONFIG/lab-direct" ] && echo "older than the switch"
[ -e "$CONFIG/lab-other" ] && echo other
[ -e "$CONFIG/lab-direct-longer" ] && echo "a longer name"
[ -e "$CONFIG/labxdotted" ] && echo "not the dotted name"
[ -e "$CONFIG/lab.dotted" ] && echo "the dotted name"
[ -f "$CONFIG/lab-content" ] && value=$(tr -d '[:space:]' < "$CONFIG/lab-content")
[ -e "$CONFIG/lab-tested-and-read" ] && while IFS= read -r line; do :; done < "$CONFIG/lab-tested-and-read"
LAB_READ="$CONFIG/lab-variable-read"
[ -e "$LAB_READ" ] && cat "$LAB_READ"
[ "$record" -nt "$CONFIG/lab-age-only" ] && echo "compared, never tested"
echo "prose names config/lab-prose and tests nothing"
[ -e "$CONFIG/supervision-handoff-ack" ] && echo hand-back
[ -e "$CONFIG/cortex-error-pause" ] && echo pause
[ -e "$CONFIG/supervision-host-off" ] && echo "a switch the primary mirrors"
if [ -f "$CONFIG/lab-regular" ] && [ ! -L "$CONFIG/lab-regular" ]; then echo "a regular file that is no link"; fi
LAB_REGULAR="$CONFIG/lab-regular-by-variable"
if [ -f "$LAB_REGULAR" ] && [ ! -L "$LAB_REGULAR" ]; then echo "the same through a variable"; fi
[ ! -f "$CONFIG/lab-regular-negated" ] || echo "a negated test for a regular file"
[ -e "$CONFIG/lab-not-h" ] && [ ! -h "$CONFIG/lab-not-h" ] && echo "the other spelling of the link test"
[ -e "$CONFIG/lab-apart" ] || exit 0
test ! -L "$CONFIG/lab-apart" || exit 1
[ -s "$CONFIG/lab-sized" ] && echo "an empty file does not pass this"
LAB_SIZED="$CONFIG/lab-sized-by-variable"
[ -f "$LAB_SIZED" ] && [ -s "$LAB_SIZED" ] && echo "the same through a variable"
[ -d "$CONFIG/lab-op-d" ] && echo "a folder"
[ -r "$CONFIG/lab-op-r" ] && echo "a readable file"
[ -w "$CONFIG/lab-op-w" ] && echo "a writable file"
[ -x "$CONFIG/lab-op-x" ] && echo "a program"
[ -f "$CONFIG/lab-link" ] && [ -L "$CONFIG/lab-link" ] && echo "a link is wanted here"
[ -e "$CONFIG/lab-link-h" ] && [ -h "$CONFIG/lab-link-h" ] && echo "and here"
LAB_LINK="$CONFIG/lab-link-by-variable"
[ -f "$LAB_LINK" ] && [ -L "$LAB_LINK" ] && echo "the same through a variable"
[ ! -L "$CONFIG/lab-no-link-only" ] && echo "nothing here asks whether the file exists"
[ ! -h "$CONFIG/lab-no-h-only" ] && echo "nor here"
LAB_NO_LINK="$CONFIG/lab-no-link-by-variable"
[ ! -L "$LAB_NO_LINK" ] && echo "nor through a variable"
[[ -f "$CONFIG/lab-compound" && ! -L "$CONFIG/lab-compound" ]] && echo "two tests in one compound test"
EOF
}

# make_home <dir>: a firstmate-shaped repository whose code is the reader
# above, upstream's real inheritance library and a pause library without the
# change the two paired switches need.
make_home() {
  local d=$1
  git init -q -b main "$d"
  mkdir -p "$d/.agents/skills/tracked-skill" "$d/bin" "$d/cortex/bin"
  echo tracked > "$d/.agents/skills/tracked-skill/SKILL.md"
  cp "$ROOT/bin/fm-config-inherit-lib.sh" "$ROOT/bin/fm-startup-memory-budget-lib.sh" \
    "$ROOT/bin/fm-role-lib.sh" "$d/bin/"
  write_reader "$d/bin/lab-reader.sh"
  printf '#!/usr/bin/env bash\n# FM_SUPERVISION_HANDOFF_RETRY_SECONDS=300 in a comment changes nothing\nPAUSE=300\n' \
    > "$d/cortex/bin/cortex-error-pause-lib.sh"
  printf 'config/\ndata/\nstate/\nprojects/\n' > "$d/.gitignore"
  git -C "$d" add -A
  git -C "$d" commit -qm initial
}

# make_fleet: a main home, a second mate that is a linked copy of its
# repository (mate1) and one that is a separate clone (mate2), each opted in
# to one fake private folder.
make_fleet() {
  make_home main
  git -C main worktree add -q --detach ../mate1
  echo mate1 > mate1/.fm-secondmate-home
  git clone -q main mate2
  echo mate2 > mate2/.fm-secondmate-home
  mkdir -p private
  P=$(cd private && pwd -P)
  for home in main mate1 mate2; do
    mkdir -p "$home/config"
    printf '%s\n' "$P" > "$home/config/cortex-private"
  done
}

flags() {
  printf '%s\n' "$@" > private/flags
}

# snapshot <path>...: every entry, link value and file checksum, .git included.
snapshot() {
  find "$@" \( -type l -exec sh -c 'printf "L %s -> %s\n" "$1" "$(readlink "$1")"' _ {} \; \) \
    -o \( -type f -exec cksum {} \; \) -o -print | LC_ALL=C sort
}

# names_in <dir>: the names of its entries, sorted, on one line.
names_in() {
  find "$1" -mindepth 1 -maxdepth 1 | sed 's|.*/||' | LC_ALL=C sort | tr '\n' ' '
}

# placed [<file>]: the last run's output, or that file, with the path of this
# test's temporary folder written as <tmp>. A search for a word that must not
# be there, or for how often one is, reads this text: the tool prints the
# home's path, and a word in the name of a folder the run was given is not a
# word of the tool's.
placed() {
  local text
  text=$(cat "${1:-out}") || return 1
  text=${text//"$T"/<tmp>}
  printf '%s\n' "$text"
}

# refused_whole <home> <expected reason>: a run with --apply exits 1, names
# the reason, says nothing was created and changes nothing.
# The words of the refusal for a line that uses the path in a way the rule
# does not accept, between the name and the place.
OTHER_USE='in another way than a test for existence (-e, -f), a negated test for a symbolic link or a comparison of file ages'

refused_whole() {
  local before rc
  before=$(snapshot main mate1 mate2 private)
  "$PRIV" switches "$1" --apply > out 2> err
  rc=$?
  [ "$rc" = 1 ] || fail "exit $rc, want 1: $(cat out err)"
  grep -q -e "$2" out || fail "the reason '$2' is missing: $(cat out err)"
  grep -q 'nothing was created' out || fail "no nothing-was-created line: $(cat out)"
  [ "$before" = "$(snapshot main mate1 mate2 private)" ] || fail "a refused run changed something"
}

# --- cases -----------------------------------------------------------------------

dry_run_reports_and_writes_nothing() {
  make_fleet
  flags 'main lab-direct lab-negated lab-by-variable' 'mate1 lab-other'
  : > main/config/lab-negated
  before=$(snapshot main mate1 mate2 private)
  "$PRIV" switches main > out 2> err || fail "exit $?: $(cat out err)"
  grep -q "home $T/dry_run_reports_and_writes_nothing/main (id main), code [0-9a-f]\{12\}\$" out ||
    fail "no home line with the id and the commit: $(cat out)"
  grep -qx "cortex-private.sh: switch lab-direct: would create $PWD/main/config/lab-direct" out || fail "lab-direct: $(cat out)"
  grep -qx 'cortex-private.sh: switch lab-negated: present' out || fail "lab-negated: $(cat out)"
  grep -qx "cortex-private.sh: switch lab-by-variable: would create $PWD/main/config/lab-by-variable" out ||
    fail "lab-by-variable: $(cat out)"
  grep -q 'dry run: nothing was created; --apply would create 2 of 3 switches' out || fail "closing line: $(cat out)"
  ! grep -q 'lab-other' <<<"$(placed)" || fail "another home's switch was reported: $(cat out)"
  [ "$before" = "$(snapshot main mate1 mate2 private)" ] || fail "the dry run changed something"
}

apply_creates_only_the_missing_empty_files() {
  make_fleet
  flags 'main lab-direct lab-negated lab.dotted' 'mate1 lab-other' 'main lab-by-variable   # more for the same home'
  : > main/config/lab-negated
  printf 'kept\n' > main/config/unrelated-setting
  before=$(snapshot main mate1 mate2 private)
  "$PRIV" switches main --apply > out 2> err || fail "exit $?: $(cat out err)"
  [ "$before" = "$(snapshot main mate1 mate2 private | grep -v -E ' main/config/(lab-direct|lab[.]dotted|lab-by-variable)$')" ] ||
    fail "apply changed something besides the three files it created"
  for name in lab-direct lab.dotted lab-by-variable; do
    [ -f "main/config/$name" ] && [ ! -L "main/config/$name" ] && [ ! -s "main/config/$name" ] ||
      fail "$name is not an empty regular file"
    grep -qxF "cortex-private.sh: switch $name: created $PWD/main/config/$name" out || fail "no created line for $name: $(cat out)"
    # The way back is printed for a shell to run, so its path is quoted as a
    # shell quotes it, which shows whenever the home's own path needs it.
    grep -qxF "cortex-private.sh: way back: rm $(printf '%q' "$PWD/main/config/$name")" out || fail "no way back for $name: $(cat out)"
  done
  grep -qx 'cortex-private.sh: switch lab-negated: present' out || fail "the present switch: $(cat out)"
  [ "$(grep -c 'way back: rm ' <<<"$(placed)")" = 3 ] || fail "a way back for a file it did not create: $(cat out)"
  grep -q 'created 3 of 4 switches' out || fail "closing line: $(cat out)"
  [ ! -e main/config/lab-other ] || fail "a switch given to another home was created"
  [ ! -e mate1/config/lab-other ] && [ ! -e mate1/config/lab-direct ] || fail "another home was touched"
  [ "$(cat main/config/unrelated-setting)" = kept ] || fail "an unrelated setting changed"
  [ "$(names_in main/config)" = 'cortex-private lab-by-variable lab-direct lab-negated lab.dotted unrelated-setting ' ] ||
    fail "config holds: $(names_in main/config)"
  # The printed way back removes exactly that file.
  way=$(sed -n 's/^cortex-private.sh: way back: //p' out | sed -n '1p')
  eval "$way" || fail "the way back failed: $way"
  [ ! -e main/config/lab-direct ] || fail "the way back left the file"
  [ -e main/config/lab.dotted ] || fail "the way back removed another file"
}

second_apply_changes_nothing() {
  make_fleet
  flags 'main lab-direct lab-negated'
  "$PRIV" switches main --apply > /dev/null 2>&1 || fail "first apply"
  before=$(snapshot main mate1 mate2 private)
  "$PRIV" switches main --apply > out 2> err || fail "second apply exit $?: $(cat out err)"
  [ "$before" = "$(snapshot main mate1 mate2 private)" ] || fail "a second apply changed something"
  [ "$(grep -c ': present$' out)" = 2 ] || fail "not both present: $(cat out)"
  ! grep -q 'created\|way back' <<<"$(placed)" || fail "a second apply created something: $(cat out)"
  grep -q 'every switch the flags file gives this home is present; nothing to create' out || fail "closing line: $(cat out)"
  "$PRIV" switches main > out 2> err || fail "dry run after apply exit $?"
  [ "$(grep -c ': present$' out)" = 2 ] || fail "the dry run after apply: $(cat out)"
}

second_mate_is_read_by_its_own_id() {
  make_fleet
  flags 'main lab-direct' 'mate1 lab-negated lab-other' 'mate2 lab-by-variable'
  "$PRIV" switches mate1 --apply > out 2> err || fail "mate1 exit $?: $(cat out err)"
  grep -q '(id mate1), code ' out || fail "the id is not the marker's: $(cat out)"
  [ -f mate1/config/lab-negated ] && [ -f mate1/config/lab-other ] || fail "mate1's switches are missing"
  [ ! -e mate1/config/lab-direct ] && [ ! -e mate1/config/lab-by-variable ] || fail "mate1 got another home's switch"
  [ ! -e main/config/lab-negated ] && [ ! -e main/config/lab-direct ] || fail "the main home was touched"
  "$PRIV" switches mate2 --apply > out 2> err || fail "mate2 exit $?: $(cat out err)"
  [ "$(names_in mate2/config)" = 'cortex-private lab-by-variable ' ] || fail "mate2 holds: $(names_in mate2/config)"
  # A home the flags file does not name gets nothing and is told so.
  flags 'main lab-direct'
  "$PRIV" switches mate2 --apply > out 2> err || fail "an unnamed home: exit $?"
  grep -q 'the flags file gives home id mate2 no switches' out || fail "no-switches line: $(cat out)"
}

home_without_pointer_is_refused() {
  make_fleet
  flags 'main lab-direct'
  rm main/config/cortex-private
  refused_whole main 'has no private layer (config/cortex-private is absent)'
  [ ! -e main/config/lab-direct ] || fail "a switch was created without the pointer"
  # A pointer that names no folder is a configuration error, not an opt-out.
  printf '%s\n' "$T/no-such-folder" > main/config/cortex-private
  "$PRIV" switches main --apply > out 2> err
  [ "$?" = 2 ] || fail "an unresolved pointer: exit not 2: $(cat out err)"
  [ ! -e main/config/lab-direct ] || fail "a switch was created through an unresolved pointer"
}

name_that_is_not_one_file_name_is_refused() {
  make_fleet
  for bad in '../escape' 'a/b' '.hidden' 'semi;colon' '-dash'; do
    flags "main lab-direct $bad"
    before=$(snapshot main mate1 mate2 private)
    "$PRIV" switches main --apply > out 2> err
    rc=$?
    [ "$rc" = 2 ] || fail "'$bad': exit $rc, want 2: $(cat out err)"
    grep -q "flags line 1: '$bad' is not a valid switch name" err || fail "'$bad': no message: $(cat err)"
    [ "$before" = "$(snapshot main mate1 mate2 private)" ] || fail "'$bad': something changed"
  done
  # A bad line for another home stops this home too: the file is read whole.
  flags 'main lab-direct' 'mate1 x/y'
  "$PRIV" switches main --apply > out 2> err
  [ "$?" = 2 ] || fail "a bad line for another home was accepted"
  [ ! -e main/config/lab-direct ] || fail "a switch was created from a malformed file"
  flags 'main'
  "$PRIV" switches main > out 2> err
  [ "$?" = 2 ] || fail "a home id without a switch was accepted"
  grep -q 'flags line 1: a home id needs at least one switch' err || fail "no message: $(cat err)"
  rm private/flags
  "$PRIV" switches main > out 2> err
  [ "$?" = 2 ] || fail "a missing flags file was accepted"
  grep -q 'flags is missing' err || fail "no message for a missing file: $(cat err)"
}

switch_the_code_does_not_read_is_refused() {
  make_fleet
  for name in lab-unknown lab-comment lab-prose lab-direct-long lab-age-only; do
    flags "main lab-direct $name"
    refused_whole main "switch $name: refused: this home's code does not test config/$name for existence"
    grep -q 'refused: 1 of 2 switches' out || fail "$name: the count line: $(cat out)"
    grep -q "switch lab-direct: would create" out || fail "$name: the good switch is not shown: $(cat out)"
    [ ! -e main/config/lab-direct ] || fail "$name: the good switch was created beside a refusal"
  done
  # The dotted name is read as written, not as a pattern.
  flags 'main labxdotted lab.dotted'
  "$PRIV" switches main > out 2> err || fail "the dotted name: exit $?: $(cat out err)"
  flags 'main lab.direct'
  refused_whole main "switch lab.direct: refused: this home's code does not test config/lab.direct"
}

setting_that_holds_content_is_refused() {
  make_fleet
  flags 'main lab-content'
  refused_whole main "switch lab-content: refused: this home's code uses config/lab-content $OTHER_USE (bin/lab-reader.sh line 13)"
  flags 'main lab-tested-and-read'
  refused_whole main "switch lab-tested-and-read: refused: this home's code uses config/lab-tested-and-read $OTHER_USE (bin/lab-reader.sh line 14)"
  flags 'main lab-variable-read'
  refused_whole main "switch lab-variable-read: refused: this home's code uses config/lab-variable-read $OTHER_USE (bin/lab-reader.sh line 15)"
  grep -q 'so an empty file is not shown to be a switch there$' out || fail "the reason does not say what follows: $(cat out)"
}

regular_file_test_counts_as_a_test_of_existence() {
  make_fleet
  # The test for a regular file with a negated link test beside it, directly
  # and through a variable; the same negated; -h for -L; the two on two lines.
  flags 'main lab-regular lab-regular-by-variable lab-regular-negated lab-not-h lab-apart'
  before=$(snapshot main mate1 mate2 private)
  "$PRIV" switches main > out 2> err || fail "the dry run: exit $?: $(cat out err)"
  for name in lab-regular lab-regular-by-variable lab-regular-negated lab-not-h lab-apart; do
    grep -qx "cortex-private.sh: switch $name: would create $PWD/main/config/$name" out || fail "$name: $(cat out)"
  done
  grep -q 'dry run: nothing was created; --apply would create 5 of 5 switches' out || fail "closing line: $(cat out)"
  [ "$before" = "$(snapshot main mate1 mate2 private)" ] || fail "the dry run changed something"
  "$PRIV" switches main --apply > out 2> err || fail "apply: exit $?: $(cat out err)"
  # What it creates passes the two tests the accepted lines make.
  for name in lab-regular lab-regular-by-variable lab-regular-negated lab-not-h lab-apart; do
    [ -f "main/config/$name" ] && [ ! -L "main/config/$name" ] && [ ! -s "main/config/$name" ] ||
      fail "$name is not an empty regular file that is no link"
  done
}

test_an_empty_file_does_not_answer_is_refused() {
  make_fleet
  # A test for a file with content, for a folder, for a permission and for a
  # symbolic link is each more than the file this command creates is known to
  # answer, alone or beside a test of existence, directly or through a variable.
  for pair in lab-sized:29 lab-sized-by-variable:30 lab-op-d:32 lab-op-r:33 lab-op-w:34 lab-op-x:35 \
    lab-link:36 lab-link-h:37 lab-link-by-variable:38; do
    name=${pair%%:*}
    flags "main lab-direct $name"
    refused_whole main "switch $name: refused: this home's code uses config/$name $OTHER_USE (bin/lab-reader.sh line ${pair##*:})"
    grep -q 'refused: 1 of 2 switches' out || fail "$name: the count line: $(cat out)"
    [ ! -e main/config/lab-direct ] || fail "$name: the good switch was created beside a refusal"
  done
  # A limit the private layer page states: the search does not take a compound
  # test apart, so a real switch tested that way is refused too.
  flags 'main lab-compound'
  refused_whole main "switch lab-compound: refused: this home's code uses config/lab-compound $OTHER_USE (bin/lab-reader.sh line 44)"
}

negated_link_test_alone_is_not_a_test_of_existence() {
  make_fleet
  for name in lab-no-link-only lab-no-h-only; do
    flags "main lab-direct $name"
    refused_whole main "switch $name: refused: this home's code does not test config/$name for existence, so a file there switches nothing"
    [ ! -e main/config/lab-direct ] || fail "$name: the good switch was created beside a refusal"
  done
  # Through a variable the same lone test leaves the variable untested.
  flags 'main lab-no-link-by-variable'
  refused_whole main "switch lab-no-link-by-variable: refused: this home's code uses config/lab-no-link-by-variable $OTHER_USE (bin/lab-reader.sh line 42)"
}

switch_the_primary_mirrors_is_refused_in_a_second_mate() {
  make_fleet
  flags 'main supervision-host-off' 'mate1 lab-direct supervision-host-off' 'mate2 lab-direct'
  refused_whole mate1 "switch supervision-host-off: refused: the primary mirrors config/supervision-host-off into a second mate's home"
  grep -q 'set it in the primary' out || fail "the refusal does not say where it belongs: $(cat out)"
  [ ! -e mate1/config/lab-direct ] || fail "the other switch was created beside the refusal"
  # The same name is the primary's to set.
  "$PRIV" switches main --apply > out 2> err || fail "in the primary: exit $?: $(cat out err)"
  [ -f main/config/supervision-host-off ] || fail "the primary did not get it"
  # The list is the home's own code's: a clone whose library lists another
  # name refuses that name, whatever the environment says.
  "$PRIV" switches mate2 > out 2> err || fail "before the change: exit $?: $(cat out err)"
  sed -i.bak 's/supervision-host-off firstmate-role/supervision-host-off lab-direct firstmate-role/' mate2/bin/fm-config-inherit-lib.sh
  rm mate2/bin/fm-config-inherit-lib.sh.bak
  grep -q 'supervision-host-off lab-direct firstmate-role' mate2/bin/fm-config-inherit-lib.sh || fail "the fixture did not change the library"
  git -C mate2 commit -qam 'mirror lab-direct'
  FM_INHERITABLE_CONFIG='crew-harness' refused_whole mate2 "switch lab-direct: refused: the primary mirrors config/lab-direct"
  # Without the library the question has no answer, so nothing is created.
  git -C mate2 rm -q bin/fm-config-inherit-lib.sh
  git -C mate2 commit -qm 'no inheritance library'
  refused_whole mate2 'cannot read from .*/bin/fm-config-inherit-lib.sh which settings the primary mirrors'
}

path_that_is_not_an_empty_file_is_refused() {
  make_fleet
  flags 'main lab-direct lab-negated'
  printf 'a value\n' > main/config/lab-direct
  refused_whole main "switch lab-direct: refused: $PWD/main/config/lab-direct exists and is not an empty regular file"
  [ "$(cat main/config/lab-direct)" = 'a value' ] || fail "the file was rewritten"
  [ ! -e main/config/lab-negated ] || fail "the other switch was created beside the refusal"
  rm main/config/lab-direct
  mkdir main/config/lab-direct
  refused_whole main 'lab-direct exists and is not an empty regular file'
  rmdir main/config/lab-direct
  : > main/config/elsewhere
  ln -s elsewhere main/config/lab-direct
  refused_whole main 'lab-direct exists and is not an empty regular file'
  rm main/config/lab-direct
  ln -s no-such-target main/config/lab-direct
  refused_whole main 'lab-direct exists and is not an empty regular file'
  [ -L main/config/lab-direct ] || fail "the dangling link was replaced"
}

paired_switches_are_refused_without_the_change() {
  make_fleet
  flags 'main lab-direct supervision-handoff-ack cortex-error-pause'
  refused_whole main 'switch supervision-handoff-ack: refused: config/supervision-handoff-ack and config/cortex-error-pause in one home need the change'
  grep -q 'switch cortex-error-pause: refused: .* need the change that sets FM_SUPERVISION_HANDOFF_RETRY_SECONDS in cortex/bin/cortex-error-pause-lib.sh' out ||
    fail "the second of the pair: $(cat out)"
  grep -q 'refused: 2 of 3 switches' out || fail "the count line: $(cat out)"
  # Each alone is fine.
  flags 'main supervision-handoff-ack'
  "$PRIV" switches main --apply > out 2> err || fail "the first alone: exit $?: $(cat out err)"
  # With one already there, whoever made it, the other is refused.
  flags 'main cortex-error-pause lab-direct'
  refused_whole main 'switch cortex-error-pause: refused: .* need the change'
  [ ! -e main/config/cortex-error-pause ] || fail "the second of the pair was created"
  # Both made by hand: a warning and exit 1, and nothing is removed.
  : > main/config/cortex-error-pause
  flags 'main supervision-handoff-ack cortex-error-pause lab-direct'
  "$PRIV" switches main --apply > out 2> err
  rc=$?
  [ "$rc" = 1 ] || fail "both by hand: exit $rc, want 1: $(cat out err)"
  grep -q 'warning: this home holds both config/supervision-handoff-ack and config/cortex-error-pause' out || fail "no warning: $(cat out)"
  [ -f main/config/supervision-handoff-ack ] && [ -f main/config/cortex-error-pause ] || fail "a switch made by hand was removed"
}

paired_switches_are_created_once_the_code_carries_the_change() {
  make_fleet
  flags 'main supervision-handoff-ack cortex-error-pause'
  # shellcheck disable=SC2016 # The line is the home's code, not this test's.
  printf '  export FM_SUPERVISION_HANDOFF_RETRY_SECONDS=$((pause + 300))\n' >> main/cortex/bin/cortex-error-pause-lib.sh
  # Not yet committed: the code is not that of its commit, so nothing is judged.
  refused_whole main 'has uncommitted changes under bin/ or cortex/bin/'
  git -C main commit -qam 'the retry follows the pause'
  "$PRIV" switches main --apply > out 2> err || fail "exit $?: $(cat out err)"
  [ -f main/config/supervision-handoff-ack ] && [ -f main/config/cortex-error-pause ] || fail "the pair was not created"
  ! grep -q 'warning' <<<"$(placed)" || fail "a warning with the change in place: $(cat out)"
  # The linked copy shares the commit only after it is moved there.
  flags 'mate1 supervision-handoff-ack cortex-error-pause'
  refused_whole mate1 'need the change'
  git -C mate1 checkout -q --detach main
  "$PRIV" switches mate1 --apply > out 2> err || fail "mate1 on the new commit: exit $?: $(cat out err)"
}

code_that_is_not_its_commit_is_refused() {
  make_fleet
  flags 'main lab-direct'
  # shellcheck disable=SC2016 # The line is the home's code, not this test's.
  echo '[ -e "$CONFIG/lab-unknown" ]' >> main/bin/lab-reader.sh
  refused_whole main 'has uncommitted changes under bin/ or cortex/bin/'
  git -C main checkout -q -- bin/lab-reader.sh
  "$PRIV" switches main > out 2> err || fail "restored: exit $?: $(cat out err)"
  # A home outside git has no commit to read.
  mkdir -p plain/.agents/skills plain/config plain/bin
  printf '%s\n' "$P" > plain/config/cortex-private
  write_reader plain/bin/lab-reader.sh
  "$PRIV" switches plain --apply > out 2> err
  rc=$?
  [ "$rc" = 1 ] || fail "outside git: exit $rc, want 1: $(cat out err)"
  grep -q 'is not a git working copy with a commit' out || fail "outside git: $(cat out)"
  [ ! -e plain/config/lab-direct ] || fail "a switch was created outside git"
}

usage_errors() {
  make_fleet
  flags 'main lab-direct'
  "$PRIV" switches > out 2> err
  [ "$?" = 2 ] || fail "no home accepted"
  "$PRIV" switches main mate1 > out 2> err
  [ "$?" = 2 ] || fail "two homes accepted"
  "$PRIV" switches main --remove > out 2> err
  [ "$?" = 2 ] || fail "an unknown option accepted"
  "$PRIV" switches --help > out 2> err || fail "--help exit $?"
  grep -q 'switches <home> \[--apply\]' out || fail "--help does not show the command: $(sed -n '1,20p' out)"
  [ ! -e main/config/lab-direct ] || fail "a usage error created a switch"
}

# --- this checkout's own code -----------------------------------------------------

# make_real_home <dir>: a repository holding this checkout's bin/ and cortex/bin/.
make_real_home() {
  local d=$1
  git init -q -b main "$d"
  mkdir -p "$d/.agents/skills" "$d/cortex" "$d/config" private
  : > "$d/.agents/skills/.keep"
  cp -R "$ROOT/bin" "$d/bin"
  cp -R "$ROOT/cortex/bin" "$d/cortex/bin"
  printf 'config/\n' > "$d/.gitignore"
  git -C "$d" add -A
  git -C "$d" commit -qm 'this checkout'
  P=$(cd private && pwd -P)
  printf '%s\n' "$P" > "$d/config/cortex-private"
}

real_code_reads_the_cortex_switches() {
  make_real_home real
  # Each alone, so the pairing rule does not enter.
  for name in cortex-error-pause cortex-update-notice-dedupe supervision-handoff-ack cortex-fleet-text; do
    flags "main $name"
    "$PRIV" switches real > out 2> err || fail "$name: exit $?: $(cat out err)"
    grep -q "switch $name: would create" out || fail "$name is not read as a switch by this checkout's code: $(cat out)"
  done
}

# The four switches this checkout's code reads by a test of existence, in one
# home's line: the fleet text switch, which its gate tests as a regular file
# that is no link, no longer stops the other three, and the error pause may
# share the home with the hand-back acknowledgement because this checkout's
# code carries the change the pair needs.
real_code_dry_run_names_all_four_switches() {
  make_real_home real
  flags 'main cortex-update-notice-dedupe cortex-error-pause supervision-handoff-ack cortex-fleet-text'
  before=$(snapshot real private)
  "$PRIV" switches real > out 2> err || fail "exit $?: $(cat out err)"
  for name in cortex-update-notice-dedupe cortex-error-pause supervision-handoff-ack cortex-fleet-text; do
    grep -qx "cortex-private.sh: switch $name: would create $PWD/real/config/$name" out || fail "$name: $(cat out)"
  done
  grep -q 'dry run: nothing was created; --apply would create 4 of 4 switches' out || fail "closing line: $(cat out)"
  ! grep -q 'refused\|warning' <<<"$(placed)" || fail "a refusal or a warning among the four: $(cat out)"
  [ "$before" = "$(snapshot real private)" ] || fail "the dry run changed something"
}

real_code_refuses_settings_that_hold_content() {
  make_real_home real
  for name in cortex-primary self-update-source; do
    flags "main $name"
    "$PRIV" switches real --apply > out 2> err
    rc=$?
    [ "$rc" = 1 ] || fail "$name: exit $rc, want 1: $(cat out err)"
    grep -q "switch $name: refused: this home's code " out || fail "$name: $(cat out)"
    [ ! -e "real/config/$name" ] || fail "$name was created empty"
  done
  # The pointer itself is there, and it is not empty.
  flags 'main cortex-private'
  "$PRIV" switches real --apply > out 2> err
  [ "$?" = 1 ] || fail "the pointer's own name was accepted: $(cat out err)"
  [ "$(cat real/config/cortex-private)" = "$P" ] || fail "the pointer was rewritten"
}

for c in \
  dry_run_reports_and_writes_nothing \
  apply_creates_only_the_missing_empty_files \
  second_apply_changes_nothing \
  second_mate_is_read_by_its_own_id \
  home_without_pointer_is_refused \
  name_that_is_not_one_file_name_is_refused \
  switch_the_code_does_not_read_is_refused \
  setting_that_holds_content_is_refused \
  regular_file_test_counts_as_a_test_of_existence \
  test_an_empty_file_does_not_answer_is_refused \
  negated_link_test_alone_is_not_a_test_of_existence \
  switch_the_primary_mirrors_is_refused_in_a_second_mate \
  path_that_is_not_an_empty_file_is_refused \
  paired_switches_are_refused_without_the_change \
  paired_switches_are_created_once_the_code_carries_the_change \
  code_that_is_not_its_commit_is_refused \
  usage_errors \
  real_code_reads_the_cortex_switches \
  real_code_dry_run_names_all_four_switches \
  real_code_refuses_settings_that_hold_content; do
  run_case "$c"
done
exit "$FAILED"
