#!/usr/bin/env bash
# nexus/tests/settings.test.sh - nexus settings recommended: the look without a change, the change, a second run, files it leaves alone, and the way back.
#
# Run from the repository root: bash nexus/tests/settings.test.sh
# Offline. Prints one line per case and stops at the first that fails.
#
# Every case has a person's folder and a home of Nexus of its own, both
# temporary. HOME is moved, the variables that could name a real settings file
# are unset, and no --apply runs before a look has shown that every file it
# would write is under the test's own folder: the test ends there otherwise.
# No herdr, WezTerm or Claude Code runs. The Observatory's command is a
# stand-in, in a copy of the scripts, so that both a copy with it and one
# without it are tried.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-settings)
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
unset WEZTERM_CONFIG_FILE WEZTERM_CONFIG_DIR HERDR_CONFIG_PATH XDG_CONFIG_HOME CLAUDE_CONFIG_DIR FM_HOME
export HOME=$TMP_ROOT/nobody

COPY=$TMP_ROOT/copy
mkdir -p "$COPY/nexus"
cp -R "$ROOT/nexus/bin" "$ROOT/nexus/settings" "$COPY/nexus/"
rm -f "$COPY/nexus/bin/nexus-board.sh"
COMMAND=$COPY/nexus/bin/nexus-settings.sh

# world <name>: a person's folder and a home, both empty; sets PERSON, HOME_DIR,
# WEZTERM and HERDR.
world() {
  WORLD=$TMP_ROOT/$1
  PERSON=$WORLD/person
  HOME_DIR=$WORLD/home
  WEZTERM=$PERSON/.config/wezterm/wezterm.lua
  HERDR=$PERSON/.config/herdr/config.toml
  mkdir -p "$PERSON" "$HOME_DIR"
}
# files: the same with the two settings files a person might have.
files() {
  mkdir -p "${WEZTERM%/*}" "${HERDR%/*}"
  printf 'local wezterm = require("wezterm")\nlocal config = {}\nconfig.font_size = 11\nreturn config\n' > "$WEZTERM"
  printf 'onboarding = false\n[ui.toast]\ndelivery = "herdr"\n' > "$HERDR"
}
settings() {
  [ "${1:-}" != --apply ] || only_own_files || exit 99
  HOME=$PERSON FM_HOME=$HOME_DIR "$COMMAND" recommended "$@" 2>&1
}
# only_own_files: whether each file an --apply would write, and the file behind
# a link, is under the test's folder.
only_own_files() {
  local outside
  outside=$(HOME=$PERSON FM_HOME=$HOME_DIR "$COMMAND" recommended 2>/dev/null | sed -n 's/^would [a-z]*: //p' |
    awk -F ', which is ' '{ for (i = 1; i <= NF; i++) print $i }' | grep -v "^$TMP_ROOT/")
  [ -z "$outside" ] || { printf 'not ok - refused to start: outside the test, this would be written: %s\n' "$outside" >&2; return 1; }
}
# everything: each path under the case's folder, with a link's target or a file's sum.
everything() {
  find "$WORLD" | LC_ALL=C sort | while IFS= read -r path; do
    if [ -L "$path" ]; then printf '%s -> %s\n' "$path" "$(readlink "$path")"
    elif [ -f "$path" ]; then printf '%s %s\n' "$path" "$(cksum < "$path")"
    else printf '%s\n' "$path"; fi
  done
}
# blocks <file>: how many blocks of this command the file has.
blocks() { grep -c '>>> nexus recommended:' "$1"; }
valid_toml() {  # <file>
  python3 -c 'import tomllib' 2>/dev/null || return 0
  python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$1" || fail "$1 is not valid TOML"
}
# go_back <output of --apply>: runs the commands it printed.
go_back() {
  local commands
  commands=$(printf '%s\n' "$1" | sed -n '/^to go back:$/,/^$/s/^  //p')
  [ -n "$commands" ] || fail "no way back was printed: $1"
  bash -euc "$commands" || fail "the way back failed: $commands"
}

test_no_file_outside_is_written() {
  world outside
  ! WEZTERM_CONFIG_FILE=/nonexistent/w.lua only_own_files 2>/dev/null || fail "a file outside the test was accepted"
  only_own_files || fail "the test's own files were refused"
  pass "the test itself stops before a change when a file outside its folder would be written"
}

test_the_look_changes_nothing() {
  local before said
  world look
  files
  before=$(everything)
  said=$(settings) || fail "exit $?: $said"
  assert_equals "$before" "$(everything)" "the files after a look"
  assert_contains "$said" "would change: $WEZTERM" "the look"
  assert_contains "$said" "would change: $HERDR" "the look"
  assert_contains "$said" "+config.window_background_opacity = 1.0" "the look"
  assert_contains "$said" "would make: $HOME_DIR/config/nexus-theme" "the look"
  assert_contains "$said" "nothing was changed" "the look"
  pass "without --apply it shows each change and changes no file"
}

test_a_new_computer() {
  local said before
  world new
  said=$(settings --apply) || fail "exit $?: $said"
  assert_equals 1 "$(blocks "$WEZTERM")" "blocks in WezTerm's file"
  assert_equals 1 "$(blocks "$HERDR")" "blocks in herdr's file"
  assert_equals "return config" "$(tail -n 1 "$WEZTERM")" "the last line of WezTerm's file"
  valid_toml "$HERDR"
  assert_contains "$(cat "$HERDR")" "[ui.sidebar.spaces]" "herdr's file, with the rows of the sidebar"
  assert_equals protoss "$(cat "$HOME_DIR/config/nexus-theme")" "the theme"
  assert_equals off "$(cat "$HOME_DIR/config/herdr-presentation-spaces")" "tasks in tabs"
  assert_present "$HOME_DIR/config/nexus-sidebar" "the switch of the sidebar"
  assert_absent "$HOME_DIR/config/nexus-board" "the switch of an Observatory this copy does not have"
  before=$(everything)
  settings --apply > "$TMP_ROOT/again" || fail "a second --apply: exit $?"
  assert_equals "$before" "$(everything)" "the files after a second --apply"
  assert_not_contains "$(cat "$TMP_ROOT/again")" "to go back" "a second --apply"
  go_back "$said"
  assert_equals '' "$(find "$WORLD" -type f)" "the files after the way back"
  pass "on a new computer it makes the files, a second run changes nothing, and the way back removes them"
}

test_linked_files_and_the_way_back() {
  local said path before
  world linked
  files
  mkdir -p "$WORLD/dotfiles"
  for path in "$WEZTERM" "$HERDR"; do
    mv "$path" "$WORLD/dotfiles/"
    ln -s "$WORLD/dotfiles/${path##*/}" "$path"
  done
  chmod 600 "$WORLD/dotfiles/config.toml"
  before=$(cat "$WEZTERM" "$HERDR")
  said=$(settings --apply) || fail "exit $?: $said"
  assert_contains "$said" "about to write: $HERDR, which is $WORLD/dotfiles/config.toml" "the file named before it is written"
  for path in "$WEZTERM" "$HERDR"; do
    [ -L "$path" ] || fail "$path is no longer a link"
    assert_equals 1 "$(find "${path%/*}" -name '*.bak-*' | wc -l | tr -d ' ')" "copies of $path"
    assert_equals 1 "$(blocks "$path")" "blocks in $path"
  done
  assert_equals 600 "$(python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode)[-3:])' "$HERDR")" "the mode of herdr's file"
  assert_equals "$before" "$(cat "$WEZTERM".bak-* "$HERDR".bak-*)" "the copies"
  assert_equals "$before" "$({ sed '/>>> nexus recommended/,/<<< nexus recommended/d' "$WEZTERM" | sed '/^$/d'
    sed '/>>> nexus/,/<<< nexus/d' "$HERDR" | sed '/^$/d'; })" "the lines outside the blocks"
  valid_toml "$HERDR"
  go_back "$said"
  assert_equals "$before" "$(cat "$WEZTERM" "$HERDR")" "the files after the way back"
  [ -L "$HERDR" ] || fail "the way back replaced the link"
  pass "a linked file stays a link and keeps its mode, has one copy, and comes back byte for byte"
}

test_an_older_block_is_renewed_in_place() {
  local path
  world older
  files
  settings --apply > /dev/null || fail "exit $?"
  cp "$WEZTERM" "$WORLD/wezterm"
  cp "$HERDR" "$WORLD/herdr"
  for path in "$WEZTERM" "$HERDR"; do
    sed 's/#0b0f1a/#000000/; s/nexus_working/nexus_older/' "$path" > "$WORLD/new" && cat "$WORLD/new" > "$path"
  done
  settings --apply > /dev/null || fail "exit $?"
  cmp -s "$WORLD/wezterm" "$WEZTERM" || fail "WezTerm's block was not renewed in place"
  cmp -s "$WORLD/herdr" "$HERDR" || fail "herdr's blocks were not renewed in place"
  pass "a block of an earlier version is renewed where it stands, the sidebar's too"
}

# left_alone <case> <file> <reason>: an --apply says so, exits 1 and leaves the
# file as it was, with no copy beside it.
left_alone() {
  local before said
  before=$(cat "$2" 2>/dev/null)
  said=$(settings --apply) && fail "$1: exit 0"
  assert_contains "$said" "left alone: " "$1"
  assert_contains "$said" "$3" "$1"
  assert_equals "$before" "$(cat "$2" 2>/dev/null)" "$1: the file"
  assert_equals '' "$(find "${2%/*}" -name "${2##*/}.bak-*")" "$1: copies"
}

test_files_it_does_not_understand() {
  local text
  for text in 'return { font_size = 11 }' $'local config = {}\nreturn config, 1' $'return config' \
    $'local config = {}\n-- >>> nexus recommended: added by nexus settings recommended --apply\nreturn config'; do
    world unknown-lua
    files
    printf '%s\n' "$text" > "$WEZTERM"
    left_alone "WezTerm's file with $text" "$WEZTERM" "$WEZTERM"
    assert_equals 1 "$(blocks "$HERDR")" "blocks in herdr's file beside it"
    rm -rf "$WORLD"
  done
  world dangling
  mkdir -p "${WEZTERM%/*}"
  ln -s "$WORLD/nowhere" "$WEZTERM"
  left_alone "a link to nothing" "$WEZTERM" "a link to none"
  assert_absent "$WORLD/nowhere" "what the link names"
  world theme
  mkdir -p "$HOME_DIR/config"
  echo other > "$HOME_DIR/config/nexus-theme"
  left_alone "another theme" "$HOME_DIR/config/nexus-theme" "protoss is recommended"
  pass "a file it does not understand is left alone and named, and the others are still changed"
}

test_herdr_settings_of_the_person() {
  local text said
  for text in '[ui]' '[ theme ]' '["theme".custom]' 'ui.sidebar_width = 30' 'theme = { name = "nord" }'; do
    world own-table
    files
    printf '%s\n' "$text" > "$HERDR"
    said=$(settings --apply) && fail "a file with $text: exit 0"
    assert_contains "$said" "    [ui] sidebar_width = 44" "a file with $text, what to set by hand"
    assert_equals 0 "$(blocks "$HERDR")" "blocks in a file with $text"
    rm -rf "$WORLD"
  done
  world by-hand
  files
  { cat "$HERDR"; sed 's/^sidebar_width = 44/sidebar_width = 44  # wide/' "$ROOT/nexus/settings/herdr.toml"; } > "$WORLD/new"
  mv "$WORLD/new" "$HERDR"
  said=$(settings --apply) || fail "a file with every value set by hand: $said"
  assert_equals 0 "$(blocks "$HERDR")" "blocks in a file with every value set by hand"
  valid_toml "$HERDR"
  assert_contains "$(settings)" "as recommended: $HERDR" "a file with every value set by hand"
  pass "a [ui] or [theme] of the person's own is not doubled: what differs is listed, and nothing when all is set"
}

test_what_is_left_to_do_by_hand() {
  local said
  world hand
  said=$(PATH=/usr/bin:/bin settings)
  assert_contains "$said" "herdr is not installed: brew install herdr" "a computer without herdr"
  assert_contains "$said" '"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE": "60"' "a computer without the value"
  mkdir -p "$PERSON/.claude" "$PERSON/.fonts/some" "$WORLD/bin"
  : > "$PERSON/.fonts/some/HackNerdFont-Regular.ttf"
  echo '{"env": {"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE": "60"}}' > "$PERSON/.claude/settings.json"
  for said in wezterm herdr claude; do
    printf '#!/bin/sh\necho called >> "%s/calls"\n' "$WORLD" > "$WORLD/bin/$said"
    chmod +x "$WORLD/bin/$said"
  done
  assert_not_contains "$(PATH=$WORLD/bin:/usr/bin:/bin settings --apply)" "by hand" "a computer that has everything"
  assert_absent "$WORLD/calls" "a call of one of the programs"
  assert_equals '{"env": {"CLAUDE_AUTOCOMPACT_PCT_OVERRIDE": "60"}}' "$(cat "$PERSON/.claude/settings.json")" "Claude Code's settings"
  pass "what is missing is named with where it comes from, nothing is installed, and no program is run"
}

test_the_files_the_programs_read() {
  world elsewhere
  WEZTERM_CONFIG_FILE=$WORLD/w.lua HERDR_CONFIG_PATH=$WORLD/h.toml settings --apply > /dev/null || fail "exit $?"
  assert_equals "1 1" "$(blocks "$WORLD/w.lua") $(blocks "$WORLD/h.toml")" "blocks in the files the variables name"
  assert_absent "$PERSON/.config" "the usual folder"
  world in-the-folder
  files
  mv "$WEZTERM" "$PERSON/.wezterm.lua"
  settings --apply > /dev/null || fail "exit $?"
  assert_equals 1 "$(blocks "$PERSON/.wezterm.lua")" "blocks in ~/.wezterm.lua"
  assert_absent "$WEZTERM" "a second file for WezTerm"
  pass "it changes the file each program reads, wherever a variable or an older place puts it"
}

test_a_copy_with_the_observatory() {
  local said
  world observatory
  files
  cat > "$COPY/nexus/bin/nexus-board.sh" <<'SH'
#!/bin/sh
lines='# >>> board
[[keys.command]]
# <<< board'
[ "$1" = settings ] || exit 2
case ${2:-} in
  '') printf '%s\n' "$lines" ;;
  --apply) printf '\n%s\n' "$lines" >> "$3" ;;
esac
SH
  chmod +x "$COPY/nexus/bin/nexus-board.sh"
  said=$(settings --apply) || fail "exit $?: $said"
  settings --apply > /dev/null || fail "a second --apply: exit $?"
  assert_equals 1 "$(grep -c '^\[\[keys.command\]\]' "$HERDR")" "the lines of the Observatory"
  valid_toml "$HERDR"
  assert_present "$HOME_DIR/config/nexus-board" "the switch of the Observatory"
  rm -f "$COPY/nexus/bin/nexus-board.sh"
  pass "in a copy that has the Observatory, its own command adds its keys, once, and its switch is made"
}

test_refusals() {
  local before said
  world mate
  : > "$HOME_DIR/.fm-secondmate-home"
  before=$(everything)
  said=$(settings --apply) && fail "a second mate's home: exit 0"
  assert_contains "$said" "second mate's home" "a second mate's home"
  assert_equals "$before" "$(everything)" "the files of a second mate's home"
  for said in '' 'other' 'recommended --remove' 'recommended --apply more'; do
    # shellcheck disable=SC2086 # Each word is an argument.
    HOME=$PERSON FM_HOME=$HOME_DIR "$COMMAND" $said > /dev/null 2>&1
    assert_equals 2 "$?" "the exit status of: $said"
  done
  pass "a second mate's home and unknown words are refused"
}

test_no_file_outside_is_written
test_the_look_changes_nothing
test_a_new_computer
test_linked_files_and_the_way_back
test_an_older_block_is_renewed_in_place
test_files_it_does_not_understand
test_herdr_settings_of_the_person
test_what_is_left_to_do_by_hand
test_the_files_the_programs_read
test_a_copy_with_the_observatory
test_refusals
