#!/usr/bin/env bash
# cortex-private.sh - link and verify the private layer for one home, and apply the switches it gives that home.
#
# Owns: the home's pointer file, the private skill links in that home's
# .agents/skills/, the matching lines in that repository store's local
# exclude file, and the creation of the presence switches the private folder's
# flags file gives the home. cortex/docs/private-layer.md owns the folder
# layout and the opt-in and opt-out procedure; this header owns the exact
# mechanics and the format of skills.map and flags.
#
# Usage:
#   cortex-private.sh link <home> [--private <dir>]
#   cortex-private.sh verify <home>
#   cortex-private.sh switches <home> [--apply]
#   cortex-private.sh --help
#
# The pointer is <home>/config/cortex-private, read through
# cortex-private-lib.sh, which owns what it must hold and which folder it may
# name. A home without it has no private layer.
#
# The home id is `main`, or the id a second mate's home carries in its
# .fm-secondmate-home marker; cortex-private-lib.sh owns that rule too.
# skills.map in the private folder gives each home id its skills, and flags
# gives each home id its switches, both one home per line:
#
#   <home-id> <name> [<name>...]
#
# Blank lines and text after '#' are ignored. Ids and names are single path
# components of [A-Za-z0-9._-] that start with a letter or digit. A home id
# may appear on several lines; its names accumulate. A line anywhere in the
# file that breaks this form stops the command before it changes anything.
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
# switches <home> [--apply]:
#   A switch is a setting that is on while an empty file of its name exists in
#   the home's config/ folder. Without --apply this is a dry run: it prints one
#   line per switch the flags file gives this home and creates nothing.
#     switch <name>: present          the empty file is already there
#     switch <name>: would create <path>
#     switch <name>: refused: <reason>
#   With --apply it creates each missing file, empty, and prints after each
#   `created` line the one command that removes it again, `way back: rm <path>`.
#   It never removes or rewrites a file, never touches a switch the flags file
#   does not give this home, and changes nothing on a second run. When any
#   switch is refused it creates none.
#   It stops before creating anything when the home has no pointer, when the
#   home is not the top level of a git working copy, or when its bin/ or
#   cortex/bin/ differs from its commit, because the answers below are read
#   from that code. A switch is refused when:
#     - the home is a second mate's and its own bin/fm-config-inherit-lib.sh
#       lists config/<name> among the settings the primary mirrors into it: a
#       file made there is overwritten or removed, so it belongs in the primary;
#     - the home's code does not treat config/<name> as a switch. It does when
#       a tracked script under bin/ or cortex/bin/ tests that file for
#       existence with -e or -f, as in [ -e "$CONFIG/<name>" ], directly or
#       through a variable the same script gives that path, and no line that
#       is not a comment uses the path in any other way than such a test, a
#       negated test for a symbolic link ([ ! -L ... ] or [ ! -h ... ]) or a
#       comparison of file ages (-ot, -nt). Those are the uses the empty
#       regular file this command creates is known to answer as a switch. A
#       negated link test is not a test for existence, and a name no script
#       tests for existence is a file that switches nothing. Any other test
#       (-s, -d, -r, -w, -x, and -L or -h without the negation) and any line
#       that opens the path may ask for more than an empty regular file;
#     - <home>/config/<name> exists and is not an empty regular file;
#     - the home would hold both supervision-handoff-ack and cortex-error-pause
#       while its cortex/bin/cortex-error-pause-lib.sh sets no
#       FM_SUPERVISION_HANDOFF_RETRY_SECONDS: without that line the retry of
#       the first undoes the growing pause of the second.
#   A home that already holds both of those, made by hand, gets a warning line
#   and exit status 1; nothing is removed.
#
# Exit status: 0 done or all well, 1 refused or problems found, 2 usage or
# configuration error.
set -u

PROG=cortex-private.sh
POINTER_REL=config/cortex-private
NAME_RE='^[A-Za-z0-9][A-Za-z0-9._-]*$'

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [ ! -f "$SCRIPT_DIR/cortex-private-lib.sh" ]; then
  echo "$PROG: missing $SCRIPT_DIR/cortex-private-lib.sh, which reads the pointer and the home id" >&2
  exit 2
fi
# shellcheck source=cortex/bin/cortex-private-lib.sh
. "$SCRIPT_DIR/cortex-private-lib.sh"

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

# home_id <home>: set HOME_ID through the library, or stop: a home whose id
# cannot be trusted is given no skills and no pointer.
home_id() {
  cortex_private_home_id "$1" || die "$CORTEX_PRIVATE_LIB_REASON; refusing to guess this home's id"
  HOME_ID=$CORTEX_PRIVATE_LIB_HOME_ID
}

# map_names <file> <home-id> <noun>: print the names the file gives the home,
# one per line, in first-occurrence order. <noun> is what a name is called in
# a message. Fails on a missing or malformed file.
map_names() {
  local map=$1 want=$2 noun=$3 n=0 line='' id='' name='' seen=' '
  if [ ! -f "$map" ]; then
    err "$map is missing"
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%%#*}
    set -f
    # shellcheck disable=SC2086 # split the line into its fields on purpose
    set -- $line
    set +f
    [ "$#" -gt 0 ] || continue
    if [ "$#" -lt 2 ]; then
      err "$map line $n: a home id needs at least one $noun"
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
        err "$map line $n: '$name' is not a valid $noun name"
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

# map_skills <private-dir> <home-id>: the skills skills.map gives the home.
map_skills() {
  map_names "$1/skills.map" "$2" skill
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
  home_id "$home"

  # The folder the pointer records may be gone: link re-points from it.
  cortex_private_read "$home/$POINTER_REL" || old_status=$?
  case "$old_status" in
    0) old=$CORTEX_PRIVATE_LIB_PATH ;;
    3) old= ;;
    *) die "$CORTEX_PRIVATE_LIB_REASON; refusing to write the pointer" ;;
  esac

  if [ -n "$private_arg" ]; then
    private=$(physical_dir "$private_arg") || die "$private_arg is not a directory"
  elif [ -n "$old" ]; then
    private=$(physical_dir "$old") || die "the pointer names $old, which is not a directory; pass --private <dir>"
  else
    die "no private folder: pass --private <dir> (the home has no pointer yet)"
  fi
  cortex_private_folder_check "$private" || die "$CORTEX_PRIVATE_LIB_REASON; refusing to write the pointer"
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
  home_id "$home"
  echo "$PROG: home $home (id $HOME_ID)"

  cortex_private_resolve "$home/$POINTER_REL" || status=$?
  case "$status" in
    0)
      msg=$CORTEX_PRIVATE_LIB_PATH
      if names=$(map_skills "$msg" "$HOME_ID" 2>&1); then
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
      echo "$PROG: pointer: does not resolve: $CORTEX_PRIVATE_LIB_REASON"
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

# --- switches ---------------------------------------------------------------

# The two switches that work together only in code that carries the change
# named in the header, the file that carries it and the text that shows it.
PAIR_A=supervision-handoff-ack
PAIR_B=cortex-error-pause
PAIR_CHANGE_FILE=cortex/bin/cortex-error-pause-lib.sh
PAIR_CHANGE_RE='^[^#]*FM_SUPERVISION_HANDOFF_RETRY_SECONDS='

# How a script names a file directly inside a config folder: an expansion,
# then text that ends in `config` and whatever closes that expansion, then the
# name. "$CONFIG/x", "${FM_CONFIG_OVERRIDE:-$FM_HOME/config}/x" and
# "$home/config/x" read this way; prose such as config/x does not.
SQ="'"
CONFIG_DIR_RE="[\$][^[:space:]\"$SQ]*[Cc][Oo][Nn][Ff][Ii][Gg][^/[:space:]\"$SQ]*/"
# A test for existence, a negated test for a symbolic link and a comparison of
# ages, each up to the path it takes.
EXISTS_RE="(\\[|test)[[:space:]]+(![[:space:]]+)?-[ef][[:space:]]+\"?"
NOLINK_RE="(\\[|test)[[:space:]]+![[:space:]]+-[Lh][[:space:]]+\"?"
AGE_RE="[[:space:]]-(ot|nt)[[:space:]]+\"?"
NAME_END_RE="([^A-Za-z0-9._-]|\$)"

# code_lines <home> <pattern> <path>...: the lines of the home's tracked files
# that match and are not comments, as <file>:<line>:<text>.
code_lines() {
  local home=$1 pattern=$2
  shift 2
  git -C "$home" grep -n -I -E -e "$pattern" -- "$@" 2>/dev/null |
    grep -v -E '^[^:]+:[0-9]+:[[:space:]]*#'
}

# count_matches <text> <pattern>: how many times the pattern matches in the text.
count_matches() {
  printf '%s\n' "$1" | grep -o -E -e "$2" | grep -c ''
}

# only_tested <text> <operand>: every place the line names the operand is the
# path of an existence test, of a negated link test or of an age comparison.
# Sets TESTED=1 when one of them is an existence test.
only_tested() {
  local text=$1 operand=$2
  [ "$(count_matches "$text" "$operand")" = "$(count_matches "$text" "($EXISTS_RE|$NOLINK_RE|$AGE_RE)$operand")" ] || return 1
  [ "$(count_matches "$text" "$EXISTS_RE$operand")" = 0 ] || TESTED=1
}

# variable_is_switch <home> <file> <variable>: every use of the variable in
# the file is an existence test, a negated link test or an age comparison, and
# one is an existence test.
variable_is_switch() {
  local home=$1 file=$2 var=$3 use='' text=''
  local ref="[\$][{]?${var}[}]?\"?([^A-Za-z0-9_]|\$)"
  TESTED=0
  while IFS= read -r use; do
    [ -n "$use" ] || continue
    text=${use#*:}
    only_tested "${text#*:}" "$ref" || return 1
  done <<EOF
$(code_lines "$home" "[\$][{]?${var}([^A-Za-z0-9_]|\$)" "$file")
EOF
  [ "$TESTED" = 1 ]
}

# switch_read <home> <name>: the home's code treats config/<name> as a switch,
# by the rule in the header. Otherwise SWITCH_REASON says why not.
switch_read() {
  local home=$1 name=$2 nre='' path='' assign='' mention='' file='' rest='' text='' tested=0
  SWITCH_REASON=
  nre=$(printf '%s\n' "$name" | sed 's/[.]/[.]/g')
  path="$CONFIG_DIR_RE$nre"
  assign="^[[:space:]]*((local|readonly|export|declare)[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=\"?$path\"?[[:space:]]*\$"
  while IFS= read -r mention; do
    [ -n "$mention" ] || continue
    file=${mention%%:*}
    rest=${mention#*:}
    text=${rest#*:}
    TESTED=0
    if only_tested "$text" "$path$NAME_END_RE"; then
      [ "$TESTED" = 0 ] || tested=1
    elif [[ $text =~ $assign ]] && variable_is_switch "$home" "$file" "${BASH_REMATCH[3]}"; then
      tested=1
    else
      SWITCH_REASON="this home's code uses config/$name in another way than a test for existence (-e, -f), a negated test for a symbolic link or a comparison of file ages ($file line ${rest%%:*}), so an empty file is not shown to be a switch there"
      return 1
    fi
  done <<EOF
$(code_lines "$home" "$path$NAME_END_RE" bin cortex/bin)
EOF
  if [ "$tested" = 0 ]; then
    SWITCH_REASON="this home's code does not test config/$name for existence, so a file there switches nothing"
    return 1
  fi
}

# inherited_settings <home>: the home-relative files the home's own code says
# the primary mirrors into a second mate's home, one per line. The list is
# upstream's, so it is asked of upstream's library and never restated here; an
# override left in the environment is not the code's answer and is dropped.
inherited_settings() {
  local lib=$1/bin/fm-config-inherit-lib.sh
  [ -f "$lib" ] || return 1
  (
    set +u
    unset FM_INHERITABLE_CONFIG
    # shellcheck source=bin/fm-config-inherit-lib.sh
    . "$lib" > /dev/null 2>&1 || exit 1
    [ "$(type -t fm_config_inherit_items)" = function ] || exit 1
    fm_config_inherit_items
  ) 2> /dev/null
}

cmd_switches() {
  local home_arg='' apply=0 home='' private='' status=0 names='' name='' t='' commit='' inherited=''
  local pair_a_on=0 pair_b_on=0 pair_blocked=0 warned=0 total=0 made=0 refused=0 i=0
  local -a sw_name=() sw_state=() sw_note=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --apply)
        apply=1
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      -*) die "unknown option $1" ;;
      *)
        [ -z "$home_arg" ] || die "switches takes one home"
        home_arg=$1
        shift
        ;;
    esac
  done
  home=$(resolve_home "$home_arg") || exit 2
  home_id "$home"

  cortex_private_resolve "$home/$POINTER_REL" || status=$?
  case "$status" in
    0) private=$CORTEX_PRIVATE_LIB_PATH ;;
    3)
      echo "$PROG: refused: $home has no private layer ($POINTER_REL is absent); nothing was created"
      exit 1
      ;;
    *) die "$CORTEX_PRIVATE_LIB_REASON; refusing to create anything" ;;
  esac
  names=$(map_names "$private/flags" "$HOME_ID" switch) || exit 2

  git_context "$home" || exit 1
  if ! commit=$(git -C "$home" rev-parse --verify -q --short=12 'HEAD^{commit}' 2> /dev/null); then
    echo "$PROG: refused: $home is not a git working copy with a commit, so what its code reads cannot be established; nothing was created"
    exit 1
  fi
  if ! git -C "$home" diff --quiet HEAD -- bin cortex/bin 2> /dev/null; then
    echo "$PROG: refused: $home has uncommitted changes under bin/ or cortex/bin/, so its code is not that of commit $commit; nothing was created"
    exit 1
  fi
  echo "$PROG: home $home (id $HOME_ID), code $commit"
  if [ -z "$names" ]; then
    echo "$PROG: the flags file gives home id $HOME_ID no switches"
    exit 0
  fi
  if [ "$HOME_ID" != main ] && ! inherited=$(inherited_settings "$home"); then
    echo "$PROG: refused: cannot read from $home/bin/fm-config-inherit-lib.sh which settings the primary mirrors into this home; nothing was created"
    exit 1
  fi

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    t="$home/config/$name"
    sw_name+=("$name")
    if [ "$HOME_ID" != main ] && printf '%s\n' "$inherited" | grep -q -x -F -e "config/$name"; then
      sw_state+=(refused)
      sw_note+=("the primary mirrors config/$name into a second mate's home, so a file made here is overwritten or removed; set it in the primary")
    elif ! switch_read "$home" "$name"; then
      sw_state+=(refused)
      sw_note+=("$SWITCH_REASON")
    elif [ -L "$t" ] || { [ -e "$t" ] && { [ ! -f "$t" ] || [ -s "$t" ]; }; }; then
      sw_state+=(refused)
      sw_note+=("$t exists and is not an empty regular file")
    elif [ -e "$t" ]; then
      sw_state+=(present)
      sw_note+=('')
    else
      sw_state+=(create)
      sw_note+=("$t")
    fi
  done <<EOF
$names
EOF
  total=${#sw_name[@]}

  # The pair: what the home holds already counts, whoever made it.
  if [ -e "$home/config/$PAIR_A" ] || [ -L "$home/config/$PAIR_A" ]; then pair_a_on=1; fi
  if [ -e "$home/config/$PAIR_B" ] || [ -L "$home/config/$PAIR_B" ]; then pair_b_on=1; fi
  for ((i = 0; i < total; i++)); do
    [ "${sw_state[$i]}" = create ] || continue
    case "${sw_name[$i]}" in
      "$PAIR_A") pair_a_on=2 ;;
      "$PAIR_B") pair_b_on=2 ;;
    esac
  done
  if [ "$pair_a_on" -gt 0 ] && [ "$pair_b_on" -gt 0 ] &&
    ! git -C "$home" grep -q -I -E -e "$PAIR_CHANGE_RE" -- "$PAIR_CHANGE_FILE" 2> /dev/null; then
    for ((i = 0; i < total; i++)); do
      [ "${sw_state[$i]}" = create ] || continue
      case "${sw_name[$i]}" in
        "$PAIR_A" | "$PAIR_B")
          sw_state[i]=refused
          sw_note[i]="config/$PAIR_A and config/$PAIR_B in one home need the change that sets FM_SUPERVISION_HANDOFF_RETRY_SECONDS in $PAIR_CHANGE_FILE, which this home's code does not carry"
          pair_blocked=1
          ;;
      esac
    done
    [ "$pair_blocked" = 1 ] || warned=1
  fi

  for ((i = 0; i < total; i++)); do
    [ "${sw_state[$i]}" != refused ] || refused=$((refused + 1))
  done
  for ((i = 0; i < total; i++)); do
    case "${sw_state[$i]}" in
      present) echo "$PROG: switch ${sw_name[$i]}: present" ;;
      refused) echo "$PROG: switch ${sw_name[$i]}: refused: ${sw_note[$i]}" ;;
      create)
        if [ "$apply" = 1 ] && [ "$refused" -eq 0 ]; then
          # Never over a file that appeared since it was looked at.
          (set -o noclobber && : > "${sw_note[$i]}") 2> /dev/null || die "cannot create ${sw_note[$i]}"
          echo "$PROG: switch ${sw_name[$i]}: created ${sw_note[$i]}"
          printf '%s: way back: rm %q\n' "$PROG" "${sw_note[$i]}"
        else
          echo "$PROG: switch ${sw_name[$i]}: would create ${sw_note[$i]}"
        fi
        made=$((made + 1))
        ;;
    esac
  done
  if [ "$warned" = 1 ]; then
    echo "$PROG: warning: this home holds both config/$PAIR_A and config/$PAIR_B, and its code does not carry the change that lets them work together; remove one of the two"
  fi
  if [ "$refused" -gt 0 ]; then
    echo "$PROG: refused: $refused of $total switches; nothing was created in $home"
    exit 1
  fi
  if [ "$made" -eq 0 ]; then
    echo "$PROG: every switch the flags file gives this home is present; nothing to create"
  elif [ "$apply" = 1 ]; then
    echo "$PROG: created $made of $total switches in $home/config"
  else
    echo "$PROG: dry run: nothing was created; --apply would create $made of $total switches"
  fi
  [ "$warned" = 0 ] || exit 1
  exit 0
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
  switches)
    shift
    cmd_switches "$@"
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
