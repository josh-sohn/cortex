#!/usr/bin/env bash
# cortex-quality.sh - the deterministic half of the Cortex quality layer, from quality mode to evidence verdict.
#
# It answers which quality mode applies, which risk level a task or a diff
# implies, appends a level's text to worker instructions once, and says
# whether a worker's evidence still matches the code being delivered.
#
# Usage: cortex-quality.sh resolve [--home-id <id>] [--project <name>]
#        cortex-quality.sh floor --text <file>
#        cortex-quality.sh floor --diff <range> [--repo <dir>]
#        cortex-quality.sh render <instruction-file> <level> [--task-data <dir>]
#                                 [--references <dir>]
#        cortex-quality.sh check <evidence-file> --level <level> --base <ref> [--repo <dir>]
#        cortex-quality.sh -h | --help
#
#   resolve  the mode (off, auto, strict) and minimum level from quality.conf
#            in the private layer; no private layer or no file means off
#   floor    the level implied by the words and named paths of a task text,
#            or by the paths and lines of a diff, matched against the rule lists
#   render   append one `# Quality: <level>` section to an instruction file;
#            a no-op when one is already there, and under level off; with
#            --references, first copy the level's text and the files it names
#            into that folder, so the section names the copies
#   check    verdict on an evidence file: failed, stale, missing or
#            unreadable items are reported and exit 1; the required items
#            come from the copy of the level's text in quality/ beside the
#            evidence file when there is one, and from the stored text
#            otherwise; a line `raised | <reason>` in the evidence file is
#            a worker's raise of its level, and the file is then judged by
#            the high text whatever --level names
#
# Levels are low, standard and high. Output is one `key=value` line per fact.
#
# Exit status:
#   0  done (check: every required item is fresh or n/a)
#   1  check only: at least one item failed, is stale, unproven, missing or
#      unreadable
#   2  usage error, malformed settings, rules or level text, or a git failure
#
# Environment:
#   CORTEX_QUALITY_DIR      folder holding rules.default and the level texts
#                           (default: the quality/ folder beside this bin/)
#   CORTEX_PRIVATE_DIR      the private layer folder; when set, the pointer
#                           file is not read
#   CORTEX_PRIVATE_POINTER  the pointer file naming the private layer
#                           (default: <config>/cortex-private)
#   FM_HOME                 the home whose config holds the pointer (default:
#                           the repository root above cortex/)
#   FM_CONFIG_OVERRIDE      that home's config folder (default: $FM_HOME/config)
#
# cortex/docs/quality-script.md owns the complete interface: every argument,
# output line, file format and exit code. This script starts no model, no
# agent and no network request, and writes nothing except render's append and
# the copies render makes when it is given --references.
#
# Third-party material: check's freshness rule, under which evidence covers a
# patch rather than a commit, is adapted from pstack
# skills/poteto-mode/playbooks/shipping.md
# at commit aa9d1dfec8a1e0a24e6cd71fb4f85d8ce66e75cb
# (MIT License, Copyright (c) 2026 Lauren Tan; see THIRD_PARTY_NOTICES.md).
set -eu
export LC_ALL=C

usage() {
  # The whole leading comment block, ending at the first non-comment line.
  sed -n '2,${/^#/!q;p;}' "$0" | sed 's/^# \{0,1\}//'
}

die() {  # <message>
  echo "cortex-quality: $1" >&2
  exit 2
}

die_usage() {  # <message>
  echo "cortex-quality: $1" >&2
  echo "usage: cortex-quality.sh resolve|floor|render|check ... (see --help)" >&2
  exit 2
}

CQ_SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# This script's own absolute path, which {QUALITY_SCRIPT} renders to.
CQ_SELF=$CQ_SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")
CQ_CORTEX_DIR=$(cd "$CQ_SCRIPT_DIR/.." && pwd)
CQ_CODE_ROOT=$(cd "$CQ_CORTEX_DIR/.." && pwd)
CQ_QUALITY_DIR=${CORTEX_QUALITY_DIR:-$CQ_CORTEX_DIR/quality}

CQ_HEADING_LIB=$CQ_CODE_ROOT/bin/fm-brief-heading-lib.sh
[ -f "$CQ_HEADING_LIB" ] || die "missing $CQ_HEADING_LIB, which reads instruction sections"
# shellcheck source=bin/fm-brief-heading-lib.sh
. "$CQ_HEADING_LIB"

CQ_PRIVATE_LIB=$CQ_SCRIPT_DIR/cortex-private-lib.sh
[ -f "$CQ_PRIVATE_LIB" ] || die "missing $CQ_PRIVATE_LIB, which reads the private layer pointer"
# shellcheck source=cortex/bin/cortex-private-lib.sh
. "$CQ_PRIVATE_LIB"

CQ_TMP=
cq_cleanup() {
  [ -z "$CQ_TMP" ] || rm -rf "$CQ_TMP"
}
trap cq_cleanup EXIT

cq_tmpdir() {
  [ -n "$CQ_TMP" ] || CQ_TMP=$(mktemp -d "${TMPDIR:-/tmp}/cortex-quality.XXXXXX") \
    || die "cannot create a temporary folder"
}

# Level ordering.
cq_level_rank() {  # <level>
  case $1 in
    low) echo 1 ;;
    standard) echo 2 ;;
    high) echo 3 ;;
    *) echo 0 ;;
  esac
}

cq_is_level() {  # <word>
  case $1 in
    low|standard|high) return 0 ;;
    *) return 1 ;;
  esac
}

cq_lower() {  # <text>
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

cq_trim() {  # <text> - strips leading and trailing blanks; sets CQ_TRIMMED
  CQ_TRIMMED=$1
  CQ_TRIMMED=${CQ_TRIMMED#"${CQ_TRIMMED%%[![:space:]]*}"}
  CQ_TRIMMED=${CQ_TRIMMED%"${CQ_TRIMMED##*[![:space:]]}"}
}

# --- private layer ---------------------------------------------------------

# Sets CQ_PRIVATE_DIR to the private layer folder, or to empty when the home
# has none. cortex-private-lib.sh reads the pointer: one that exists but does
# not resolve is an error.
cq_private_resolve() {
  local home config pointer status=0
  CQ_PRIVATE_DIR=
  if [ -n "${CORTEX_PRIVATE_DIR:-}" ]; then
    [ -d "$CORTEX_PRIVATE_DIR" ] || die "CORTEX_PRIVATE_DIR '$CORTEX_PRIVATE_DIR' is not a folder"
    CQ_PRIVATE_DIR=$CORTEX_PRIVATE_DIR
    return 0
  fi
  home=${FM_HOME:-$CQ_CODE_ROOT}
  config=${FM_CONFIG_OVERRIDE:-$home/config}
  pointer=${CORTEX_PRIVATE_POINTER:-$config/cortex-private}
  cortex_private_resolve "$pointer" || status=$?
  case $status in
    0) CQ_PRIVATE_DIR=$CORTEX_PRIVATE_LIB_PATH ;;
    3) ;;
    *) die "$CORTEX_PRIVATE_LIB_REASON" ;;
  esac
}

# --- resolve ---------------------------------------------------------------

cq_conf_error() {  # <line-number> <message> - about the file in CQ_CONF
  die "$CQ_CONF:$1: $2"
}

cmd_resolve() {
  local home_id='' project='' conf n line kw name mode min tok
  local default_mode='' default_min='' home_mode='' home_min='' project_mode='' project_min=''
  local default_seen=0 seen_homes=' ' seen_projects=' '
  while [ "$#" -gt 0 ]; do
    case $1 in
      -h|--help) usage; exit 0 ;;
      --home-id)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--home-id requires a value"
        home_id=$2; shift 2 ;;
      --project)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--project requires a value"
        project=$2; shift 2 ;;
      *) die_usage "resolve: unexpected argument '$1'" ;;
    esac
  done

  cq_private_resolve
  if [ -z "$CQ_PRIVATE_DIR" ]; then
    printf 'mode=off\nmin=none\nsource=none (no private layer)\n'
    return 0
  fi
  conf=$CQ_PRIVATE_DIR/quality.conf
  CQ_CONF=$conf
  if [ ! -e "$conf" ] && [ ! -L "$conf" ]; then
    printf 'mode=off\nmin=none\nsource=none (no quality.conf)\n'
    return 0
  fi
  [ -f "$conf" ] && [ -r "$conf" ] || die "'$conf' is not a readable file"

  # Every line is validated, including lines for other homes and projects, so
  # a mistake anywhere in the file is reported on the first run that reads it.
  n=0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%$'\r'}
    cq_trim "$line"
    line=$CQ_TRIMMED
    case $line in
      ''|'#'*) continue ;;
    esac
    set -f
    # shellcheck disable=SC2086 # Deliberate word split of one settings line.
    set -- $line
    set +f
    kw=$1
    shift
    name=
    case $kw in
      default) ;;
      home|project)
        [ "$#" -ge 1 ] || cq_conf_error "$n" "'$kw' needs a name and a mode"
        name=$1
        shift ;;
      *) cq_conf_error "$n" "unknown keyword '$kw' (expected default, home or project)" ;;
    esac
    [ "$#" -ge 1 ] || cq_conf_error "$n" "'$kw' needs a mode (off, auto or strict)"
    mode=$1
    shift
    case $mode in
      off|auto|strict) ;;
      *) cq_conf_error "$n" "unknown mode '$mode' (expected off, auto or strict)" ;;
    esac
    min=
    if [ "$#" -ge 1 ]; then
      tok=$1
      shift
      case $tok in
        min=*) min=${tok#min=} ;;
        *) cq_conf_error "$n" "unexpected '$tok' (expected min=<level> or nothing)" ;;
      esac
      cq_is_level "$min" || cq_conf_error "$n" "unknown level '$min' (expected low, standard or high)"
      [ "$mode" != off ] || cq_conf_error "$n" "min= has no effect under off"
      [ "$mode" != strict ] || [ "$min" != low ] \
        || cq_conf_error "$n" "strict means a minimum of at least standard; min=low contradicts it"
    fi
    [ "$#" -eq 0 ] || cq_conf_error "$n" "unexpected '$1' after the mode and minimum"
    case $kw in
      default)
        [ "$default_seen" -eq 0 ] || cq_conf_error "$n" "a second default line"
        default_seen=1
        default_mode=$mode
        default_min=$min ;;
      home)
        case $seen_homes in
          *" $name "*) cq_conf_error "$n" "a second line for home '$name'" ;;
        esac
        seen_homes="$seen_homes$name "
        if [ "$name" = "$home_id" ]; then
          home_mode=$mode
          home_min=$min
        fi ;;
      project)
        case $seen_projects in
          *" $name "*) cq_conf_error "$n" "a second line for project '$name'" ;;
        esac
        seen_projects="$seen_projects$name "
        if [ "$name" = "$project" ]; then
          project_mode=$mode
          project_min=$min
        fi ;;
    esac
  done < "$conf"

  local source
  if [ -n "$project_mode" ]; then
    mode=$project_mode; min=$project_min; source="project $project"
  elif [ -n "$home_mode" ]; then
    mode=$home_mode; min=$home_min; source="home $home_id"
  elif [ "$default_seen" -eq 1 ]; then
    mode=$default_mode; min=$default_min; source=default
  else
    mode=off; min=; source="none (no matching line)"
  fi
  case $mode in
    off) min=none ;;
    auto) [ -n "$min" ] || min=low ;;
    strict) [ -n "$min" ] || min=standard ;;
  esac
  printf 'mode=%s\nmin=%s\nsource=%s\n' "$mode" "$min" "$source"
}

# --- rules -----------------------------------------------------------------

# Validates one rules file and appends its rules to $CQ_TMP/rules as
# class<TAB>kind<TAB>label<TAB>pattern lines.
cq_rules_load() {  # <file>
  local file=$1 n=0 line class kind label pattern rc
  [ -f "$file" ] && [ -r "$file" ] || die "rules file '$file' is not a readable file"
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%$'\r'}
    cq_trim "$line"
    line=$CQ_TRIMMED
    case $line in
      ''|'#'*) continue ;;
    esac
    class='' kind='' label='' pattern=''
    read -r class kind label pattern <<EOF
$line
EOF
    case $class in
      low|standard|high|benchmark) ;;
      *) die "$file:$n: unknown class '$class' (expected low, standard, high or benchmark)" ;;
    esac
    case $kind in
      word|path|line) ;;
      *) die "$file:$n: unknown kind '$kind' (expected word, path or line)" ;;
    esac
    [ "$class" != benchmark ] || [ "$kind" = word ] \
      || die "$file:$n: a benchmark rule must be a word rule"
    [ "$kind" != line ] || [ "$class" = high ] || [ "$class" = standard ] \
      || die "$file:$n: a line rule must be high or standard"
    case $label in
      ''|-*|*[!a-z0-9-]*) die "$file:$n: label '$label' must be lowercase letters, digits and hyphens" ;;
    esac
    [ -n "$pattern" ] || die "$file:$n: rule '$label' has no pattern"
    rc=0
    grep -E -e "$pattern" </dev/null >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 2 ] || die "$file:$n: rule '$label' has an invalid extended regular expression"
    if printf '\n' | grep -E -x -e "$pattern" >/dev/null 2>&1; then
      die "$file:$n: rule '$label' matches the empty string, so it would match everything"
    fi
    printf '%s\t%s\t%s\t%s\n' "$class" "$kind" "$label" "$pattern" >> "$CQ_TMP/rules"
  done < "$file"
}

cq_rules_all() {
  cq_tmpdir
  : > "$CQ_TMP/rules"
  cq_rules_load "$CQ_QUALITY_DIR/rules.default"
  cq_private_resolve
  if [ -n "$CQ_PRIVATE_DIR" ] && { [ -e "$CQ_PRIVATE_DIR/quality-rules" ] || [ -L "$CQ_PRIVATE_DIR/quality-rules" ]; }; then
    cq_rules_load "$CQ_PRIVATE_DIR/quality-rules"
  fi
}

# Word and line patterns match whole words: not preceded or followed by a
# letter, digit or underscore.
cq_whole_word() {  # <pattern>
  printf '(^|[^[:alnum:]_])(%s)([^[:alnum:]_]|$)' "$1"
}

# First match of a whole-word pattern in a file, with the boundary trimmed.
cq_first_word_match() {  # <pattern> <file>
  local raw hit
  raw=$(grep -o -i -E -e "$(cq_whole_word "$1")" "$2" 2>/dev/null | sed -n '1p') || true
  hit=${raw#[^[:alnum:]_]}
  hit=${hit%[^[:alnum:]_]}
  printf '%s' "${hit:-$raw}"
}

# Prints the paths a one-line text names, one per line, in the order they
# first appear. A candidate is a run of letters, digits and `. _ - / *`, so
# quotes, backticks, brackets and commas around a path end it; `*` at either
# end and full stops at the end are dropped. It is a path only when its shape
# says so:
#   - it holds a letter and does not start like a version number (1.2, v2.0);
#   - with a slash, it also holds a dot or ends with the slash;
#   - without one, it ends with an extension of lowercase letters and digits
#     that starts with a letter (schema.sql, .env).
# So and/or, input/output, 2026/12/23 and 1.2.3 are never paths, whatever the
# rules say. A web address, with a scheme or a leading www., is dropped whole:
# it names a place on a server, not a file in the repository.
cq_named_paths() {  # <file>
  sed -E -e 's#[A-Za-z][A-Za-z0-9+.-]*://[^[:space:]]*# #g' \
      -e 's#(^|[^A-Za-z0-9._/*-])www\.[^[:space:]]*#\1 #g' "$1" \
    | grep -o -E -e '[A-Za-z0-9._/*-]+' \
    | sed -e 's/^[*]*//' -e 's/[.*]*$//' \
    | grep -e '[A-Za-z]' \
    | grep -v -E -e '^[vV]?[0-9]+[.][0-9]' \
    | grep -E -e '/.*[.]|[.].*/|/$|^[^/]*[.][a-z][a-z0-9]*$' \
    | awk '!seen[$0]++' || true
}

# --- floor --text ----------------------------------------------------------

cq_floor_text() {  # <file>
  local file=$1 scope class kind label pattern hit
  local has_high=0 has_standard=0 has_low=0 has_bench=0
  [ -f "$file" ] && [ -r "$file" ] || die "task text '$file' is not a readable file"
  cq_rules_all

  if fm_brief_heading_present "$file" "# Task"; then
    scope='task-section'
    fm_brief_heading_body "$file" "# Task" > "$CQ_TMP/text"
  else
    scope='whole-file'
    cat "$file" > "$CQ_TMP/text"
  fi

  # The declaration: an optional list marker or bold, then `Quality:`.
  local decl_re='^[[:space:]]*([-*+][[:space:]]+)?(\*\*)?Quality:(\*\*)?'
  local declared='' reason='' count decl rest
  count=$(grep -c -E -e "$decl_re" "$CQ_TMP/text" || true)
  [ "$count" -le 1 ] || die "task text '$file' has $count Quality: lines; keep one"
  if [ "$count" -eq 1 ]; then
    decl=$(grep -E -e "$decl_re" "$CQ_TMP/text" | tr -d '\r')
    rest=${decl#*Quality:}
    rest=${rest#\*\*}
    cq_trim "$rest"
    rest=$CQ_TRIMMED
    declared=${rest%%[[:space:]]*}
    rest=${rest#"$declared"}
    declared=$(cq_lower "$declared")
    cq_is_level "$declared" \
      || die "task text '$file': 'Quality: $declared' names no level (expected low, standard or high)"
    cq_trim "$rest"
    rest=$CQ_TRIMMED
    case $rest in
      '') ;;
      -*)
        cq_trim "${rest#-}"
        reason=$CQ_TRIMMED
        [ -n "$reason" ] || die "task text '$file': 'Quality: $declared -' has an empty reason" ;;
      *) die "task text '$file': expected 'Quality: <level> - <reason>', found 'Quality: $declared $rest'" ;;
    esac
  fi

  # Word rules read the text as one line, without the declaration, so a phrase
  # broken across lines still matches and a reason never sets the floor. Path
  # rules read the paths that line names. A named path can only raise the
  # level, so a low path rule is not read here.
  grep -v -E -e "$decl_re" "$CQ_TMP/text" | tr '\n\r' '  ' > "$CQ_TMP/joined" || true
  printf '\n' >> "$CQ_TMP/joined"
  cq_named_paths "$CQ_TMP/joined" > "$CQ_TMP/named"
  : > "$CQ_TMP/matches"
  while IFS=$'\t' read -r class kind label pattern; do
    case $kind in
      word)
        hit=$(cq_first_word_match "$pattern" "$CQ_TMP/joined")
        [ -n "$hit" ] || continue
        printf 'match=%s word %s: %s\n' "$class" "$label" "$hit" >> "$CQ_TMP/matches" ;;
      path)
        [ -s "$CQ_TMP/named" ] || continue
        [ "$class" = high ] || [ "$class" = standard ] || continue
        grep -i -E -e "$pattern" "$CQ_TMP/named" > "$CQ_TMP/hits" 2>/dev/null || true
        [ -s "$CQ_TMP/hits" ] || continue
        sed "s|^|match=$class named-path $label: |" "$CQ_TMP/hits" >> "$CQ_TMP/matches" ;;
      *) continue ;;
    esac
    case $class in
      high) has_high=1 ;;
      standard) has_standard=1 ;;
      low) has_low=1 ;;
      benchmark) has_bench=1 ;;
    esac
  done < "$CQ_TMP/rules"

  local floor level note=''
  if [ "$has_high" -eq 1 ]; then
    floor=high
  elif [ "$has_standard" -eq 1 ] || [ "$has_bench" -eq 1 ]; then
    floor=standard
  elif [ "$has_low" -eq 1 ]; then
    floor=low
  else
    floor=standard
  fi
  level=$floor
  if [ -n "$declared" ]; then
    if [ "$(cq_level_rank "$declared")" -gt "$(cq_level_rank "$floor")" ]; then
      level=$declared
    elif [ "$(cq_level_rank "$declared")" -lt "$(cq_level_rank "$floor")" ]; then
      if [ -n "$reason" ]; then
        level=$declared
      else
        note="declared $declared ignored: lowering below the $floor floor needs a reason"
      fi
    fi
  fi

  printf 'level=%s\nfloor=%s\nscope=%s\n' "$level" "$floor" "$scope"
  [ -z "$declared" ] || printf 'declared=%s\n' "$declared"
  [ -z "$reason" ] || printf 'reason=%s\n' "$reason"
  [ -z "$note" ] || printf 'note=%s\n' "$note"
  if [ "$has_bench" -eq 1 ]; then
    echo "benchmark=yes"
  else
    echo "benchmark=no"
  fi
  cat "$CQ_TMP/matches"
}

# --- floor --diff ----------------------------------------------------------

cq_git_repo() {  # <dir>
  [ -d "$1" ] || die "repository '$1' is not a folder"
  git -C "$1" rev-parse --git-dir >/dev/null 2>&1 || die "'$1' is not inside a git repository"
}

cq_floor_diff() {  # <range> <repo>
  local range=$1 repo=$2 err class kind label pattern
  local has_high=0 has_standard=0 total pure_low
  cq_git_repo "$repo"
  cq_rules_all

  if ! git -C "$repo" diff --name-only --no-renames --no-ext-diff -z "$range" -- \
      > "$CQ_TMP/paths0" 2> "$CQ_TMP/err"; then
    err=$(sed -n '1p' "$CQ_TMP/err")
    die "git diff '$range' failed: $err"
  fi
  tr '\0' '\n' < "$CQ_TMP/paths0" | sed '/^$/d' > "$CQ_TMP/paths"
  git -C "$repo" diff -U0 --no-color --no-ext-diff --no-textconv --no-renames \
      --src-prefix=a/ --dst-prefix=b/ "$range" -- 2> "$CQ_TMP/err" \
    | awk -v pathsfile="$CQ_TMP/line-paths" -v contentfile="$CQ_TMP/line-content" '
        /^diff --git / { inhunk = 0; path = ""; next }
        !inhunk && /^--- / { p = substr($0, 5); if (p != "/dev/null") { sub(/^a\//, "", p); path = p }; next }
        !inhunk && /^\+\+\+ / { p = substr($0, 5); if (p != "/dev/null") { sub(/^b\//, "", p); path = p }; next }
        /^@@/ { inhunk = 1; next }
        inhunk && /^[-+]/ { print path > pathsfile; print substr($0, 2) > contentfile; next }
      ' || die "git diff '$range' failed: $(sed -n '1p' "$CQ_TMP/err")"
  [ -f "$CQ_TMP/line-paths" ] || : > "$CQ_TMP/line-paths"
  [ -f "$CQ_TMP/line-content" ] || : > "$CQ_TMP/line-content"

  : > "$CQ_TMP/matches"
  : > "$CQ_TMP/low-files"
  : > "$CQ_TMP/other-files"
  while IFS=$'\t' read -r class kind label pattern; do
    case $kind in
      path)
        grep -i -E -e "$pattern" "$CQ_TMP/paths" > "$CQ_TMP/hits" 2>/dev/null || true
        [ -s "$CQ_TMP/hits" ] || continue
        sed "s|^|match=$class path $label: |" "$CQ_TMP/hits" >> "$CQ_TMP/matches"
        case $class in
          low) cat "$CQ_TMP/hits" >> "$CQ_TMP/low-files" ;;
          high) has_high=1; cat "$CQ_TMP/hits" >> "$CQ_TMP/other-files" ;;
          *) has_standard=1; cat "$CQ_TMP/hits" >> "$CQ_TMP/other-files" ;;
        esac ;;
      line)
        grep -n -i -E -e "$(cq_whole_word "$pattern")" "$CQ_TMP/line-content" 2>/dev/null \
          | cut -d: -f1 > "$CQ_TMP/nums" || true
        [ -s "$CQ_TMP/nums" ] || continue
        # The first matching changed line in each file.
        awk -v class="$class" -v label="$label" \
            -v pathsfile="$CQ_TMP/line-paths" -v contentfile="$CQ_TMP/line-content" '
          FNR == NR { want[$1] = 1; next }
          END {
            n = 0
            while ((getline p < pathsfile) > 0) {
              n++
              getline c < contentfile
              if (!(n in want) || (p in seen)) continue
              seen[p] = 1
              sub(/^[ \t]+/, "", c)
              if (length(c) > 120) c = substr(c, 1, 117) "..."
              printf "match=%s line %s: %s: %s\n", class, label, p, c
            }
          }
        ' "$CQ_TMP/nums" /dev/null >> "$CQ_TMP/matches"
        awk 'FNR == NR { want[$1] = 1; next } (FNR in want) { print }' \
          "$CQ_TMP/nums" "$CQ_TMP/line-paths" >> "$CQ_TMP/other-files"
        if [ "$class" = high ]; then
          has_high=1
        else
          has_standard=1
        fi ;;
    esac
  done < "$CQ_TMP/rules"

  total=$(sort -u "$CQ_TMP/paths" | wc -l | tr -d ' ')
  sort -u "$CQ_TMP/low-files" > "$CQ_TMP/low-sorted"
  sort -u "$CQ_TMP/other-files" > "$CQ_TMP/other-sorted"
  pure_low=$(comm -23 "$CQ_TMP/low-sorted" "$CQ_TMP/other-sorted" | wc -l | tr -d ' ')

  local level
  if [ "$has_high" -eq 1 ]; then
    level=high
  elif [ "$total" -gt 0 ] && [ "$pure_low" -eq "$total" ]; then
    level=low
  else
    level=standard
  fi
  printf 'level=%s\nfiles=%s\nlow-files=%s\n' "$level" "$total" "$pure_low"
  cat "$CQ_TMP/matches"
}

cmd_floor() {
  local text='' range='' repo=. mode=''
  while [ "$#" -gt 0 ]; do
    case $1 in
      -h|--help) usage; exit 0 ;;
      --text)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--text requires a file"
        [ -z "$mode" ] || die_usage "floor takes one of --text or --diff"
        mode='text'; text=$2; shift 2 ;;
      --diff)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--diff requires a revision range"
        [ -z "$mode" ] || die_usage "floor takes one of --text or --diff"
        mode='diff'; range=$2; shift 2 ;;
      --repo)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--repo requires a folder"
        repo=$2; shift 2 ;;
      *) die_usage "floor: unexpected argument '$1'" ;;
    esac
  done
  case $mode in
    text)
      [ "$repo" = . ] || die_usage "--repo applies only to floor --diff"
      cq_floor_text "$text" ;;
    diff) cq_floor_diff "$range" "$repo" ;;
    *) die_usage "floor needs --text <file> or --diff <range>" ;;
  esac
}

# --- render ----------------------------------------------------------------

# Sets CQ_QUALITY_ABS to the absolute path of the quality folder.
cq_quality_abs() {
  [ -d "$CQ_QUALITY_DIR" ] || die "quality folder '$CQ_QUALITY_DIR' is not a folder"
  CQ_QUALITY_ABS=$(cd "$CQ_QUALITY_DIR" && pwd) || die "cannot enter quality folder '$CQ_QUALITY_DIR'"
}

# Reads a level text into $CQ_TMP/level.md and sets CQ_LEVEL_TEXT to that
# path. A leading attribution block is not part of the text: when line 1
# starts with `<!--`, every line through the first one ending with `-->` is
# dropped, with the blank lines right after it. The rest must start with its
# own heading and hold no other top-level heading; dies otherwise.
cq_level_text() {  # <file> <level>
  local file=$1 level=$2 text rc=0 first body rest
  [ -f "$file" ] && [ -r "$file" ] || die "level text '$file' is not a readable file"
  cq_tmpdir
  text=$CQ_TMP/level.md
  tr -d '\r' < "$file" | awk '
    NR == 1 && substr($0, 1, 4) == "<!--" { inside = 1 }
    inside { if ($0 ~ /-->$/) { inside = 0; after = 1 }; next }
    after && $0 ~ /^[ \t]*$/ { next }
    { after = 0; print }
    END { if (inside) exit 3 }
  ' > "$text" || rc=$?
  [ "$rc" -ne 3 ] || die "level text '$file' opens a comment on line 1 that no line closes with '-->'"
  [ "$rc" -eq 0 ] || die "cannot read level text '$file'"
  first=$(sed -n '1p' "$text")
  [ "$first" = "# Quality: $level" ] \
    || die "level text '$file' must start with the line '# Quality: $level', after any leading comment block"
  body=$(fm_brief_heading_body "$text" "# Quality: $level")
  rest=$(sed '1d' "$text")
  [ "$body" = "$rest" ] || die "level text '$file' holds a second top-level heading; it must be one section"
  CQ_LEVEL_TEXT=$text
}

# Fills the placeholders of one text and sets CQ_FILLED to the result.
# {QUALITY} becomes <quality>, {QUALITY_SCRIPT} this script and {TASK_DATA}
# <task-data>, which must be given when the text names it. Dies on any other
# placeholder. <what> names the text in a message.
#
# The text is read as written, once. Which placeholders it holds is decided
# before any value is filled in, and a value that was filled in is not read
# again: a path may itself hold an upper-case word in braces, such as a home
# under a folder named {NAME}, and that word belongs to the path.
cq_fill() {  # <content> <quality> <task-data> <what>
  local content=$1 quality=$2 task_data=$3 what=$4 unknown out=''
  case $content in
    *'{TASK_DATA}'*)
      [ -n "$task_data" ] || die "$what names {TASK_DATA}; pass --task-data <dir>"
      case $task_data in
        /*) ;;
        *) die "--task-data must be an absolute path, found '$task_data'" ;;
      esac ;;
  esac
  unknown=$(printf '%s\n' "$content" | grep -o -E -e '[{][A-Z][A-Z_]*[}]' \
    | grep -v -x -F -e '{QUALITY}' -e '{QUALITY_SCRIPT}' -e '{TASK_DATA}' | sed -n '1p') || true
  [ -z "$unknown" ] || die "$what holds the unknown placeholder $unknown"
  # From one opening brace to the next: what stands before it is copied, and
  # the brace is a placeholder's or a character of the text.
  while :; do
    case $content in
      *'{'*) ;;
      *) break ;;
    esac
    out=$out${content%%'{'*}
    content='{'${content#*'{'}
    case $content in
      '{QUALITY}'*)
        out=$out$quality
        content=${content#'{QUALITY}'} ;;
      '{QUALITY_SCRIPT}'*)
        out=$out$CQ_SELF
        content=${content#'{QUALITY_SCRIPT}'} ;;
      '{TASK_DATA}'*)
        out=$out${task_data%/}
        content=${content#'{TASK_DATA}'} ;;
      *)
        out=$out'{'
        content=${content#'{'} ;;
    esac
  done
  CQ_FILLED=$out$content
}

# Adds to CQ_PENDING one `<use><TAB><from>` line for each use of {QUALITY} in
# a text: `{QUALITY}/<name>` as written, or a bare `{QUALITY}`. <from> names
# the text in a message.
cq_references_pending() {  # <content> <from>
  local use
  while IFS= read -r use; do
    [ -n "$use" ] || continue
    CQ_PENDING="$CQ_PENDING${CQ_PENDING:+$'\n'}$use"$'\t'"$2"
  done <<EOF
$(printf '%s\n' "$1" | grep -o -E -e '[{]QUALITY[}](/[A-Za-z0-9._/-]*)?' | awk '!seen[$0]++' || true)
EOF
}

# Copies into <dir> the level's text itself, every file it names under
# {QUALITY} and every file those name in turn, each once and with its
# placeholders filled so that {QUALITY} is <dir>. The copy of the level's text
# is what check later reads the required items from. Every copy is built
# before the first is written, so a text that names something unusable writes
# nothing. Leaves one `reference=<path>` line per copy in $CQ_TMP/references.
cq_references() {  # <content> <what> <quality-folder> <dir> <task-data> <level>
  local quality=$3 dir=$4 task_data=$5 tab=$'\t' entry name from source text done_names=' '
  cq_tmpdir
  mkdir -p "$CQ_TMP/refs" || die "cannot create a temporary folder"
  : > "$CQ_TMP/references"
  : > "$CQ_TMP/reference-names"
  CQ_PENDING="{QUALITY}/$6.md$tab$2"
  cq_references_pending "$1" "$2"
  while [ -n "$CQ_PENDING" ]; do
    entry=${CQ_PENDING%%$'\n'*}
    if [ "$entry" = "$CQ_PENDING" ]; then
      CQ_PENDING=
    else
      CQ_PENDING=${CQ_PENDING#*$'\n'}
    fi
    name=${entry%%"$tab"*}
    from=${entry#*"$tab"}
    # The name as the text means it: a full stop after it ends a sentence.
    name=${name#'{QUALITY}'}
    name=${name#/}
    while [ "${name%.}" != "$name" ]; do
      name=${name%.}
    done
    case $done_names in
      *" $name "*) continue ;;
    esac
    case $name in
      '') die "$from names {QUALITY} without a file under it, which --references cannot copy" ;;
      .*|*/*) die "$from names {QUALITY}/$name, which is not a file in the quality folder" ;;
    esac
    source=$quality/$name
    [ -f "$source" ] && [ -r "$source" ] \
      || die "$from names {QUALITY}/$name, and '$source' is not a readable file"
    done_names="$done_names$name "
    text=$(cat "$source") || die "cannot read reference file '$source'"
    cq_references_pending "$text" "reference file '$source'"
    cq_fill "$text" "$dir" "$task_data" "reference file '$source'"
    printf '%s\n' "$CQ_FILLED" > "$CQ_TMP/refs/$name"
    printf '%s\n' "$name" >> "$CQ_TMP/reference-names"
  done
  [ -s "$CQ_TMP/reference-names" ] || return 0

  if [ -e "$dir" ] || [ -L "$dir" ]; then
    [ -d "$dir" ] || die "--references '$dir' is not a folder"
    [ "$(cd "$dir" 2>/dev/null && pwd -P)" != "$(cd "$quality" && pwd -P)" ] \
      || die "--references '$dir' is the quality folder itself"
  else
    mkdir -p "$dir" 2>/dev/null || die "cannot create the references folder '$dir'"
  fi
  while IFS= read -r name; do
    if [ -L "$dir/$name" ] || { [ -e "$dir/$name" ] && [ ! -f "$dir/$name" ]; }; then
      die "cannot write the reference file '$dir/$name': something that is not a regular file is in its place"
    fi
    cp "$CQ_TMP/refs/$name" "$dir/$name" 2>/dev/null || die "cannot write the reference file '$dir/$name'"
    printf 'reference=%s\n' "$dir/$name" >> "$CQ_TMP/references"
  done < "$CQ_TMP/reference-names"
}

cmd_render() {
  local file='' level='' task_data='' references='' positional=0
  while [ "$#" -gt 0 ]; do
    case $1 in
      -h|--help) usage; exit 0 ;;
      --task-data)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--task-data requires a folder"
        task_data=$2; shift 2 ;;
      --references)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--references requires a folder"
        references=$2; shift 2 ;;
      -*) die_usage "render: unexpected option '$1'" ;;
      *)
        positional=$((positional + 1))
        case $positional in
          1) file=$1 ;;
          2) level=$1 ;;
          *) die_usage "render: unexpected argument '$1'" ;;
        esac
        shift ;;
    esac
  done
  [ -n "$file" ] && [ -n "$level" ] || die_usage "render needs <instruction-file> <level>"
  case $level in
    off) echo "render=off"; return 0 ;;
    low|standard|high) ;;
    *) die_usage "render: unknown level '$level' (expected off, low, standard or high)" ;;
  esac
  [ -f "$file" ] && [ -r "$file" ] && [ -w "$file" ] \
    || die "instruction file '$file' is not a readable and writable file"

  local present
  for present in low standard high; do
    if fm_brief_heading_present "$file" "# Quality: $present"; then
      echo "render=present $present"
      return 0
    fi
  done

  local quality text_file content named filled sep=''
  cq_quality_abs
  quality=$CQ_QUALITY_ABS
  text_file=$quality/$level.md
  cq_level_text "$text_file" "$level"
  content=$(cat "$CQ_LEVEL_TEXT")
  # {QUALITY} is where the worker reads the files the text names: the quality
  # folder, or the folder that receives their copies.
  named=$quality
  if [ -n "$references" ]; then
    case $references in
      /*) ;;
      *) die "--references must be an absolute path, found '$references'" ;;
    esac
    named=${references%/}
  fi
  cq_fill "$content" "$named" "$task_data" "level text '$text_file'"
  filled=$CQ_FILLED
  if [ -n "$references" ]; then
    cq_references "$content" "level text '$text_file'" "$quality" "$named" "$task_data" "$level"
  fi
  content=$filled

  if [ -s "$file" ]; then
    if [ "$(tail -c 1 "$file" | wc -l | tr -d ' ')" -eq 0 ]; then
      sep=$'\n\n'
    else
      sep=$'\n'
    fi
  fi
  printf '%s%s\n' "$sep" "$content" >> "$file"
  echo "render=added $level"
  [ -z "$references" ] || cat "$CQ_TMP/references"
}

# --- check -----------------------------------------------------------------

# Sets CQ_REQUIRED to the evidence items a level text names on its
# `Evidence items:` line, separated by spaces; empty when it names none.
cq_required_items() {  # <level-text-file> <level>
  local file=$1 count line list item
  CQ_REQUIRED=
  cq_level_text "$file" "$2"
  count=$(grep -c -E -e '^[[:space:]]*([-*+][[:space:]]+)?Evidence items:' "$CQ_LEVEL_TEXT" || true)
  [ "$count" -le 1 ] || die "level text '$file' has $count Evidence items: lines; keep one"
  [ "$count" -eq 1 ] || return 0
  line=$(grep -E -e '^[[:space:]]*([-*+][[:space:]]+)?Evidence items:' "$CQ_LEVEL_TEXT")
  list=${line#*Evidence items:}
  list=$(printf '%s' "$list" | tr ',`' '  ')
  list=${list%.}
  set -f
  for item in $list; do
    item=${item%.}
    case $item in
      ''|-*|*[!a-z0-9-]*) set +f; die "level text '$file': evidence item '$item' must be lowercase letters, digits and hyphens" ;;
      raised) set +f; die "level text '$file': 'raised' is the word of a raise line in the evidence file and cannot name an evidence item" ;;
    esac
    CQ_REQUIRED="$CQ_REQUIRED $item"
  done
  set +f
}

# Prints the evidence items the stored text of a level names, one line. Run
# in a command substitution, so a stored text that cannot be read ends only
# that subshell.
cq_stored_items() {  # <level>
  cq_quality_abs
  cq_required_items "$CQ_QUALITY_ABS/$1.md" "$1"
  printf '%s\n' "$CQ_REQUIRED"
}

# The patch id of the branch diff at <commit>: the diff from its merge base
# with the base commit to it. Prints "none" for an empty diff.
cq_patch_id() {  # <repo> <base-commit> <commit>
  local mb id
  mb=$(git -C "$1" merge-base "$2" "$3" 2>/dev/null) || return 1
  id=$(git -C "$1" diff --no-color --no-ext-diff --no-textconv --no-renames --binary \
        --src-prefix=a/ --dst-prefix=b/ "$mb" "$3" -- | git -C "$1" patch-id --stable | awk '{print $1}') || return 1
  printf '%s\n' "${id:-none}"
}

# A worker that raises its level says so in its evidence file, in a line
# `raised | <reason>`: the word read as an item's is, after an optional list
# marker and in any case. Sets CQ_RAISED to 1 when the file holds such a
# line, and CQ_RAISED_REASON to the reason of the last one that gives one. A
# file that is missing or cannot be read holds none; check reports that file
# itself.
cq_evidence_raise() {  # <evidence-file>
  local line t
  CQ_RAISED=0
  CQ_RAISED_REASON=
  [ -f "$1" ] && [ -r "$1" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}
    cq_trim "$line"
    t=$CQ_TRIMMED
    case $t in
      ''|'#'*) continue ;;
      '- '*|'* '*) t=${t#??} ;;
    esac
    case $t in
      *'|'*) ;;
      *) continue ;;
    esac
    cq_trim "${t%%|*}"
    case $CQ_TRIMMED in
      [rR][aA][iI][sS][eE][dD]) ;;
      *) continue ;;
    esac
    CQ_RAISED=1
    cq_trim "${t#*|}"
    [ -z "$CQ_TRIMMED" ] || CQ_RAISED_REASON=$CQ_TRIMMED
  done < "$1"
}

cmd_check() {
  local evidence='' level='' base='' repo=.
  while [ "$#" -gt 0 ]; do
    case $1 in
      -h|--help) usage; exit 0 ;;
      --level)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--level requires a level"
        level=$2; shift 2 ;;
      --base)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--base requires a ref"
        base=$2; shift 2 ;;
      --repo)
        [ "$#" -ge 2 ] && [ -n "$2" ] || die_usage "--repo requires a folder"
        repo=$2; shift 2 ;;
      -*) die_usage "check: unexpected option '$1'" ;;
      *)
        [ -z "$evidence" ] || die_usage "check: unexpected argument '$1'"
        evidence=$1; shift ;;
    esac
  done
  [ -n "$evidence" ] || die_usage "check needs <evidence-file>"
  [ -n "$level" ] || die_usage "check needs --level <low|standard|high>"
  [ -n "$base" ] || die_usage "check needs --base <ref>"
  cq_is_level "$level" || die_usage "check: unknown level '$level' (expected low, standard or high)"
  cq_git_repo "$repo"

  # A raise makes the task high, whatever level the caller was told at launch.
  cq_evidence_raise "$evidence"
  [ "$CQ_RAISED" -eq 0 ] || level=high

  # The text the worker was given: render --references leaves a copy of the
  # level's text in quality/ beside the task's evidence file, and that copy is
  # read as it stands. Without one, the stored text is read.
  local required head base_commit current text_file stored note=''
  case $evidence in
    */*) text_file=${evidence%/*}/quality/$level.md ;;
    *) text_file=quality/$level.md ;;
  esac
  if [ -e "$text_file" ] || [ -L "$text_file" ]; then
    [ -f "$text_file" ] && [ ! -L "$text_file" ] \
      || die "'$text_file', where the copy of the level text belongs, is not a regular file"
    cq_required_items "$text_file" "$level"
    required=$CQ_REQUIRED
    # An edited copy cannot be told from an older text, so a difference from
    # the stored text is only reported.
    if stored=$(cq_stored_items "$level" 2>/dev/null) && [ "$stored" != "$required" ]; then
      [ -n "$stored" ] || stored=' none'
      note="the stored text for $level names other evidence items (${stored# }) than this copy (${required:- none})"
      note=${note/( /(}
    fi
  else
    cq_quality_abs
    text_file=$CQ_QUALITY_ABS/$level.md
    cq_required_items "$text_file" "$level"
    required=$CQ_REQUIRED
  fi
  head=$(git -C "$repo" rev-parse --verify --quiet 'HEAD^{commit}') || die "'$repo' has no HEAD commit"
  base_commit=$(git -C "$repo" rev-parse --verify --quiet "$base^{commit}") \
    || die "base '$base' is not a commit in '$repo'"
  current=$(cq_patch_id "$repo" "$base_commit" "$head") \
    || die "cannot compute the patch id of HEAD against '$base' (no merge base?)"
  printf 'head=%s\npatch=%s\n' "$head" "$current"
  [ "$CQ_RAISED" -eq 0 ] || printf 'raised=%s\n' "${CQ_RAISED_REASON:-(no reason given)}"
  printf 'text=%s\n' "$text_file"
  [ -z "$note" ] || printf 'note=%s\n' "$note"

  if [ ! -e "$evidence" ] && [ -z "$required" ]; then
    echo "verdict=pass: no evidence required at $level and no evidence file"
    return 0
  fi

  # Parallel arrays: item ids in first-seen order and the last line for each.
  local ids=() kinds=() details=() commits=() bad=()
  local n=0 line t item f2 rest result commit command i found
  if [ -e "$evidence" ]; then
    [ -f "$evidence" ] && [ -r "$evidence" ] || die "evidence file '$evidence' is not a readable file"
    while IFS= read -r line || [ -n "$line" ]; do
      n=$((n + 1))
      line=${line%$'\r'}
      cq_trim "$line"
      t=$CQ_TRIMMED
      case $t in
        ''|'#'*) continue ;;
        '- '*|'* '*) t=${t#??} ;;
      esac
      case $t in
        *'|'*) ;;
        *) bad+=("line=$n unreadable: expected '<item> | <result> | <commit> | <command>' or '<item> | n/a: <reason>'"); continue ;;
      esac
      cq_trim "${t%%|*}"
      item=$(cq_lower "$CQ_TRIMMED")
      rest=${t#*|}
      # A raise line is no item: it set the level above, and needs its reason.
      if [ "$item" = raised ]; then
        cq_trim "$rest"
        [ -n "$CQ_TRIMMED" ] || bad+=("line=$n unreadable: a raise needs a reason, as in 'raised | <reason>'")
        continue
      fi
      case $item in
        ''|-*|*[!a-z0-9-]*) bad+=("line=$n unreadable: item '$item' must be lowercase letters, digits and hyphens"); continue ;;
      esac
      cq_trim "${rest%%|*}"
      f2=$CQ_TRIMMED
      case $(cq_lower "$f2") in
        n/a:*)
          cq_trim "${rest#*[nN]/[aA]:}"
          if [ -z "$CQ_TRIMMED" ]; then
            bad+=("line=$n unreadable: n/a for '$item' needs a reason"); continue
          fi
          result=n/a; commit=; command=$CQ_TRIMMED ;;
        *)
          result=$(cq_lower "$f2")
          case $result in
            pass|fail|stale|unproven) ;;
            *) bad+=("line=$n unreadable: result '$f2' for '$item' (expected pass, fail, stale, unproven or n/a: <reason>)"); continue ;;
          esac
          case $rest in
            *'|'*'|'*) ;;
            *) bad+=("line=$n unreadable: '$item' needs '<result> | <commit> | <command>'"); continue ;;
          esac
          rest=${rest#*|}
          cq_trim "${rest%%|*}"
          commit=$(cq_lower "$CQ_TRIMMED")
          cq_trim "${rest#*|}"
          command=$CQ_TRIMMED
          case $commit in
            *[!0-9a-f]*|'') bad+=("line=$n unreadable: commit '$commit' for '$item' must be a hexadecimal commit id"); continue ;;
          esac
          if [ "${#commit}" -lt 7 ] || [ "${#commit}" -gt 64 ]; then
            bad+=("line=$n unreadable: commit '$commit' for '$item' must be 7 to 64 hexadecimal characters"); continue
          fi
          if [ -z "$command" ]; then
            bad+=("line=$n unreadable: '$item' has no command"); continue
          fi ;;
      esac
      found=-1
      i=0
      while [ "$i" -lt "${#ids[@]}" ]; do
        if [ "${ids[$i]}" = "$item" ]; then
          found=$i
          break
        fi
        i=$((i + 1))
      done
      if [ "$found" -lt 0 ]; then
        found=${#ids[@]}
        ids+=("$item")
      fi
      kinds[found]=$result
      commits[found]=$commit
      details[found]=$command
    done < "$evidence"
  fi

  local fresh=0 failed=0 stale=0 unproven=0 missing=0 na=0 full pid cache=''
  i=0
  while [ "$i" -lt "${#ids[@]}" ]; do
    item=${ids[$i]}
    commit=${commits[$i]}
    case ${kinds[$i]} in
      n/a) na=$((na + 1)); echo "item=$item n/a: ${details[$i]}" ;;
      fail) failed=$((failed + 1)); echo "item=$item failed at $commit: ${details[$i]}" ;;
      stale) stale=$((stale + 1)); echo "item=$item stale at $commit: marked stale by the worker" ;;
      unproven) unproven=$((unproven + 1)); echo "item=$item unproven at $commit: ${details[$i]}" ;;
      pass)
        full=$(git -C "$repo" rev-parse --verify --quiet "$commit^{commit}" 2>/dev/null) || full=
        if [ -z "$full" ]; then
          stale=$((stale + 1))
          echo "item=$item stale at $commit: commit not found or ambiguous"
        else
          pid=$(printf '%s' "$cache" | awk -v c="$full" '$1 == c { print $2; exit }')
          if [ -z "$pid" ]; then
            pid=$(cq_patch_id "$repo" "$base_commit" "$full") || pid=unknown
            cache="$cache$full $pid
"
          fi
          if [ "$pid" = "$current" ]; then
            fresh=$((fresh + 1))
            echo "item=$item fresh at $commit"
          else
            stale=$((stale + 1))
            echo "item=$item stale at $commit: the branch diff changed since this commit"
          fi
        fi ;;
    esac
    i=$((i + 1))
  done

  local req present_id
  for req in $required; do
    present_id=0
    for item in ${ids[@]+"${ids[@]}"}; do
      [ "$item" != "$req" ] || present_id=1
    done
    if [ "$present_id" -eq 0 ]; then
      missing=$((missing + 1))
      echo "item=$req missing"
    fi
  done
  for line in ${bad[@]+"${bad[@]}"}; do
    printf '%s\n' "$line"
  done

  local problems=$((failed + stale + unproven + missing + ${#bad[@]}))
  if [ "$problems" -eq 0 ]; then
    echo "verdict=pass: $fresh fresh, $na n/a"
    return 0
  fi
  echo "verdict=fail: $failed failed, $stale stale, $unproven unproven, $missing missing, ${#bad[@]} unreadable"
  return 1
}

# --- main ------------------------------------------------------------------

[ "$#" -gt 0 ] || die_usage "a subcommand is required"
cmd=$1
shift
case $cmd in
  -h|--help) usage ;;
  resolve) cmd_resolve "$@" ;;
  floor) cmd_floor "$@" ;;
  render) cmd_render "$@" ;;
  check) cmd_check "$@" ;;
  *) die_usage "unknown subcommand '$cmd'" ;;
esac
