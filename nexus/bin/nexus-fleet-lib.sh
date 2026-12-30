#!/usr/bin/env bash
# nexus-fleet-lib.sh - the one reading of the machine list that `nexus fleet status` reads, the private layer's machines file.
#
# Sourced by nexus-fleet.sh and nexus-status.sh, never run on its own, so
# the command that reads the machines and the report that counts them give the
# same answer for the same file. This header owns the file's format.
#
# The file is <private folder>/machines, where the private folder is the one
# the home's config/nexus-private names; nexus-private-lib.sh owns that
# pointer and nexus/docs/private-layer.md the folder. One machine per line,
# three fields separated by blanks:
#
#   <name> <reach> <home>
#
#   <name>   how the machine is shown: 1 to 32 letters, digits, `.`, `_` and
#            `-`, starting with a letter or a digit. No two lines share one.
#   <reach>  `local` for the machine the command runs on, or `ssh:<alias>`,
#            where <alias> is a Host of the user's own SSH configuration: 1 to
#            64 letters, digits, `.`, `_` and `-`, starting with a letter or
#            a digit. The user name, port, key and every other connection
#            detail belong in that configuration, never here.
#   <home>   the absolute path of the home on that machine: letters, digits,
#            `.`, `_`, `-` and `/`, with no empty, `.` or `..` component and no
#            trailing `/`, at most 1024 characters. nexus-fleet-gate.sh holds
#            the home it is given to the same rule.
#
# Blank lines and text after `#` are ignored. Every value is a plain word on
# purpose: it is passed to ssh as an argument, and nothing in it may be read
# as an option, a second command or a shell expansion.
#
# Functions, bash 3.2 compatible and safe under `set -eu` when called as a
# condition:
#   nexus_fleet_plain_home <path>
#       0 when <path> meets the rule for <home>.
#   nexus_fleet_list <home>
#       0: the list holds at least one machine. NEXUS_FLEET_FILE is the file,
#          NEXUS_FLEET_COUNT the number of machines, and for each index from
#          0, NEXUS_FLEET_NAME[i] is its name, NEXUS_FLEET_ALIAS[i] its SSH
#          alias, empty for `local`, and NEXUS_FLEET_HOME[i] its home;
#       3: nothing is listed: the home has no private layer, the folder has no
#          machines file, or the file names no machine;
#       1: the list cannot be used: the pointer is unusable, or the file is
#          not a readable regular file, or a line is malformed.
#       NEXUS_FLEET_REASON says which, in one line, and for a malformed line
#       names the file, the line number and the field. Of the line's content it
#       repeats at most the machine's name, and only once that name passed its
#       own check.
#
# Regression tests: nexus/tests/fleet.test.sh.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h | --help)
      sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p;}' "$0"
      exit 0
      ;;
  esac
  echo "nexus-fleet-lib.sh: sourced by the Nexus scripts that read the machine list, not run" >&2
  exit 2
fi

# shellcheck source=nexus/bin/nexus-private-lib.sh
. "$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/nexus-private-lib.sh"

NEXUS_FLEET_FILE=
NEXUS_FLEET_COUNT=0
NEXUS_FLEET_REASON=
NEXUS_FLEET_NAME=()
NEXUS_FLEET_ALIAS=()
NEXUS_FLEET_HOME=()

nexus_fleet_plain_home() {  # <path>
  # In the C locale, so a range such as A-Z means those letters whatever the
  # caller's language is, as it does in the gate.
  local LC_ALL=C
  case $1 in
    /*) ;;
    *) return 1 ;;
  esac
  case $1 in
    *[!A-Za-z0-9._/-]* | *//* | */) return 1 ;;
  esac
  case $1/ in
    */./* | */../*) return 1 ;;
  esac
  [ "${#1}" -le 1024 ]
}

# nexus_fleet_plain_word <word> <longest>: letters, digits, `.`, `_` and `-`,
# starting with a letter or a digit.
nexus_fleet_plain_word() {
  local LC_ALL=C
  case $1 in
    '' | [!A-Za-z0-9]* | *[!A-Za-z0-9._-]*) return 1 ;;
  esac
  [ "${#1}" -le "$2" ]
}

# shellcheck disable=SC2034 # The arrays and the count are the caller's result.
nexus_fleet_list() {  # <home>
  local home=$1 status=0 private file line n=0 name reach path alias seen=' '
  NEXUS_FLEET_FILE=
  NEXUS_FLEET_COUNT=0
  NEXUS_FLEET_REASON=
  NEXUS_FLEET_NAME=()
  NEXUS_FLEET_ALIAS=()
  NEXUS_FLEET_HOME=()

  nexus_private_resolve "$home/config/nexus-private" || status=$?
  case $status in
    0) private=$NEXUS_PRIVATE_LIB_PATH ;;
    3)
      NEXUS_FLEET_REASON="this home has no private layer"
      return 3
      ;;
    *)
      NEXUS_FLEET_REASON=$NEXUS_PRIVATE_LIB_REASON
      return 1
      ;;
  esac
  file=$private/machines
  NEXUS_FLEET_FILE=$file
  if [ ! -e "$file" ] && [ ! -L "$file" ]; then
    NEXUS_FLEET_REASON="$file does not exist"
    return 3
  fi
  if [ -L "$file" ] || [ ! -f "$file" ]; then
    NEXUS_FLEET_REASON="$file is not a regular file"
    return 1
  fi
  if [ ! -r "$file" ]; then
    NEXUS_FLEET_REASON="$file is not readable"
    return 1
  fi

  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%%#*}
    case $line in
      *[![:space:]]*) ;;
      *) continue ;;
    esac
    set -f
    # shellcheck disable=SC2086 # Split the line into its fields on purpose.
    set -- $line
    set +f
    if [ "$#" -ne 3 ]; then
      NEXUS_FLEET_REASON="$file line $n: holds $# fields, where a machine takes three: a name, how it is reached, and its home"
      return 1
    fi
    name=$1 reach=$2 path=$3
    if ! nexus_fleet_plain_word "$name" 32; then
      NEXUS_FLEET_REASON="$file line $n: the name is not 1 to 32 letters, digits, '.', '_' and '-' starting with a letter or a digit"
      return 1
    fi
    case $seen in
      *" $name "*)
        NEXUS_FLEET_REASON="$file line $n: the name $name is used by an earlier line"
        return 1
        ;;
    esac
    case $reach in
      local) alias= ;;
      ssh:*)
        alias=${reach#ssh:}
        if ! nexus_fleet_plain_word "$alias" 64; then
          NEXUS_FLEET_REASON="$file line $n: the SSH alias of $name is not 1 to 64 letters, digits, '.', '_' and '-' starting with a letter or a digit"
          return 1
        fi
        ;;
      *)
        NEXUS_FLEET_REASON="$file line $n: $name is reached by neither 'local' nor 'ssh:<alias>'"
        return 1
        ;;
    esac
    if ! nexus_fleet_plain_home "$path"; then
      NEXUS_FLEET_REASON="$file line $n: the home of $name is not an absolute path of letters, digits, '.', '_', '-' and '/' without an empty, '.' or '..' component"
      return 1
    fi
    seen="$seen$name "
    NEXUS_FLEET_NAME[NEXUS_FLEET_COUNT]=$name
    NEXUS_FLEET_ALIAS[NEXUS_FLEET_COUNT]=$alias
    NEXUS_FLEET_HOME[NEXUS_FLEET_COUNT]=$path
    NEXUS_FLEET_COUNT=$((NEXUS_FLEET_COUNT + 1))
  done < "$file"

  if [ "$NEXUS_FLEET_COUNT" -eq 0 ]; then
    NEXUS_FLEET_REASON="$file names no machine"
    return 3
  fi
}
