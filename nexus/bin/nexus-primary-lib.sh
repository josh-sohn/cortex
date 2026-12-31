#!/usr/bin/env bash
# nexus-primary-lib.sh - reads what a home's launcher starts: the harness command and the arguments kept for it.
#
# Sourced by the launcher (nexus/bin/nexus), which starts what is read here,
# and by nexus-doctor.sh, which shows it. Never run and never a subcommand.
# It owns the format of two files in a home's config folder:
#
#   nexus-primary       one line holding one command name such as claude, codex
#                       or pi: letters, digits, dot, underscore and dash,
#                       starting with a letter or digit; no path, no arguments.
#                       Absent: claude.
#   nexus-primary-args  one line holding arguments for that command, separated
#                       by spaces or tabs, as in
#                         --model some-provider/some-model --thinking high
#                       Letters, digits, blanks and the characters
#                       . _ - / = : , + @ % [ ] are allowed. Anything else is
#                       refused: a quote or a backslash because the line is
#                       split at its blanks and nowhere else, and $, a backtick,
#                       ;, * and the like because no shell ever reads the line,
#                       so they would not do what they say. A word that is only
#                       -- is refused too: it would turn every option typed on
#                       the command line into plain text. Absent: no arguments.
#
# A present file that is unreadable, empty, longer than one line or outside
# its format is an error, never a silent fall back to the default.
#
# Functions, each taking the home's config folder. Each returns 0 with its
# result set, or 1 with NEXUS_PRIMARY_REASON set to one sentence that names
# the file:
#   nexus_primary_read_harness <config-dir>   sets NEXUS_PRIMARY_HARNESS
#   nexus_primary_read_args <config-dir>      sets the array NEXUS_PRIMARY_ARGS

# shellcheck disable=SC2034 # Every result is read by the scripts that source this file.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "nexus-primary-lib.sh: sourced by the launcher and nexus-doctor.sh, not run" >&2
  exit 2
fi

NEXUS_PRIMARY_HARNESS=
NEXUS_PRIMARY_ARGS=()
NEXUS_PRIMARY_REASON=

# The text of a one-line settings file, in NEXUS_PRIMARY_LINE. Trailing
# newlines are dropped, so one line leaves no newline at all.
_nexus_primary_line() {  # <file> <what removing it does>
  NEXUS_PRIMARY_LINE=
  if [ ! -f "$1" ] || [ ! -r "$1" ]; then
    NEXUS_PRIMARY_REASON="$1 is not a readable regular file; fix it or remove it to $2"
    return 1
  fi
  NEXUS_PRIMARY_LINE=$(cat -- "$1") || {
    NEXUS_PRIMARY_REASON="cannot read $1"
    return 1
  }
}

nexus_primary_read_harness() {  # <config-dir>
  local file=$1/nexus-primary
  NEXUS_PRIMARY_HARNESS=claude
  [ -e "$file" ] || [ -L "$file" ] || return 0
  _nexus_primary_line "$file" "start claude" || return 1
  case "$NEXUS_PRIMARY_LINE" in
    '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*)
      NEXUS_PRIMARY_REASON="$file must hold exactly one line with one command name, such as claude"
      return 1
      ;;
  esac
  NEXUS_PRIMARY_HARNESS=$NEXUS_PRIMARY_LINE
}

nexus_primary_read_args() {  # <config-dir>
  local file=$1/nexus-primary-args word
  # The ranges below mean ASCII letters in every locale.
  local LC_ALL=C
  NEXUS_PRIMARY_ARGS=()
  [ -e "$file" ] || [ -L "$file" ] || return 0
  _nexus_primary_line "$file" "pass no arguments" || return 1
  NEXUS_PRIMARY_REASON="$file must hold exactly one line of arguments separated by blanks, made of letters, digits and . _ - / = : , + @ % [ ] only, with no word that is only --; it is never read by a shell, so quotes, backslashes and variables have no meaning in it"
  case "$NEXUS_PRIMARY_LINE" in
    *[!][A-Za-z0-9[:blank:]._/=:,+@%-]*) return 1 ;;
    *[![:blank:]]*) ;;
    *) return 1 ;;
  esac
  IFS=$' \t' read -r -a NEXUS_PRIMARY_ARGS <<<"$NEXUS_PRIMARY_LINE"
  for word in "${NEXUS_PRIMARY_ARGS[@]}"; do
    [ "$word" != -- ] || return 1
  done
  NEXUS_PRIMARY_REASON=
}
