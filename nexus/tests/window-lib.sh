# shellcheck shell=bash
# nexus/tests/window-lib.sh - reads a stored window the way the tools that type into the primary's window do.
#
# Usage: . tests/lib.sh first, then . nexus/tests/window-lib.sh
#        answers <capture> <harness> <identity>
#          prints what each reader of bin/fm-composer-lib.sh says of it, on one
#          line: the composer as tmux and as herdr read it, a running turn as
#          the harness's own and with no harness named, a dialog, and the text
#          the composer holds. The identity is what herdr's probe of the pane
#          answers, "<harness><tab><state>", and tmux's is given apart with
#          WINDOW_TMUX_IDENTITY.

# shellcheck source=bin/fm-composer-lib.sh
. "$ROOT/bin/fm-composer-lib.sh"

WINDOW_TMUX_CAPS=$'styled=1\ncursor=1\nidentity=1\nrows=0'
WINDOW_HERDR_CAPS=$'styled=1\ncursor=0\nidentity=1\ncortex=ask'

# window_composer <caps> <screen> <cursor row> <identity>: the verdict an adapter
# ends with, which asks again with the pane's identity when the first answer
# needs it.
window_composer() {
  local verdict
  verdict=$(fm_composer_classify_screen "$1" "$2" "$3")
  [ "$verdict" != need-identity ] || verdict=$(fm_composer_classify_screen "$1" "$2" "$3" "$4")
  printf '%s' "$verdict"
}

# window_cursor_row <plain capture>: the last row of the prompt, above its lower rule.
window_cursor_row() { awk '/^(─)+[[:space:]]*$/ { rule = NR } END { print rule - 2 }' <<< "$1"; }

answers() {  # <capture> <harness> <identity>
  local screen plain tail held='' own=idle any=idle
  screen=$(cat "$1")
  plain=$(printf '%s\n' "$screen" | fm_composer_strip_ansi)
  tail=$(printf '%s\n' "$plain" | grep -v '^[[:space:]]*$' | tail -12)
  ! printf '%s' "$tail" | fm_busy_lines_match "$2" || own=busy
  ! printf '%s' "$tail" | fm_busy_lines_match '' || any=busy
  fm_composer_extract_selected_content styled=0 "$plain" held || held='(no composer)'
  printf 'tmux=%s herdr=%s %s=%s any=%s dialog=%s held=%s' \
    "$(window_composer "$WINDOW_TMUX_CAPS" "$screen" "$(window_cursor_row "$plain")" "${WINDOW_TMUX_IDENTITY:-$3}")" \
    "$(window_composer "$WINDOW_HERDR_CAPS" "$screen" '' "$3")" \
    "$2" "$own" "$any" "$(fm_composer_blocking_dialog "$screen")" "$held"
}
