# shellcheck shell=bash
# nexus/tests/herdr-lib.sh - a stand-in for herdr whose workspaces can be
# listed, made and renamed.
#
# Usage: . nexus/tests/herdr-lib.sh          (with ROOT set to the repository)
#        herdr_stand_in <folder>
#          makes <folder>/bin/herdr, for the front of a PATH, with no workspace
#        herdr_seed <folder> <workspace id> <label>
#          adds a workspace that holds one tab, the task tab fm-job
#        herdr_shown <folder>
#          prints "<id>=<label>" of every workspace, in order, on one line
#
# It is upstream's own stand-in, tests/fixtures/herdr-projection-fake.py, with
# the one call upstream never makes, `workspace rename`. Its state is in
# <folder>/model.json and every call it got in <folder>/herdr-log. While a file
# <folder>/down exists every call fails, and while <folder>/rename-fails exists
# a rename does. No herdr runs.

herdr_stand_in() {  # <folder>
  mkdir -p "$1/bin"
  printf '{"workspaces":[],"tabs":[],"panes":[],"agents":[],"next":1}\n' > "$1/model.json"
  : > "$1/herdr-log"
  {
    printf '#!/usr/bin/env bash\nexport FM_FAKE_DIR=%q\nupstream=%q\n' "$1" "$ROOT/tests/fixtures/herdr-projection-fake.py"
    cat <<'SH'
[ ! -e "$FM_FAKE_DIR/down" ] || { echo 'no server' >&2; exit 1; }
[ "${1:-} ${2:-}" = 'workspace rename' ] || exec python3 "$upstream" "$@"
printf 'workspace rename %s %s\n' "$3" "$4" >> "$FM_FAKE_DIR/herdr-log"
[ ! -e "$FM_FAKE_DIR/rename-fails" ] || { echo 'rename failed' >&2; exit 1; }
jq --arg id "$3" --arg label "$4" '(.workspaces[] | select(.workspace_id == $id) | .label) = $label' \
  "$FM_FAKE_DIR/model.json" > "$FM_FAKE_DIR/model.new" && mv "$FM_FAKE_DIR/model.new" "$FM_FAKE_DIR/model.json"
echo '{"result":{"type":"workspace_info"}}'
SH
  } > "$1/bin/herdr"
  chmod +x "$1/bin/herdr"
}

herdr_seed() {  # <folder> <workspace id> <label>
  jq --arg id "$2" --arg label "$3" '
    .workspaces += [{workspace_id: $id, label: $label, focused: false}]
    | .tabs += [{tab_id: ($id + ":t1"), workspace_id: $id, label: "fm-job", focused: false}]
    | .panes += [{pane_id: ($id + ":p1"), workspace_id: $id, tab_id: ($id + ":t1")}]
  ' "$1/model.json" > "$1/model.new" && mv "$1/model.new" "$1/model.json"
}

herdr_shown() {  # <folder>
  jq -r '[.workspaces[] | "\(.workspace_id)=\(.label)"] | join(" ")' "$1/model.json"
}
