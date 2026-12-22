#!/usr/bin/env bash
# cortex-private.sh - link and verify the private layer for one home.
#
# Owns: the home's pointer file, the private skill links in that home's
# .agents/skills/, and the matching lines in that repository store's local
# exclude file. cortex/docs/private-layer.md owns the folder layout and the
# opt-in and opt-out procedure; this header owns the exact mechanics.
#
# Usage:
#   cortex-private.sh link <home> [--private <dir>]
#   cortex-private.sh verify <home>
#   cortex-private.sh --help
#
# The pointer is <home>/config/cortex-private: one line, the absolute physical
# path of the private folder. A home without it has no private layer.
#
# The home id is "main" unless <home>/.fm-secondmate-home names a second mate,
# in which case it is that id (the derivation upstream uses for its own home
# labels). skills.map in the private folder gives each home id its skills, one
# home per line:
#
#   <home-id> <skill> [<skill>...]
#
# Blank lines and text after '#' are ignored. Ids and skill names are single
# path components of [A-Za-z0-9._-] that start with a letter or digit. A home id
# may appear on several lines; its skills accumulate.
#
# link <home>:
#   The private folder is --private <dir>, else the folder the home's pointer
#   already names. The folder must hold skills.map and skills/, and each skill
#   the map gives this home must be skills/<name>/ with a SKILL.md.
#   For each such skill it adds /.agents/skills/<name> to the exclude file of
#   the home's repository store (git rev-parse --git-path info/exclude) unless
#   git already ignores that path, makes <home>/.agents/skills/<name> a symbolic
#   link to <private>/skills/<name>, and writes the pointer last.
#   It replaces only a link it made: one whose value is <old>/skills/<name>,
#   where <old> is the folder the pointer recorded before this run, so moving
#   the folder and running link --private <new> re-points every link.
#   Any other file, directory or link at a skill's path, a tracked skill path,
#   a missing skill folder, a symlinked pointer or marker, or a home nested
#   inside another work tree is refused before anything changes.
#   Running it again changes nothing. It never removes a link, an exclude line
#   or the pointer.
#
# verify <home>:
#   Read-only. Reports whether the pointer resolves, then one line per skill:
#   linked, missing, stale (the link points somewhere else, its target is gone,
#   or the map no longer gives the skill to this home) or conflict (the path
#   holds something this tool did not make). For each skill path that exists
#   it reports what git sees: hidden, VISIBLE (untracked and not ignored) or
#   TRACKED. A private-layer link is one whose value is an absolute path ending
#   in /skills/<its own name>, the shape link makes.
#
# Exit status: 0 done or all well, 1 refused or problems found, 2 usage or
# configuration error.
set -u

PROG=cortex-private.sh
POINTER_REL=config/cortex-private
MARKER=.fm-secondmate-home
NAME_RE='^[A-Za-z0-9][A-Za-z0-9._-]*$'

usage() {
  sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
}

err() {
  echo "$PROG: $*" >&2
}

die() {
  err "$*"
  exit 2
}

valid_name() {
  printf '%s\n' "$1" | grep -Eq "$NAME_RE"
}

# physical_dir <dir>: print the absolute physical path of an existing directory.
physical_dir() {
  (CDPATH='' cd -- "$1" 2>/dev/null && pwd -P)
}

# home_id <home>: print the home id, or fail with a message on stderr.
home_id() {
  local marker="$1/$MARKER" id=''
  if [ -L "$marker" ]; then
    err "$marker is a symbolic link; refusing to guess this home's id"
    return 1
  fi
  if [ ! -e "$marker" ]; then
    printf 'main\n'
    return 0
  fi
  if [ ! -f "$marker" ]; then
    err "$marker is not a regular file; refusing to guess this home's id"
    return 1
  fi
  IFS= read -r id < "$marker" || [ -n "$id" ] || id=
  id=$(printf '%s' "$id" | tr -d '[:space:]')
  if ! valid_name "$id"; then
    err "$marker does not hold a valid second mate id"
    return 1
  fi
  printf '%s\n' "$id"
}

# pointer_value <home>: print the folder the pointer records. Status 0 when it
# records an absolute path (which may no longer exist), 3 when there is no
# pointer, 1 with a reason on stdout when the pointer is unusable.
pointer_value() {
  local file="$1/$POINTER_REL" dir=''
  if [ ! -e "$file" ] && [ ! -L "$file" ]; then
    return 3
  fi
  if [ -L "$file" ] || [ ! -f "$file" ]; then
    printf '%s is not a regular file\n' "$file"
    return 1
  fi
  IFS= read -r dir < "$file" || [ -n "$dir" ] || dir=
  case "$dir" in
    /*) printf '%s\n' "$dir" ;;
    *)
      printf '%s does not hold an absolute path\n' "$file"
      return 1
      ;;
  esac
}

# map_skills <private-dir> <home-id>: print the skills the map gives the home,
# one per line, in first-occurrence order. Fails on a malformed map.
map_skills() {
  local map="$1/skills.map" want=$2 n=0 line='' id='' name='' seen=' '
  if [ ! -f "$map" ]; then
    err "$map is missing"
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%%#*}
    set -f
    # shellcheck disable=SC2086 # split the map line into its fields on purpose
    set -- $line
    set +f
    [ "$#" -gt 0 ] || continue
    if [ "$#" -lt 2 ]; then
      err "$map line $n: a home id needs at least one skill"
      return 1
    fi
    id=$1
    shift
    if ! valid_name "$id"; then
      err "$map line $n: '$id' is not a valid home id"
      return 1
    fi
    for name in "$@"; do
      if ! valid_name "$name"; then
        err "$map line $n: '$name' is not a valid skill name"
        return 1
      fi
      [ "$id" = "$want" ] || continue
      case "$seen" in
        *" $name "*) ;;
        *)
          seen="$seen$name "
          printf '%s\n' "$name"
          ;;
      esac
    done
  done < "$map"
}

# git_context <home>: set IN_GIT=1 and EXCLUDE when the home is the top level of
# a git work tree, IN_GIT=0 when it is in none; fail when it is nested inside
# another work tree.
git_context() {
  local home=$1 top='' excl=''
  IN_GIT=0
  EXCLUDE=
  if [ "$(git -C "$home" rev-parse --is-inside-work-tree 2>/dev/null)" != true ]; then
    return 0
  fi
  top=$(git -C "$home" rev-parse --show-toplevel 2>/dev/null) || top=
  top=$(physical_dir "$top") || top=
  if [ "$top" != "$home" ]; then
    err "$home is inside the git work tree $top, not its top level; refusing"
    return 1
  fi
  excl=$(git -C "$home" rev-parse --git-path info/exclude 2>/dev/null) || excl=
  if [ -z "$excl" ]; then
    err "cannot locate the exclude file of $home"
    return 1
  fi
  case "$excl" in
    /*) ;;
    *) excl="$home/$excl" ;;
  esac
  IN_GIT=1
  EXCLUDE=$excl
}

skill_rel() {
  printf '.agents/skills/%s' "$1"
}

is_tracked() {
  [ -n "$(git -C "$1" ls-files -- ":(literal)$(skill_rel "$2")" 2>/dev/null)" ]
}

is_ignored() {
  git -C "$1" check-ignore -q -- "$(skill_rel "$2")" 2>/dev/null
}

# is_layer_link <path> <name>: the path is a link of the shape link makes.
is_layer_link() {
  local v=''
  [ -L "$1" ] || return 1
  v=$(readlink "$1")
  case "$v" in
    /*/skills/"$2") return 0 ;;
  esac
  return 1
}

# resolve_home <arg>: print the home's physical path after checking its layout.
resolve_home() {
  local arg=$1 home=''
  [ -n "$arg" ] || die "a home directory is required"
  home=$(physical_dir "$arg") || die "$arg is not a directory"
  if [ -L "$home/.agents" ] || [ -L "$home/.agents/skills" ] || [ ! -d "$home/.agents/skills" ]; then
    die "$home has no real .agents/skills/ directory; is it a firstmate home?"
  fi
  printf '%s\n' "$home"
}

cmd_link() {
  local home_arg='' private_arg='' home='' private='' old='' old_status=0 names='' name='' t='' v='' changed=0
  local -a create=() relink=() conflicts=() add_exclude=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --private)
        [ "$#" -ge 2 ] || die "--private needs a directory"
        private_arg=$2
        shift 2
        ;;
      --private=*)
        private_arg=${1#--private=}
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      -*) die "unknown option $1" ;;
      *)
        [ -z "$home_arg" ] || die "link takes one home"
        home_arg=$1
        shift
        ;;
    esac
  done
  home=$(resolve_home "$home_arg") || exit 2
  HOME_ID=$(home_id "$home") || exit 2

  old=$(pointer_value "$home")
  old_status=$?
  case "$old_status" in
    0) ;;
    3) old= ;;
    *) die "$old; refusing to write the pointer" ;;
  esac

  if [ -n "$private_arg" ]; then
    private=$(physical_dir "$private_arg") || die "$private_arg is not a directory"
  elif [ -n "$old" ]; then
    private=$(physical_dir "$old") || die "the pointer names $old, which is not a directory; pass --private <dir>"
  else
    die "no private folder: pass --private <dir> (the home has no pointer yet)"
  fi
  [ -d "$private/skills" ] || die "$private has no skills/ directory"
  names=$(map_skills "$private" "$HOME_ID") || exit 2

  git_context "$home" || exit 1

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    if [ ! -d "$private/skills/$name" ] || [ ! -f "$private/skills/$name/SKILL.md" ]; then
      conflicts+=("$name: $private/skills/$name is not a skill folder with a SKILL.md")
      continue
    fi
    if [ "$IN_GIT" = 1 ] && is_tracked "$home" "$name"; then
      conflicts+=("$name: $(skill_rel "$name") is tracked by git")
      continue
    fi
    t="$home/$(skill_rel "$name")"
    if [ -L "$t" ]; then
      v=$(readlink "$t")
      if [ "$v" = "$private/skills/$name" ]; then
        :
      elif [ -n "$old" ] && [ "$v" = "$old/skills/$name" ]; then
        relink+=("$name")
      else
        conflicts+=("$name: $t is a link to $v, which this tool did not make")
        continue
      fi
    elif [ -e "$t" ]; then
      conflicts+=("$name: $t exists and was not made by this tool")
      continue
    else
      create+=("$name")
    fi
    if [ "$IN_GIT" = 1 ] && ! is_ignored "$home" "$name"; then
      add_exclude+=("$name")
    fi
  done <<EOF
$names
EOF

  if [ "${#conflicts[@]}" -gt 0 ]; then
    for v in "${conflicts[@]}"; do
      echo "$PROG: refused: $v"
    done
    echo "$PROG: refused: nothing changed in $home"
    exit 1
  fi

  echo "$PROG: home $home (id $HOME_ID)"
  if [ "${#add_exclude[@]}" -gt 0 ]; then
    mkdir -p "$(dirname "$EXCLUDE")" || die "cannot create the folder of $EXCLUDE"
    {
      echo "# private skill links, added by $PROG"
      for name in "${add_exclude[@]}"; do
        printf '/%s\n' "$(skill_rel "$name")"
      done
    } >> "$EXCLUDE" || die "cannot write $EXCLUDE"
    for name in "${add_exclude[@]}"; do
      is_ignored "$home" "$name" || die "git still sees $(skill_rel "$name") after adding it to $EXCLUDE"
      echo "$PROG: excluded $(skill_rel "$name") in $EXCLUDE"
    done
    changed=1
  fi
  for name in ${relink[@]+"${relink[@]}"}; do
    t="$home/$(skill_rel "$name")"
    { rm -f -- "$t" && ln -s -- "$private/skills/$name" "$t"; } || die "cannot relink $t"
    echo "$PROG: relinked $name -> $private/skills/$name"
    changed=1
  done
  for name in ${create[@]+"${create[@]}"}; do
    t="$home/$(skill_rel "$name")"
    ln -s -- "$private/skills/$name" "$t" || die "cannot link $t"
    echo "$PROG: linked $name -> $private/skills/$name"
    changed=1
  done
  [ -n "$names" ] || echo "$PROG: the map gives home id $HOME_ID no skills"
  if [ "$old" != "$private" ]; then
    mkdir -p "$home/config" || die "cannot create $home/config"
    t=$(mktemp "$home/config/.cortex-private.XXXXXX") || die "cannot write in $home/config"
    if ! { printf '%s\n' "$private" > "$t" && mv -f -- "$t" "$home/$POINTER_REL"; }; then
      rm -f -- "$t"
      die "cannot write $home/$POINTER_REL"
    fi
    echo "$PROG: pointer $home/$POINTER_REL -> $private"
    changed=1
  fi
  [ "$changed" = 1 ] || echo "$PROG: already linked; nothing changed"
  exit 0
}

cmd_verify() {
  local home_arg='' home='' private='' msg='' status=0 names='' name='' t='' v='' listed=' '
  PROBLEMS=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h | --help)
        usage
        exit 0
        ;;
      -*) die "unknown option $1" ;;
      *)
        [ -z "$home_arg" ] || die "verify takes one home"
        home_arg=$1
        shift
        ;;
    esac
  done
  home=$(resolve_home "$home_arg") || exit 2
  HOME_ID=$(home_id "$home") || exit 2
  echo "$PROG: home $home (id $HOME_ID)"

  msg=$(pointer_value "$home")
  status=$?
  case "$status" in
    0)
      if [ ! -d "$msg" ]; then
        echo "$PROG: pointer: does not resolve: $home/$POINTER_REL names $msg, which is not a directory"
        PROBLEMS=1
      elif names=$(map_skills "$msg" "$HOME_ID" 2>&1); then
        private=$msg
        echo "$PROG: pointer: resolves to $private"
      else
        echo "$PROG: pointer: resolves to $msg, but ${names#"$PROG: "}"
        names=
        PROBLEMS=1
      fi
      ;;
    3) echo "$PROG: pointer: absent; this home has no private layer" ;;
    *)
      echo "$PROG: pointer: does not resolve: $msg"
      PROBLEMS=1
      ;;
  esac

  VERIFY_HOME=$home
  VERIFY_GIT=0
  if [ "$(git -C "$home" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
    VERIFY_GIT=1
  fi

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    listed="$listed$name "
    t="$home/$(skill_rel "$name")"
    if [ -L "$t" ]; then
      v=$(readlink "$t")
      if [ "$v" != "$private/skills/$name" ]; then
        echo "$PROG: skill $name: stale (links to $v, expected $private/skills/$name)"
        PROBLEMS=1
      elif [ ! -f "$t/SKILL.md" ]; then
        echo "$PROG: skill $name: stale (the link target has no SKILL.md)"
        PROBLEMS=1
      else
        echo "$PROG: skill $name: linked"
      fi
    elif [ -e "$t" ]; then
      echo "$PROG: skill $name: conflict ($t was not made by $PROG)"
      PROBLEMS=1
    else
      echo "$PROG: skill $name: missing"
      PROBLEMS=1
      continue
    fi
    report_git "$name"
  done <<EOF
$names
EOF

  for t in "$home"/.agents/skills/*; do
    name=${t##*/}
    case "$listed" in *" $name "*) continue ;; esac
    is_layer_link "$t" "$name" || continue
    echo "$PROG: skill $name: stale (links to $(readlink "$t"), and the map gives this home no such skill)"
    PROBLEMS=1
    report_git "$name"
  done

  if [ "$PROBLEMS" -eq 0 ]; then
    echo "$PROG: ok"
    exit 0
  fi
  echo "$PROG: problems found"
  exit 1
}

# report_git <name>: verify's git line for one existing skill path.
report_git() {
  [ "$VERIFY_GIT" = 1 ] || return 0
  if is_tracked "$VERIFY_HOME" "$1"; then
    echo "$PROG: git: $(skill_rel "$1") TRACKED"
    PROBLEMS=1
  elif is_ignored "$VERIFY_HOME" "$1"; then
    echo "$PROG: git: $(skill_rel "$1") hidden"
  else
    echo "$PROG: git: $(skill_rel "$1") VISIBLE"
    PROBLEMS=1
  fi
}

case "${1:-}" in
  link)
    shift
    cmd_link "$@"
    ;;
  verify)
    shift
    cmd_verify "$@"
    ;;
  -h | --help | help)
    usage
    exit 0
    ;;
  '')
    usage >&2
    exit 2
    ;;
  *) die "unknown command '$1' (see --help)" ;;
esac
