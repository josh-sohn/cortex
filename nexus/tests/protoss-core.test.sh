#!/usr/bin/env bash
# nexus/tests/protoss-core.test.sh - the texts, widths, colors and pictures of the Protoss screen, and what it reads of the home.
#
# Run from the repository root: bash nexus/tests/protoss-core.test.sh
# Offline, and needs only Node, which reads the TypeScript of
# .agents/skills/nexus-protoss/lib as it is. Those files know no tool, so they
# are held here once for all of them. What a tool's own layer does is held by
# protoss-screen.test.sh for Claude Code, pi-screen.test.sh for Pi and
# grok.test.sh for Grok.
set -u

cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
exec node nexus/tests/protoss-core.mjs
