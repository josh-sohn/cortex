#!/usr/bin/env bash
# nexus/tests/pi-screen.test.sh - the Protoss screen on Pi, the extension .pi/extensions/nexus-protoss.ts.
#
# Run from the repository root: bash nexus/tests/pi-screen.test.sh
# Prints one line per case. No Pi runs: pi-stand-in.mjs plays Pi 1.12.0, sends
# the extension Pi's events and lays its rows out as that version does, which
# was read in the package Pi publishes. The cases themselves are in
# pi-screen.mjs and need Node.
#
# The primary's window is also read by the tools that type into it. So the
# windows stored in fixtures/pi-screen, which the extension drew through the
# stand-in, are read by their real readers through window-lib.sh, with the
# screen on and off, and each reader has to give one answer for both. Only a
# running turn may be found with the screen on where it is not without it:
# Pi 1.12.0 says `Working` without the three dots the readers look for, and
# inside the rule above the input, where they then find no composer.
# With NEXUS_TEST_WRITE_WINDOWS set to 1 the windows are stored anew.
#
# The type check reads Pi's published types. It is the one case that needs the
# network, to download the packages with `npm pack` into a temporary folder,
# where nothing of them runs but the compiler. The row on Grok, which shares the
# files that know no tool, is checked with it. It runs where
# NEXUS_TEST_PI_TYPES, or NEXUS_TEST_REQUIRE_TOOLS as in Nexus CI, is set to 1.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../tests/lib.sh"
# shellcheck source=nexus/tests/window-lib.sh
. "$ROOT/nexus/tests/window-lib.sh"

WINDOWS=$ROOT/nexus/tests/fixtures/pi-screen
CLAUDE_WINDOWS=$ROOT/nexus/tests/fixtures/protoss-screen
TMP_ROOT=$(fm_test_tmproot nexus-pi-screen)
PI_VERSION=1.12.0

test_the_extension_against_the_stand_in() {
  TZ=UTC node "$ROOT/nexus/tests/pi-screen.mjs" "$WINDOWS" "${NEXUS_TEST_WRITE_WINDOWS:-}" || fail "a case above failed"
}

# A pair of windows proves nothing about a drawing that is not in it.
test_the_windows_show_every_drawing() {
  local name words
  while IFS='|' read -r name words; do
    fm_composer_strip_ansi < "$WINDOWS/with/$name.ansi" > "$TMP_ROOT/plain"
    assert_grep "$words" "$TMP_ROOT/plain" "$name: the window lacks its drawing"
  done <<'EOF'
start|En taro Adun, Hierarch.
idle|◈ NEXUS  GPT-6.2 Sol high   ◉ OBSERVATORY  ctrl+b a ◉   energy ▰▰▰▰▰▰▰▰▱▱ 84%   weekly limit 59% left, resets Fri
idle|   The Khala is at peace
idle-cards|⣾⠁⣴⢋⡉⢀⠈⣷   2 tasks need your attention
low|energy ▰▱▱▱▱▱▱▱▱▱ 10%   weekly limit 59% left
alert|needs your attention  Send it as a PDF?
working-crowded|· +4 more
working-cards|── ⠋ Warping in ──
working-draft|59% left   Working...
ended-cards-tiny|2 tasks   3 PRs to revi⋯ · +1 more
EOF
  pass "the stored windows show the picture, the model, the effort, the board, the energy, the limits, the psi orb with and without a card, the alert, the working word and its sign, the crowded list and the one row"
}

# rows <capture> <text the first row holds> <how many>: some rows, without colors.
rows() { fm_composer_strip_ansi < "$1" | grep -F -A "$(($3 - 1))" -m 1 -- "$2" | sed 's/[[:space:]]*$//'; }

test_the_pieces_are_those_of_claude_code() {
  assert_equals "$(rows "$CLAUDE_WINDOWS/with/idle-cards.ansi" '⣾⠁⣴⢋⡉⢀⠈⣷' 3)" "$(rows "$WINDOWS/with/idle-cards.ansi" '⣾⠁⣴⢋⡉⢀⠈⣷' 3)" "the orb and the open cards"
  assert_equals "$(rows "$CLAUDE_WINDOWS/with/start.ansi" '           ▀▀▀' 3)" "$(rows "$WINDOWS/with/start.ansi" '           ▀▀▀' 3)" "the picture a chat starts with"
  pass "the orb beside the cards and the picture of the start are row by row those of the Claude Code windows"
}

test_the_readers_answer_the_same() {
  local name state want on count=0 identity
  while IFS='|' read -r name state want on; do
    identity=$'pi\t'$state
    assert_contains "$(fm_composer_strip_ansi < "$WINDOWS/with/$name.ansi")" '◈ NEXUS' "$name: the window with the screen on does not show it"
    assert_no_grep 'NEXUS' "$WINDOWS/without/$name.ansi" "$name: the window with the screen off shows it"
    assert_equals "$want" "$(answers "$WINDOWS/without/$name.ansi" pi "$identity")" "$name, with the screen off"
    assert_equals "${on:-$want}" "$(answers "$WINDOWS/with/$name.ansi" pi "$identity")" "$name, with the screen on"
    count=$((count + 1))
  done <<'EOF'
start|idle|tmux=empty herdr=empty pi=idle any=idle dialog= held=
idle|idle|tmux=empty herdr=empty pi=idle any=idle dialog= held=
idle-cards|idle|tmux=empty herdr=empty pi=idle any=idle dialog= held=
light|idle|tmux=empty herdr=empty pi=idle any=idle dialog= held=
low|idle|tmux=empty herdr=empty pi=idle any=idle dialog= held=
alert|idle|tmux=empty herdr=empty pi=idle any=idle dialog= held=
typed-cards|idle|tmux=pending herdr=pending pi=idle any=idle dialog= held=half a sentence
typed-wrapped-narrow|idle|tmux=pending herdr=pending pi=idle any=idle dialog= held=half a sentence that goes on for longer than the window is wide, so it wraps
ended-cards-tiny|idle|tmux=empty herdr=empty pi=idle any=idle dialog= held=
working|working|tmux=unknown herdr=unknown pi=idle any=idle dialog= held=(no composer)|tmux=unknown herdr=unknown pi=busy any=busy dialog= held=(no composer)
working-cards|working|tmux=unknown herdr=unknown pi=idle any=idle dialog= held=(no composer)|tmux=unknown herdr=unknown pi=busy any=busy dialog= held=(no composer)
working-crowded|working|tmux=unknown herdr=unknown pi=idle any=idle dialog= held=(no composer)|tmux=unknown herdr=unknown pi=busy any=busy dialog= held=(no composer)
working-cards-narrow|working|tmux=unknown herdr=unknown pi=idle any=idle dialog= held=(no composer)|tmux=unknown herdr=unknown pi=busy any=busy dialog= held=(no composer)
working-draft|working|tmux=unknown herdr=unknown pi=idle any=idle dialog= held=(no composer)|tmux=unknown herdr=unknown pi=busy any=busy dialog= held=(no composer)
working-typed|working|tmux=unknown herdr=unknown pi=idle any=idle dialog= held=(no composer)|tmux=unknown herdr=unknown pi=busy any=busy dialog= held=(no composer)
EOF
  assert_equals "$(find "$WINDOWS/with" -name '*.ansi' | grep -c .)" "$count" "the windows compared"
  pass "each reader of the primary's window gives one answer for a window of Pi, with the Protoss screen on and off, and finds every running turn with it on, over $count windows"
}

test_the_types_of_pi() {
  local dir=$TMP_ROOT/types package name
  if [ "${NEXUS_TEST_PI_TYPES:-${NEXUS_TEST_REQUIRE_TOOLS:-}}" != 1 ]; then
    printf 'ok - the extension against the types of Pi %s # SKIP it downloads them, and runs with NEXUS_TEST_PI_TYPES set to 1\n' "$PI_VERSION"
    return 0
  fi
  mkdir -p "$dir/packages"
  (cd "$dir/packages" && npm pack --silent --ignore-scripts "@earendil-works/pi-coding-agent@$PI_VERSION" "@earendil-works/pi-tui@$PI_VERSION" \
    "@earendil-works/pi-ai@$PI_VERSION" "@earendil-works/pi-agent-core@$PI_VERSION" typebox@1.3.27 @types/node@22.19.19 typescript@5.9.3) \
    > "$dir/packed" 2>&1 || fail "the packages could not be downloaded: $(cat "$dir/packed")"
  for package in "$dir"/packages/*.tgz; do
    mkdir "$dir/unpacked"
    tar -xzf "$package" -C "$dir/unpacked" --strip-components 1
    name=$(jq -r .name "$dir/unpacked/package.json")
    mkdir -p "$dir/node_modules/$(dirname "$name")"
    mv "$dir/unpacked" "$dir/node_modules/$name"
  done
  mkdir -p "$dir/.pi/extensions" "$dir/.agents/skills/nexus-protoss"
  cp "$ROOT/.pi/extensions/nexus-protoss.ts" "$dir/.pi/extensions/"
  cp -R "$ROOT/.agents/skills/nexus-protoss/lib" "$ROOT/.agents/skills/nexus-protoss/grok" "$dir/.agents/skills/nexus-protoss/"
  echo '{"type":"module"}' > "$dir/package.json"
  jq -n '{compilerOptions: {allowImportingTsExtensions: true, module: "NodeNext", moduleResolution: "NodeNext", noEmit: true, skipLibCheck: true,
    strict: true, noUncheckedIndexedAccess: true, exactOptionalPropertyTypes: true, erasableSyntaxOnly: true, target: "ES2023", types: ["node"]},
    files: [".pi/extensions/nexus-protoss.ts", ".agents/skills/nexus-protoss/grok/nexus-protoss-grok.ts"]}' > "$dir/tsconfig.json"
  node "$dir/node_modules/typescript/lib/tsc.js" -p "$dir/tsconfig.json" > "$dir/found" || fail "the types of Pi $PI_VERSION refuse the extension, or those of Node the row on Grok: $(cat "$dir/found")"
  # A compiler that finds no types takes everything, so it has to refuse a method Pi does not have.
  sed -i.bak 's/ctx\.getContextUsage()/ctx.getNoSuchThing()/' "$dir/.pi/extensions/nexus-protoss.ts"
  ! node "$dir/node_modules/typescript/lib/tsc.js" -p "$dir/tsconfig.json" > "$dir/found" || fail "the type check does not see Pi's types"
  assert_grep "Property 'getNoSuchThing' does not exist" "$dir/found" "what the type check refuses"
  pass "the extension and what it imports pass a strict type check against the types Pi $PI_VERSION publishes, and so does the row on Grok against those of Node"
}

test_the_extension_against_the_stand_in
test_the_windows_show_every_drawing
test_the_pieces_are_those_of_claude_code
test_the_readers_answer_the_same
test_the_types_of_pi
