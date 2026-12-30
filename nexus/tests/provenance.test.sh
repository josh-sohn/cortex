#!/usr/bin/env bash
# cortex/tests/provenance.test.sh - offline checks of the pstack provenance record.
#
# Usage: bash cortex/tests/provenance.test.sh
#
# Checks cortex/provenance/pstack.json against the format that
# cortex/docs/provenance.md owns: the record parses, has every required field
# and no other, every hash is a full lowercase SHA-1, every local mapping is a
# path under cortex/, "last integrated" is never ahead of "last reviewed", the
# skill lists and the file mappings agree, the file is in jq's canonical layout,
# and the notice file carries the license text whose blob the record names.
# Each check is then run on copies of the record broken in one way, to show it
# rejects what it guards and names the reason.
#
# Needs bash, jq and git. Reads no network and no upstream clone; the hand
# verification against upstream is described in cortex/docs/provenance.md.
# Prints one "ok" or "not ok" line per case and exits non-zero on any failure.

# shellcheck disable=SC2016 # The single-quoted programs are jq; jq, not the shell, expands their $names.
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
RECORD=$ROOT/cortex/provenance/pstack.json
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

JQ_DEFS='
def str: type == "string" and length > 0;
def hash: type == "string" and test("^[0-9a-f]{40}$");
def stamp: type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$");
def relpath: str and (startswith("/") | not) and (split("/") | all(. != "" and . != "." and . != ".."));
def folder: test("^[a-z0-9][a-z0-9-]*$");
def sorted_set: . == unique;
def keys_are($k): type == "object" and (keys == ($k | sort));
def need(cond; msg): if cond then empty else msg end;
def covers($p): . as $e | if ($e | contains("/")) then $p == "skills/" + $e else ($p | startswith("skills/" + $e + "/")) end;
'

# jq_errors <program> <record>: print the program's error lines; fail when it prints any or jq fails.
jq_errors() {
  local out
  out=$(jq -r "$JQ_DEFS $1" "$2" 2>&1) || { printf '%s\n' "$out"; return 1; }
  [ -z "$out" ] || { printf '%s\n' "$out"; return 1; }
}

check_parse() {
  jq -e 'type == "object"' "$1" >/dev/null 2>&1 || { printf 'the record is not a JSON object\n'; return 1; }
}

check_fields() {
  jq_errors '
    def strarr: type == "array" and all(str);
    def strarr1: strarr and length > 0;
    def commitref: keys_are(["commit", "committed_at"]) and (.commit | str) and (.committed_at | stamp);
    def exclusion: keys_are(["name", "class", "reason"]) and (.name | str)
      and (.class | IN("reuse-existing", "defer", "exclude")) and (.reason | str);
    if type != "object" then "the record is not a JSON object" else
      need(keys_are(["format", "repository", "directory", "license", "last_reviewed", "last_integrated",
        "last_detected", "selected", "excluded", "adapted_behaviors", "files"]);
        "the top-level fields are not exactly the documented ones"),
      need(.format == 1; "format is not 1"),
      need(.repository | str and test("^https://[^ ]+$"); "repository is not an https address"),
      need(.directory | relpath; "directory is not a relative path"),
      need(.license | keys_are(["path", "blob", "copyright", "notice"]) and (.path | relpath)
        and (.blob | str) and (.copyright | str) and (.notice | relpath);
        "license does not have exactly path, blob, copyright and notice"),
      need(.last_reviewed | commitref; "last_reviewed does not have exactly commit and committed_at"),
      need(.last_integrated | . == null or commitref;
        "last_integrated is neither null nor exactly commit and committed_at"),
      need(.last_detected | keys_are(["commit", "tree"]) and (.commit | str) and (.tree | str);
        "last_detected does not have exactly commit and tree"),
      need(.selected | keys_are(["skills", "principles"]) and (.skills | strarr) and (.principles | strarr);
        "selected does not have exactly a skills and a principles list of names"),
      need(.excluded | keys_are(["skills", "principles"])
        and (.skills | type == "array" and all(exclusion)) and (.principles | type == "array" and all(exclusion));
        "excluded does not have exactly a skills and a principles list of name, class and reason"),
      need(.adapted_behaviors | type == "array" and length > 0 and all(keys_are(["id", "behavior", "upstream", "local"])
        and (.id | str) and (.behavior | str) and (.upstream | strarr1) and (.local | strarr1));
        "an adapted behavior does not have exactly id, behavior, upstream and local"),
      need(.files | type == "array" and length > 0 and all(keys_are(["path", "blob", "local"])
        and (.path | relpath) and (.blob | str) and (.local | strarr1));
        "a file entry does not have exactly path, blob and local")
    end' "$1"
}

check_hashes() {
  jq_errors '
    [["last_reviewed.commit", .last_reviewed.commit],
     ["last_detected.commit", .last_detected.commit],
     ["last_detected.tree", .last_detected.tree],
     ["license.blob", .license.blob],
     (.last_integrated | objects | ["last_integrated.commit", .commit]),
     (.files[] | ["blob of " + .path, .blob])]
    | .[] | select(.[1] | hash | not) | "\(.[0]) is not a full lowercase SHA-1: \(.[1])"' "$1"
}

check_local() {
  jq_errors '
    [(.files[].local[]), (.adapted_behaviors[].local[])] | unique | .[]
    | select(relpath and startswith("cortex/") | not) | "local mapping is not a path under cortex/: \(.)"' "$1"
}

check_integrated() {
  jq_errors '
    .last_reviewed as $r | .last_integrated as $i
    | if $i == null then empty
      elif $i.committed_at > $r.committed_at then
        "last_integrated \($i.commit) (\($i.committed_at)) is ahead of last_reviewed \($r.commit) (\($r.committed_at))"
      elif $i.commit == $r.commit and $i.committed_at != $r.committed_at then
        "last_integrated names the last reviewed commit with a different committed_at"
      else empty end' "$1"
}

check_lists() {
  jq_errors '
    .selected.skills as $ss | .selected.principles as $sp
    | (.excluded.skills | map(.name)) as $es | (.excluded.principles | map(.name)) as $ep
    | ([$ss[] | select(folder)] + $sp) as $sel | ($es + $ep) as $exc
    | (["selected.skills", $ss], ["selected.principles", $sp], ["excluded.skills", $es], ["excluded.principles", $ep]
        | select(.[1] | sorted_set | not) | "\(.[0]) is not sorted or names an entry twice"),
      ($ss[] | select(folder and startswith("principle-")) | "selected.skills names a principle: \(.)"),
      ($ss[] | select(folder | not)
        | select(relpath and (split("/") | length > 1) and (split("/")[0] | folder and IN($es[])) | not)
        | "selected.skills entry is neither a skill folder nor a file inside an excluded skill: \(.)"),
      ($sp[] | select(folder and startswith("principle-") | not) | "selected.principles entry is not a principle folder: \(.)"),
      ($es[] | select(folder and (startswith("principle-") | not) | not) | "excluded.skills entry is not a skill folder: \(.)"),
      ($ep[] | select(folder and startswith("principle-") | not) | "excluded.principles entry is not a principle folder: \(.)"),
      ($sel - ($sel - $exc) | .[] | "both selected and excluded: \(.)")' "$1"
}

check_mappings() {
  jq_errors '
    (.selected.skills + .selected.principles) as $sel | (.files | map(.path)) as $paths
    | ([.files[] | .path as $p | .local[] | [$p, .]] | unique) as $fp
    | ([.adapted_behaviors[] | .local as $l | .upstream[] as $u | $l[] | [$u, .]] | unique) as $bp
    | need($paths | sorted_set; "files is not sorted by path or names a path twice"),
      need(.adapted_behaviors | map(.id) | sorted_set; "adapted_behaviors is not sorted by id or names an id twice"),
      (.files[] | select(.local | sorted_set | not) | "the local list of \(.path) is not sorted or names a file twice"),
      (.adapted_behaviors[] | select((.upstream | sorted_set) and (.local | sorted_set) | not)
        | "a list of behavior \(.id) is not sorted or names a file twice"),
      ($fp - $bp | .[] | "files maps \(.[0]) to \(.[1]) but no adapted behavior does"),
      ($bp - $fp | .[] | "an adapted behavior maps \(.[0]) to \(.[1]) but files does not"),
      ($paths[] | . as $p | select(any($sel[]; covers($p)) | not) | "file \($p) is not inside a selected skill or principle"),
      ($sel[] | select(. as $e | any($paths[]; . as $p | $e | covers($p)) | not) | "selected entry \(.) has no file entry")' "$1"
}

check_layout() {
  jq . "$1" 2>/dev/null | cmp -s - "$1" || { printf 'the record is not in the layout jq . prints\n'; return 1; }
}

# license_block <notice-file>: print the fenced text block of the "## pstack" section, byte for byte.
license_block() {
  awk '
    $0 == "## pstack" { section = 1; next }
    section && /^## / { exit }
    section && !block && $0 == "```text" { block = 1; next }
    block && $0 == "```" { exit }
    block { print }
  ' "$1"
}

check_notice() {
  local notice blob copyright actual
  notice=$(jq -r '.license.notice' "$1") || return 1
  blob=$(jq -r '.license.blob' "$1") || return 1
  copyright=$(jq -r '.license.copyright' "$1") || return 1
  [ -f "$ROOT/$notice" ] || { printf 'notice file %s is missing\n' "$notice"; return 1; }
  actual=$(license_block "$ROOT/$notice" | git hash-object --stdin) || return 1
  [ "$actual" = "$blob" ] ||
    { printf 'the license text in %s hashes to %s, not the recorded %s\n' "$notice" "$actual" "$blob"; return 1; }
  license_block "$ROOT/$notice" | grep -Fxq -- "$copyright" ||
    { printf 'the license text in %s lacks the copyright line %s\n' "$notice" "$copyright"; return 1; }
}

failures=0

report() { # <0|1> <case name>
  if [ "$1" -eq 0 ]; then
    printf 'ok - %s\n' "$2"
  else
    printf 'not ok - %s\n' "$2"
    failures=$((failures + 1))
  fi
}

# accepts <check> <case name> [jq filter]: the record, or a copy changed by the filter, passes the check.
accepts() {
  local target=$RECORD out
  if [ "$#" -gt 2 ]; then
    target=$TMP/case.json
    jq "$3" "$RECORD" > "$target" || { report 1 "$2 (the filter failed)"; return; }
  fi
  if out=$("$1" "$target" 2>&1); then
    report 0 "$2"
  else
    report 1 "$2"
    printf '%s\n' "$out" | sed 's/^/#   /'
  fi
}

# rejects <check> <expected message part> <case name> <jq filter> [jq option]: a copy changed by the
# filter fails the check with that message.
rejects() {
  local copy=$TMP/case.json out
  jq ${5:+"$5"} "$4" "$RECORD" > "$copy" || { report 1 "$3 (the filter failed)"; return; }
  if out=$("$1" "$copy" 2>&1); then
    report 1 "$3 (accepted)"
    return
  fi
  case $out in
    *"$2"*) report 0 "$3" ;;
    *) report 1 "$3 (wrong reason)"; printf '%s\n' "$out" | sed 's/^/#   /' ;;
  esac
}

OTHER=0123456789abcdef0123456789abcdef01234567

accepts check_parse "the record parses as a JSON object"
accepts check_fields "the record has every required field and no other"
accepts check_hashes "every commit, tree and blob hash is a full lowercase SHA-1"
accepts check_local "every local mapping is a path under cortex/"
accepts check_integrated "last integrated is not ahead of last reviewed"
accepts check_lists "selected and excluded name each skill and principle once"
accepts check_mappings "files and adapted behaviors name the same upstream-to-local mappings"
accepts check_layout "the record is in the layout jq . prints"
accepts check_notice "the notice carries the recorded license text and copyright line"

accepts check_integrated "last integrated equal to last reviewed is accepted" \
  '.last_integrated = .last_reviewed'
accepts check_integrated "last integrated older than last reviewed is accepted" \
  ".last_integrated = {commit: \"$OTHER\", committed_at: \"2026-11-30T20:23:52Z\"}"

rejects check_parse "not a JSON object" "a record that is not an object is rejected" '[.]'
rejects check_fields "top-level fields" "a missing field is rejected" 'del(.last_integrated)'
rejects check_fields "top-level fields" "an unknown field is rejected" '.last_integrate = null'
rejects check_fields "last_reviewed" "a malformed committed_at is rejected" \
  '.last_reviewed.committed_at = "2026-12-03"'
rejects check_fields "excluded" "an exclusion with an unknown class is rejected" \
  '.excluded.skills[0].class = "maybe"'
rejects check_hashes "blob of skills/architect/SKILL.md" "an abbreviated blob hash is rejected" \
  '.files[0].blob = "0c1a1338ff46"'
rejects check_hashes "last_detected.tree" "an uppercase tree hash is rejected" \
  '.last_detected.tree |= ascii_upcase'
rejects check_local "bin/fm-spawn.sh" "a local mapping outside cortex/ is rejected" \
  '.files[0].local = ["bin/fm-spawn.sh"]'
rejects check_local "cortex/../bin/x.sh" "a local mapping that climbs out of cortex/ is rejected" \
  '.files[0].local = ["cortex/../bin/x.sh"]'
rejects check_integrated "is ahead of last_reviewed" "last integrated ahead of last reviewed is rejected" \
  ".last_integrated = {commit: \"$OTHER\", committed_at: \"2026-12-05T00:00:00Z\"}"
rejects check_integrated "different committed_at" "last integrated naming the reviewed commit with another date is rejected" \
  '.last_integrated = (.last_reviewed | .committed_at = "2026-12-01T00:00:00Z")'
rejects check_lists "both selected and excluded: tdd" "a skill both selected and excluded is rejected" \
  '.excluded.skills = (.excluded.skills + [{name: "tdd", class: "exclude", reason: "x"}] | sort_by(.name))'
rejects check_lists "file inside an excluded skill" "a file entry under a skill that is not excluded is rejected" \
  '.selected.skills |= map(if startswith("poteto-mode/") then "tdd/extra.md" else . end) | .selected.skills |= sort'
rejects check_lists "not sorted" "an unsorted list is rejected" '.selected.principles |= reverse'
rejects check_mappings "but no adapted behavior does" "a file mapping no behavior names is rejected" \
  '.files[0].local += ["cortex/quality/zz.md"]'
rejects check_mappings "has no file entry" "a selected skill without a file entry is rejected" \
  '.selected.skills += ["zz"]'
rejects check_mappings "is not inside a selected skill" "a file outside every selected skill is rejected" \
  '.files += [{path: "skills/zz/SKILL.md", blob: .files[0].blob, local: ["cortex/quality/high.md"]}]'
rejects check_layout "layout jq . prints" "a record not in the layout jq . prints is rejected" '.' -c
rejects check_notice "not the recorded" "a license blob the notice does not match is rejected" \
  ".license.blob = \"$OTHER\""
rejects check_notice "lacks the copyright line" "a copyright line the notice does not carry is rejected" \
  '.license.copyright = "Copyright (c) 2026 Someone Else"'

[ "$failures" -eq 0 ]
