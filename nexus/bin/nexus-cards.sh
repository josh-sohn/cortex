#!/usr/bin/env bash
# nexus-cards.sh - keeps the cards of what waits for the owner and lists, over every home, what is next, working, needs the owner or awaits merge.
#
# Usage: nexus-cards.sh list [--json] [--parked]       (reached as `nexus cards`)
#        nexus-cards.sh add [<file>]
#        nexus-cards.sh update <key> [<file>]
#        nexus-cards.sh close <key>
#        nexus-cards.sh show <key>
#        nexus-cards.sh check
#        nexus-cards.sh name <task> "<words>"
#        nexus-cards.sh -h | --help
#
#   list     the four columns over all homes; --parked also lists the parked
#            tasks, which are otherwise only counted
#   add      a new card, from a JSON file or from standard input
#   update   replaces the fields the JSON names, and leaves the others
#   close    deletes the card. When it stands for a captain hold that is still
#            open it says so, and leaves the hold alone
#   show     prints a card as JSON, from whichever home holds it
#   check    names what needs tidying: captain holds without a card, cards
#            whose hold is closed, names over 40 characters, and records that
#            contradict each other or cannot be read
#   name     the short plain name of one task of this home, at most 40
#            characters; empty words take the name away
#
# A card is one JSON file, <home>/state/nexus-cards/<key>.json, readable by its
# owner alone and replaced as a whole under a lock. nexus/bin/nexus_cards.py
# owns the fields and refuses a card that breaks one of their rules: a title
# over 60 characters, no background, a background that does not end with
# "My pick", or anything but exactly one pick among the options.
#
# The home is FM_HOME, which defaults to the repository this file is in. Every
# command writes in that home alone; list, show and check read the homes its
# data/secondmates.md names on this machine as well. After a change in the
# primary's home, state/nexus-waiting there, the list the Protoss screen reads,
# is written again with the titles of all open cards, oldest first.
#
# The other three columns are never stored. nexus/bin/nexus_columns.py reads
# them from the homes' own records at each call and its header says which
# record decides what. Nothing here asks GitHub, starts a model or sends
# anything. Needs python3 and jq.
#
# Exit status: 0 done, and for check nothing to tidy; 1 refused, not found, not
# readable, or check found something; 2 usage error.
set -u

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)

case ${1:-} in
  -h | --help)
    sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"
    exit 0
    ;;
esac

# shellcheck source=nexus/bin/nexus-cards-lib.sh
. "$SCRIPT_DIR/nexus-cards-lib.sh"
nexus_cards_python "$SCRIPT_DIR/nexus_cards.py" "$@"
