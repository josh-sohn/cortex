#!/usr/bin/env bash
# cortex-private-lib.sh - the one reading of a home's private layer pointer, config/cortex-private.
#
# Sourced by cortex-private.sh, cortex-publish-check.sh and cortex-quality.sh,
# never run on its own. Each of them finds the pointer file in its own place;
# this file alone decides what the pointer must hold and which folder it may
# name, so all three give the same answer, with the same reason, for the same
# pointer. cortex/docs/private-layer.md owns the folder's layout and purpose.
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
#
# Functions, bash 3.2 compatible and safe under `set -eu` when called as a
# condition. Each sets CORTEX_PRIVATE_LIB_PATH and CORTEX_PRIVATE_LIB_REASON,
# a one-line reason that names the file or folder at fault:
#   cortex_private_read <pointer-file>
#       0: the pointer is well formed and CORTEX_PRIVATE_LIB_PATH holds the
#          path it records, which may no longer exist; 3: there is no pointer;
#       1: the pointer is unusable.
#   cortex_private_folder_check <path>
#       0: <path> may be the private folder, and CORTEX_PRIVATE_LIB_PATH is
#          <path>; 1: it may not.
#   cortex_private_resolve <pointer-file>
#       cortex_private_read, then cortex_private_folder_check on the path it
#       read: 0, 3 or 1 as above.
#
# Regression tests: cortex/tests/private-pointer.test.sh.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h | --help)
      sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p;}' "$0"
      exit 0
      ;;
  esac
  echo "cortex-private-lib.sh: sourced by the Cortex scripts that read config/cortex-private, not run" >&2
  exit 2
fi

CORTEX_PRIVATE_LIB_PATH=
CORTEX_PRIVATE_LIB_REASON=

cortex_private_read() {  # <pointer-file>
  local file=$1 line='' rest=''
  CORTEX_PRIVATE_LIB_PATH=
  CORTEX_PRIVATE_LIB_REASON=
  if [ ! -e "$file" ] && [ ! -L "$file" ]; then
    return 3
  fi
  if [ -L "$file" ] || [ ! -f "$file" ]; then
    CORTEX_PRIVATE_LIB_REASON="$file is not a regular file"
    return 1
  fi
  if [ ! -r "$file" ]; then
    CORTEX_PRIVATE_LIB_REASON="$file is not readable"
    return 1
  fi
  IFS= read -r line < "$file" || [ -n "$line" ] || line=
  line=${line%$'\r'}
  rest=$(sed -n '2,$p' "$file" | tr -d '[:space:]') || rest=unreadable
  if [ -n "$rest" ]; then
    CORTEX_PRIVATE_LIB_REASON="$file must hold one line, the private folder's absolute path"
    return 1
  fi
  case $line in
    *[![:space:]]*) ;;
    *)
      CORTEX_PRIVATE_LIB_REASON="$file is empty; it must hold the private folder's absolute path"
      return 1
      ;;
  esac
  case $line in
    /*) ;;
    *)
      CORTEX_PRIVATE_LIB_REASON="$file does not hold an absolute path"
      return 1
      ;;
  esac
  CORTEX_PRIVATE_LIB_PATH=$line
}

# cortex_private_repository <dir>: print the working copy or git folder that
# holds <dir>, unless <dir> is the top of its own working copy; fail when there
# is none. Inherited GIT_* variables would answer for another repository, as
# inside a git hook, so they are cleared.
cortex_private_repository() {  # <dir>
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

cortex_private_folder_check() {  # <path>
  local path=$1 holder=''
  CORTEX_PRIVATE_LIB_PATH=
  CORTEX_PRIVATE_LIB_REASON=
  case $path in
    /*) ;;
    *)
      CORTEX_PRIVATE_LIB_REASON="$path is not an absolute path"
      return 1
      ;;
  esac
  if [ ! -d "$path" ]; then
    CORTEX_PRIVATE_LIB_REASON="$path is not a directory"
    return 1
  fi
  if holder=$(cortex_private_repository "$path"); then
    CORTEX_PRIVATE_LIB_REASON="$path is inside the git repository $holder; the private folder must be outside every working copy"
    return 1
  fi
  CORTEX_PRIVATE_LIB_PATH=$path
}

cortex_private_resolve() {  # <pointer-file>
  local file=$1 status=0 path
  cortex_private_read "$file" || status=$?
  [ "$status" -eq 0 ] || return "$status"
  path=$CORTEX_PRIVATE_LIB_PATH
  if ! cortex_private_folder_check "$path"; then
    CORTEX_PRIVATE_LIB_REASON="$file names $path, which ${CORTEX_PRIVATE_LIB_REASON#"$path "}"
    return 1
  fi
}
