#!/usr/bin/env bash
# nexus-settings.sh - gives this computer the recommended look of the terminal, herdr and the primary's home.
#
# Usage: nexus-settings.sh recommended [--apply]      (reached as `nexus settings`)
#        nexus-settings.sh -h | --help
#
#   recommended  shows what would change on this computer, and changes nothing.
#                --apply makes the changes. Each file is named before it is
#                written, with the file behind it when it is a link. One that
#                is there is first copied to <file>.bak-<epoch>, and each change is printed with the
#                command that takes it back. Run again, it changes only what is
#                not as recommended
#
# What is recommended stands in nexus/settings/: wezterm.lua for WezTerm,
# herdr.toml for herdr, and home.tsv for the switches of the home, each with
# what it does. herdr's file also gets the lines of `nexus sidebar settings`
# and `nexus board settings`.
#
# The files changed are the ones the programs read: WEZTERM_CONFIG_FILE,
# ~/.wezterm.lua or ~/.config/wezterm/wezterm.lua; HERDR_CONFIG_PATH or
# ~/.config/herdr/config.toml, with XDG_CONFIG_HOME in place of ~/.config when
# it is set; and config/ in the home. In the first two only a marked block is
# written, and a link stays a link. A file that has settings of its own where
# the block would go, or that cannot be read as expected, is left alone and
# named. Claude Code's settings.json has no room for a marked block, so it is
# only read, and what to put there is said. Where Grok is installed and does
# not show the Nexus row, the command that adds it, `nexus grok settings`, is
# named and not run.
#
# The home is FM_HOME, which defaults to the repository this file is in. A
# second mate's home is refused. Nothing is installed: a program or font that is
# missing is named with where it comes from. No program is told to read its file
# again. nexus/docs/new-laptop.md has the whole way on a new computer. Needs
# python3.
#
# Exit status: 0 done, or nothing to do; 1 a file was left alone or could not
# be changed; 2 usage error.
set -u

PROG=nexus-settings.sh
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
FM_HOME=${FM_HOME:-$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)}

case $#:${1:-}:${2:-} in
  1:-h: | 1:--help:) sed -n '2,/^set -u$/{/^set -u$/d;s/^# \{0,1\}//;p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
  1:recommended: | 2:recommended:--apply) ;;
  *) echo "$PROG: say recommended, alone or with --apply; see --help" >&2; exit 2 ;;
esac
if [ -e "$FM_HOME/.fm-secondmate-home" ]; then
  echo "$PROG: $FM_HOME is a second mate's home, and the look is the primary's; nothing was changed" >&2
  exit 1
fi
python=/usr/bin/python3
[ -x "$python" ] || python=$(command -v python3) || {
  echo "$PROG: python3 is needed and was not found" >&2
  exit 1
}
export FM_HOME
# -B: no compiled copy is left in the repository.
exec "$python" -B "$SCRIPT_DIR/nexus_recommended.py" "${2:-}"
