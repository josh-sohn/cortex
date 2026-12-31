# Compatibility: what keeps the Firstmate name

Nexus is Firstmate with a thin layer on top, so most of what Nexus runs still carries Firstmate's name.
This page lists every identifier that keeps that name, and why.

## What says Nexus

Only the surfaces a person reads as the product say Nexus:

- the repository's landing page, [`.github/README.md`](../../.github/README.md);
- the Nexus documentation under `nexus/`, starting at [`nexus/README.md`](../README.md);
- the identity section at the end of [`AGENTS.md`](../../AGENTS.md), which tells the agent to call the product and the primary orchestrator Nexus in chat, and which other words chat uses;
- the commands Nexus adds: the `nexus` launcher, the `updatenexus` update command and the `nexus-*` scripts, with their own output;
- the status line of the primary's window, where the [Protoss screen](launcher.md#the-protoss-screen) is switched on;
- the workspaces in herdr: `nexus` for the primary, `archon-<id>` for a second mate, `probe-<task>` for a ship task and `observer-<task>` for a scout, as [the names herdr shows](second-mates.md#the-names-herdr-shows) describes.

Everything else keeps its Firstmate name.
Renaming it would break running homes, live sessions or the next upstream merge, and would change nothing the owner reads in chat, where the product is already called Nexus.

Nexus was called Cortex before: `cortex/`, `cortex-<name>`, `CORTEX_<NAME>` and `updatecortex` in an older link, record or commit are `nexus/`, `nexus-<name>`, `NEXUS_<NAME>` and `updatenexus` now, and none of the old names still works.
The `cortex` in Firstmate's own files is something else, [another vendor's worker runtime](launcher.md#the-worker-runtime-named-cortex).

## The rule for new work

Nexus adds new names beside the inherited ones and never renames an inherited one.
New scripts are `nexus/bin/nexus-<name>.sh`, new settings start with `nexus-`, and a Nexus command that replaces an inherited one leaves the inherited name working as its alias.

## Identifiers that keep their name

| Identifier | Where it is defined or matched | Why it keeps its name |
| --- | --- | --- |
| The `fm-*` scripts in `bin/` and the `FM_*` environment variables | Every script, skill, generated worker instruction, second-mate charter and test | They are named in every agent's operating contract and in hundreds of upstream files, so a rename would conflict with nearly every upstream change. |
| The installation's folder name `firstmate` and its home path | The clone's directory, the worker pool name, harness memory folders, second-mate charters and parent records | The worker pool is named from the repository's folder name and origin address, a harness memory folder such as Claude Code's is keyed by the working directory, and second-mate homes record the path, so an existing installation adopts Nexus in place rather than being moved. |
| The herdr workspace labels `firstmate`, `2ndmate-<id>` and `└ <task> · p:<token>`, in upstream's code, records and messages | `bin/backends/herdr.sh`, `bin/fm-spawn.sh` and `bin/fm-herdr-session-cleanup.sh` | herdr itself shows `nexus`, `archon-<id>` and, by the task's kind, `└ probe-<task> · p:<token>` or `└ observer-<task> · p:<token>`. `nexus/bin/nexus-herdr-labels-lib.sh` translates them where upstream's code talks to herdr, so that code finds a workspace under either name and stays as upstream wrote it. A home whose own folder holds no such code, such as a lab home, keeps upstream's labels in herdr too, and so does a call that names no home, as some of upstream's tests make. |
| The other terminal session labels: the tmux and zellij session `firstmate`, the titles and tags the remaining backends build from `firstmate` and `2ndmate-<id>`, the `firstmate-boot` workspace, the `firstmate.home` and `firstmate.task` labels and herdr's `firstmate-server-owner` marker | `bin/backends/`, `bin/fm-backend-hometag-lib.sh` and `bin/fm-primary-boot.sh` | Live panes and sessions are found by matching these exact labels, so a renamed label would lose every session started under the old one. |
| The notice lines `: Firstmate instruction waiting:` and `: Firstmate operational input waiting:`, and the operation marker `FIRSTMATE_OP: v1` | `bin/fm-task-inbox-lib.sh` and `bin/fm-operational-input.sh`, matched by the calm mod, the Pi extensions, notice recovery and the tests | They are protocol rather than prose: extensions and recovery code match the exact text, agent harnesses recognize these records as first-party instructions, and the operation marker is declared permanent in its own script. |
| Protocol and state formats: the `[fm-from-firstmate]` label, the status verbs (`working`, `needs-decision`, `blocked`, `paused`, `done`, `failed`), and the state, lock, meta, inbox and backlog records | `bin/fm-operational-input.sh`, `bin/fm-classify-lib.sh` and the owners named in `docs/configuration.md` | Homes, workers and watchers read each other's records, so a renamed label or field would make a running home misread work already under way. |
| The role file `config/firstmate-role`, the second-mate homes folder and the `.fm-secondmate-home` marker | `bin/fm-role-lib.sh`, `bin/fm-home-seed.sh` and `docs/configuration.md`, plus each home's second-mate registry and charters | Scripts read these exact paths and existing homes have recorded them, so a new name would orphan homes that already exist. |
| The `fm/` branch prefix | `bin/fm-project-mode.sh` | It is the default prefix of every worker branch and is recorded in live tasks, and a project can already register its own prefix without a rename. |
| Skill names that contain Firstmate: `firstmate-calm`, `firstmate-codexapp`, `firstmate-coding-guidelines`, `firstmate-orca`, `firstmate-self-repo` and the legacy update command `updatefirstmate` | `.agents/skills/` and `.claude/mods/` | They are named in `AGENTS.md`'s load triggers, in other skills and in charters, and `updatefirstmate` stays as the alias of `updatenexus` so both names reach the same updater and the same settings file. |
| Upstream's `README.md`, its translations, and the rest of upstream's prose under `docs/`, `CONTRIBUTING.md` and skill descriptions | The repository root, `docs/` and `.agents/skills/` | Upstream rewrites these often and in twelve languages, so Nexus leaves them as upstream's guide to everything it inherits and puts its own landing page in `.github/README.md`, which GitHub shows first. |
| Messages and help text printed by scripts in `bin/`, and the test assertions that check them | `bin/` and `tests/` | The tests assert the exact text and the owner reads outcomes in chat rather than in script output, so renaming them would add merge conflicts and change nothing anyone reads. |
| The crew vocabulary: captain, first mate, second mate, crewmate, ship and scout | `AGENTS.md`, the skills and generated worker instructions | The terms are what the contract, the skills and the scripts are written in. Only chat with the owner differs: there the product is Nexus, the owner is addressed as "Hierarch", a worker is a probe and a scout is an observer, while each second mate keeps its own name. |

## The identity section in `AGENTS.md`

`AGENTS.md` is the only upstream file the identity work edits, recorded as integration point [`IP2`](../integration-points/IP2).
Claude Code reads that file through the import line in `CLAUDE.md` and Pi reads it directly, both shown by upstream's own records; the Codex CLI is presumed to, which upstream's adapter presupposes and no record states, and upstream's other runtimes were not examined.
[Harnesses](harnesses.md#context-management) labels the claim `static inspection` for those three, and wherever the file is read the product's name travels with the repository rather than living in one home's private notes.

The section is appended at the very end and begins with the marker line `<!-- nexus:IP2 - keep this section last -->`.
Appended text conflicts least with upstream's frequent edits, and if a harness ever truncates the file, the product name is the only thing lost.
It adds twelve lines to the always-loaded instructions: 1,215 bytes and 205 words, counting the blank line before the marker.

When an upstream merge touches the end of `AGENTS.md`, keep upstream's text byte for byte and the Nexus section after it.
[`nexus/tests/identity.test.sh`](../tests/identity.test.sh) checks that the marker appears exactly once and opens the file's last section, that everything above it is upstream's file unchanged, and that `LICENSE` is upstream's file unchanged.

## Licensing and attribution

`LICENSE` is upstream's MIT license with its copyright notice, kept byte for byte.
Upstream's README, its attribution links and its copyright lines stay as upstream wrote them.
