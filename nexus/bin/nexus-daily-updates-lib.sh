#!/usr/bin/env bash
# nexus-daily-updates-lib.sh - the names the daily updates share with the scripts that read them.
#
# Sourced by nexus-daily-updates.sh, which runs the daily updates, by
# nexus-axi-update.sh, by nexus-status.sh, which reports them, and by
# nexus-update-notice-lib.sh, which keeps the watched tool notice quiet about
# the tools they update. nexus/docs/daily-updates.md describes the whole.
#
#   NEXUS_DAILY_TOOLS      the axi tools the daily updates keep at their
#                          newest version; each name is the npm package, the
#                          command and the folder npm installs it in
#   NEXUS_DAILY_CHECK      the id of the watcher check, state/<id>.check.sh
#   NEXUS_DAILY_PARTS      the parts of a run, in the order they run
#   nexus_daily_on <config-dir>
#                          true while the home has the switch
#                          config/nexus-daily-updates
#   nexus_daily_record <state-dir>
#                          prints the path of the record a run writes, JSON:
#                          {"schema": 1, "parts": {"<part>": {...}}}; each part
#                          holds at (the epoch it was last checked), again
#                          (seconds until it is due), state (quiet, waiting,
#                          news or error), key, text, and since (the epoch the
#                          state error, or the head in seen, was first met)
#
# Regression tests: nexus/tests/daily-updates.test.sh.

# shellcheck disable=SC2034 # Every name is read by the scripts that source this file.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    -h | --help)
      sed -n '2,/^$/{/^$/d;s/^# \{0,1\}//;p;}' "$0"
      exit 0
      ;;
  esac
  echo "nexus-daily-updates-lib.sh: sourced by the scripts its header names, not run; see --help" >&2
  exit 2
fi

NEXUS_DAILY_TOOLS='gh-axi tasks-axi quota-axi lavish-axi chrome-devtools-axi'
NEXUS_DAILY_CHECK=nexus-daily
NEXUS_DAILY_PARTS='firstmate pstack tools plugins'

nexus_daily_on() {  # <config-dir>
  [ -f "$1/nexus-daily-updates" ]
}

nexus_daily_record() {  # <state-dir>
  printf '%s/.nexus-daily.json' "$1"
}
