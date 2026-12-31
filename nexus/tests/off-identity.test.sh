#!/usr/bin/env bash
# nexus/tests/off-identity.test.sh - with no private layer, the instructions
# Nexus generates for a worker are byte-identical to the original's, for every
# kind of worker and every delivery mode.
#
# Run from the repository root: bash nexus/tests/off-identity.test.sh
# Offline. Prints one line per case and exits non-zero when any case fails.
#
# Both sides are generated here, so the test stays true when a sync moves the
# original commit. One side is the tracked files of this working tree, the
# other the tree of the original commit (nexus/tests/parity-lib.sh finds it
# from history alone). Each side is unpacked in turn at the same path, and the
# same disposable world is rebuilt for it at the same paths, so the files are
# compared byte for byte with nothing replaced.
#
# For each kind and mode, the side's own bin/fm-brief.sh writes the brief, the
# two task placeholders are filled with fixed text, and the side's own
# bin/fm-spawn.sh renders the launch file, the one every worker starts from,
# including any Nexus hook on that path. The brief is compared before and
# after the launch, the launch file, the second-mate charter and the ship
# instructions bin/fm-promote.sh writes for a promoted scout. Kinds and modes:
# scout, and ship as no-mistakes, direct-PR and local-only, each with the
# default base branch and with --base-branch; the second-mate charter with a
# project and with none; and a scout promoted to each mode.
#
# Nothing is launched. Every command runs under env -i with HOME, TMPDIR,
# TMUX_TMPDIR, TREEHOUSE_ROOT and FM_HOME inside the world. Every tool that
# could reach a terminal session, worktree pool, validation daemon, forge or
# model is a stub that records its call and exits 1, so bin/fm-spawn.sh stops at
# the stub terminal after it has rendered the launch file. The homes are new
# and have no config/nexus-private, so no private layer exists. A home that
# launches names the worker runtime in config/crew-harness, the same on both
# sides: without it the launch script takes the runtime this test itself runs
# under, and under none it renders no launch file.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
# shellcheck source=nexus/tests/parity-lib.sh
. "$ROOT/nexus/tests/parity-lib.sh"

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-off-identity-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

CODE=$TMP_ROOT/code
WORLD=$TMP_ROOT/world
OUT=$TMP_ROOT/out

INTENT_TEXT='Print a short greeting from the example command and keep its other output as it is.'
SPEC_TEXT='Change only the example command and its test, and run the existing tests before reporting.'
CHARTER_TEXT='Own routine upkeep of the example project and route nothing else here.'
PROJECT=example
BRANCH=release
MODES='no-mistakes direct-PR local-only'
STUBS='tmux herdr herdr-core treehouse zellij cmux orca rex paseo tern hc t3code no-mistakes
  claude codex opencode pi pi-signed grok kimi cursor-agent omp agy muse gemini rovo acli devin
  commandcode polytoken cortex kiro kiro-cli hermes abacusai quarscope quarscope-harness nexus gh gh-axi glab tea git-review ssh curl'

FAILURES=0
ok() { printf 'ok - %s\n' "$1"; }
not_ok() {
  printf 'not ok - %s: %s\n' "$1" "$2"
  FAILURES=$((FAILURES + 1))
}

fx_git() {
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    git -c user.name=fixture -c user.email=fixture@example.invalid -c init.defaultBranch=main "$@"
}

# build_world: the disposable world one side runs in, rebuilt from nothing.
build_world() {
  local tool
  rm -rf "$WORLD"
  mkdir -p "$WORLD/stubs" "$WORLD/lavish" "$WORLD/user-home" "$WORLD/tmp" "$WORLD/tmux" \
    "$WORLD/pool" "$WORLD/homes" "$WORLD/projects"
  chmod 700 "$WORLD/tmux"
  : >"$WORLD/stub-calls"
  for tool in $STUBS; do
    printf '#!/bin/sh\nprintf "%%s %%s\\n" %s "$*" >>"%s"\nexit 1\n' "$tool" "$WORLD/stub-calls" >"$WORLD/stubs/$tool"
    chmod +x "$WORLD/stubs/$tool"
  done
  # Lavish answers with a fixed version, so the scout brief does not depend on the host.
  # shellcheck disable=SC2016 # the stub's own $1
  printf '#!/bin/sh\n[ "$1" = --version ] && { echo "lavish-axi 0.1.80"; exit 0; }\nexit 1\n' >"$WORLD/lavish/lavish-axi"
  chmod +x "$WORLD/lavish/lavish-axi"
  fx_git init -q --bare "$WORLD/origin.git"
  fx_git init -q "$WORLD/seed"
  fx_git -C "$WORLD/seed" commit -q --allow-empty -m init
  fx_git -C "$WORLD/seed" branch "$BRANCH"
  fx_git -C "$WORLD/seed" push -q "$WORLD/origin.git" main "$BRANCH"
  fx_git -C "$WORLD/origin.git" symbolic-ref HEAD refs/heads/main
  fx_git clone -q "$WORLD/origin.git" "$WORLD/projects/$PROJECT"
}

# sealed <home> <command...>: runs one generator of the side under test, from
# its code root, in a cleared environment that points only into the world.
# CHARTER, when set, fills a second-mate charter.
sealed() {
  local home=$1
  shift
  (
    cd "$CODE" || exit 1
    exec env -i HOME="$WORLD/user-home" PATH="$WORLD/lavish:$WORLD/stubs:$PATH" LANG=C LC_ALL=C \
      GIT_CONFIG_NOSYSTEM=1 TMPDIR="$WORLD/tmp" TMUX_TMPDIR="$WORLD/tmux" TREEHOUSE_ROOT="$WORLD/pool" \
      FM_HOME="$home" FM_BACKEND=tmux FM_SPAWN_NO_GUARD=1 ${CHARTER:+FM_SECONDMATE_CHARTER="$CHARTER"} "$@"
  ) </dev/null
}

new_home() {  # <variant>: a new home with nothing configured; prints its path
  local home=$WORLD/homes/$1
  mkdir -p "$home/data" "$home/state" "$home/config"
  printf '%s' "$home"
}

fill_task() {  # <brief>: fills the two task placeholders
  local content
  content=$(cat "$1")
  content=${content//'{TASK}'/$INTENT_TEXT}
  content=${content//'{FIRSTMATE_SPEC}'/$SPEC_TEXT}
  printf '%s\n' "$content" >"$1"
}

keep() {  # <side> <variant> <artifact> <file>: copies one generated file out
  [ -f "$4" ] || return 0
  cp "$4" "$OUT/$1/$2.$3.md"
}

note() {  # <side> <text>: records why a file is missing
  printf '%s\n' "$2" >>"$OUT/$1.notes"
}

# worker <side> <variant> <brief args...> -- <spawn args...>
worker() {
  local side=$1 variant=$2 home id arg seen=0
  local -a brief_args=() spawn_args=()
  shift 2
  for arg in "$@"; do
    if [ "$arg" = -- ]; then seen=1; elif [ "$seen" -eq 0 ]; then brief_args+=("$arg"); else spawn_args+=("$arg"); fi
  done
  home=$(new_home "$variant")
  id=parity-$variant
  printf 'claude\n' >"$home/config/crew-harness"
  if ! sealed "$home" bin/fm-brief.sh "$id" "${brief_args[@]}" >"$WORLD/$variant.brief.out" 2>&1; then
    note "$side" "$variant: fm-brief.sh failed: $(tr '\n' ' ' <"$WORLD/$variant.brief.out" | cut -c1-300)"
    return 0
  fi
  fill_task "$home/data/$id/brief.md"
  keep "$side" "$variant" brief "$home/data/$id/brief.md"
  sealed "$home" bin/fm-spawn.sh "$id" "$WORLD/projects/$PROJECT" "${spawn_args[@]}" >"$WORLD/$variant.spawn.out" 2>&1
  if [ -e "$home/state/$id.meta" ]; then
    note "$side" "$variant: fm-spawn.sh recorded a task; the stubs did not stop it"
  fi
  [ -f "$home/data/$id/launch-brief.md" ] ||
    note "$side" "$variant: no launch file: $(tr '\n' ' ' <"$WORLD/$variant.spawn.out" | cut -c1-300)"
  keep "$side" "$variant" launch "$home/data/$id/launch-brief.md"
  keep "$side" "$variant" brief-after-launch "$home/data/$id/brief.md"
}

# charter <side> <variant> <brief args...>
charter() {
  local side=$1 variant=$2 home
  shift 2
  home=$(new_home "$variant")
  if CHARTER=$CHARTER_TEXT sealed "$home" bin/fm-brief.sh "parity-$variant" "$@" >"$WORLD/$variant.out" 2>&1; then
    keep "$side" "$variant" charter "$home/data/parity-$variant/brief.md"
  else
    note "$side" "$variant: fm-brief.sh failed: $(tr '\n' ' ' <"$WORLD/$variant.out" | cut -c1-300)"
  fi
}

# promotion <side> <variant> <mode>: a scout promoted to a ship of <mode>.
promotion() {
  local side=$1 variant=$2 mode=$3 home id
  home=$(new_home "$variant")
  id=parity-$variant
  if ! sealed "$home" bin/fm-brief.sh "$id" --scout >"$WORLD/$variant.out" 2>&1; then
    note "$side" "$variant: fm-brief.sh failed: $(tr '\n' ' ' <"$WORLD/$variant.out" | cut -c1-300)"
    return 0
  fi
  fill_task "$home/data/$id/brief.md"
  printf 'window=fm-%s\nkind=scout\nworktree=%s\n' "$id" "$WORLD/worktree" >"$home/state/$id.meta"
  if sealed "$home" bin/fm-promote.sh "$id" --mode "$mode" --yolo off >"$WORLD/$variant.promote.out" 2>&1; then
    keep "$side" "$variant" promotion "$home/data/$id/ship-instructions.md"
  else
    note "$side" "$variant: fm-promote.sh failed: $(tr '\n' ' ' <"$WORLD/$variant.promote.out" | cut -c1-300)"
  fi
}

# generate <side>: every kind and mode from the code tree now at $CODE.
generate() {
  local side=$1 mode
  mkdir -p "$OUT/$side"
  : >"$OUT/$side.notes"
  build_world
  worker "$side" scout --scout -- --scout
  worker "$side" scout-base --scout --base-branch "$BRANCH" -- --scout --base-branch "$BRANCH"
  for mode in $MODES; do
    worker "$side" "ship-$mode" "$PROJECT" --mode "$mode" -- --mode "$mode" --yolo off
    worker "$side" "ship-$mode-base" "$PROJECT" --mode "$mode" --base-branch "$BRANCH" -- \
      --mode "$mode" --yolo off --base-branch "$BRANCH"
  done
  charter "$side" secondmate --secondmate "$PROJECT"
  charter "$side" secondmate-no-projects --secondmate --no-projects
  for mode in $MODES; do
    promotion "$side" "promote-$mode" "$mode"
  done
  cp "$WORLD/stub-calls" "$OUT/$side.stub-calls"
}

# The variants and the files each one yields, in report order.
EXPECTED='scout brief launch brief-after-launch
scout-base brief launch brief-after-launch'
for mode in $MODES; do
  EXPECTED="$EXPECTED
ship-$mode brief launch brief-after-launch
ship-$mode-base brief launch brief-after-launch"
done
EXPECTED="$EXPECTED
secondmate charter
secondmate-no-projects charter"
for mode in $MODES; do
  EXPECTED="$EXPECTED
promote-$mode promotion"
done

# --- the two code trees -------------------------------------------------------------

if ! parity_original_base "$ROOT"; then
  not_ok "the original commit is found from history alone" "$PARITY_REASON"
  exit 1
fi
BASE=$PARITY_BASE
ok "the original commit is found from history alone: ${BASE:0:12}"

mkdir -p "$TMP_ROOT/nexus-code" "$TMP_ROOT/original-code"
(
  cd "$ROOT" || exit 1
  git ls-files -z | while IFS= read -r -d '' path; do
    if [ -e "$path" ] || [ -L "$path" ]; then printf '%s\0' "$path"; fi
  done | tar -cf - --null -T -
) | tar -xf - -C "$TMP_ROOT/nexus-code"
git -C "$ROOT" archive --format=tar "$BASE" | tar -xf - -C "$TMP_ROOT/original-code"
if [ -d "$TMP_ROOT/nexus-code/nexus" ] && [ -x "$TMP_ROOT/nexus-code/bin/fm-spawn.sh" ] &&
  [ ! -e "$TMP_ROOT/original-code/nexus" ] && [ -x "$TMP_ROOT/original-code/bin/fm-spawn.sh" ]; then
  ok "one side is this working tree, with nexus/; the other the original's tree, without it"
else
  not_ok "one side is this working tree, with nexus/; the other the original's tree, without it" \
    "the unpacked trees are not the two sides"
  exit 1
fi

# --- generate both sides at the same paths ------------------------------------------

for side in original nexus; do
  mv "$TMP_ROOT/$side-code" "$CODE"
  generate "$side"
  mv "$CODE" "$TMP_ROOT/$side-code"
done

missing=
total=0
while read -r variant artifacts; do
  for artifact in $artifacts; do
    for side in original nexus; do
      total=$((total + 1))
      file=$OUT/$side/$variant.$artifact.md
      if [ ! -s "$file" ]; then
        missing="$missing $side/$variant.$artifact"
      elif [ "$artifact" != charter ] && ! grep -qF "parity-$variant" "$file"; then
        missing="$missing $side/$variant.$artifact(no task id)"
      fi
    done
  done
done <<EOF
$EXPECTED
EOF
if [ -z "$missing" ]; then
  ok "every instruction file was generated on both sides ($total files)"
else
  not_ok "every instruction file was generated on both sides" \
    "missing or empty:$missing; $(cat "$OUT/original.notes" "$OUT/nexus.notes" | tr '\n' ' ')"
fi

calls=$(cat "$OUT/original.stub-calls" "$OUT/nexus.stub-calls" | grep -v '^tmux ' | cut -d' ' -f1 | sort -u | tr '\n' ' ')
records=$(cat "$OUT/original.notes" "$OUT/nexus.notes" | grep -c 'recorded a task')
if [ -z "$calls" ] && [ "$records" -eq 0 ]; then
  ok "nothing beyond the stub terminal was asked for, and no task was recorded"
else
  not_ok "nothing beyond the stub terminal was asked for, and no task was recorded" \
    "stubs called: ${calls:-none}; tasks recorded: $records"
fi

# --- compare ------------------------------------------------------------------------

while read -r variant artifacts; do
  differs=
  for artifact in $artifacts; do
    original=$OUT/original/$variant.$artifact.md nexus=$OUT/nexus/$variant.$artifact.md
    if [ ! -f "$original" ] || [ ! -f "$nexus" ]; then
      differs="$differs $artifact(missing)"
    elif ! cmp -s "$original" "$nexus"; then
      differs="$differs $artifact"
      diff -u "$original" "$nexus" | sed -n '3,22s/^/# /p' >"$TMP_ROOT/diff.$variant"
    fi
  done
  label=$(printf '%s' "$artifacts" | sed 's/ /, /g')
  if [ -z "$differs" ]; then
    ok "$variant: $label byte-identical to the original's"
  else
    not_ok "$variant: $label byte-identical to the original's" "differs:$differs"
    [ ! -s "$TMP_ROOT/diff.$variant" ] || cat "$TMP_ROOT/diff.$variant"
  fi
done <<EOF
$EXPECTED
EOF

[ "$FAILURES" -eq 0 ]
