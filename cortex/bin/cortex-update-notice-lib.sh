#!/usr/bin/env bash
# cortex-update-notice-lib.sh - the Cortex repeat test for the watched tool update notice, integration point IP5.
#
# bin/fm-tool-update-check.sh sources it when this file exists. Without it,
# that script is exactly upstream's.
#
# Opt-in per home. It takes effect only when the home has the presence flag
# config/cortex-update-notice-dedupe (under FM_CONFIG_OVERRIDE when that is
# set), the way Firstmate's own opt-in flags work. Without the flag, loading
# stops before any hook is defined and the check stays exactly upstream's.
# Deleting the flag turns the fix off again.
#
# Upstream decides whether a report is news by comparing its whole finding text
# with the last report's. When a probe failure comes and goes, that text changes,
# so an update that was already announced looks new each time the probe answers
# again. Examples: an origin that cannot be reached for one sweep, or a sweep that
# runs out of time before a tool.
#
# This file adds one exception to upstream's test, and nothing else. While a
# stable finding is held, a report is not news when it changed only because a
# failure line went away, or because a finding that a failed probe had hidden
# came back. Every other change is still reported as upstream reports it. A new
# stable finding, a stable finding that went away, and a new failure line all
# count. The report line itself is never touched.
#
# What it owns:
#   - Classifying each finding. A stable finding is an available update, an
#     update not in effect, or a registry or budget notice. A probe failure is
#     `check incomplete: ...` or `<tool> check failed: ...`.
#   - Carrying a held stable finding that a newly failing probe may be hiding.
#     It stays held until a sweep omits it with no failure line, or with only
#     failure lines the previous sweep already had.
#   - Its own record, state/.tool-updates-cortex, kept beside upstream's
#     state/.tool-updates. It never changes upstream's record or its format. Its
#     record counts only while upstream's record still holds the finding text it
#     was written with. If upstream's record was removed or rewritten, or was
#     written by a copy without this file, upstream's test applies unchanged.
#
# Hooks in bin/fm-tool-update-check.sh, each marked cortex:IP5:
#   cortex_notice_emit <finding>  in emit(), once for every finding
#   cortex_notice_news            in the repeat decision; true when news
#   cortex_notice_record          after upstream records a finished sweep
#
# It reads upstream's FINDINGS, RECORD and RECORD_REPORTED and writes none of
# them. It is sourced, never run: --help prints this summary.
#
# Regression tests: cortex/tests/update-notice-repeat.test.sh.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h|--help)
      cat <<'EOF'
cortex-update-notice-lib.sh - Cortex repeat test for bin/fm-tool-update-check.sh (IP5).

Sourced by bin/fm-tool-update-check.sh when present; never run on its own.
Active only in a home with the presence flag config/cortex-update-notice-dedupe.
While an update is held, a report that changed only in its probe failure
lines is not announced again. Its record is state/.tool-updates-cortex.
EOF
      exit 0
      ;;
    *)
      printf 'cortex-update-notice-lib.sh: sourced by bin/fm-tool-update-check.sh, not run; see --help\n' >&2
      exit 2
      ;;
  esac
fi

# Without the opt-in flag, loading stops here and the hooks stay inert.
CORTEX_NOTICE_FLAG="${FM_CONFIG_OVERRIDE:-${FM_HOME:-}/config}/cortex-update-notice-dedupe"
[ -e "$CORTEX_NOTICE_FLAG" ] || return 1

CORTEX_NOTICE_SCHEMA=cortex-tool-updates-v1
CORTEX_NOTICE_RECORD=${RECORD:+$RECORD-cortex}

# This sweep's findings, one per newline-terminated line, split by kind.
CORTEX_NOTICE_STABLE=
CORTEX_NOTICE_FAILED=
CORTEX_NOTICE_CARRIED=
CORTEX_NOTICE_NEW_FAILURE=0
# The previous sweep's, read from this file's record.
CORTEX_NOTICE_PRIOR_HELD=
CORTEX_NOTICE_PRIOR_CARRIED=
CORTEX_NOTICE_PRIOR_FAILED=
CORTEX_NOTICE_SETTLED=0

# A line saying a probe was incomplete or failed. A tool name never holds a
# space (upstream validates it), so the first word of a per-tool finding is its
# tool.
cortex_notice_failure_line() {
  case "$1" in
    'check incomplete: '*|"${1%% *} check failed: "*) return 0 ;;
  esac
  return 1
}

# Hook: called by emit() with the finding exactly as upstream flattened it.
cortex_notice_emit() {
  if cortex_notice_failure_line "$1"; then
    CORTEX_NOTICE_FAILED="$CORTEX_NOTICE_FAILED$1"$'\n'
  else
    CORTEX_NOTICE_STABLE="$CORTEX_NOTICE_STABLE$1"$'\n'
  fi
}

# True when the newline-terminated list $2 holds the exact line $1.
cortex_notice_listed() {
  case $'\n'"$2" in
    *$'\n'"$1"$'\n'*) return 0 ;;
  esac
  return 1
}

cortex_notice_read() {
  local line first=1 bound=0 reported='' held='' carried='' failed=''
  [ -n "$CORTEX_NOTICE_RECORD" ] && [ -f "$CORTEX_NOTICE_RECORD" ] || return 0
  while IFS= read -r line; do
    if [ "$first" = 1 ]; then
      first=0
      [ "$line" = "$CORTEX_NOTICE_SCHEMA" ] || return 0
      continue
    fi
    case "$line" in
      reported=*) reported=${line#reported=}; bound=1 ;;
      held=*) held="$held${line#held=}"$'\n' ;;
      carried=*)
        held="$held${line#carried=}"$'\n'
        carried="$carried${line#carried=}"$'\n'
        ;;
      failed=*) failed="$failed${line#failed=}"$'\n' ;;
    esac
  done < "$CORTEX_NOTICE_RECORD"
  # Valid only beside the upstream record it was written with.
  [ "$bound" = 1 ] && [ "$reported" = "${RECORD_REPORTED-}" ] || return 0
  CORTEX_NOTICE_PRIOR_HELD=$held
  CORTEX_NOTICE_PRIOR_CARRIED=$carried
  CORTEX_NOTICE_PRIOR_FAILED=$failed
}

# Read the record once and work out which held findings this sweep carries.
cortex_notice_settle() {
  local item
  [ "$CORTEX_NOTICE_SETTLED" = 0 ] || return 0
  CORTEX_NOTICE_SETTLED=1
  cortex_notice_read
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    cortex_notice_listed "$item" "$CORTEX_NOTICE_PRIOR_FAILED" || { CORTEX_NOTICE_NEW_FAILURE=1; break; }
  done <<< "$CORTEX_NOTICE_FAILED"
  [ -n "$CORTEX_NOTICE_FAILED" ] || return 0
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    cortex_notice_listed "$item" "$CORTEX_NOTICE_STABLE" && continue
    cortex_notice_listed "$item" "$CORTEX_NOTICE_CARRIED" && continue
    if [ "$CORTEX_NOTICE_NEW_FAILURE" = 1 ] || cortex_notice_listed "$item" "$CORTEX_NOTICE_PRIOR_CARRIED"; then
      CORTEX_NOTICE_CARRIED="$CORTEX_NOTICE_CARRIED$item"$'\n'
    fi
  done <<< "$CORTEX_NOTICE_PRIOR_HELD"
}

# Hook: asked only after upstream found the report changed. Not news when
# something is held, no failure line is new, and the held stable findings are
# exactly the ones held before: then the change was a failure line going away or
# a hidden finding coming back.
cortex_notice_news() {
  local item held
  cortex_notice_settle
  held="$CORTEX_NOTICE_STABLE$CORTEX_NOTICE_CARRIED"
  [ -n "$held" ] && [ "$CORTEX_NOTICE_NEW_FAILURE" = 0 ] || return 0
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    cortex_notice_listed "$item" "$CORTEX_NOTICE_PRIOR_HELD" || return 0
  done <<< "$held"
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    cortex_notice_listed "$item" "$held" || return 0
  done <<< "$CORTEX_NOTICE_PRIOR_HELD"
  return 1
}

cortex_notice_record_lines() {
  local key=$1 item
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    printf '%s=%s\n' "$key" "$item"
  done <<< "$2"
}

# Hook: called after upstream wrote its record for a finished sweep. Written
# after the report like upstream's, so a lost write costs at most a repeated
# report, never a missed one.
cortex_notice_record() {
  local tmp
  [ -n "$CORTEX_NOTICE_RECORD" ] || return 1
  cortex_notice_settle
  tmp=$(mktemp "$CORTEX_NOTICE_RECORD.XXXXXX" 2>/dev/null) || return 1
  chmod 0600 "$tmp" 2>/dev/null || { rm -f -- "$tmp"; return 1; }
  {
    printf '%s\n' "$CORTEX_NOTICE_SCHEMA"
    printf 'reported=%s\n' "${FINDINGS-}"
    cortex_notice_record_lines held "$CORTEX_NOTICE_STABLE"
    cortex_notice_record_lines carried "$CORTEX_NOTICE_CARRIED"
    cortex_notice_record_lines failed "$CORTEX_NOTICE_FAILED"
  } > "$tmp" || { rm -f -- "$tmp"; return 1; }
  mv -f -- "$tmp" "$CORTEX_NOTICE_RECORD" || { rm -f -- "$tmp"; return 1; }
  return 0
}
