# shellcheck shell=bash
# nexus-board-lib.sh - types one line of the Nexus board into the primary's own chat, and nowhere else.
#
# Sourced by nexus/bin/nexus_board.py's call, and by nothing else: only a key
# press in the board's window makes such a line, so there is no command for it.
#
#   nexus_board_deliver <home> <session> <line>
#       submits the line to the pane of that herdr session in which the holder
#       of <home>/state/.lock runs, and prints one word:
#         sent     it was submitted
#         typing   the prompt holds text the owner has not sent; nothing was typed
#         asking   the chat shows something other than an empty prompt, such as
#                  a question of its own; nothing was typed
#         gone     no pane of the session runs the primary; nothing was typed
#         refused  the line did not get into the prompt, which is empty again
#         unsure   it was typed, and nothing shows whether it was submitted
#
# Which process holds the home is bin/fm-session-lock-lib.sh's to say. Which
# pane it runs in, what the prompt holds and how a line is submitted are
# bin/backends/herdr.sh's, the same code that steers every worker.

_NEXUS_BOARD_LIB_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
_NEXUS_BOARD_ROOT=$(CDPATH='' cd -P -- "$_NEXUS_BOARD_LIB_DIR/../.." && pwd -P)

# nexus_board_pane <home> <session>: the pane the home's primary runs in.
nexus_board_pane() {
  local home=$1 session=$2 pid pane
  IFS= read -r pid < "$home/state/.lock" 2>/dev/null || [ -n "${pid:-}" ] || return 1
  fm_harness_pid_alive "$pid" || return 1
  while IFS= read -r pane; do
    if fm_backend_herdr_pane_owns_session "$session" "$pane" "$pid"; then
      printf '%s\n' "$pane"
      return 0
    fi
  done < <(fm_backend_herdr_cli "$session" agent list 2>/dev/null \
    | jq -r --arg home "$home" '.result.agents | sort_by(.cwd != $home and .foreground_cwd != $home) | .[].pane_id')
  return 1
}

nexus_board_deliver() {
  local home=$1 session=$2 line=$3 pane verdict
  # shellcheck source=bin/fm-backend.sh
  . "$_NEXUS_BOARD_ROOT/bin/fm-backend.sh"
  fm_backend_source herdr || return 1
  pane=$(nexus_board_pane "$home" "$session") || { echo gone; return 0; }
  case $(fm_backend_composer_state herdr "$session:$pane") in
    empty) ;;
    pending | pending-unproven) echo typing; return 0 ;;
    *) echo asking; return 0 ;;
  esac
  verdict=$(fm_backend_send_text_submit herdr "$session:$pane" "$line" 3 0.4 0.3 2>/dev/null) || { echo asking; return 0; }
  case $verdict in
    empty) echo sent ;;
    send-failed) echo refused ;;
    *) echo unsure ;;
  esac
}
