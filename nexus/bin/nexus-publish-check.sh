#!/usr/bin/env bash
# cortex-publish-check.sh - refuse private or secret material in outgoing commits.
#
# Owns: the publish check of the private layer. cortex/docs/private-layer.md
# owns where it sits among the four layers that keep private material out of
# public history; this header owns the exact rules.
#
# Usage:
#   cortex-publish-check.sh [options] [--] <revision>...
#   cortex-publish-check.sh --help
#
# <revision>... selects the outgoing commits exactly as git rev-list does, for
# example <base>..<head>, or <head> --not --remotes. Put -- before revisions
# that start with a dash.
#
# Options:
#   -C <repo>          the repository to read (default: the current directory)
#   --public           run only the checks that need no private list: skip the
#                      deny list without looking for a private layer (for CI)
#   --private <dir>    the private folder whose publish-denylist to read,
#                      instead of looking for a home's pointer
#   --upstream <ref>   upstream's history: commits reachable from <ref> are
#                      already public and are not checked, and a link that
#                      <ref>'s tree has at the same path with the same target
#                      counts as upstream's. May be repeated.
#
# Every outgoing commit is checked for what it introduces: against its parent,
# against the empty tree for a root commit, and for a merge only what differs
# from every parent. A commit is refused when it:
#   1. adds or changes a path under config/, data/, state/ or projects/ (or a
#      top-level entry with one of those names);
#   2. adds or changes a symbolic link under .agents/skills/ that no
#      --upstream tree has at the same path with the same target (without
#      --upstream, no link counts as upstream's);
#   3. contains a word from the private deny list in an added line, an added
#      path name, its message, or its author or committer identity;
#   4. matches a secret pattern in an added line or its message.
# Added lines are read with binary files treated as text.
#
# The deny list is <private>/publish-denylist: one word or phrase per line,
# matched case-insensitively as a whole word (ASCII letters, digits and '_'
# are word characters); blank lines and lines starting with '#' are ignored.
# Without --private, the private folder is the one named by the first pointer
# file config/cortex-private found in: the repository's top level, its main
# copy (the folder holding the shared .git), or the home whose projects/ folder
# holds that main copy. No pointer means no private layer: the deny list is
# skipped and the report says so. A pointer that does not resolve, by the rules
# of cortex-private-lib.sh, is an error.
#
# Output: one line per finding, never the matched secret text, then a summary.
# Exit status: 0 nothing refused, 1 refused, 2 usage or configuration error.
set -u

PROG=cortex-publish-check.sh
POINTER_REL=config/cortex-private

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [ ! -f "$SCRIPT_DIR/cortex-private-lib.sh" ]; then
  echo "$PROG: missing $SCRIPT_DIR/cortex-private-lib.sh, which reads the pointer" >&2
  exit 2
fi
# shellcheck source=cortex/bin/cortex-private-lib.sh
. "$SCRIPT_DIR/cortex-private-lib.sh"

# name<TAB>extended regular expression. Patterns avoid \b so every grep agrees.
SECRET_RULES='private-key	-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----
aws-access-key-id	(^|[^A-Za-z0-9])(AKIA|ASIA)[A-Z0-9]{16}([^A-Za-z0-9]|$)
github-token	(^|[^A-Za-z0-9_])gh[pousr]_[A-Za-z0-9]{36,}
github-fine-grained-token	github_pat_[A-Za-z0-9_]{22,}
gitlab-token	glpat-[A-Za-z0-9_-]{20,}
slack-token	(^|[^A-Za-z0-9])xox[abposr]-[A-Za-z0-9-]{10,}
slack-webhook	hooks\.slack\.com/services/T[A-Za-z0-9]+/B[A-Za-z0-9]+/[A-Za-z0-9]+
google-api-key	AIza[0-9A-Za-z_-]{35}
stripe-live-key	(sk|rk)_live_[0-9A-Za-z]{20,}
anthropic-api-key	sk-ant-[A-Za-z0-9_-]{20,}
openai-api-key	sk-(proj|svcacct|admin)-[A-Za-z0-9_-]{20,}
npm-token	(^|[^A-Za-z0-9_])npm_[A-Za-z0-9]{36}'

usage() {
  sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
}

die() {
  echo "$PROG: $*" >&2
  exit 2
}

say() {
  echo "$PROG: $*"
}

REPO=.
PUBLIC=0
PRIVATE_ARG=
UPSTREAM=()
REVS=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    -C)
      [ "$#" -ge 2 ] || die "-C needs a repository"
      REPO=$2
      shift 2
      ;;
    --public)
      PUBLIC=1
      shift
      ;;
    --private)
      [ "$#" -ge 2 ] || die "--private needs a directory"
      PRIVATE_ARG=$2
      shift 2
      ;;
    --upstream)
      [ "$#" -ge 2 ] || die "--upstream needs a ref"
      UPSTREAM+=("$2")
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      shift
      REVS+=("$@")
      break
      ;;
    -*) die "unknown option $1 (put -- before revisions that start with a dash)" ;;
    *)
      REVS+=("$1")
      shift
      ;;
  esac
done
[ "${#REVS[@]}" -gt 0 ] || die "no revisions given (see --help)"
[ "$PUBLIC" = 0 ] || [ -z "$PRIVATE_ARG" ] || die "--public and --private exclude each other"

export LC_ALL=C
unset GIT_DIFF_OPTS GIT_EXTERNAL_DIFF
git_() {
  git -C "$REPO" -c core.quotePath=false "$@"
}
git_ rev-parse --git-dir > /dev/null 2>&1 || die "$REPO is not a git repository"

# --- the private layer -------------------------------------------------------

physical_dir() {
  (CDPATH='' cd -- "$1" 2>/dev/null && pwd -P)
}

# find_pointer: print the first pointer file of a home that owns this repository.
find_pointer() {
  local top='' common='' main='' parent='' candidate=''
  top=$(git_ rev-parse --show-toplevel 2>/dev/null) || top=
  common=$(git_ rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || common=
  case "$common" in
    */.git) main=${common%/.git} ;;
  esac
  parent=
  if [ -n "$main" ]; then
    parent=$(dirname "$main")
    if [ "$(basename "$parent")" = projects ]; then
      parent=$(dirname "$parent")
    else
      parent=
    fi
  fi
  for candidate in "$top" "$main" "$parent"; do
    [ -n "$candidate" ] || continue
    if [ -e "$candidate/$POINTER_REL" ] || [ -L "$candidate/$POINTER_REL" ]; then
      printf '%s\n' "$candidate/$POINTER_REL"
      return 0
    fi
  done
  return 1
}

DENYLIST=
DENY_NOTE=
if [ "$PUBLIC" = 1 ]; then
  DENY_NOTE="deny list: skipped (public mode)"
else
  private=
  if [ -n "$PRIVATE_ARG" ]; then
    private=$(physical_dir "$PRIVATE_ARG") || die "$PRIVATE_ARG is not a directory"
  elif pointer=$(find_pointer); then
    cortex_private_resolve "$pointer" || die "$CORTEX_PRIVATE_LIB_REASON"
    private=$CORTEX_PRIVATE_LIB_PATH
  fi
  if [ -z "$private" ]; then
    DENY_NOTE="deny list: skipped (no private layer found)"
  elif [ ! -e "$private/publish-denylist" ]; then
    DENY_NOTE="deny list: skipped ($private has no publish-denylist)"
  elif [ ! -f "$private/publish-denylist" ] || [ ! -r "$private/publish-denylist" ]; then
    die "$private/publish-denylist is not a readable file"
  else
    DENYLIST="$private/publish-denylist"
  fi
fi

# --- the outgoing commits ----------------------------------------------------

EXCLUDE_UPSTREAM=()
for ref in ${UPSTREAM[@]+"${UPSTREAM[@]}"}; do
  sha=$(git_ rev-parse --verify --quiet "$ref^{commit}") || die "--upstream $ref is not a commit"
  EXCLUDE_UPSTREAM+=("^$sha")
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/cortex-publish-check.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$WORK"' EXIT

# Upstream exclusions come first: a --not among the given revisions flips only
# the revisions after it.
if ! git_ rev-list --reverse ${EXCLUDE_UPSTREAM[@]+"${EXCLUDE_UPSTREAM[@]}"} "${REVS[@]}" > "$WORK/commits" 2> "$WORK/rev-list.err"; then
  die "git rev-list refused the revisions: $(head -n 1 "$WORK/rev-list.err")"
fi
if grep -Evq '^[0-9a-f]{40}([0-9a-f]{24})?$' "$WORK/commits"; then
  die "the revisions select something other than commits"
fi
COUNT=$(wc -l < "$WORK/commits" | tr -d ' ')

# Upstream's links: "<target blob><TAB><path>" for every symbolic link.
: > "$WORK/upstream-links"
for ref in ${UPSTREAM[@]+"${UPSTREAM[@]}"}; do
  git_ ls-tree -r --full-tree "$ref" -- .agents/skills |
    awk -F '\t' '{ split($1, m, " "); if (m[1] == "120000") print m[3] "\t" $2 }' >> "$WORK/upstream-links"
done

EMPTY_TREE=$(git_ hash-object -t tree /dev/null)

# raw_entries <from> <to>: "<status><TAB><new mode><TAB><new blob><TAB><path>"
# for every entry the diff adds, changes or retypes.
raw_entries() {
  git_ diff-tree -r --no-renames --no-relative --no-abbrev --raw "$1" "$2" |
    awk -F '\t' '{
      split($1, m, " ")
      if (m[5] == "D") next
      path = substr($0, length($1) + 2)
      print m[5] "\t" m[2] "\t" m[4] "\t" path
    }'
}

# added_lines <from> <to>: "<path><TAB><line><TAB><text>" for every added line.
# Hunk lengths are counted, so an added line is never mistaken for a header.
added_lines() {
  git_ diff-tree -r -p -U0 --no-renames --no-relative --text --no-color --no-ext-diff \
    --no-textconv --src-prefix=a/ --dst-prefix=b/ "$1" "$2" |
    tr -d '\000' |
    awk '
      inhunk {
        c = substr($0, 1, 1)
        if (c == "+") { print path "\t" ln "\t" substr($0, 2); ln++; rn-- }
        else if (c == "-") { ro-- }
        else if (c == " ") { ro--; rn--; ln++ }
        if (ro <= 0 && rn <= 0) inhunk = 0
        next
      }
      /^diff --git / { path = ""; next }
      /^\+\+\+ / {
        p = substr($0, 5)
        if (p == "/dev/null") path = ""
        else if (substr(p, 1, 2) == "b/") path = substr(p, 3)
        else if (substr(p, 1, 3) == "\"b/") path = "\"" substr(p, 4)
        else path = p
        next
      }
      /^@@ / {
        h = $0
        sub(/^@@ -/, "", h)
        split(h, part, " ")
        o = part[1]
        n = substr(part[2], 2)
        if (index(o, ",")) { split(o, oa, ","); ro = oa[2] + 0 } else ro = 1
        if (index(n, ",")) { split(n, na, ","); ln = na[1] + 0; rn = na[2] + 0 } else { ln = n + 0; rn = 1 }
        inhunk = (ro > 0 || rn > 0)
        next
      }
    '
}

# intersect <key-from-field> <file>...: the records of the first file whose
# key (the line from that tab-separated field on) is in every file.
intersect() {
  local from=$1 f
  shift
  for f in "$@"; do
    [ -s "$f" ] || return 0
  done
  awk -F '\t' -v from="$from" -v files="$#" '
    function key(   k, i) {
      k = $from
      for (i = from + 1; i <= NF; i++) k = k "\t" $i
      return k
    }
    FNR == 1 { fi++ }
    {
      k = key()
      if (last[k] != fi) { count[k]++; last[k] = fi }
      if (fi == 1) { rec[++nrec] = $0; recKey[nrec] = k }
    }
    END { for (i = 1; i <= nrec; i++) if (count[recKey[i]] == files) print rec[i] }
  ' "$@"
}

: > "$WORK/entries"
: > "$WORK/lines"
while IFS= read -r commit; do
  short=${commit:0:12}
  parents=$(git_ rev-list --parents -n 1 "$commit")
  set -f
  # shellcheck disable=SC2086 # the parent list is space-separated hashes
  set -- $parents
  set +f
  shift
  [ "$#" -gt 0 ] || set -- "$EMPTY_TREE"
  i=0
  raw_files=()
  line_files=()
  for parent in "$@"; do
    i=$((i + 1))
    raw_entries "$parent" "$commit" > "$WORK/raw.$i"
    added_lines "$parent" "$commit" > "$WORK/add.$i"
    raw_files+=("$WORK/raw.$i")
    line_files+=("$WORK/add.$i")
  done
  if [ "$i" -eq 1 ]; then
    cp "$WORK/raw.1" "$WORK/raw"
    cp "$WORK/add.1" "$WORK/add"
  else
    intersect 2 "${raw_files[@]}" > "$WORK/raw"
    intersect 1 "${line_files[@]}" > "$WORK/add"
  fi
  awk -F '\t' -v c="$short" '{ print c "\t" $0 }' "$WORK/raw" >> "$WORK/entries"
  # Scanned text: kind, commit, where, text.
  {
    awk -F '\t' -v c="$short" '$1 == "A" { print "name\t" c "\tpath " $4 "\t" $4 }' "$WORK/raw"
    awk -F '\t' -v c="$short" '{
      t = $0
      sub(/^[^\t]*\t[^\t]*\t/, "", t)
      print "file\t" c "\t" $1 ":" $2 "\t" t
    }' "$WORK/add"
    git_ log -1 --no-show-signature --format='%an <%ae>%x09%cn <%ce>' "$commit" |
      awk -F '\t' -v c="$short" '{ print "identity\t" c "\tcommit author\t" $1; print "identity\t" c "\tcommit committer\t" $2 }'
    git_ log -1 --no-show-signature --format='%B' "$commit" | tr -d '\000' |
      awk -v c="$short" '{ print "message\t" c "\tcommit message line " NR "\t" $0 }'
  } >> "$WORK/lines"
done < "$WORK/commits"

# --- the four checks ---------------------------------------------------------

: > "$WORK/findings"

awk -F '\t' '
  {
    p = $5
    if (substr(p, 1, 1) == "\"") p = substr(p, 2)
    if (p ~ /^(config|data|state|projects)(\/|"?$)/) {
      verb = ($2 == "A") ? "adds" : "changes"
      print "refused: " $1 " " verb " private path " $5
    }
  }
' "$WORK/entries" >> "$WORK/findings"

awk -F '\t' '
  FILENAME == ARGV[1] { upstream[$0] = 1; next }
  {
    p = $5
    if (substr(p, 1, 1) == "\"") p = substr(p, 2)
    if ($3 == "120000" && p ~ /^\.agents\/skills\// && !(($4 "\t" $5) in upstream)) {
      print "refused: " $1 " adds link " $5 " that upstream does not have"
    }
  }
' "$WORK/upstream-links" "$WORK/entries" >> "$WORK/findings"

cut -f 4- "$WORK/lines" > "$WORK/text"

# report <label> <kinds-regex> < line numbers: one finding per matched line.
report() {
  cat > "$WORK/hits"
  [ -s "$WORK/hits" ] || return 0
  awk -F '\t' -v label="$1" -v kinds="$2" '
    FILENAME == ARGV[1] { hit[$1] = 1; next }
    (FNR in hit) && $1 ~ kinds { print "refused: " $2 " " $3 ": " label }
  ' "$WORK/hits" "$WORK/lines" >> "$WORK/findings"
}

DENY_COUNT=0
if [ -n "$DENYLIST" ]; then
  while IFS= read -r word || [ -n "$word" ]; do
    word=$(printf '%s' "$word" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    case "$word" in '' | '#'*) continue ;; esac
    DENY_COUNT=$((DENY_COUNT + 1))
    grep -n -a -i -w -F -e "$word" "$WORK/text" | cut -d : -f 1 |
      report "private word '$word' (deny list)" '.'
  done < "$DENYLIST"
  DENY_NOTE="deny list: $DENY_COUNT entries from $DENYLIST"
fi

while IFS="	" read -r rule regex; do
  grep -n -a -E -e "$regex" "$WORK/text" | cut -d : -f 1 |
    report "secret pattern $rule" '^(file|message)$'
done <<EOF
$SECRET_RULES
EOF

# --- the report --------------------------------------------------------------

say "$DENY_NOTE"
REFUSED=$(wc -l < "$WORK/findings" | tr -d ' ')
if [ "$REFUSED" -gt 0 ]; then
  sed "s/^/$PROG: /" "$WORK/findings"
  BAD=$(awk '{ print $2 }' "$WORK/findings" | sort -u | wc -l | tr -d ' ')
  say "refused: $REFUSED findings in $BAD of $COUNT commits"
  exit 1
fi
if [ "$PUBLIC" = 1 ] || [ -z "$DENYLIST" ]; then
  say "ok: $COUNT commits checked (paths, links, secrets)"
else
  say "ok: $COUNT commits checked (paths, links, deny list, secrets)"
fi
exit 0
