#!/usr/bin/env bash
# nexus-waiting.sh - prints the short list of what waits for the owner, which is the titles of the open cards and is shown above the prompt by the Protoss screen.
#
# Usage: nexus-waiting.sh list                    (reached as `nexus waiting`)
#        nexus-waiting.sh add <key> "<words>"
#        nexus-waiting.sh done <key>
#        nexus-waiting.sh watched
#        nexus-waiting.sh -h | --help
#
#   list   reads the open cards of every home on this machine, writes the list
#          again and prints each as <key>, a tab and its title, oldest first.
#          A home whose cards cannot be read is named on standard error
#   add    gives the open card <key> of this home a new title; a key with no
#          card is refused, because a card needs its background
#   done   closes the card <key> of this home, as `nexus cards close` does; a
#          key with no card changes nothing
#   watched  prints the paths, there or not, whose time of change says that
#          the list may be another one: this home's registry of second mates
#          and the folder of cards of every home on this machine
#
# The list is <home>/state/nexus-waiting, one `<key><tab><title>` line per card.
# It is a copy for the screen and never the record: it is written again as a
# whole by `list` and by each change of a card in the primary's home. A card a
# second mate adds in its own home reaches it at the next of those.
# nexus-cards.sh owns the cards; its header names the home and the lock.
#
# Exit status: 0 done; 1 refused, or the list could not be read or changed; 2
# usage error.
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
nexus_cards_python "$SCRIPT_DIR/nexus_cards.py" --waiting "$@"
