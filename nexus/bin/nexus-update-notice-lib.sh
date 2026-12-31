#!/usr/bin/env bash
# nexus-update-notice-lib.sh - the Nexus repeat test for the watched tool update notice, integration point IP5.
#
# bin/fm-tool-update-check.sh sources it when this file exists. Without it,
# that script is exactly upstream's.
#
# Opt-in per home, by one of two presence flags in the home's config folder
# (under FM_CONFIG_OVERRIDE when that is set), the way Firstmate's own opt-in
# flags work. Without either, loading stops before any hook is defined and the
# check stays exactly upstream's. Deleting a flag turns its part off again.
#   nexus-update-notice-dedupe   the repeat test, described from here on
#   nexus-daily-updates          the switch of the daily updates, which install
#                                the axi tools' new versions themselves: an
#                                "update available" for one of those tools is
#                                taken out of the report, and nothing else is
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
#   - Its own record, state/.tool-updates-nexus, kept beside upstream's
#     state/.tool-updates. It never changes upstream's record or its format. Its
#     record counts only while upstream's record still holds the finding text it
#     was written with. If upstream's record was removed or rewritten, or was
#     written by a copy without this file, upstream's test applies unchanged.
#
# Hooks in bin/fm-tool-update-check.sh, each marked nexus:IP5:
#   nexus_notice_emit <finding>  in emit(), once for every finding
#   nexus_notice_news            in the repeat decision; true when news
#   nexus_notice_record          after upstream records a finished sweep
#
# It reads upstream's FINDINGS, RECORD and RECORD_REPORTED. It writes only
# FINDINGS, and only to take out the finding it was just given. It is sourced,
# never run: --help prints this summary.
#
# Regression tests: nexus/tests/update-notice-repeat.test.sh.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h|--help)
      cat <<'EOF'
nexus-update-notice-lib.sh - Nexus repeat test for bin/fm-tool-update-check.sh (IP5).

Sourced by bin/fm-tool-update-check.sh when present; never run on its own.
Active only in a home with the presence flag config/nexus-update-notice-dedupe.
While an update is held, a report that changed only in its probe failure
lines is not announced again. Its record is state/.tool-updates-nexus.
In a home with config/nexus-daily-updates, which installs the axi tools' new
versions itself, their "update available" is left out of the report.
EOF
      exit 0
      ;;
    *)
      printf 'nexus-update-notice-lib.sh: sourced by bin/fm-tool-update-check.sh, not run; see --help\n' >&2
      exit 2
      ;;
  esac
fi

# The tools the daily updates install, while that switch is on.
NEXUS_NOTICE_KEPT=
# shellcheck source=nexus/bin/nexus-daily-updates-lib.sh
if . "${BASH_SOURCE[0]%/*}/nexus-daily-updates-lib.sh" 2>/dev/null &&
  nexus_daily_on "${FM_CONFIG_OVERRIDE:-${FM_HOME:-}/config}"; then
  NEXUS_NOTICE_KEPT=$NEXUS_DAILY_TOOLS
fi

# nexus_notice_leave_out <finding>: takes the finding just added out of
# upstream's list when it announces a version the daily updates install.
nexus_notice_leave_out() {
  case " $NEXUS_NOTICE_KEPT " in *" ${1%% *} "*) ;; *) return 1 ;; esac
  case "$1" in "${1%% *} update available"*) ;; *) return 1 ;; esac
  FINDINGS=${FINDINGS%"$1"}
  FINDINGS=${FINDINGS%"; "}
}

# Without the repeat test's flag, loading stops here: the hooks stay inert, or
# do nothing but leave out what the daily updates install.
NEXUS_NOTICE_FLAG="${FM_CONFIG_OVERRIDE:-${FM_HOME:-}/config}/nexus-update-notice-dedupe"
if [ ! -e "$NEXUS_NOTICE_FLAG" ]; then
  [ -n "$NEXUS_NOTICE_KEPT" ] || return 1
  nexus_notice_emit() { nexus_notice_leave_out "$1" || true; }
  nexus_notice_news() { return 0; }
  nexus_notice_record() { return 0; }
  return 0
fi

NEXUS_NOTICE_SCHEMA=nexus-tool-updates-v1
NEXUS_NOTICE_RECORD=${RECORD:+$RECORD-nexus}

# This sweep's findings, one per newline-terminated line, split by kind.
NEXUS_NOTICE_STABLE=
NEXUS_NOTICE_FAILED=
NEXUS_NOTICE_CARRIED=
NEXUS_NOTICE_NEW_FAILURE=0
# The previous sweep's, read from this file's record.
NEXUS_NOTICE_PRIOR_HELD=
NEXUS_NOTICE_PRIOR_CARRIED=
NEXUS_NOTICE_PRIOR_FAILED=
NEXUS_NOTICE_SETTLED=0

# A line saying a probe was incomplete or failed. A tool name never holds a
# space (upstream validates it), so the first word of a per-tool finding is its
# tool.
nexus_notice_failure_line() {
  case "$1" in
    'check incomplete: '*|"${1%% *} check failed: "*) return 0 ;;
  esac
  return 1
}

# Hook: called by emit() with the finding exactly as upstream flattened it.
nexus_notice_emit() {
  ! nexus_notice_leave_out "$1" || return 0
  if nexus_notice_failure_line "$1"; then
    NEXUS_NOTICE_FAILED="$NEXUS_NOTICE_FAILED$1"$'\n'
  else
    NEXUS_NOTICE_STABLE="$NEXUS_NOTICE_STABLE$1"$'\n'
  fi
}

# True when the newline-terminated list $2 holds the exact line $1.
nexus_notice_listed() {
  case $'\n'"$2" in
    *$'\n'"$1"$'\n'*) return 0 ;;
  esac
  return 1
}

nexus_notice_read() {
  local line first=1 bound=0 reported='' held='' carried='' failed=''
  [ -n "$NEXUS_NOTICE_RECORD" ] && [ -f "$NEXUS_NOTICE_RECORD" ] || return 0
  while IFS= read -r line; do
    if [ "$first" = 1 ]; then
      first=0
      [ "$line" = "$NEXUS_NOTICE_SCHEMA" ] || return 0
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
  done < "$NEXUS_NOTICE_RECORD"
  # Valid only beside the upstream record it was written with.
  [ "$bound" = 1 ] && [ "$reported" = "${RECORD_REPORTED-}" ] || return 0
  NEXUS_NOTICE_PRIOR_HELD=$held
  NEXUS_NOTICE_PRIOR_CARRIED=$carried
  NEXUS_NOTICE_PRIOR_FAILED=$failed
}

# Read the record once and work out which held findings this sweep carries.
nexus_notice_settle() {
  local item
  [ "$NEXUS_NOTICE_SETTLED" = 0 ] || return 0
  NEXUS_NOTICE_SETTLED=1
  nexus_notice_read
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    nexus_notice_listed "$item" "$NEXUS_NOTICE_PRIOR_FAILED" || { NEXUS_NOTICE_NEW_FAILURE=1; break; }
  done <<< "$NEXUS_NOTICE_FAILED"
  [ -n "$NEXUS_NOTICE_FAILED" ] || return 0
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    nexus_notice_listed "$item" "$NEXUS_NOTICE_STABLE" && continue
    nexus_notice_listed "$item" "$NEXUS_NOTICE_CARRIED" && continue
    if [ "$NEXUS_NOTICE_NEW_FAILURE" = 1 ] || nexus_notice_listed "$item" "$NEXUS_NOTICE_PRIOR_CARRIED"; then
      NEXUS_NOTICE_CARRIED="$NEXUS_NOTICE_CARRIED$item"$'\n'
    fi
  done <<< "$NEXUS_NOTICE_PRIOR_HELD"
}

# Hook: asked only after upstream found the report changed. Not news when
# something is held, no failure line is new, and the held stable findings are
# exactly the ones held before: then the change was a failure line going away or
# a hidden finding coming back.
nexus_notice_news() {
  local item held
  nexus_notice_settle
  held="$NEXUS_NOTICE_STABLE$NEXUS_NOTICE_CARRIED"
  [ -n "$held" ] && [ "$NEXUS_NOTICE_NEW_FAILURE" = 0 ] || return 0
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    nexus_notice_listed "$item" "$NEXUS_NOTICE_PRIOR_HELD" || return 0
  done <<< "$held"
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    nexus_notice_listed "$item" "$held" || return 0
  done <<< "$NEXUS_NOTICE_PRIOR_HELD"
  return 1
}

nexus_notice_record_lines() {
  local key=$1 item
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    printf '%s=%s\n' "$key" "$item"
  done <<< "$2"
}

# Hook: called after upstream wrote its record for a finished sweep. Written
# after the report like upstream's, so a lost write costs at most a repeated
# report, never a missed one.
nexus_notice_record() {
  local tmp
  [ -n "$NEXUS_NOTICE_RECORD" ] || return 1
  nexus_notice_settle
  tmp=$(mktemp "$NEXUS_NOTICE_RECORD.XXXXXX" 2>/dev/null) || return 1
  chmod 0600 "$tmp" 2>/dev/null || { rm -f -- "$tmp"; return 1; }
  {
    printf '%s\n' "$NEXUS_NOTICE_SCHEMA"
    printf 'reported=%s\n' "${FINDINGS-}"
    nexus_notice_record_lines held "$NEXUS_NOTICE_STABLE"
    nexus_notice_record_lines carried "$NEXUS_NOTICE_CARRIED"
    nexus_notice_record_lines failed "$NEXUS_NOTICE_FAILED"
  } > "$tmp" || { rm -f -- "$tmp"; return 1; }
  mv -f -- "$tmp" "$NEXUS_NOTICE_RECORD" || { rm -f -- "$tmp"; return 1; }
  return 0
}
