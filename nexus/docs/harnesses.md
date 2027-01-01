# Harnesses: Claude Code, Pi and the Codex CLI

Nexus is meant to run wherever Firstmate runs.
This page says, for each part Nexus adds, what is known about it on Claude Code, on Pi and on the Codex CLI, and how it is known.
Every claim carries one of five labels, and no claim is `live test` unless a dated run of that harness is listed under [Live runs](#live-runs), or for Grok, which has no column, in [its own section](#the-nexus-row-on-grok).
Upstream's adapters are described only where Nexus meets them, and the pages linked from each section own their details.

## The labels

| Label | What stands behind the claim |
| --- | --- |
| `automated test` | A test in this repository runs the part's real code and checks what the row claims; the harness plays no part in that behavior, so the one test stands for all three columns. |
| `simulated test` | A test checks it against a stand-in for the harness, such as a stub command, a hook input the test wrote or a fake terminal, which shows Nexus's side and nothing about the harness's. |
| `static inspection` | It was read from the code, or from upstream's adapter documents and verification records, on this commit, and nothing was run for the claim. |
| `live test` | It was run in a real session of that harness, and the run is listed under [Live runs](#live-runs), or for Grok in [its section](#the-nexus-row-on-grok). |
| `untested assumption` | It is expected to hold, and none of the above stands behind it. |

A cell may add one word after its label.

- `enforced`: a script refuses, or computes the result, whatever the agent does.
- `advisory`: it is text the agent is asked to follow, and nothing notices when it is skipped.
- `absent`: the part does nothing on that harness, and the label says how that is known.

[`tests/harnesses.test.sh`](../tests/harnesses.test.sh) holds both tables below to these words, to the parts that exist in this copy, and to the list of live runs.

## The parts

| Row | Parts | What is claimed | Claude Code | Pi | Codex CLI | Evidence |
| --- | --- | --- | --- | --- | --- | --- |
| `launcher` | [`bin/nexus`](../bin/nexus), [`bin/nexus-primary-lib.sh`](../bin/nexus-primary-lib.sh), the settings `config/nexus-primary` and `config/nexus-primary-args` | It changes to the home and replaces itself with the configured harness command and the arguments kept for it, so no process of its own stays above the session, and it refuses a worker runtime's launch arguments | simulated test, enforced | live test, enforced | simulated test, enforced | [`tests/launcher.test.sh`](../tests/launcher.test.sh) |
| `doctor` | [`bin/nexus-doctor.sh`](../bin/nexus-doctor.sh) | It reads git settings and records and reports whether the home updates from Nexus alone, with no harness in the path | automated test | automated test | automated test | [`tests/doctor.test.sh`](../tests/doctor.test.sh) |
| `status` | [`bin/nexus-status.sh`](../bin/nexus-status.sh) | It reports revisions, pending updates, each worker's recorded harness and the number of listed machines from records, and starts nothing | automated test | automated test | automated test | [`tests/status.test.sh`](../tests/status.test.sh) |
| `fleet` | [`bin/nexus-fleet.sh`](../bin/nexus-fleet.sh), [`bin/nexus-fleet-lib.sh`](../bin/nexus-fleet-lib.sh), the private layer's `machines` file | A person runs it: it reads the machine list, asks each listed machine one fixed read-only question, over `ssh` or directly for the machine itself, and prints a digest, with no harness in the path and no session started or woken | automated test | automated test | automated test | [`tests/fleet.test.sh`](../tests/fleet.test.sh) |
| `fleet-gate` | [`bin/nexus-fleet-gate.sh`](../bin/nexus-fleet-gate.sh), the switch `config/nexus-fleet-text` | An SSH server runs it as a key's forced command: it serves one fixed request for one home, runs three of upstream's read-only views and refuses everything else, whatever harness that home's sessions use | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/fleet.test.sh`](../tests/fleet.test.sh) |
| `sync` | [`bin/nexus-sync.sh`](../bin/nexus-sync.sh), [`bin/nexus-provenance-lib.sh`](../bin/nexus-provenance-lib.sh) | It compares upstream with Nexus through git and `gh api`, in a workflow or by hand | automated test | automated test | automated test | [`tests/sync.test.sh`](../tests/sync.test.sh), [`tests/provenance-lib.test.sh`](../tests/provenance-lib.test.sh) |
| `daily-updates` | [`bin/nexus-daily-updates.sh`](../bin/nexus-daily-updates.sh), [`bin/nexus-daily-updates-lib.sh`](../bin/nexus-daily-updates-lib.sh), [`bin/nexus-axi-update.sh`](../bin/nexus-axi-update.sh), the switch `config/nexus-daily-updates` | The watcher's registered check starts the day's work in the background and returns, whichever harness started that watcher; it reads Claude Code's lists of plugins as files and starts no harness | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/daily-updates.test.sh`](../tests/daily-updates.test.sh), [`tests/axi-update.test.sh`](../tests/axi-update.test.sh) |
| `workflows` | [`nexus-ci.yml`](../../.github/workflows/nexus-ci.yml), [`nexus-sync-firstmate.yml`](../../.github/workflows/nexus-sync-firstmate.yml), [`nexus-sync-pstack.yml`](../../.github/workflows/nexus-sync-pstack.yml) | They run on the hosting service's runners, on a push, a pull request, a schedule or by hand, and never inside a session | automated test | automated test | automated test | [`tests/workflows.test.sh`](../tests/workflows.test.sh) |
| `publish-check` | [`bin/nexus-publish-check.sh`](../bin/nexus-publish-check.sh), [`hooks/pre-push`](../hooks/pre-push) | Where the hook is installed, git runs it on a push, and the check refuses private paths, links, words and secrets, whichever harness made the commits | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/publish-check.test.sh`](../tests/publish-check.test.sh) |
| `private-layer` | [`bin/nexus-private.sh`](../bin/nexus-private.sh) with its `link`, `verify` and `switches` subcommands, [`bin/nexus-private-lib.sh`](../bin/nexus-private-lib.sh), the setting `config/nexus-private` | The pointer and the home's id are read one way by every script, the skill links are made and verified by a script, and a home's switches are created by a script that refuses any that home's code does not read | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/private-layer.test.sh`](../tests/private-layer.test.sh), [`tests/private-pointer.test.sh`](../tests/private-pointer.test.sh), [`tests/switches.test.sh`](../tests/switches.test.sh) |
| `private-skill-links` | The links that `nexus private link` makes in a home's `.agents/skills/` | The harness lists a private skill whose folder is a link to a place outside the repository, and loads it when asked | untested assumption, advisory | untested assumption, advisory | untested assumption, advisory | [Private skill links](#private-skill-links) |
| `quality-script` | [`bin/nexus-quality.sh`](../bin/nexus-quality.sh), [`quality/rules.default`](../quality/rules.default) | The mode, the level and the verdict on an evidence file are computed from files and git, with no harness among the inputs | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/quality-script.test.sh`](../tests/quality-script.test.sh) |
| `launch-hook` | [`bin/nexus-spawn-hook.sh`](../bin/nexus-spawn-hook.sh), [`integration-points/IP1`](../integration-points/IP1) | Before the launch script fills any harness's command, a ship worker's first launch gets one quality section, an unconfigured home gets nothing, and `strict` refuses a high-level task outside the pipeline | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/spawn-hook.test.sh`](../tests/spawn-hook.test.sh), [`tests/off-identity.test.sh`](../tests/off-identity.test.sh) |
| `allowed-tools` | [`bin/nexus-allowed-tools-lib.sh`](../bin/nexus-allowed-tools-lib.sh), the setting `config/nexus-allowed-tools` | A worker's launch on another tool than Claude Code is refused before anything starts, unless the list lets the project go to that tool and model provider; Claude Code is always allowed | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/spawn-hook.test.sh`](../tests/spawn-hook.test.sh) |
| `quality-texts` | [`quality/low.md`](../quality/low.md), [`quality/standard.md`](../quality/standard.md), [`quality/high.md`](../quality/high.md) | The section reaches the worker as plain text inside its instructions, with no skill syntax and no tool name in it, and what it asks is advice | static inspection, advisory | static inspection, advisory | static inspection, advisory | [Worker instruction delivery](#worker-instruction-delivery), [`tests/quality-texts.test.sh`](../tests/quality-texts.test.sh) |
| `reference-copies` | [`quality/blast-radius.md`](../quality/blast-radius.md), [`quality/benchmark.md`](../quality/benchmark.md), and the copies a launch puts in the task's data folder | Every file a section sends a worker to is inside the task's data folder, which that harness's worker can read under upstream's default launch | static inspection | static inspection | static inspection | [What a worker can read](#what-a-worker-can-read), [`tests/spawn-hook.test.sh`](../tests/spawn-hook.test.sh) |
| `evidence-check` | The worker's own run of `nexus-quality.sh check` and `floor --diff`, its evidence file, and the line it writes there when it raises its level | Under upstream's default launch the worker is given a shell that can run the script and write the evidence file, and whether it does so is up to the worker | static inspection, advisory | static inspection, advisory | static inspection, advisory | [What a worker can run](#what-a-worker-can-run) |
| `update-notice` | [`bin/nexus-update-notice-lib.sh`](../bin/nexus-update-notice-lib.sh), [`integration-points/IP5`](../integration-points/IP5), the switch `config/nexus-update-notice-dedupe` | The repeat test runs inside upstream's tool update check, a child of the watcher, whichever harness started that watcher | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/update-notice-repeat.test.sh`](../tests/update-notice-repeat.test.sh), [The update notice](#the-update-notice) |
| `close-finished` | [`bin/nexus-close-finished-lib.sh`](../bin/nexus-close-finished-lib.sh), [`integration-points/IP9`](../integration-points/IP9), [`integration-points/IP10`](../integration-points/IP10), [`integration-points/IP11`](../integration-points/IP11), [`integration-points/IP12`](../integration-points/IP12) | It decides from upstream's records and the forge, and leaves the stop and the relaunch of an agent to upstream's control script, which knows each harness; shown with a stand-in for the agent | simulated test | simulated test | simulated test | [`tests/close-finished.test.sh`](../tests/close-finished.test.sh) |
| `herdr-labels` | [`bin/nexus-herdr-labels-lib.sh`](../bin/nexus-herdr-labels-lib.sh), [`bin/nexus-herdr-labels.sh`](../bin/nexus-herdr-labels.sh), [`integration-points/IP8`](../integration-points/IP8) | The names of the homes' and tasks' workspaces are translated between upstream's herdr adapter and herdr, a task's tab opens in the window of the probes when there is one, and a person runs the command that renames a home's, with no harness in the path | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/herdr-labels.test.sh`](../tests/herdr-labels.test.sh) |
| `cards` | [`bin/nexus-cards.sh`](../bin/nexus-cards.sh), [`bin/nexus-cards-lib.sh`](../bin/nexus-cards-lib.sh), [`bin/nexus_cards.py`](../bin/nexus_cards.py), [`bin/nexus_columns.py`](../bin/nexus_columns.py) | It keeps the cards in files of the home and reads the other columns from upstream's records and herdr's list, whichever harness each worker runs, and refuses a title that upstream's readers of the primary's window take for a running turn | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/cards.test.sh`](../tests/cards.test.sh) |
| `board` | [`bin/nexus-board.sh`](../bin/nexus-board.sh), [`bin/nexus-board-lib.sh`](../bin/nexus-board-lib.sh), [`bin/nexus_board.py`](../bin/nexus_board.py), [`bin/nexus_board_messages.py`](../bin/nexus_board_messages.py), [`bin/nexus_screen.py`](../bin/nexus_screen.py), [`bin/nexus_settings.py`](../bin/nexus_settings.py), the switch `config/nexus-board` | It shows what the cards command reads, and types an answer into the primary's prompt with upstream's own code for reading and submitting a prompt in herdr, which knows each harness's prompt; it was tried live with Claude Code only | automated test, enforced | static inspection, enforced | static inspection, enforced | [`tests/board.test.sh`](../tests/board.test.sh), [`tests/board-messages.test.sh`](../tests/board-messages.test.sh), [The Observatory](second-mates.md#the-observatory) |
| `messages` | [`bin/nexus-messages.sh`](../bin/nexus-messages.sh), [`bin/nexus_messages.py`](../bin/nexus_messages.py), [`bin/nexus_messages_store.py`](../bin/nexus_messages_store.py), [`bin/nexus_messages_setup.py`](../bin/nexus_messages_setup.py), [`bin/nexus_sources.py`](../bin/nexus_sources.py), [`bin/nexus_reader.py`](../bin/nexus_reader.py), the settings `config/nexus-messages`, `config/nexus-messages-rules` and `config/nexus-messages-writing`, [`integration-points/IP13`](../integration-points/IP13) | The watcher starts it, whichever harness the primary is, and it starts short sessions of Claude Code of its own that can only read; what they answer is checked before anything is written. The start of a session has Claude Code list the account's connections, whose lines it reads as Claude Code 2.1.358 prints them; a line it does not know changes nothing, and `nexus messages status` shows it | simulated test, enforced | simulated test, enforced | simulated test, enforced | [`tests/messages.test.sh`](../tests/messages.test.sh), [`tests/messages-setup.test.sh`](../tests/messages-setup.test.sh), [the messages](launcher.md#the-messages) |
| `limits` | [`bin/nexus-limits.sh`](../bin/nexus-limits.sh) | The watcher starts it, whichever harness the primary is, and it writes what `quota-axi` says of the plans' limits to one file, which the screens on Claude Code, Pi and Grok read; it starts no harness and no model | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/limits.test.sh`](../tests/limits.test.sh), [the limits](launcher.md#the-limits) |
| `waiting-list` | [`bin/nexus-waiting.sh`](../bin/nexus-waiting.sh) | It prints the open cards' titles from the homes' files, with no harness in the path | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/waiting.test.sh`](../tests/waiting.test.sh) |
| `working-counts` | [`bin/nexus-working.sh`](../bin/nexus-working.sh) | It counts the second mates, workers and scouts in the middle of a turn from upstream's records and herdr's list, whichever harness each of them runs, and starts nothing | automated test | automated test | automated test | [`tests/working.test.sh`](../tests/working.test.sh) |
| `protoss-screen` | The mod in `.agents/skills/nexus-protoss`: [manifest](../../.agents/skills/nexus-protoss/.claude-plugin/plugin.json), [module list](../../.agents/skills/nexus-protoss/hooks/hooks.json), [module](../../.agents/skills/nexus-protoss/hooks/register.ts), [what Claude Code says](../../.agents/skills/nexus-protoss/hooks/nexus-protoss-claude.ts), [tests](../../.agents/skills/nexus-protoss/tests/protoss.test.ts); the setting `config/nexus-theme` | In the primary's Claude Code window it draws the picture a chat starts with, the status line, the working words, and the open cards with their alert, and changes nothing without its setting; no other harness loads a mod for Claude Code, and Pi has the row below | simulated test, enforced | static inspection, absent | static inspection, absent | [`tests/protoss-screen.test.sh`](../tests/protoss-screen.test.sh), [the Protoss screen](launcher.md#the-protoss-screen) |
| `protoss-screen-pi` | The extension [`.pi/extensions/nexus-protoss.ts`](../../.pi/extensions/nexus-protoss.ts); the setting `config/nexus-theme` | In the primary's Pi window it draws the same pieces from the files in the next row, and changes nothing without the setting; no other harness loads Pi's extensions | static inspection, absent | live test, enforced | static inspection, absent | [`tests/pi-screen.test.sh`](../tests/pi-screen.test.sh), [the Protoss screen on Pi](#the-protoss-screen-on-pi) |
| `grok-row` | [`bin/nexus-grok.sh`](../bin/nexus-grok.sh), [`bin/nexus_grok.py`](../bin/nexus_grok.py), the [row](../../.agents/skills/nexus-protoss/grok/nexus-protoss-grok.ts), the setting `config/nexus-grok-colors` | xAI's Grok runs it for the one row it lets a command fill, where a person added the section to Grok's settings; none of the three harnesses here runs it | static inspection, absent | static inspection, absent | static inspection, absent | [`tests/grok.test.sh`](../tests/grok.test.sh), [the Nexus row on Grok](#the-nexus-row-on-grok) |
| `protoss-core` | The files in `.agents/skills/nexus-protoss/lib` that know no tool: [texts and widths](../../.agents/skills/nexus-protoss/lib/nexus-protoss-screen.ts), [pictures](../../.agents/skills/nexus-protoss/lib/nexus-protoss-pictures.ts), [drawings](../../.agents/skills/nexus-protoss/lib/nexus-protoss-drawings.ts), [terminal text](../../.agents/skills/nexus-protoss/lib/nexus-protoss-terminal.ts), [reading of the home](../../.agents/skills/nexus-protoss/lib/nexus-protoss-home.ts) and [what it needs of Node](../../.agents/skills/nexus-protoss/lib/nexus-protoss-node.ts) | Each tool's own layer draws what they return, so a text, a width, a color and a picture is decided once; they run under Node with no harness | automated test | automated test | automated test | [`tests/protoss-core.test.sh`](../tests/protoss-core.test.sh) |
| `sidebar` | [`bin/nexus-sidebar.sh`](../bin/nexus-sidebar.sh), [`bin/nexus_sidebar.py`](../bin/nexus_sidebar.py), [`bin/nexus_base.py`](../bin/nexus_base.py), the switch `config/nexus-sidebar` | It reads the homes' records, tells herdr what its sidebar shows, whichever harness a task runs, and keeps one window in which a small program draws the same; it starts no agent. The agents a task runs itself are shown for Claude Code only | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/sidebar.test.sh`](../tests/sidebar.test.sh) |
| `settings` | [`bin/nexus-settings.sh`](../bin/nexus-settings.sh), [`bin/nexus_recommended.py`](../bin/nexus_recommended.py) | It writes marked blocks into WezTerm's and herdr's settings files and makes the switches of the home, with no harness in the path; the one value it names for Claude Code's settings file means nothing to another harness | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/settings.test.sh`](../tests/settings.test.sh) |
| `sidebar-clock` | The mod in `.agents/skills/nexus-sidebar`: [manifest](../../.agents/skills/nexus-sidebar/.claude-plugin/plugin.json), [module list](../../.agents/skills/nexus-sidebar/hooks/hooks.json), [module](../../.agents/skills/nexus-sidebar/hooks/register.ts), [tests](../../.agents/skills/nexus-sidebar/tests/sidebar.test.ts) | In the primary's Claude Code window it runs the command above every 30 seconds; no other harness loads a mod for Claude Code, so there the sidebar changes only when somebody runs the command | simulated test, enforced | static inspection, absent | static inspection, absent | [`tests/sidebar.test.sh`](../tests/sidebar.test.sh), [the sidebar](second-mates.md#the-sidebar) |
| `error-pause` | [`bin/nexus-error-pause-lib.sh`](../bin/nexus-error-pause-lib.sh), [`integration-points/IP6`](../integration-points/IP6), the switch `config/nexus-error-pause` | In Claude Code's Stop and StopFailure hook the pause between error-ended continuations grows to a ceiling, a turn end that follows a failed turn starts upstream's hand-back with a retry lengthened by that pause, and on another primary nothing of it runs | simulated test, enforced | static inspection, absent | static inspection, absent | [`tests/error-pause.test.sh`](../tests/error-pause.test.sh), [`tests/error-pause-handback.test.sh`](../tests/error-pause-handback.test.sh), [The error pause off Claude Code](#the-error-pause-off-claude-code) |
| `identity` | The last section of [`AGENTS.md`](../../AGENTS.md), [`integration-points/IP2`](../integration-points/IP2) | Claude Code and Pi load the section with the rest of the file, and calling the product Nexus and using its other words in chat is an instruction; the Codex CLI reads project instructions only up to a limit, which the file exceeds at the default its vendor documents, so the section, the file's last, does not reach a Codex session at default settings | static inspection, advisory | static inspection, advisory | untested assumption, absent | [`tests/identity.test.sh`](../tests/identity.test.sh), [Context management](#context-management) |
| `update-skill` | [`updatenexus`](../../.agents/skills/updatenexus/SKILL.md) | The harness lists the skill beside upstream's, and what it tells the agent to run is two scripts | static inspection, advisory | static inspection, advisory | static inspection, advisory | [Skill discovery](#skill-discovery), [`tests/doctor.test.sh`](../tests/doctor.test.sh) |
| `documentation-inventory` | [`integration-points/IP7`](../integration-points/IP7) | The lines Nexus adds to upstream's documentation inventory are read by upstream's check and by no harness | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/documentation-inventory.test.sh`](../tests/documentation-inventory.test.sh) |
| `herdr-test-log` | [`integration-points/IP14`](../integration-points/IP14) | One of upstream's tests logs each call of its stand-in for herdr in one write and waits for a server that is starting, and no harness is in its path | automated test | automated test | automated test | [`tests/integration-points.test.sh`](../tests/integration-points.test.sh) |
| `checkpoint-stop` | [`integration-points/IP15`](../integration-points/IP15), [`integration-points/IP16`](../integration-points/IP16) | Upstream's bounded watcher run stops its watcher with a signal bash cannot lose; it is a shell script that no harness has a part in, and upstream's own test, which holds both files to it, runs it for real | automated test | automated test | automated test | [`tests/integration-points.test.sh`](../tests/integration-points.test.sh) |
| `hc-test-enter` | [`integration-points/IP17`](../integration-points/IP17) | One of upstream's tests reads the keys herdr-core sends without losing one, and its stand-in for a supervisor is a shell loop, so no harness is in its path | automated test | automated test | automated test | [`tests/integration-points.test.sh`](../tests/integration-points.test.sh) |
| `remote-job-lock` | [`integration-points/IP18`](../integration-points/IP18), [`integration-points/IP19`](../integration-points/IP19) | Upstream's worker for remote jobs takes over a dead lock without a second one doing the same; it runs shell commands and no harness has a part in it, and upstream's own test runs two at once | automated test | automated test | automated test | [`tests/integration-points.test.sh`](../tests/integration-points.test.sh) |

Seven things to know when reading it.

- A row labelled `automated test` in all three columns is a part that never meets a harness: a person, a workflow, another script or, for the fleet gate, an SSH server runs it.
  [`tests/responsibilities.test.sh`](../tests/responsibilities.test.sh) is the standing check that no Nexus script, hook line or workflow runs a harness command, the launcher's one start and the reading sessions of the messages apart.
- The launcher's cases start stand-ins named `claude`, `codex`, `pi`, `grok` and a neutral name, so each of its three cells stands on a stand-in of that harness's own name.
  The launcher treats the name as a command and nothing more, and none of the cases starts a real harness; the one on Pi was started by hand, as [the live runs](#live-runs) say.
- The launch hook's cases that launch a worker run three times, with the launch script's Codex, Claude Code and Pi command templates in turn, and each run must leave the same result; the Pi template is given a stand-in executable, because it looks for one.
  A template only builds the command that a fake terminal is handed, so no harness runs, and the quality section does not depend on the harness the hook is told of; what each harness then does with the file is under [Worker instruction delivery](#worker-instruction-delivery).
- The cases of the list of allowed tools launch with the Claude Code, Pi and Grok command templates, and read the Codex CLI's name on the hook alone.
- The two fleet rows are tested against a stand-in for `ssh` and for the server on the far machine, so no machine was reached for them.
  [Fleet](fleet.md#what-a-real-two-machine-trial-has-to-show) lists what a real connection still has to show, and none of it depends on a harness.
- The `status`, `sync`, `daily-updates` and `workflows` rows are tested against a stand-in for the hosting service; [workflows](workflows.md#what-the-first-runs-showed) lists what has run there.
  [Status](status.md#tests), [sync](sync.md#tests) and [workflows](workflows.md#what-is-checked-and-how) say which of their cases are simulated or only read from the files.
- The error pause's hand-back cases run upstream's real supervision host and hand-back owner at a reduced time scale, against a stand-in session and pane, which is why they count as a `simulated test`.

## The ten points

Each row is one place where a harness can differ, with what Nexus adds or changes there.
The sections below say what upstream's adapter does on each harness; all of that is `static inspection` of upstream's own pages, which hold their own dated evidence.

| Point | What Nexus adds or changes | Claude Code | Pi | Codex CLI | Evidence |
| --- | --- | --- | --- | --- | --- |
| `stop-hooks` | One opt-in line in the script Claude Code's Stop and StopFailure hooks run, and nothing in Pi's extensions or Codex's hook file | simulated test, enforced | static inspection, absent | static inspection, absent | [`tests/error-pause.test.sh`](../tests/error-pause.test.sh), [Stop hooks](#stop-hooks) |
| `background-execution` | Seven things, each only in a home that switched it on: the daily updates' run, the reopening of a finished worker's window, the message checks, the readings of the limits, and the timers of the sidebar, the Protoss screen and the Observatory, which end with their windows; only the reopening, through upstream's own script, and the message checks, whose sessions can only read, start a session, and the fleet view's read of a machine is started by a person and ended at a bound | static inspection | static inspection | static inspection | [Background polling](#background-polling) |
| `watcher-re-arming` | Nothing new re-arms the watcher, and on Claude Code the error pause lengthens a wait the hook already makes and still delivers what it held | simulated test, enforced | static inspection, absent | static inspection, absent | [`tests/error-pause.test.sh`](../tests/error-pause.test.sh), [Watcher re-arming](#watcher-re-arming) |
| `native-event-delivery` | No new channel: the update notice and the daily updates arrive as upstream's own check notification | static inspection, absent | static inspection, absent | static inspection, absent | [Native event delivery](#native-event-delivery) |
| `turn-completion` | Nothing: the lines Nexus adds to upstream's files touch no turn-end wiring | static inspection, absent | static inspection, absent | static inspection, absent | [Turn completion](#turn-completion) |
| `session-ownership` | The launcher puts no process of its own between the shell and the harness, so the session lock is owned as if the harness had been typed by hand | simulated test, enforced | simulated test, enforced | simulated test, enforced | [`tests/launcher.test.sh`](../tests/launcher.test.sh), [Session ownership](#session-ownership) |
| `context-management` | Seven lines in the always-loaded `AGENTS.md`, one section in a ship worker's instructions when the quality layer is on, and one more skill in the listing | static inspection | static inspection | static inspection | [Context management](#context-management) |
| `tool-availability` | A worker needs only a shell with git, and write access to its task data folder and its status file, which upstream's own instructions already need | static inspection | static inspection | static inspection | [Tool availability](#tool-availability) |
| `skill-discovery` | One tracked skill, in a home that opted in links to private skills, and no worker instruction that depends on a skill | untested assumption, advisory | untested assumption, advisory | untested assumption, advisory | [Skill discovery](#skill-discovery) |
| `worker-instruction-delivery` | The section is appended to the instruction file before the launch file is rendered from it, so the same bytes go to every harness | automated test, enforced | automated test, enforced | automated test, enforced | [`tests/spawn-hook.test.sh`](../tests/spawn-hook.test.sh), [Worker instruction delivery](#worker-instruction-delivery) |

### Stop hooks

- Claude Code: upstream's `.claude/settings.json` runs the turn-end guard, which can block a turn end, on `Stop`, and the auto-arm, which waits in the background and can wake an idle session, on `Stop` and on `StopFailure`.
- Pi: there is no stop hook; upstream's extension listens for the end of a run and schedules at most one follow-up, and it steps aside when it cannot decide.
- Codex CLI: upstream registers a `Stop` hook in `.codex/hooks.json` that can block once per turn, and a second entry for the opt-in native park; a Codex worker's launch asks Codex to switch its hook layer off.
- [`turnend-guard.md`](../../docs/turnend-guard.md#harness-integrations) owns all three.

Nexus adds one line to the script behind Claude Code's auto-arm, described under [The error pause off Claude Code](#the-error-pause-off-claude-code).
[`tests/integration-points.test.sh`](../tests/integration-points.test.sh) fails when Nexus changes any other upstream file, the hook registrations and Pi's extensions included.

### Background execution

- Claude Code: the auto-arm hook itself stays in the background for the length of a watcher cycle.
- Pi: the watcher extension keeps one child process attached to the Pi process.
- Codex CLI: by default nothing runs in the background, and the model runs a bounded foreground command again and again; the opt-in native park waits in a hook instead.
- [`watcher-continuity.md`](../../docs/watcher-continuity.md#ownership) and the [Codex park setting](../../docs/configuration.md#codex-native-stop-park-configcodex-stop-park) own these.

Nexus adds the daily updates' run, the reopening of a finished worker's window, the message checks, the readings of the limits, and the timers of three windows, each only in a home that switched it on; [Background polling](#background-polling) says what they do and how the rest was checked.

### Watcher re-arming

- Claude Code: the Stop and StopFailure hook re-arms, with no model call.
- Pi: the watcher extension re-arms, and confirms the next cycle before it delivers a notification.
- Codex CLI: by default the model must start the next foreground checkpoint itself; with the native park the hook re-arms.
- The [Claude](../../docs/supervision-protocols/claude.md), [Pi](../../docs/supervision-protocols/pi.md), [Codex park](../../docs/supervision-protocols/codex.md) and [Codex checkpoint](../../docs/supervision-protocols/codex-checkpoint.md) protocols own what each session is told.

Nexus re-arms nothing.
On Claude Code the error pause sets how long an error-ended continuation waits before upstream's hook delivers it, and the hook still delivers it.

### Native event delivery

- Claude Code: the hook's exit status 2 becomes a turn.
- Pi: the extension sends a follow-up message into the session.
- Codex CLI: the foreground command's output is the event; with the native park, the hook queues a message into the session's thread.

Nexus adds no channel.
The one notification it changes is the tool update notice, which stays upstream's check notification and, with the switch on, is repeated less often.
The daily updates report through a check registered as upstream registers any custom check.
The fleet view is not a channel into a session: it prints its digest to the terminal of the person who ran it and writes into no session, on that machine or on another.

### Turn completion

- Claude Code: a worker's own hooks mark each turn's start and end for the supervisor.
- Pi: an extension the launch loads from outside the worktree marks them.
- Codex CLI: a notify program on the launch marks the turn end, and upstream records the busy state of a Codex worker as unknown.
- The [Claude](../../.agents/skills/harness-adapters/references/harness/claude.md), [Pi](../../.agents/skills/harness-adapters/references/harness/pi.md) and [Codex](../../.agents/skills/harness-adapters/references/harness/codex.md) adapter records own these facts.

Nexus adds nothing here.
A worker's quality steps are ordinary commands inside its own turns.

### Session ownership

On all three harnesses one session holds the home's lock, and upstream decides ownership chiefly from the process tree above the caller.
[`bin/fm-harness.sh`](../../bin/fm-harness.sh) owns how a harness is recognized there.

The launcher is the one Nexus part on that path.
It replaces itself with the harness, so the tree above a session is what it would be had the harness been typed by hand; a case in the launcher's test asks upstream's own detector from inside a started stand-in.

### Context management

- Claude Code: the harness compacts, and upstream's session-start hook prints a short digest again after a clear or a compaction.
- Pi: upstream's extension does the same on Pi's compaction event, and keeps routine notifications in a second conversation.
- Codex CLI: upstream delivers the digest at session start and claims no delivery after a compaction in the interactive session.
- [`sessionstart-nudge.md`](../../docs/sessionstart-nudge.md#harness-transports) owns these.

What Nexus adds to any context is small and, with one exception, the same on every harness.
The identity section is seven lines of `AGENTS.md`, which Claude Code loads through `CLAUDE.md` and Pi loads directly.
The Codex CLI reads `AGENTS.md` too, but only up to a limit on the bytes of project instructions, which its vendor's documentation names `project_doc_max_bytes` and gives as 32 KiB by default.
`AGENTS.md` is larger than that on this commit and the identity section is its last, so a Codex session at default settings is not expected to get the section.
That rests on the vendor's documentation alone: no Codex session was run here, and nothing in this repository sets the limit.
A ship worker's instructions gain one section when the quality layer is on, and the files it names are read only when the worker opens them.
The `updatenexus` skill is one more entry in a harness's skill listing, and so is each private skill a home links.

### Tool availability

- Claude Code: a worker is launched with permission prompts bypassed, or reviewed by a model when the home selects that, and its file tools reach the worktree plus the folders the launch grants.
- Pi: upstream records that Pi has no permission system, so a worker's tools reach everything the user can.
- Codex CLI: a worker is launched with approvals and sandbox bypassed, unless the home selects one of two sandboxed modes.
- A home that hides tools from its workers can launch them only on Claude Code and Pi; upstream [refuses other runtimes](../../docs/configuration.md#worker-tool-exclusions-configcrew-exclude-tools) while that list is not empty.

Nexus needs no tool of its own on any harness: no plugin, no connector, no extension.
[What a worker can read](#what-a-worker-can-read) and [What a worker can run](#what-a-worker-can-run) give the detail.

### Skill discovery

- Claude Code: upstream tracks `.claude/skills` as a link to `.agents/skills`, and a skill is invoked as `/<name>`.
- Pi: upstream's live guard loads `.agents/skills` with Pi's own skill loader, and records no separate invocation form, so a skill is asked for in plain words.
- Codex CLI: upstream records the form `$<name>` and says its built-in skills answer to it.
- The [built-in skills table](../../docs/configuration.md#built-in-skills) and the three adapter records own these.

`updatenexus` is a tracked folder beside `updatefirstmate` with the same front matter, so it is listed wherever upstream's own skills are.
Nothing Nexus gives a worker depends on a skill: the quality section is text in its instructions, and the reference files are opened by path.
[Private skill links](#private-skill-links) covers the linked skills, which are the reason this point is an `untested assumption`.

### Worker instruction delivery

- Claude Code: the launch file is published as a record in the home's state folder, and the launch prompt is one line that names it; a statement added to the system prompt marks that record and the task's inbox as first-party.
- Pi: the launch file is passed, encoded, as one argument of the launch command.
- Codex CLI: the same one argument.
- [`bin/fm-spawn.sh`](../../bin/fm-spawn.sh) owns the launch commands.

The launch file is a copy of the task's instruction file, taken after the Nexus hook has run.
So the section is in the bytes each harness is handed, and no step of the delivery is Nexus's.
The launch hook's test finds the section once in the launch file under each of the three command templates.
What a real worker does with the section is not shown by any test here.

## What a worker can read

The level texts send a worker to files: the high text, the two reference files and its own evidence file.
A launch puts a copy of each text and reference file in the task's data folder, where the evidence file also lives, on every harness alike, because the quality section does not depend on the harness.

- Claude Code: the file tools are checked against the worktree and the folders the launch grants, which are the home's operational inbox, the task's inbox, the task's data folder and the code root's skills folder.
  The copies are inside the third.
  The code root's `nexus/quality/` folder is not granted, which is why the copies exist; upstream's [permission mode section](../../docs/configuration.md#claude-permission-mode-configclaude-permission-mode) describes what a read outside the grants can do.
- Pi: nothing limits what a worker reads, so the copies are reachable, and so are the stored texts.
- Codex CLI: under the default launch nothing limits reads either.
  Under the two sandboxed modes upstream's pages describe limits on writes outside the worktree and on the network, and record a worker in one of them reading its inbox outside the worktree; that a worker reads the copies there is an `untested assumption`.

## What a worker can run

The level texts ask a worker to run the quality script and to write lines into its evidence file, one of them the line that records a raise of its level.
The script needs bash, git and the standard text tools, reads the repository and the evidence file, and writes only a temporary folder.
None of them asks for a status line: a raise is named in the report of finished work, which upstream's instructions already have every worker append.

- Claude Code: the worker has a shell, and its commands run without a prompt, or after a model's review in the reviewed mode.
  The evidence file is in a granted folder.
- Pi: the worker has a shell and no permission system.
- Codex CLI: under the default launch the worker has a shell with no sandbox.
  Under [automatic approval review](../../docs/configuration.md#codex-automatic-approval-review) a write outside the worktree goes to a reviewer first; upstream [records](../../docs/verification/runtime-backends.md#codex-automatic-approval-review) a worker appending its status file that way.
  Under the [restricted mode](../../docs/configuration.md#codex-permission-mode-configcodex-permission-mode) upstream says a status report waits for a person's approval, and the evidence file, which holds the raise line too, is a write of the same kind.

On every harness these steps are advice.
The verdict the script prints is computed, and nothing makes a worker ask for it.

## The error pause off Claude Code

The error pause is one line in `bin/fm-claude-stop-autoarm.sh`, the script behind Claude Code's `Stop` and `StopFailure` hooks, and it runs only in a home that has `config/nexus-error-pause`.

- A home whose primary is the Codex CLI gets nothing, by construction: Codex reads its hooks from `.codex/hooks.json`, which never names that script.
- A home whose primary is Pi gets nothing either: Pi reads no Claude Code settings, and its turn end belongs to upstream's extension.
- One case reaches the script from Pi: a Pi extension that replays Claude Code's hooks.
  Upstream's script recognizes such a call by the session path in the hook's input and ends before Nexus's line.
  When that input cannot be read, upstream's script goes on and Nexus's line with it, where all it can do is set how long an error-ended continuation waits, add one line to it and lengthen the hand-back retry of what that turn end starts.
- The switch file is harmless in such a home: nothing reads it.

Upstream registers a `StopFailure` hook for Claude Code only.
Its Pi and Codex adapters have no counterpart on this commit, so there is no place on those harnesses where the same pause could be added without new upstream code.

## The update notice

The hooked check is `bin/fm-tool-update-check.sh`.
Once it is armed, the watcher runs it as a child on its regular sweep of the home's checks.
The watcher is one script on every primary; only what starts each of its cycles differs.
So the repeat test is reached on all three harnesses, in a home that armed the check and has `config/nexus-update-notice-dedupe`.
Its result reaches the session as upstream's check notification, by each harness's own delivery.

The test runs the real check with no watcher and no harness, which is why its row says `automated test`.
That the watcher runs the check on Pi and on the Codex CLI as it does on Claude Code is `static inspection`: it is the same watcher.

## Private skill links

`nexus private link` puts, for each private skill a home is given, a link in that home's `.agents/skills/` to the skill's folder in the private layer, which is outside every repository copy.

- Claude Code: upstream [records](../../docs/verification/stow-memory.md) that a skill folder hidden from git is still listed and loaded, and it ships one entry of that folder, a plugin, as a link to a place inside the repository.
  A link to a folder outside the repository is not covered by either.
  Claude Code keeps skill descriptions within a share of the context, and drops the least-used first, so each linked skill competes with upstream's own.
- Pi: upstream loads the folder's skills with Pi's own loader in a live guard.
  Whether that loader follows a link out of the repository is not recorded.
- Codex CLI: upstream records how a skill is invoked and not which folders are searched.

So on all three a linked private skill is an `untested assumption`.
The links are made in a home, so they are for that home's own session.
A worker runs in a project's worktree, which has its own skills folder, and nothing Nexus gives a worker depends on a skill.

## The launcher

`nexus` with no argument, or `nexus start`, runs `cd <home>` and then the command named in `config/nexus-primary`, or `claude` when that file is absent, with the caller's environment, the arguments kept in `config/nexus-primary-args` and whatever follows `start`.

- With `pi` in that file it starts `pi` in the home, which is the command upstream gives for a Pi primary under [install and launch](../../docs/configuration.md#install-and-launch).
  Pi then asks once to trust the project and loads upstream's extensions.
- With `codex` it starts `codex` in the home.
  Upstream's Codex hooks find the home from the working directory, which the launcher has set, and the choice of the native park is read when the session starts.
- `config/nexus-primary` holds a command name and nothing else, and `config/nexus-primary-args` holds arguments and nothing else.
  A harness that upstream starts with a marker in the environment, such as the signed Pi wrapper, needs that marker set by the caller, as in `FM_PI_HARNESS=pi-signed nexus`.
  With `pi-signed` in the file and no such marker, the launcher refuses to start and says so in one line: the session would be taken for plain Pi.
  Without `start` nothing is passed on, and an option the launcher does not know is refused.

Whichever harness the primary is, a launch that upstream makes of its worker runtime `cortex` reaches the launcher only through a link of that name, and the launcher then refuses it in one line and starts nothing; [launcher](launcher.md#the-worker-runtime-named-cortex) says how to name the link.

Nothing in Nexus holds a home to its present primary.
The primary is named in one file, its arguments in a second, and only the launcher acts on them; removing both restores the default.
After a switch away from Claude Code the error pause goes quiet, the linked skills and the update skill are found by the new harness's own rules, and every other part behaves as before.
What changes with the primary beyond that is upstream's: its supervision protocol, its hooks and its settings for that harness.

## The Protoss screen on Pi

The extension is written against Pi 1.12.0, the version of 2026-12-25, and sessions of that version have shown it.

- `live test`: real sessions of Pi 1.12.0, started with `nexus` in fresh clones inside an isolated herdr session, with a program of fixed answers in place of a model and Pi's settings in a folder of their own.
  They showed the five pieces in an idle window and with a run under way, an alert when a card opens and one that waits for typed text, a crowded list, a narrow, a tiny and a light window, an aborted run, `/new`, and the screen going and coming back with the setting at `/reload`.
  A second mate's home and a session with a worker's mark, each with the setting on, stayed Pi's own.
- `live test`: upstream's own sender, `bin/backends/herdr.sh`, typed one message into the idle window and one into a run, and each arrived once.
- `live test`: the start-of-session summary came with the first message, one call armed the supervision, and a line added to a made-up task's record woke the idle session by itself.
- `simulated test`: a stand-in plays Pi, sends the extension Pi's events and records what it is asked to draw.
  It shows the five pieces, the energy under each compaction setting, the limits of the plan behind the model, the alert that waits while something is typed, the switch off, a worker's session and a second mate's home, a narrow window and a light ground.
- `simulated test`: windows laid out as Pi 1.12.0 lays them out are read by upstream's own window reader, `bin/fm-composer-lib.sh`, with the screen on and off, and it answers the same for both, but that it finds a running turn only with the screen on.
- `automated test`: the extension passes a strict type check against the types that version publishes.
- `static inspection`: that Pi compacts at the window less its reserve, and that a row wider than the window ends it, were read in the published package.
- `untested assumption`: that `quota-axi` reads the ChatGPT plan with Pi's own sign-in as its code says, and that a real model does what the summary and a waking event ask of it.

Two things the live run showed are upstream's and stand with the screen on or off.
Pi 1.12.0 writes `Working` without the three dots that upstream's reader takes for the sign of a running turn, and puts it inside the rule above the input, where the reader then finds no input at all until the turn ends.
So a message that upstream's sender types into a run arrives, and the sender cannot say that it did.
The Observatory asks the same reader first, so while Pi works it types nothing, says that the answer was not sent, and keeps it.

## The Nexus row on Grok

Grok is no column of the tables above: Nexus claims nothing else for it.
The row was shown by Grok 2.0.31 on 2026-12-31, on macOS and inside herdr, in throwaway homes with a settings folder of their own.
A local stand-in with fixed answers played the model, with no sign-in, so nothing here says how one of xAI's models behaves.

- `live test`: the row in the home's session, idle and during a run, and the plain one in a session elsewhere.
  A card that opens while the session is idle is on the row within ten seconds, and the row fits narrower and lower windows; in a window of about ten rows Grok drops it.
- `live test`: Grok shows the row's colors, on a dark ground of its own unless its theme is a light one.
- `live test`: Grok gives the command the row's own width in `COLUMNS`, the point where it compacts, and its environment, so a worker's mark reaches it.
- `live test`: upstream's own reader finds the prompt with the row in the window, and its sender puts a message into it, idle and during a run.
  It finds the prompt only in the mode Grok calls `always-approve` and with Grok's suggestions for the next message off, with the row or without it.
- `live test`: Grok accepts the section, and saves its settings without the section's marker lines.
- `simulated test`: the command gets that JSON whole, with each field left out in turn, and broken.
  It shows the row at many widths, a home without a card, an old reading of the limits, the colors of both grounds and none, and the plain row of a session in another folder, a worker's, a second mate's and one with the screen off.
- `simulated test`: the row is put into two windows of Grok 1.0.77 that upstream stores, and upstream's window reader, `bin/fm-composer-lib.sh`, finds the same prompt and the same state in them.
- `automated test`: the section is added to and taken out of a settings file in a temporary folder only.
- `static inspection`: that a cloned repository cannot set the row, that a command has ten seconds, and that one which fails has its exit status shown in the row, are read in the guide Grok 2.0.31 brings along.
- `untested assumption`: the weekly limit on the row, which needs the sign-in.

While a run is under way Grok starts the command about twice a second, and each start takes about a quarter of a second.

The same run showed what a main session on Grok 2.0.31 has of upstream's supervision, with the row or without it.

- An event wakes the session when the watcher runs as a background command of Grok's, and the turn-end guard holds a turn that would end without one.
- Upstream takes this version for the Cursor CLI, because Grok sets `CURSOR_AGENT=1` for the commands it runs, so the session's start prints Cursor's supervision instructions and not Grok's.
  Until upstream tells the two apart, such a session learns only from the turn-end guard that it has to start the watcher itself.

## Background polling

Nexus adds background work in seven places, each only in a home that switched it on, and two of them start a session.

- The [daily updates](daily-updates.md) put one command in the background.
  The watcher's round of checks, which upstream already makes, asks a local file whether a day has passed, and only then a run is started; every step of it has a bound, and it ends by itself.
- The [sidebar](second-mates.md#the-sidebar) follows the homes: under Claude Code a clock in the primary's window runs `nexus sidebar sync` every 30 seconds, and the window of the Nexus looks once a second whether its local file changed.
  Both end with the window they run in, and without the switch the clock starts no command.
- The [Protoss screen](launcher.md#the-protoss-screen) looks for changed cards every 3 seconds, in the primary's window alone, on Claude Code and on Pi, and runs no timer while it is off.
- The [Observatory](second-mates.md#the-observatory) reads the records again every 10 seconds while it is open, and nothing of it runs while it is closed.
- The [windows of finished workers](second-mates.md#the-windows-of-finished-workers) are looked at when upstream's own check of the stopped lanes runs, every five minutes.
  An instruction for a closed one puts one command in the background, upstream's `bin/fm-park.sh`, which starts that worker's agent again.
- The [message checks](launcher.md#the-messages) have no clock of their own: a sweep the watcher already makes, every 5 minutes, starts the ones that are due as processes of their own and does not wait for them.
  Each starts one short session that can only read, and ends by itself or at its bound; only one runs per source, and without `config/nexus-messages` none does.
- The [readings of the limits](launcher.md#the-limits) are started by that same sweep, in a home that armed them and has the Protoss screen on.
  Each asks `quota-axi` once and ends by itself or at a bound of one minute.
- Nothing else under `nexus/bin/`, `nexus/hooks/`, the two mods or the Pi extension repeats on a timer, puts a command in the background or installs a scheduled job; this commit was searched for each.
  Two scripts wait for a moment, each up to a bound: `nexus cards` for its lock, and `nexus sidebar` for the program of a window it opened.
- The update notice fix runs inside a sweep the watcher already makes.
- The error pause changes the length of a wait that upstream's hook already makes, inside a hook run that already exists.
- The fleet view reads each listed machine once when a person runs `nexus fleet status`, and nothing repeats it.
  Its two scripts hand each read to upstream's bounded runner, which ends it at its bound, so the command waits for a machine no longer than that and leaves nothing running.
- The two sync workflows run once a day on the hosting service's schedule, and by hand.
  They run on no machine of the owner's and in no session.

[`tests/responsibilities.test.sh`](../tests/responsibilities.test.sh) is evidence for a narrower thing, that Nexus starts no review, pipeline run or worker, and no model but the message checks' own.
It fails when a Nexus script, a line Nexus adds to an upstream script, or a Nexus workflow runs the pipeline, a harness, one of upstream's commands other than those [responsibilities](responsibilities.md) names, a forge tool other than `gh api`, a `gh api` request that asks for a review or starts a run, or a program that reaches the network directly other than `ssh` in the fleet command.
It does not look for a wait, a timed loop or a background job, and it cannot follow a command held in a variable.
So what the list above says of waits, timers and background jobs is `static inspection`, not a test.

## What can be claimed

Only the runs listed next, and the one on Grok in [its own section](#the-nexus-row-on-grok), stand behind a `live test`.
The rest was written on 2026-12-23 on a machine where `command -v` found Claude Code 2.1.353 and found neither `pi` nor `codex`.
Upstream's pages carry their own live evidence for their adapters, at the versions each records; this page repeats none of it as Nexus's.

### Live runs

| Harness | Version | Date | Rows |
| --- | --- | --- | --- |
| Pi | 1.12.0 | 2026-12-31 | `launcher`, `protoss-screen-pi` |

That run had no sign-in and no model: a program on the same machine gave fixed answers, so it says nothing of what a model does.
To record another one, add a line with the harness as its column above names it, the version it printed, the date as `YYYY-MM-DD`, and the names of the rows the run showed, in backticks.
Then change those cells to `live test`; the test accepts a `live test` cell only when such a line names its row and its harness.

### What would turn each open claim into a tested one

For Claude Code, one ship worker launched from a disposable home with the quality layer on would show the delivery, the read of a copy and the worker's own run of the check, and the same home's primary session would show the skill listing.

| Row | On Pi | On the Codex CLI |
| --- | --- | --- |
| `launcher` | Shown, see [the live runs](#live-runs); upstream's opt-in Pi primary test would add a real model. | Start `nexus` in a disposable home whose `config/nexus-primary` holds `codex`, and confirm upstream's session-start digest arrives. |
| `quality-texts` | Launch one ship worker on Pi with the quality layer on, and read the section back from its first turn. | Launch one ship worker on the Codex CLI with the quality layer on, and read the section back from its first turn. |
| `reference-copies` | In that worker, open a file the section names. | In that worker, open a file the section names, once under the default launch and once under each sandboxed mode. |
| `evidence-check` | In that worker, run the check and write the evidence file, the raise line included. | The same, once under the default launch and once under each sandboxed mode. |
| `error-pause` | End a turn of a Pi primary in an opted-in home, with and without a Claude-hook compatibility extension, and confirm the pause record is never written. | End a turn of a Codex primary in an opted-in home and confirm the pause record is never written. |
| `identity` | Ask a Pi primary in a Nexus home what the product is called. | Ask a Codex primary in a Nexus home what the product is called. |
| `update-skill` | Ask a Pi primary to list its skills, and to run the update on a home that has nothing to update. | Type `$updatenexus` in a Codex primary on a home that has nothing to update. |
| `private-skill-links` | Link one harmless private skill into a disposable home, start Pi there and ask for the skill by name. | Link one harmless private skill into a disposable home, start the Codex CLI there and invoke the skill by name. |

Installing a harness is the machine owner's step.
A second harness is tried in its own disposable home, never by switching a home that is in use.

## Verify

```sh
bash nexus/tests/harnesses.test.sh
```

The test reads this page and runs none of the parts.
It fails when a script, a hook, a quality file, an integration point, a workflow or a skill that Nexus holds has no row, when a cell holds anything but one label and at most one of the three words, when a `live test` cell has no matching live run, or when a row labelled as tested names no test that exists.
