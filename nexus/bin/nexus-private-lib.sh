#!/usr/bin/env bash
# nexus-private-lib.sh - the one reading of a home's private layer pointer, config/nexus-private, and of the home's id.
#
# Sourced by nexus-private.sh, nexus-publish-check.sh, nexus-quality.sh and
# nexus-spawn-hook.sh, never run on its own. Each of them finds the pointer
# file in its own place; this file alone decides what the pointer must hold,
# which folder it may name and what a home's id is, so all of them give the
# same answer, with the same reason, for the same home.
# nexus/docs/private-layer.md owns the folder's layout and purpose.
#
# The pointer file:
#   - absent (neither a file nor a link): the home has no private layer;
#   - otherwise it must be a regular file, not a symbolic link, and readable;
#   - its first line is the private folder's absolute path, without a trailing
#     carriage return; only blank lines may follow it;
#   - an empty or blank first line, a second line with text, or a path that
#     does not start with / makes the pointer unusable.
# The folder it names:
#   - must be an existing directory;
#   - must not lie inside a git working copy or a repository's git folder,
#     because a file there can be committed to that repository, unless the
#     folder is the top of its own working copy: the private folder may keep
#     its own history.
# The home id, by which the private layer's files tell homes apart:
#   - a home with no .fm-secondmate-home marker (neither a file nor a link)
#     is `main`;
#   - otherwise the marker must be a regular file, not a symbolic link, and
#     readable, and the id is its first line with every blank removed: letters,
#     digits, `.`, `_` and `-`, starting with a letter or a digit;
#   - any other marker cannot be trusted, and the home then has no id.
#
# Functions, bash 3.2 compatible and safe under `set -eu` when called as a
# condition. Each sets NEXUS_PRIVATE_LIB_REASON, a one-line reason that names
# the file or folder at fault, and the result variable named with it:
#   nexus_private_read <pointer-file>
#       0: the pointer is well formed and NEXUS_PRIVATE_LIB_PATH holds the
#          path it records, which may no longer exist; 3: there is no pointer;
#       1: the pointer is unusable.
#   nexus_private_folder_check <path>
#       0: <path> may be the private folder, and NEXUS_PRIVATE_LIB_PATH is
#          <path>; 1: it may not.
#   nexus_private_resolve <pointer-file>
#       nexus_private_read, then nexus_private_folder_check on the path it
#       read: 0, 3 or 1 as above.
#   nexus_private_home_id <home>
#       0: NEXUS_PRIVATE_LIB_HOME_ID holds the home's id; 1: the marker
#          cannot be trusted and NEXUS_PRIVATE_LIB_HOME_ID is empty.
#
# Regression tests: nexus/tests/private-pointer.test.sh.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h | --help)
      sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p;}' "$0"
      exit 0
      ;;
  esac
  echo "nexus-private-lib.sh: sourced by the Nexus scripts that read config/nexus-private or a home's id, not run" >&2
  exit 2
fi

NEXUS_PRIVATE_LIB_PATH=
# shellcheck disable=SC2034 # A result for the script that sources this file.
NEXUS_PRIVATE_LIB_HOME_ID=
NEXUS_PRIVATE_LIB_REASON=

nexus_private_read() {  # <pointer-file>
  local file=$1 line='' rest=''
  NEXUS_PRIVATE_LIB_PATH=
  NEXUS_PRIVATE_LIB_REASON=
  if [ ! -e "$file" ] && [ ! -L "$file" ]; then
    return 3
  fi
  if [ -L "$file" ] || [ ! -f "$file" ]; then
    NEXUS_PRIVATE_LIB_REASON="$file is not a regular file"
    return 1
  fi
  if [ ! -r "$file" ]; then
    NEXUS_PRIVATE_LIB_REASON="$file is not readable"
    return 1
  fi
  IFS= read -r line < "$file" || [ -n "$line" ] || line=
  line=${line%$'\r'}
  rest=$(sed -n '2,$p' "$file" | tr -d '[:space:]') || rest=unreadable
  if [ -n "$rest" ]; then
    NEXUS_PRIVATE_LIB_REASON="$file must hold one line, the private folder's absolute path"
    return 1
  fi
  case $line in
    *[![:space:]]*) ;;
    *)
      NEXUS_PRIVATE_LIB_REASON="$file is empty; it must hold the private folder's absolute path"
      return 1
      ;;
  esac
  case $line in
    /*) ;;
    *)
      NEXUS_PRIVATE_LIB_REASON="$file does not hold an absolute path"
      return 1
      ;;
  esac
  NEXUS_PRIVATE_LIB_PATH=$line
}

# nexus_private_repository <dir>: print the working copy or git folder that
# holds <dir>, unless <dir> is the top of its own working copy; fail when there
# is none. Inherited GIT_* variables would answer for another repository, as
# inside a git hook, so they are cleared.
nexus_private_repository() {  # <dir>
  (
    unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
      GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_PREFIX
    self=$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P) || exit 1
    cd -- "$self" || exit 1
    if [ "$(git rev-parse --is-inside-git-dir 2>/dev/null)" = true ]; then
      git rev-parse --absolute-git-dir 2>/dev/null || printf '%s\n' "$self"
      exit 0
    fi
    [ "$(git rev-parse --is-inside-work-tree 2>/dev/null)" = true ] || exit 1
    top=$(git rev-parse --show-toplevel 2>/dev/null) || exit 1
    top=$(CDPATH='' cd -P -- "$top" 2>/dev/null && pwd -P) || exit 1
    [ "$top" != "$self" ] || exit 1
    printf '%s\n' "$top"
  )
}

nexus_private_folder_check() {  # <path>
  local path=$1 holder=''
  NEXUS_PRIVATE_LIB_PATH=
  NEXUS_PRIVATE_LIB_REASON=
  case $path in
    /*) ;;
    *)
      NEXUS_PRIVATE_LIB_REASON="$path is not an absolute path"
      return 1
      ;;
  esac
  if [ ! -d "$path" ]; then
    NEXUS_PRIVATE_LIB_REASON="$path is not a directory"
    return 1
  fi
  if holder=$(nexus_private_repository "$path"); then
    NEXUS_PRIVATE_LIB_REASON="$path is inside the git repository $holder; the private folder must be outside every working copy"
    return 1
  fi
  NEXUS_PRIVATE_LIB_PATH=$path
}

nexus_private_resolve() {  # <pointer-file>
  local file=$1 status=0 path
  nexus_private_read "$file" || status=$?
  [ "$status" -eq 0 ] || return "$status"
  path=$NEXUS_PRIVATE_LIB_PATH
  if ! nexus_private_folder_check "$path"; then
    NEXUS_PRIVATE_LIB_REASON="$file names $path, which ${NEXUS_PRIVATE_LIB_REASON#"$path "}"
    return 1
  fi
}

# shellcheck disable=SC2034 # NEXUS_PRIVATE_LIB_HOME_ID is the caller's result.
nexus_private_home_id() {  # <home>
  local marker=$1/.fm-secondmate-home id=''
  NEXUS_PRIVATE_LIB_HOME_ID=
  NEXUS_PRIVATE_LIB_REASON=
  if [ -L "$marker" ]; then
    NEXUS_PRIVATE_LIB_REASON="$marker is a symbolic link"
    return 1
  fi
  if [ ! -e "$marker" ]; then
    NEXUS_PRIVATE_LIB_HOME_ID=main
    return 0
  fi
  if [ ! -f "$marker" ]; then
    NEXUS_PRIVATE_LIB_REASON="$marker is not a regular file"
    return 1
  fi
  if [ ! -r "$marker" ]; then
    NEXUS_PRIVATE_LIB_REASON="$marker is not readable"
    return 1
  fi
  IFS= read -r id < "$marker" || [ -n "$id" ] || id=
  id=$(printf '%s' "$id" | tr -d '[:space:]')
  case $id in
    '' | [!A-Za-z0-9]* | *[!A-Za-z0-9._-]*)
      NEXUS_PRIVATE_LIB_REASON="$marker does not hold a valid second mate id"
      return 1
      ;;
  esac
  NEXUS_PRIVATE_LIB_HOME_ID=$id
}
