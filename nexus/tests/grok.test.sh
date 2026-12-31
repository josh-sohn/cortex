#!/usr/bin/env bash
# nexus/tests/grok.test.sh - `nexus grok`: the Nexus row for Grok's status line, and the section in Grok's settings that asks for it.
#
# Run from the repository root: bash nexus/tests/grok.test.sh
# Offline. Prints one line per case and stops at the first that fails. No Grok
# runs: the row gets the JSON that Grok's page on the status line documents,
# with the fields Grok 2.0.31 sends.
#
# The row draws for the checkout it is in, so each home here is a temporary
# folder with a copy of the scripts. HOME and GROK_HOME are the test's own, so
# no settings file of a person is read or written.
#
# What goes first in a narrow window is held by protoss-core.test.sh.
#
# Every session's window is read by the tools that type into it. So the row is
# put into the windows of a real Grok that upstream stores for its own tests,
# where Grok 2.0.31 puts it, and their reader has to answer as it does without
# the row.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"
# shellcheck source=nexus/tests/window-lib.sh
. "$ROOT/nexus/tests/window-lib.sh"

TMP_ROOT=$(fm_test_tmproot nexus-grok)
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
unset FM_HOME FM_TASK_ID COLUMNS XDG_CONFIG_HOME HERDR_CONFIG_PATH
export HOME=$TMP_ROOT/person GROK_HOME=$TMP_ROOT/person/.grok TZ=UTC
FILE=$GROK_HOME/config.toml
MAIN=$TMP_ROOT/main
GROK_WINDOWS=$ROOT/tests/fixtures/rex-grok-1.0.77

NAME='◈ NEXUS  Grok 4.5'
KEYS='   ◉ OBSERVATORY  ctrl+b a ◉'
ENERGY='   energy ▰▰▰▰▰▰▱▱▱▱ 60%'

# home <folder>: a home with the scripts the row runs and the screen on.
home() {
  mkdir -p "$1/.git" "$1/.agents/skills" "$1/nexus" "$1/config" "$1/state" "$1/data"
  cp -R "$ROOT/bin" "$1/bin"
  cp -R "$ROOT/nexus/bin" "$1/nexus/bin"
  cp -R "$ROOT/.agents/skills/nexus-protoss" "$1/.agents/skills/"
  echo protoss > "$1/config/nexus-theme"
}

# session [<jq change>]: what Grok says of a session in $FOLDER.
session() {
  jq -n --arg folder "${FOLDER:-$MAIN}" '{cwd: $folder, model: {display_name: "Grok 4.5"}, context_window: {used_percentage: 34},
    workspace: {current_dir: $folder, branch: "main"}} | '"${1:-.}"
}
# printed [<columns>]: what the command prints for the JSON on standard input.
# It has to end with 0 and say nothing on standard error, whatever it is given.
printed() {
  COLUMNS=${1-200} "$BASH" "$MAIN/nexus/bin/nexus-grok.sh" row 2> "$TMP_ROOT/errors" || fail "the row ended with $?"
  [ ! -s "$TMP_ROOT/errors" ] || fail "the row said on standard error: $(cat "$TMP_ROOT/errors")"
}
# colored [<columns>]: the row itself, below its empty line. row: its words.
colored() {
  local lines
  lines=$(printed "$@")
  [ -n "$lines" ] || return 0
  [[ $lines == $'\n'[!$'\n']* ]] || fail "no empty line above the row: $lines"
  printf '%s\n' "${lines#$'\n'}"
}
row() { colored "$@" | fm_composer_strip_ansi; }

# card <key> <day> <title>: an open card, written long ago.
card() {
  jq -n --arg key "$1" --arg asked "2026-01-0$2T00:00:00Z" --arg title "$3" '{key: $key, asked_at: $asked, title: $title,
    kind: "question", background: [["My pick", "Yes."]], options: [{value: "yes", label: "Yes", pick: true}]}' |
    FM_HOME=$MAIN "$BASH" "$MAIN/nexus/bin/nexus" cards add || fail "the card $1 was refused"
  touch -t 202601010000 "$MAIN/state/nexus-cards/$1.json"
}
limits() {  # <when it was read> <plan>
  jq -n --arg at "$1" --arg plan "$2" '{schema: 1, providers: {($plan): {at: $at, weekly: {percentUsed: 41}}}}' > "$MAIN/state/nexus-limits.json"
}
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# everything <folder>: each path below it with its time of change and size.
everything() { python3 -c '
import os, sys
for folder, _, names in sorted(os.walk(sys.argv[1])):
    for path in [folder, *(os.path.join(folder, name) for name in sorted(names))]:
        print(path, os.lstat(path).st_mtime_ns, os.lstat(path).st_size)' "$1"; }

test_a_home_without_a_card() {
  assert_equals "$NAME   The Khala is at peace$ENERGY" "$(session | row)" "the row"
  mkdir -p "$MAIN/state/deeper"
  assert_equals "$NAME   The Khala is at peace$ENERGY" "$(FOLDER=$MAIN/state/deeper session | row)" "the row of a session in a folder of the home"
  pass "a home without a card gets the name, the model and the energy, and no count, keys or limit it does not have"
}

test_the_whole_row() {
  local before
  card retry 1 'Approve the retry fix'
  card demo 2 'Leave the second chat out of the demo?'
  mkdir -p "$HOME/.config/herdr"
  printf '# >>> nexus board\nkey = "prefix+a"\n# <<< nexus board\n' > "$HOME/.config/herdr/config.toml"
  touch "$MAIN/config/nexus-board"
  limits "$(now)" grok
  before=$(everything "$TMP_ROOT")
  assert_equals "$NAME$KEYS   2 tasks need your attention  Leave the second chat out of the demo?$ENERGY   weekly limit 59% left" "$(session | row)" "the row"
  rm -f "$TMP_ROOT/errors"
  assert_equals "$(grep -v -e "^$TMP_ROOT [0-9]" -e /errors <<< "$before")" "$(everything "$TMP_ROOT" | grep -v "^$TMP_ROOT [0-9]")" "the files after a row"
  pass "the row has the name, the model, the Observatory's keys, the number of cards, the newest title, the energy and the weekly limit, and writes nothing"
}

test_a_new_card_is_the_alert() {
  touch "$MAIN/state/nexus-cards/retry.json"
  assert_equals "$NAME$KEYS   2 tasks need your attention  new Approve the retry fix$ENERGY   weekly limit 59% left" "$(session | row)" "the row after a card opened"
  assert_equals "$NAME   2 tasks need your attention  new Approve the retry fix" "$(session | row 76)" "the same in a narrow window"
  touch -t 202601010000 "$MAIN/state/nexus-cards/retry.json"
  assert_contains "$(session | row)" "2 tasks need your attention  Leave the second chat" "the row once the card is not new"
  pass "a card that just opened is named as new for a while, before the newest one, and outlasts the other parts in a narrow window"
}

test_narrow_windows() {
  local columns line
  for columns in $(seq 24 12 180); do
    line=$(session | row "$columns")
    [ "$(python3 -c 'import sys; print(len(sys.argv[1]))' "$line")" -le "$columns" ] || fail "at $columns columns the row is too wide: $line"
    assert_contains "$line" "$NAME" "the row at $columns columns"
  done
  assert_equals "$NAME$KEYS   2 tasks  Leave the second chat out⋯$ENERGY" "$(session | row 108)" "a cut title"
  assert_equals "$NAME$KEYS   2 tasks   energy 60%" "$(session | row 78)" "a row without room for a title"
  assert_equals "$NAME   2 tasks" "$(session | row 36)" "the last that stays beside the name"
  # Grok names the row's own width, so a row that is as wide loses nothing.
  line=$(session | row)
  assert_equals "$line" "$(session | row "${#line}")" "a row that just fits"
  assert_equals "$(session | row 80)" "$(session | row '')" "without a width"
  pass "the row takes the whole width Grok names, or 80 columns, with a title that is cut or left out"
}

test_each_missing_field_is_left_out() {
  local whole
  whole=$(session | row)
  assert_equals "${whole/  Grok 4.5/}" "$(session 'del(.model)' | row)" "without the model"
  assert_equals "${whole/$ENERGY/}" "$(session 'del(.context_window)' | row)" "without the context"
  assert_equals "$whole" "$(session 'del(.workspace)' | row)" "without the workspace"
  assert_equals "$whole" "$(session 'del(.cwd)' | row)" "with the folder in the workspace alone"
  assert_equals 'Grok 4.5 · energy 60%' "$(session 'del(.cwd, .workspace)' | row)" "without a folder it is no home's row"
  assert_equals "${whole/  Grok 4.5/}" "$(session '.model.display_name = 7' | row)" "a model that is no text"
  assert_equals "${whole/$ENERGY/}" "$(session '.context_window.used_percentage = "34"' | row)" "a share that is no number"
  limits "$(now)" codex
  assert_not_contains "$(session | row)" "limit" "another plan's limits"
  limits 2026-01-01T00:00:00Z grok
  assert_not_contains "$(session | row)" "limit" "an old reading of the limits"
  rm "$MAIN/state/nexus-limits.json"
  assert_equals "${whole/   weekly limit 59% left/}" "$(session | row)" "without a reading of the limits"
  mv "$MAIN/nexus/bin/nexus-waiting.sh" "$TMP_ROOT/away"
  assert_equals "$NAME$KEYS$ENERGY" "$(session | row)" "with cards that cannot be read"
  mv "$TMP_ROOT/away" "$MAIN/nexus/bin/nexus-waiting.sh"
  pass "what Grok does not say, a limit that is old or not Grok's, and cards that cannot be read are left out, and the rest stays"
}

test_broken_input() {
  local input
  for input in '' 'not json' '{"cwd":' 'null' '[]' '7' '{}'; do
    assert_equals '' "$(printf '%s' "$input" | row)" "the row for: $input"
  done
  mkdir "$TMP_ROOT/without-node"
  ln -s "$(command -v bash)" "$(command -v dirname)" "$TMP_ROOT/without-node/"
  assert_equals '' "$(session | PATH=$TMP_ROOT/without-node printed)" "the row on a computer without Node"
  pass "broken input, and a computer without Node, give an empty row, exit 0 and no message"
}

test_the_energy_ends_where_grok_compacts() {
  local at want
  while IFS='|' read -r at want; do
    assert_contains "$(session ".context_window += {used_percentage: 50, auto_compact_threshold_percent: $at}" | row)" " $want%" "compaction at $at"
  done <<'WANT'
60|17
100|50
0|0
null|41
"60"|41
WANT
  assert_contains "$(session '.context_window.used_percentage = 90' | row)" "energy ▱▱▱▱▱▱▱▱▱▱ 0%" "past the point"
  pass "the energy is counted down to the compaction point Grok names, or to 85 percent without one"
}

test_every_other_session_gets_a_plain_row() {
  local other=$TMP_ROOT/some-project plain='Grok 4.5 · main · energy 60%'
  mkdir -p "$other/.git" "$MAIN/projects/app/.git"
  assert_equals 'Grok 4.5 · some-project · energy 60%' "$(FOLDER=$other session | row)" "a session in another folder"
  assert_equals 'Grok 4.5 · app · energy 60%' "$(FOLDER=$MAIN/projects/app session | row)" "a session in a project inside the home"
  assert_equals 'Grok 4.5 · gone · energy 60%' "$(FOLDER=$TMP_ROOT/gone session | row)" "a session in a folder that is gone"
  assert_equals "$plain" "$(session | FM_TASK_ID=job row)" "a worker's session"
  touch "$MAIN/.fm-secondmate-home"
  assert_equals "$plain" "$(session | row)" "a second mate's home"
  rm "$MAIN/.fm-secondmate-home" "$MAIN/config/nexus-theme"
  assert_equals "$plain" "$(session | row)" "a home with the screen off"
  echo zerg > "$MAIN/config/nexus-theme"
  assert_equals "$plain" "$(session | row)" "a home with another word"
  echo protoss > "$MAIN/config/nexus-theme"
  assert_equals 'Grok 4.5 · energy 60%' "$(FOLDER=$other session | row 30)" "a narrow window"
  assert_equals 'Grok 4.5 · odd [31mname · energy 60%' "$(FOLDER=$'/x/odd\n\e[31mname' session | colored)" "a folder with control characters in its name"
  pass "a session in another folder, a worker's, a second mate's and one with the screen off get the model, the folder and the energy alone"
}

test_the_colors_follow_the_ground() {
  local gold=$'\e[38;2;255;215;95m◈ NEXUS\e[0m' words
  words=$(session | row)
  assert_contains "$(session | colored)" "$gold" "the colors without a choice"
  echo purple > "$MAIN/config/nexus-grok-colors"
  assert_contains "$(session | colored)" "$gold" "a word that names no colors"
  echo light > "$MAIN/config/nexus-grok-colors"
  assert_contains "$(session | colored)" $'\e[38;2;135;95;0m◈ NEXUS\e[0m' "the colors for a light ground"
  assert_equals "$words" "$(session | row)" "the words of the colored row"
  echo none > "$MAIN/config/nexus-grok-colors"
  assert_equals "$words" "$(session | colored)" "the row without colors"
  rm "$MAIN/config/nexus-grok-colors"
  assert_not_contains "$(FOLDER=$TMP_ROOT/some-project session | colored)" $'\e' "another session's row"
  pass "the row has the colors for a dark ground, for a light one or none where the home says so, and another session's row has none"
}

# reads <window>: the composer and a running turn, as upstream's readers find them.
reads() {
  local tail harness
  window_composer "$WINDOW_HERDR_CAPS" "$1" '' $'grok\tidle'
  tail=$(fm_composer_strip_ansi <<< "$1" | grep -v '^[[:space:]]*$' | tail -12)
  for harness in grok ''; do
    if printf '%s' "$tail" | fm_busy_lines_match "$harness"; then printf ' busy'; else printf ' idle'; fi
  done
}

# with_row <window> <row>: the window with the row in the place of the empty
# line under Grok's prompt, where Grok 2.0.31 puts its status line.
with_row() {
  WINDOW=$1 LINES_OF_ROW=$2 python3 -c '
import os, re
lines = os.environ["WINDOW"].split("\n")
at = max(i for i, line in enumerate(lines) if "\u2570" in line) + 1
words = re.sub("\x1b\\[[0-9;:]*m", "", lines[at] if at < len(lines) else "")
assert words.strip() == "", "no empty line under the prompt: " + words
lines[at:at + 1] = ["  " + line for line in os.environ["LINES_OF_ROW"].split("\n")]
print("\n".join(lines))'
}

test_the_readers_of_a_window_answer_the_same() {
  local name want window lines colors
  while IFS='|' read -r name want; do
    window=$(cat "$GROK_WINDOWS/$name.vt")
    assert_equals "$want" "$(reads "$window")" "$name without the row"
    for colors in none dark; do
      echo "$colors" > "$MAIN/config/nexus-grok-colors"
      for lines in "$(session | printed 76)" "$(FOLDER=$TMP_ROOT/some-project session | printed 76)"; do
        [ -n "$lines" ] || fail "no row to put into the window"
        assert_equals "$want" "$(reads "$(with_row "$window" "$lines")")" "$name with the row $lines"
      done
    done
  done <<'WANT'
grok-1.0.77-fast-idle-after-interrupt|empty idle idle
grok-1.0.77-fast-typed|pending idle idle
WANT
  rm "$MAIN/config/nexus-grok-colors"
  pass "upstream's reader finds the same prompt and the same state in a stored window of Grok with the row in it"
}

# grok_settings [<argument>...]: `nexus grok settings` of the home, its two outputs together.
grok_settings() {
  case $FILE in "$TMP_ROOT"/*) ;; *) fail "the test would write to $FILE" ;; esac
  "$BASH" "$MAIN/nexus/bin/nexus" grok settings "$@" 2>&1
}
copies() { find "$GROK_HOME" "$TMP_ROOT/dotfiles" -name '*.bak-*' | wc -l | tr -d ' '; }

test_the_section_is_added_and_taken_out() {
  local before said section
  section=$(grok_settings)
  assert_equals "[ui.status_line] type = \"command\" command = \"$MAIN/nexus/bin/nexus-grok.sh row\" refresh_interval = 10" \
    "$(grep -v '^#' <<< "$section" | paste -s -d ' ' -)" "the section"
  assert_absent "$FILE" "Grok's settings after a look"
  mkdir -p "$TMP_ROOT/dotfiles"
  # No line break at the end, and a table after which the section is no part of it.
  printf '[ui]\ntheme = "grokday"\n[session]\nauto_compact_threshold_percent = 70' > "$TMP_ROOT/dotfiles/config.toml"
  chmod 600 "$TMP_ROOT/dotfiles/config.toml"
  ln -s "$TMP_ROOT/dotfiles/config.toml" "$FILE"
  before=$(cat "$FILE")
  ! grok_settings --check || fail "a file without the section passed the check"
  said=$(grok_settings --apply) || fail "apply: $said"
  assert_contains "$said" "to go back: nexus grok settings --remove" "what apply says"
  assert_equals "$before"$'\n'"$section" "$(cat "$FILE")" "the file after --apply"
  assert_equals "$before" "$(cat "$FILE".bak-*)" "the copy"
  grok_settings --check || fail "a file with the section failed the check"
  # The command in the file is what Grok runs.
  assert_contains "$(session | COLUMNS=200 bash -c "$(sed -n 's/^command = "\(.*\)"$/\1/p' "$FILE")")" "◈ NEXUS" "the row by the command in the file"
  said=$(grok_settings --apply) || fail "a second apply: $said"
  assert_contains "$said" "nothing was changed" "a second --apply"
  assert_equals "$before"$'\n'"$section 1" "$(cat "$FILE") $(copies)" "the file and the copies after a second --apply"
  grok_settings --remove > /dev/null || fail "the section was not taken out"
  cmp -s "$FILE" "$(find "$GROK_HOME" -name '*.bak-*' | sort | head -n 1)" || fail "the file is not byte for byte what it was"
  [ -L "$FILE" ] || fail "the file is no longer a link"
  assert_equals 600 "$(python3 -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode)[-3:])' "$FILE")" "the mode of the file"
  assert_contains "$(grok_settings --remove; echo "exit $?")" "exit 1" "a second --remove"
  pass "settings shows the section, adds it once after a copy, takes it out byte for byte, and leaves a link a link"
}

test_a_section_of_another_home_is_renewed_in_place() {
  local want
  printf '[cli]\nauto_update = false\n' > "$FILE"
  grok_settings --apply > /dev/null || fail "apply failed"
  printf '\n[hints]\nfork_worktree_mode = "ask"\n' >> "$FILE"
  want=$(cat "$FILE")
  sed "s|$MAIN/|/another/home/|; s/refresh_interval = 10/refresh_interval = 60/" "$FILE" > "$TMP_ROOT/older"
  cat "$TMP_ROOT/older" > "$FILE"
  ! grok_settings --check || fail "the section of another home passed the check"
  grok_settings --apply > /dev/null || fail "the older section was not renewed"
  assert_equals "$want" "$(cat "$FILE")" "the file after the renewal"
  pass "a section of another home, or of an earlier version, is renewed where it stands"
}

test_the_section_is_known_after_grok_saved_its_settings() {
  local before=$'[ui]\ntheme = "grokday"\n' after=$'\n[session]\nauto_compact_threshold_percent = 60' saved
  # Grok 2.0.31 saves a changed setting without any comment, and puts the tables of one name together.
  saved=$(grok_settings | grep -v '^#')
  printf '%s\n' "$before"$'\n'"$saved" "$after" > "$FILE"
  grok_settings --check || fail "the section without its marker lines failed the check"
  assert_contains "$(grok_settings --apply)" "nothing was changed" "an --apply over it"
  printf '%s\n' "$before"$'\n'"${saved//"$MAIN/"//another/home/}" "$after" > "$FILE"
  ! grok_settings --check || fail "the row of another home passed the check"
  grok_settings --apply > /dev/null || fail "the row of another home was not renewed"
  assert_equals "$before"$'\n'"$(grok_settings)"$'\n'"$after" "$(cat "$FILE")" "the file after the renewal"
  printf '%s\n' "$before"$'\n'"$saved" "$after" > "$FILE"
  grok_settings --remove > /dev/null || fail "the section was not taken out"
  assert_equals "$before$after" "$(cat "$FILE")" "the file without the section"
  pass "the section is known, renewed and taken out after Grok saved its settings without the marker lines"
}

test_a_file_it_does_not_understand_is_left_alone() {
  local text before said status
  rm -f "$FILE" "$FILE".bak-* "$TMP_ROOT/dotfiles"/*
  while IFS= read -r text; do
    printf '%b' "$text" > "$FILE"
    before=$(cat "$FILE")
    said=$(grok_settings --apply) && fail "a file with $text was taken"
    assert_contains "$said" "nothing was changed" "a file with $text"
    assert_equals "$before 0" "$(cat "$FILE") $(copies)" "the file with $text, and its copies"
  done <<'TEXTS'
[ui.status_line]\ntype = "builtin"\n
[ui.status_line]\ntype = "command"\ncommand = "/a/person/row.sh"\n
[ ui . "status_line" ]\n
[ui]\nstatus_line = { type = "disabled" }\n
ui.status_line.type = "builtin"\n
ui = { theme = "auto" }\n
# >>> nexus grok: added by nexus grok settings --apply\n[ui.status_line]\n
TEXTS
  printf '# status_line = "off"\n' > "$FILE"
  grok_settings --apply > /dev/null || fail "a comment was taken for a status line"
  rm "$FILE" "$FILE".bak-*
  said=$(grok_settings --apply) || fail "a folder without the file: $said"
  assert_contains "$said" "made $FILE" "a folder without the file"
  grok_settings --check || fail "the file that was made has no section"
  rm "$FILE"
  said=$(GROK_HOME=$TMP_ROOT/none grok_settings --apply) && fail "a computer where Grok never ran: exit 0"
  assert_contains "$said" "start Grok once" "a computer where Grok never ran"
  touch "$MAIN/.fm-secondmate-home"
  said=$(grok_settings --apply) && fail "a second mate's home: exit 0"
  assert_contains "$said" "second mate's home" "a second mate's home"
  assert_absent "$FILE" "Grok's settings after a second mate's home"
  rm "$MAIN/.fm-secondmate-home"
  for text in '' 'settings --other' 'settings --apply more' 'row more'; do
    # shellcheck disable=SC2086 # Each word is an argument.
    "$BASH" "$MAIN/nexus/bin/nexus-grok.sh" $text > /dev/null 2>&1 < /dev/null
    status=$?
    assert_equals 2 "$status" "the exit status of: $text"
  done
  pass "a file with a status line of its own, a computer where Grok never ran, a second mate's home and unknown words are refused, with nothing written"
}

home "$MAIN"
mkdir -p "$HOME" "$GROK_HOME"
test_a_home_without_a_card
test_the_whole_row
test_a_new_card_is_the_alert
test_narrow_windows
test_each_missing_field_is_left_out
test_broken_input
test_the_energy_ends_where_grok_compacts
test_every_other_session_gets_a_plain_row
test_the_colors_follow_the_ground
test_the_readers_of_a_window_answer_the_same
test_the_section_is_added_and_taken_out
test_a_section_of_another_home_is_renewed_in_place
test_the_section_is_known_after_grok_saved_its_settings
test_a_file_it_does_not_understand_is_left_alone
