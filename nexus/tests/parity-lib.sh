# shellcheck shell=bash
# nexus/tests/parity-lib.sh - finds the original Firstmate commit a Nexus
# history is built on, and lists the files Nexus adds outside nexus/, for
# the tests that compare Nexus with the original.
#
# Usage: . nexus/tests/parity-lib.sh
#        parity_original_base <repo>
#          sets PARITY_BASE to the commit, or PARITY_REASON and returns 1
#        PARITY_OUTSIDE
#          the files Nexus adds outside nexus/, one path per line
#
# The original commit is the newest upstream commit the history of HEAD has
# integrated, found from history alone, so no remote is needed and the answer
# follows every sync. nexus/provenance/firstmate.json names the original's
# repository and branch but no commit, so it cannot answer this offline.
#
# This file owns the rule, and every Nexus test that needs the original
# commit uses it. Upstream's tree never holds the folder Nexus keeps its files
# in and every Nexus commit's tree does, under one of the names in
# PARITY_FOLDERS, so walking back from HEAD through commits that hold it stops
# at the upstream commits Nexus is built on, and the newest of those is the
# original commit. Merging a newer upstream commit adds it to that boundary.
# There must be exactly one newest boundary commit. A shallow history hides the
# boundary and is refused.

# PARITY_OUTSIDE is the one list of the files Nexus adds outside nexus/:
# the ones a tool reads only from that place. integration-points.test.sh holds
# the working tree to it and readme-index.test.sh holds nexus/README.md to it.
# Adding to it is a deliberate change.
# shellcheck disable=SC2034 # Read by the tests that source this file.
PARITY_OUTSIDE='.agents/skills/nexus-protoss/.claude-plugin/plugin.json
.agents/skills/nexus-protoss/grok/nexus-protoss-grok.ts
.agents/skills/nexus-protoss/hooks/hooks.json
.agents/skills/nexus-protoss/hooks/nexus-protoss-claude.ts
.agents/skills/nexus-protoss/hooks/register.ts
.agents/skills/nexus-protoss/lib/nexus-protoss-drawings.ts
.agents/skills/nexus-protoss/lib/nexus-protoss-home.ts
.agents/skills/nexus-protoss/lib/nexus-protoss-node.ts
.agents/skills/nexus-protoss/lib/nexus-protoss-pictures.ts
.agents/skills/nexus-protoss/lib/nexus-protoss-screen.ts
.agents/skills/nexus-protoss/lib/nexus-protoss-terminal.ts
.agents/skills/nexus-protoss/tests/protoss.test.ts
.agents/skills/nexus-sidebar/.claude-plugin/plugin.json
.agents/skills/nexus-sidebar/hooks/hooks.json
.agents/skills/nexus-sidebar/hooks/register.ts
.agents/skills/nexus-sidebar/tests/sidebar.test.ts
.agents/skills/updatenexus/SKILL.md
.github/CODEOWNERS
.github/README.md
.github/workflows/nexus-ci.yml
.github/workflows/nexus-sync-firstmate.yml
.github/workflows/nexus-sync-pstack.yml
.pi/extensions/nexus-protoss.ts
THIRD_PARTY_NOTICES.md'

# PARITY_FOLDERS is every name the folder has had in the history, the present
# one first.
PARITY_FOLDERS='nexus cortex'

# parity_original_base <repo>
# shellcheck disable=SC2034 # PARITY_BASE and PARITY_REASON are the results
parity_original_base() {
  local dir=$1 head boundary newest
  PARITY_BASE=
  PARITY_REASON=
  if [ "$(git -C "$dir" rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then
    PARITY_REASON="the history is shallow, so the original commit cannot be found; use a full clone"
    return 1
  fi
  if ! head=$(git -C "$dir" rev-parse --verify -q 'HEAD^{commit}'); then
    PARITY_REASON="no HEAD commit"
    return 1
  fi
  # One git call says which commits hold the folder, another gives every
  # commit's parents; awk walks back from HEAD through the ones that hold it.
  boundary=$(awk -v head="$head" '
    FNR == NR {
      if ($NF != "missing") holds[$1] = 1
      next
    }
    { parents[$1] = $0 }
    END {
      queue[0] = head
      n = 1
      for (i = 0; i < n; i++) {
        c = queue[i]
        if (c in seen) continue
        seen[c] = 1
        if (!(c in holds)) { print c; continue }
        k = split(parents[c], word, " ")
        for (j = 2; j <= k; j++) queue[n++] = word[j]
      }
    }' \
    <(git -C "$dir" rev-list "$head" |
      awk -v folders="$PARITY_FOLDERS" 'BEGIN { n = split(folders, name, " ") } { for (i = 1; i <= n; i++) print $1 ":" name[i], $1 }' |
      git -C "$dir" cat-file --batch-check='%(rest) %(objecttype)') \
    <(git -C "$dir" rev-list --parents "$head"))
  if [ -z "$boundary" ]; then
    PARITY_REASON="no commit without the nexus folder is reachable from HEAD, so the original's history is missing"
    return 1
  fi
  if [ "$boundary" = "$head" ]; then
    PARITY_REASON="HEAD holds no nexus folder, so it is not a Nexus commit"
    return 1
  fi
  # shellcheck disable=SC2086 # one commit id per word
  if ! newest=$(git -C "$dir" merge-base --independent $boundary); then
    PARITY_REASON="git merge-base failed"
    return 1
  fi
  if [ "$(printf '%s\n' "$newest" | grep -c .)" -ne 1 ]; then
    PARITY_REASON="more than one newest original commit: $(printf '%s' "$newest" | tr '\n' ' ')"
    return 1
  fi
  PARITY_BASE=$newest
}
