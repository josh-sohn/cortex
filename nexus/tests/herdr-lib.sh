# shellcheck shell=bash
# nexus/tests/herdr-lib.sh - a stand-in for herdr whose workspaces can be
# listed, read, made, renamed and emptied.
#
# Usage: . nexus/tests/herdr-lib.sh          (with ROOT set to the repository)
#        herdr_stand_in <folder>
#          makes <folder>/bin/herdr, for the front of a PATH, with no workspace
#        herdr_seed <folder> <workspace id> <label>
#          adds a workspace that holds one tab, the task tab fm-job
#        herdr_focus <folder> <workspace id>
#          makes that workspace and its tab the ones in front
#        herdr_shown <folder>
#          prints "<id>=<label>" of every workspace, in order, on one line
#
# It is upstream's own stand-in, tests/fixtures/herdr-projection-fake.py, with
# the calls that one does not answer: `workspace rename`, and what the cleanup
# at session start reads, where every pane holds an idle shell. The process id
# of that shell is above any a system gives out; <folder>/ps, for
# FM_HERDR_PS_BIN, shows it. The stand-in's state is in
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
counted='. as $m | def counted: .workspace_id as $id | . + {
  tab_count: ([$m.tabs[] | select(.workspace_id == $id)] | length),
  pane_count: ([$m.panes[] | select(.workspace_id == $id)] | length)};'
case "${1:-} ${2:-}" in
  'workspace rename') ;;
  'workspace get')
    exec jq -c --arg id "$3" "$counted"' {result: {workspace: (.workspaces[] | select(.workspace_id == $id) | counted)}}' "$FM_FAKE_DIR/model.json" ;;
  'api snapshot')
    exec jq -c "$counted"' (.workspaces[] | select(.focused)) as $front | {result: {snapshot: {
      workspaces: [.workspaces[] | counted], tabs, panes, focused_workspace_id: $front.workspace_id,
      focused_tab_id: $front.active_tab_id, focused_pane_id: "front"}}}' "$FM_FAKE_DIR/model.json" ;;
  'pane process-info')
    exec jq -nc --arg id "$4" '{result: {type: "pane_process_info", process_info: {pane_id: $id, shell_pid: 99999999,
      foreground_process_group_id: 99999999, foreground_processes: [{pid: 99999999, name: "sh", argv0: "sh"}]}}}' ;;
  *) exec python3 "$upstream" "$@" ;;
esac
printf 'workspace rename %s %s\n' "$3" "$4" >> "$FM_FAKE_DIR/herdr-log"
[ ! -e "$FM_FAKE_DIR/rename-fails" ] || { echo 'rename failed' >&2; exit 1; }
jq --arg id "$3" --arg label "$4" '(.workspaces[] | select(.workspace_id == $id) | .label) = $label' \
  "$FM_FAKE_DIR/model.json" > "$FM_FAKE_DIR/model.new" && mv "$FM_FAKE_DIR/model.new" "$FM_FAKE_DIR/model.json"
echo '{"result":{"type":"workspace_info"}}'
SH
  } > "$1/bin/herdr"
  cat > "$1/ps" <<'SH'
#!/usr/bin/env bash
case "$*" in
  '-axo pid=,ppid=') echo '99999999 1' ;;
  '-p 99999999 -o stat=') echo Ss ;;
  *) exec /bin/ps "$@" ;;
esac
SH
  chmod +x "$1/bin/herdr" "$1/ps"
}

herdr_seed() {  # <folder> <workspace id> <label>
  jq --arg id "$2" --arg label "$3" '
    .workspaces += [{workspace_id: $id, label: $label, focused: false}]
    | .tabs += [{tab_id: ($id + ":t1"), workspace_id: $id, label: "fm-job", focused: false}]
    | .panes += [{pane_id: ($id + ":p1"), workspace_id: $id, tab_id: ($id + ":t1")}]
  ' "$1/model.json" > "$1/model.new" && mv "$1/model.new" "$1/model.json"
}

herdr_focus() {  # <folder> <workspace id>
  jq --arg id "$2" '
    .workspaces |= map(.focused = (.workspace_id == $id) | if .focused then .active_tab_id = $id + ":t1" else . end)
    | .tabs |= map(.focused = (.tab_id == $id + ":t1"))
  ' "$1/model.json" > "$1/model.new" && mv "$1/model.new" "$1/model.json"
}

herdr_shown() {  # <folder>
  jq -r '[.workspaces[] | "\(.workspace_id)=\(.label)"] | join(" ")' "$1/model.json"
}
