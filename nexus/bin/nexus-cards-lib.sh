#!/usr/bin/env bash
# nexus-cards-lib.sh - what the cards ask of Firstmate's own shell libraries, so that no rule of theirs is written twice.
#
# Usage: . nexus/bin/nexus-cards-lib.sh
#        nexus_cards_python <file> [<argument>...]   replaces this shell with
#                                      python3 running that file
#        nexus_cards_homes <home>      one line per home of the registry
#        nexus_cards_facts <home>      one line per ship or scout task record
#        nexus_cards_reads_as_busy     words on standard input
#
# nexus_cards_homes prints <id>, <home> and `local`, `remote` or `unreadable`,
# with tabs between, in the registry's order. An unreadable line has no home.
#
# nexus_cards_facts prints <task>, <said>, <turn> and <url>, with tabs between.
# <said> is what the worker's own status log comes to:
#   done, failed   its last word
#   asks           a question or blocker of its own that is still open
#   job            a declared wait for its own background job
#   paused         any other declared wait
#   working        anything else, a wait or question that ended included
#   -              no status yet
# <turn> is busy, idle, unknown or dead, from the task's turn record, or closed
# when its window was closed on purpose. <url> is the pull request a `done`
# names, or `-`.
#
# nexus_cards_reads_as_busy succeeds when the tools that type into the
# primary's window would take the words for a turn that is still running.
#
# The owners asked are bin/fm-secondmate-registry-lib.sh, bin/fm-classify-lib.sh,
# bin/fm-busy-lib.sh, bin/fm-composer-lib.sh and nexus-close-finished-lib.sh.
# Nothing here writes a record.

NEXUS_CARDS_CODE=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)

nexus_cards_python() {
  local python=/usr/bin/python3
  [ -x "$python" ] || python=$(command -v python3) || {
    echo "nexus-cards: python3 is needed and was not found" >&2
    return 1
  }
  # -B: an import must not leave a compiled copy in the repository.
  exec "$python" -B "$@"
}

nexus_cards_homes() {  # <home>
  local line
  [ -f "$1/data/secondmates.md" ] || return 0
  # shellcheck source=bin/fm-secondmate-registry-lib.sh
  . "$NEXUS_CARDS_CODE/bin/fm-secondmate-registry-lib.sh"
  while IFS= read -r line || [ -n "$line" ]; do
    case $line in '- '*) ;; *) continue ;; esac
    if ! secondmate_registry_parse_line "$line"; then
      line=${line#- }
      printf '%s\t\tunreadable\n' "${line%% *}"
    elif [ "$SECONDMATE_REGISTRY_REMOTE" -eq 1 ]; then
      printf '%s\t\tremote\n' "$SECONDMATE_REGISTRY_ID"
    else
      printf '%s\t%s\tlocal\n' "$SECONDMATE_REGISTRY_ID" "$SECONDMATE_REGISTRY_HOME"
    fi
  done < "$1/data/secondmates.md"
}

# Sets SAID and URL from one status log.
_nexus_cards_said() {  # <status file>
  local last verb wait
  SAID=- URL=-
  last=$(last_crew_status_line "$1")
  [ -n "$last" ] || return 0
  status_line_verb "$last" verb
  case $verb in
    failed) SAID=failed ;;
    done)
      SAID="done"
      if [[ $last =~ https://[^[:space:]\"\<\>\)]+/(pull|merge_requests)/[0-9]+ ]]; then
        URL=${BASH_REMATCH[0]}
      fi
      ;;
    *)
      SAID=working
      if status_worker_wait_verb "$1" > /dev/null; then
        SAID=asks
      else
        wait=$(status_declared_wait_line "$1")
        if status_is_job_wait "$wait"; then SAID=job; elif status_is_paused "$wait"; then SAID=paused; fi
      fi
      ;;
  esac
}

nexus_cards_facts() {  # <home>
  local state=$1/state meta line id kind harness backend turn SAID URL
  # shellcheck source=bin/fm-classify-lib.sh
  . "$NEXUS_CARDS_CODE/bin/fm-classify-lib.sh"
  # shellcheck source=bin/fm-busy-lib.sh
  . "$NEXUS_CARDS_CODE/bin/fm-busy-lib.sh"
  # shellcheck source=/dev/null
  . "$NEXUS_CARDS_CODE/nexus/bin/nexus-close-finished-lib.sh"
  for meta in "$state"/*.meta; do
    [ -f "$meta" ] || continue
    id=${meta##*/}
    id=${id%.meta}
    kind='' harness='' backend=tmux
    while IFS= read -r line || [ -n "$line" ]; do
      case $line in
        kind=*) kind=${line#*=} ;;
        harness=*) harness=${line#*=} ;;
        backend=*) backend=${line#*=} ;;
      esac
    done < "$meta"
    case $kind in ship | scout) ;; *) continue ;; esac
    _nexus_cards_said "$state/$id.status"
    turn=$(fm_busy_classify "$backend" '' "$harness" "$id" "$state")
    ! nexus_close_is_closed_in "$1" "$id" || turn=closed
    printf '%s\t%s\t%s\t%s\n' "$id" "$SAID" "${turn%% *}" "$URL"
  done
}

nexus_cards_reads_as_busy() {
  local words harness
  words=$(cat)
  # shellcheck source=bin/fm-composer-lib.sh
  . "$NEXUS_CARDS_CODE/bin/fm-composer-lib.sh"
  # The two ways the primary's window is read: as Claude Code's, and with no
  # harness named.
  for harness in claude ''; do
    printf '%s' "$words" | fm_busy_lines_match "$harness" && return 0
  done
  return 1
}
