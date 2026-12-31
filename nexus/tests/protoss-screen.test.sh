#!/usr/bin/env bash
# nexus/tests/protoss-screen.test.sh - the Protoss screen, the Claude Code mod in .agents/skills/nexus-protoss.
#
# Run from the repository root: bash nexus/tests/protoss-screen.test.sh
# Offline. Prints one line per case and stops at the first that fails.
#
# The primary's window is also read by the tools that type into it. So the main
# case runs their real readers, bin/fm-composer-lib.sh, over the same screens
# of Claude Code 2.1.358 taken with the screen on and with it off, and holds
# each reader to one answer for both. A capture is a whole tmux window of 34
# rows, styling kept; `narrow` is 56 columns, `tiny` 34, `idle` 170, the others 120.
# `cards` means two open cards, `crowded` twelve, `start` the picture a chat
# starts with, and `alert` a card that has just opened, `alert-inline` in the
# layout that is not fullscreen. `working-typed` has a
# draft of five rows behind a running turn, where the working word is the only
# sign of the turn left and the cards stay away. The model's answers and the usage limits came from a
# local stand-in.
#
# The mod's own suite and its strict validation need Claude Code itself and are
# skipped where it is not installed. They submit no turn.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"
# shellcheck source=bin/fm-composer-lib.sh
. "$ROOT/bin/fm-composer-lib.sh"

MOD=$ROOT/.agents/skills/nexus-protoss
SCREENS=$ROOT/nexus/tests/fixtures/protoss-screen
TMP_ROOT=$(fm_test_tmproot nexus-protoss-screen)
TMUX_CAPS=$'styled=1\ncursor=1\nidentity=1\nrows=0'
HERDR_CAPS=$'styled=1\ncursor=0\nidentity=1\ncortex=ask'

# composer <caps> <screen> <cursor row> <identity>: the verdict an adapter ends
# with, which asks again with the pane's identity when the first answer needs it.
composer() {
  local verdict
  verdict=$(fm_composer_classify_screen "$1" "$2" "$3")
  [ "$verdict" != need-identity ] || verdict=$(fm_composer_classify_screen "$1" "$2" "$3" "$4")
  printf '%s' "$verdict"
}

# cursor_row <plain capture>: the last row of the prompt, above its lower rule.
cursor_row() { awk '/^(─)+[[:space:]]*$/ { rule = NR } END { print rule - 2 }' <<< "$1"; }

# answers <capture>: what each reader says about it, on one line: the composer
# as tmux and as herdr read it, a running turn as Claude Code's and with no
# harness named, a dialog, and the text the composer holds.
answers() {
  local screen plain tail held='' claude=idle any=idle
  screen=$(cat "$1")
  plain=$(printf '%s\n' "$screen" | fm_composer_strip_ansi)
  tail=$(printf '%s\n' "$plain" | grep -v '^[[:space:]]*$' | tail -12)
  ! printf '%s' "$tail" | fm_busy_lines_match claude || claude=busy
  ! printf '%s' "$tail" | fm_busy_lines_match '' || any=busy
  fm_composer_extract_selected_content styled=0 "$plain" held || held='(no composer)'
  printf 'tmux=%s herdr=%s claude=%s any=%s dialog=%s held=%s' \
    "$(composer "$TMUX_CAPS" "$screen" "$(cursor_row "$plain")" probe-absent)" \
    "$(composer "$HERDR_CAPS" "$screen" '' $'claude\tidle')" \
    "$claude" "$any" "$(fm_composer_blocking_dialog "$screen")" "$held"
}

# A pair of captures proves nothing about a drawing that is not in it.
test_the_captures_show_every_drawing() {
  local name words
  while IFS='|' read -r name words; do
    fm_composer_strip_ansi < "$SCREENS/with/$name.ansi" > "$TMP_ROOT/plain"
    assert_grep "$words" "$TMP_ROOT/plain" "$name: the capture lacks its drawing"
  done <<'EOF'
start|▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀
start|En taro Adun, Hierarch.
idle|◈ NEXUS  Opus 5.6 medium  
idle|weekly limit 62% left, resets Sat
idle|   ◉ OBSERVATORY  ctrl+b a ◉   energy
idle|   The Khala is at peace
idle-cards|⡇⣇⠘ ⢾⡷⠐⡄⢹⢸   needs you 2
idle-cards|⠱⡘⠦⣄⣀⣠⠞ ⢈⠎   3 PRs to review · Drive sync tonight
alert|needs you  Send it as a PDF?
alert-inline|needs you  Send it as a PDF?
working-crowded|· +4 more
ended-cards-tiny|needs you 2
EOF
  pass "the captures show the picture, the effort, the limits, the board, the psi orb with and without a card, the alert, the crowded list and the one row"
}

test_the_readers_answer_the_same() {
  local name want count=0
  while IFS='|' read -r name want; do
    assert_contains "$(fm_composer_strip_ansi < "$SCREENS/with/$name.ansi")" '◈ NEXUS' "$name: the capture with the screen on does not show it"
    assert_no_grep 'NEXUS' "$SCREENS/without/$name.ansi" "$name: the capture with the screen off shows it"
    assert_equals "$want" "$(answers "$SCREENS/without/$name.ansi")" "$name, with the screen off"
    assert_equals "$want" "$(answers "$SCREENS/with/$name.ansi")" "$name, with the screen on"
    count=$((count + 1))
  done <<'EOF'
start|tmux=empty herdr=empty claude=idle any=idle dialog= held=
idle|tmux=empty herdr=empty claude=idle any=idle dialog= held=
idle-cards|tmux=empty herdr=empty claude=idle any=idle dialog= held=
alert|tmux=empty herdr=empty claude=idle any=idle dialog= held=
alert-inline|tmux=empty herdr=empty claude=idle any=idle dialog= held=
working|tmux=empty herdr=empty claude=busy any=busy dialog= held=
working-cards|tmux=empty herdr=empty claude=busy any=busy dialog= held=
working-cards-narrow|tmux=empty herdr=empty claude=busy any=busy dialog= held=
working-crowded|tmux=empty herdr=empty claude=busy any=busy dialog= held=
working-typed|tmux=pending herdr=pending claude=busy any=idle dialog= held=line 1 line 2 line 3 line 4 line 5
typed-cards|tmux=pending herdr=pending claude=idle any=idle dialog= held=half a sentence
typed-wrapped-narrow|tmux=pending herdr=pending claude=idle any=idle dialog= held=half a sentence that goes on for longer than the window is wide, so it wraps
ended-cards-tiny|tmux=empty herdr=empty claude=idle any=idle dialog= held=
EOF
  assert_equals 13 "$count" "the screens compared"
  pass "each reader of the primary's window gives one answer for a screen, with the Protoss screen on and off, over $count screens"
}

# A folder with a SKILL.md would be offered as a skill, and one without the
# manifest would not be loaded.
test_the_mod_is_in_the_load_path() {
  assert_equals nexus-protoss "$(jq -r .name "$ROOT/.claude/skills/nexus-protoss/.claude-plugin/plugin.json")" "the mod's name, in the folder Claude Code loads from"
  assert_equals ./register.ts "$(jq -r '.modules | join(" ")' "$MOD/hooks/hooks.json")" "the modules it loads"
  assert_absent "$MOD/SKILL.md" "the mod would load as a skill"
  pass "Claude Code finds the mod in the project's load path, and no harness takes it for a skill"
}

test_the_mod_passes_claude_code() {
  local report
  if ! command -v claude >/dev/null 2>&1; then
    printf 'ok - the mod under Claude Code itself # SKIP claude is not installed\n'
    return 0
  fi
  report=$(claude plugin validate --strict "$MOD" 2>&1) || fail "strict validation refused the mod: $report"
  report=$(cd "$TMP_ROOT" && claude plugin test "$MOD" 2>&1) || fail "the mod's own tests failed: $report"
  printf '%s\n' "$report" | grep -Eq '^ *[1-9][0-9]* pass$' || fail "no test of the mod ran: $report"
  pass "$(claude --version) validates the mod strictly and its own tests pass"
}

test_the_captures_show_every_drawing
test_the_readers_answer_the_same
test_the_mod_is_in_the_load_path
test_the_mod_passes_claude_code
