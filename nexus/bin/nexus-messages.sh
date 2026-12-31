#!/usr/bin/env bash
# nexus-messages.sh - reads the owner's Slack, Gmail and Linear on a clock, turns what needs them into cards, and keeps one line for each topic worth knowing.
#
# Usage: nexus-messages.sh setup [--role "..." --follow "..." --channels "..." --never "..."]
#        nexus-messages.sh status                     (reached as `nexus messages`)
#        nexus-messages.sh every <source> <minutes>|never
#        nexus-messages.sh list [--json]
#        nexus-messages.sh acknowledge <key>... | --all
#        nexus-messages.sh move <key> needs|know|out
#        nexus-messages.sh conversation <key>
#        nexus-messages.sh draft <key> <12 characters>
#        nexus-messages.sh arm | disarm
#        nexus-messages.sh check <source>
#        nexus-messages.sh tick | detect
#        nexus-messages.sh -h | --help
#
#   setup         switches the checks on in this home: shows which sources the
#                 Claude account can read, asks four questions, writes the
#                 owner's page, and looks one day back. Run again, it keeps the
#                 page. Without a terminal it needs all four answers
#   status        how often each source is read, how its connection is, how far
#                 it is read, and what the day has cost
#   every         changes how often a source is read, from its next check on
#   list          what needs the owner, the topics worth knowing, and how much
#                 there is that is nothing for them
#   acknowledge   takes topics and messages off the list, and closes cards.
#                 --all takes everything but the cards
#   move          puts a card, a topic or a message in another place, and writes
#                 one line about it on the owner's page: needs (a card), know (a
#                 topic) or out
#   conversation  reads the whole conversation now and prints it; kept nowhere
#   draft         prints a card's draft and where it goes, if the SHA-256 of the
#                 draft still starts with these characters; refuses otherwise
#   arm, disarm   put the checks on the home's watcher, and take them off with
#                 every topic, message and marker. Open cards and the page stay
#   check         one check now, whatever the time, and the numbers of what it
#                 found; each message is counted in one place
#   tick          starts each check that is due and returns at once; run by the
#                 watcher and silent, but for a connection that came back or went
#   detect        looks which connections the Claude account has, without a model,
#                 and says a change once; run at the start of a session. In a
#                 home without the setup it says once that there is one
#
# Nothing is read without the file config/nexus-messages in the home. It may be
# empty; a line `name=value` changes one of these, and any other line is an
# error that shows as a card:
#   days=mon,tue,wed,thu,fri    hours=06:00-18:00    zone=<the computer's own>
#   slack=5    gmail=60    linear=120        minutes between two checks; 0 never
# config/nexus-messages-rules beside it is the owner's page and is needed: in
# their own words, what they do, what is worth knowing and what is never worth a
# line. nexus/docs/messages-page.example.md is an empty one. Under
# `## Watched channels` each line `- #name` is a channel that is always read,
# under `## Ignore` each `#name` is one that is not, unless it names the owner,
# and `## What I moved` is written by `move`. config/nexus-messages-writing may
# say more on how a draft is written.
#
# The clock is the home's watcher, which runs state/nexus-message-checks.check.sh
# every 5 minutes; there is no process of its own. That name is not the
# command's, because the cleanup of a task deletes the check of the task's
# name. A check is a short separate session of Claude Code on the owner's plan
# that can only read:
# nexus/bin/nexus_reader.py says how that is held, nexus/bin/nexus_messages.py
# what is asked and taken, nexus/bin/nexus_messages_store.py what is kept,
# nexus/bin/nexus_messages_setup.py the page and the connections, and
# nexus/bin/nexus_sources.py what each source is. A source that fails three times
# in a row becomes one card. Nothing here sends, posts or changes a message:
# nexus/docs/launcher.md says how an answer goes out. Only the primary's home has
# messages. Needs python3 and Claude Code with the claude.ai connections.
#
# Exit status: 0 done, or switched off; 1 refused, not found, or a check
# failed; 2 usage error.
set -u

PROG=nexus-messages.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
CODE=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
FM_HOME=${FM_HOME:-$CODE}
ID=nexus-messages
CHECK=nexus-message-checks

die() {
  echo "$PROG: $*" >&2
  exit 1
}

usage_error() {
  echo "$PROG: $*; see --help" >&2
  exit 2
}

engine() {
  # shellcheck source=nexus/bin/nexus-cards-lib.sh
  . "$SCRIPT_DIR/nexus-cards-lib.sh"
  nexus_cards_python "$SCRIPT_DIR/nexus_messages.py" "$FM_HOME" "$@"
}

arm() {
  local shim=$FM_HOME/state/$CHECK.check.sh draft
  draft=$(umask 077 && mktemp "$FM_HOME/state/.$CHECK.XXXXXX") || die "cannot write in $FM_HOME/state"
  if ! printf '%s\n' '#!/usr/bin/env bash' \
    "# Written by $PROG arm: starts the message checks that are due." \
    "[ -e $(printf '%q' "$FM_HOME/config/$ID") ] || exit 0" \
    "export FM_HOME=$(printf '%q' "$FM_HOME")" \
    "exec bash $(printf '%q' "$SCRIPT_DIR/$PROG") tick" > "$draft" ||
    ! chmod 0700 "$draft" || ! mv -f -- "$draft" "$shim"; then
    rm -f -- "$draft"
    die "cannot write $shim"
  fi
  if ! FM_STATE_OVERRIDE=$FM_HOME/state "$CODE/bin/fm-check-register.sh" nexus-message-checks > /dev/null; then
    rm -f -- "$shim"
    die "the watcher's list of checks refused it"
  fi
  echo "armed: the home's watcher starts the checks"
  [ -e "$FM_HOME/config/$ID" ] || echo "they do nothing until there is a $FM_HOME/config/$ID"
}

disarm() {
  FM_STATE_OVERRIDE=$FM_HOME/state "$CODE/bin/fm-check-unregister.sh" nexus-message-checks > /dev/null || die "the check could not be taken off the watcher"
  rm -rf -- "$FM_HOME/state/$ID"
  echo "disarmed: no check runs, and the topics, messages and markers are deleted; open cards and your page stay"
}

case ${1:-} in
  -h | --help) sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
esac

COMMAND=${1:-status}
[ "$#" -eq 0 ] || shift
case $COMMAND:$# in
  list:0 | status:0 | tick:0 | detect:0 | arm:0 | disarm:0 | conversation:1 | draft:2 | move:2 | every:2 | check:1) ;;
  list:1) [ "$1" = --json ] || usage_error "list takes --json" ;;
  acknowledge:0) usage_error "acknowledge takes the keys of topics, messages or cards, or --all" ;;
  acknowledge:*) ;;
  setup:0 | setup:2 | setup:4 | setup:6 | setup:8)
    for ((i = 1; i < $#; i += 2)); do
      case ${!i} in --role | --follow | --channels | --never) ;; *) usage_error "setup takes --role, --follow, --channels and --never, each with its answer" ;; esac
    done
    ;;
  *) usage_error "say setup, status, every, list, acknowledge, move, conversation, draft, arm, disarm or check" ;;
esac
[ -d "$FM_HOME/state" ] || die "$FM_HOME has no state folder, so it is not a home"
if [ -e "$FM_HOME/.fm-secondmate-home" ]; then
  [ "$COMMAND" != detect ] || exit 0
  die "$FM_HOME is a second mate's home, and only the primary's has messages"
fi
FM_HOME=$(CDPATH='' cd -P -- "$FM_HOME" && pwd -P)

case $COMMAND in
  arm | disarm) "$COMMAND" ;;
  tick | check)
    if [ ! -e "$FM_HOME/config/$ID" ]; then
      [ "$COMMAND" = tick ] || echo "the message checks are switched off: there is no $FM_HOME/config/$ID"
      exit 0
    fi
    engine "$COMMAND" "$@"
    ;;
  *) engine "$COMMAND" "$@" ;;
esac
