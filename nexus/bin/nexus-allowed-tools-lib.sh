#!/usr/bin/env bash
# nexus-allowed-tools-lib.sh - reads the list of which project's work may go to a tool or model provider other than Claude Code.
#
# Sourced by nexus-spawn-hook.sh, which refuses a launch the list does not
# allow, and by nexus-doctor.sh, which checks that the list can be read and
# reaches every home. Never run and never a subcommand. It owns the format of
# config/nexus-allowed-tools and says which list a home follows.
#
# The list holds one line per project. Blank lines and lines starting with #
# are ignored.
#
#   <project> <tool>[/<provider>] [<tool>[/<provider>]...]
#
#   <project>   the name of the project's folder
#   <tool>      a harness as the launch names it, such as pi or grok
#   <provider>  the model provider: what stands before the first slash of the
#               launch's --model, as in some-provider/some-model
#
# A tool with a provider is allowed with that provider only, and a launch that
# names no provider does not match it. A tool without one is allowed with any
# model. Tools and providers are letters, digits, dot, underscore and dash.
# Claude Code is allowed for every project: `claude` may be listed, alone on a
# line to say that a project stays there, and takes no provider. A project the
# list does not name stays on Claude Code. A line that names no tool, a word
# outside this format and a project named twice make the whole list unusable.
#
# The list a home follows is its own config/nexus-allowed-tools. A second
# mate's home without one follows its primary's, found through the local
# parent record that home was seeded with. A home with neither has no rule.
#
# Functions:
#   nexus_allowed_tools_find <home> [<config-dir>]
#       sets NEXUS_ALLOWED_TOOLS_FILE to that list, or to nothing;
#       <config-dir> replaces <home>/config
#   nexus_allowed_tools_read <file> [<project>]
#       checks the whole list, sets NEXUS_ALLOWED_TOOLS_COUNT to its number of
#       projects and NEXUS_ALLOWED_TOOLS_ENTRIES to the words listed for the
#       project, separated by blanks, or to nothing. Returns 1 with
#       NEXUS_ALLOWED_TOOLS_REASON set to one sentence when it is unusable.

# shellcheck disable=SC2034 # Every result is read by the scripts that source this file.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "nexus-allowed-tools-lib.sh: sourced by nexus-spawn-hook.sh and nexus-doctor.sh, not run" >&2
  exit 2
fi

# shellcheck source=bin/fm-secondmate-parent-lib.sh
. "$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)/bin/fm-secondmate-parent-lib.sh"

nexus_allowed_tools_find() {  # <home> [<config-dir>]
  local file=${2:-$1/config}/nexus-allowed-tools
  NEXUS_ALLOWED_TOOLS_FILE=
  if [ ! -e "$file" ] && [ ! -L "$file" ]; then
    fm_secondmate_parent_record_parse "$1/.fm-secondmate-parent" || return 0
    [ "$FM_SECONDMATE_PARENT_ROUTE" = local ] || return 0
    file=$FM_SECONDMATE_PARENT_HOME/config/nexus-allowed-tools
    [ -e "$file" ] || [ -L "$file" ] || return 0
  fi
  NEXUS_ALLOWED_TOOLS_FILE=$file
}

nexus_allowed_tools_read() {  # <file> [<project>]
  local file=$1 wanted=${2:-} line project entries entry number=0 seen=$'\n'
  # The ranges below mean ASCII letters in every locale.
  local LC_ALL=C
  NEXUS_ALLOWED_TOOLS_COUNT=0
  NEXUS_ALLOWED_TOOLS_ENTRIES=
  NEXUS_ALLOWED_TOOLS_REASON=
  if [ ! -f "$file" ] || [ ! -r "$file" ]; then
    NEXUS_ALLOWED_TOOLS_REASON="$file is not a readable regular file"
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    number=$((number + 1))
    IFS=$' \t' read -r project entries <<<"$line"
    case $project in '' | '#'*) continue ;; esac
    if [ -z "$entries" ]; then
      NEXUS_ALLOWED_TOOLS_REASON="$file line $number names no tool for project $project"
      return 1
    fi
    case $seen in
      *$'\n'"$project"$'\n'*)
        NEXUS_ALLOWED_TOOLS_REASON="$file line $number names project $project a second time"
        return 1
        ;;
    esac
    seen=$seen$project$'\n'
    # Checked before the split below, so no word of it can match a file name.
    case $entries in
      *[!A-Za-z0-9[:blank:]._/-]*) entry='' ;;
      *)
        for entry in $entries; do
          case $entry in
            claude/* | /* | */ | */*/*) entry=''; break ;;
          esac
        done
        ;;
    esac
    if [ -z "$entry" ]; then
      NEXUS_ALLOWED_TOOLS_REASON="$file line $number must hold a project followed by tools written as <tool> or <tool>/<provider>, and claude without a provider"
      return 1
    fi
    NEXUS_ALLOWED_TOOLS_COUNT=$((NEXUS_ALLOWED_TOOLS_COUNT + 1))
    [ -z "$wanted" ] || [ "$project" != "$wanted" ] || NEXUS_ALLOWED_TOOLS_ENTRIES=$entries
  done < "$file"
}
