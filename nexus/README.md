# Nexus

Nexus is a personal fork of Firstmate.
This folder holds the files Nexus owns, apart from the few that GitHub or the agent harnesses need elsewhere.
Upstream's files stay as upstream wrote them, except a few marked integration points, each recorded under `integration-points/`.
Upstream's [README](../README.md) remains the guide to everything Nexus inherits.

This page is the index of what this copy holds; a part appears here once it is in the copy.
[`tests/readme-index.test.sh`](tests/readme-index.test.sh) fails when a script, document, quality text, integration point, file Nexus owns outside this folder or command of the tests is missing from it, or when it names a path that does not exist.

## What lives here

| Path | Holds |
| --- | --- |
| [`README.md`](README.md) | This page: the layout, commands, runbooks, integration points and documentation index |
| [`bin/`](bin/) | The `nexus` launcher, its `nexus-<name>.sh` subcommands and the `nexus-<name>-lib.sh` libraries that other scripts source |
| [`docs/`](docs/) | One documentation file per topic |
| [`hooks/`](hooks/) | Sample git hooks for a development copy |
| [`integration-points/`](integration-points/) | One file per upstream edit, holding one tab-separated line: the upstream file, its marker text, the purpose and the test that owns it |
| [`provenance/`](provenance/) | The records of each upstream repository and of the material adapted from it |
| [`quality/`](quality/) | The quality texts and the default risk rules |
| [`settings/`](settings/) | The recommended settings: [WezTerm](settings/wezterm.lua), [herdr](settings/herdr.toml) and [the home's switches](settings/home.tsv) |
| [`tests/`](tests/) | One standalone test per topic, `tests/<topic>.test.sh` |

Outside this folder Nexus owns:

- the landing page [`.github/README.md`](../.github/README.md);
- the identity section at the end of [`AGENTS.md`](../AGENTS.md);
- the update command, the [`updatenexus`](../.agents/skills/updatenexus/SKILL.md) skill;
- the [Protoss screen](docs/launcher.md#the-protoss-screen), a mod for Claude Code: its [manifest](../.agents/skills/nexus-protoss/.claude-plugin/plugin.json), its [module list](../.agents/skills/nexus-protoss/hooks/hooks.json), the [module](../.agents/skills/nexus-protoss/hooks/register.ts), [what Claude Code says](../.agents/skills/nexus-protoss/hooks/nexus-protoss-claude.ts) and its [tests](../.agents/skills/nexus-protoss/tests/protoss.test.ts), and in the same folder the files that know no tool: the [texts and widths](../.agents/skills/nexus-protoss/lib/nexus-protoss-screen.ts), the [pictures](../.agents/skills/nexus-protoss/lib/nexus-protoss-pictures.ts), [drawings](../.agents/skills/nexus-protoss/lib/nexus-protoss-drawings.ts), [terminal text](../.agents/skills/nexus-protoss/lib/nexus-protoss-terminal.ts), [reading of the home](../.agents/skills/nexus-protoss/lib/nexus-protoss-home.ts) and [what it needs of Node](../.agents/skills/nexus-protoss/lib/nexus-protoss-node.ts);
- the same screen [on Pi](docs/launcher.md#the-protoss-screen-on-pi), the extension [`.pi/extensions/nexus-protoss.ts`](../.pi/extensions/nexus-protoss.ts), which draws with the files that know no tool;
- its [one row on Grok](docs/launcher.md#the-nexus-row-on-grok), [printed](../.agents/skills/nexus-protoss/grok/nexus-protoss-grok.ts) with the same files;
- the [sidebar's clock](docs/second-mates.md#the-sidebar), a mod for Claude Code: its [manifest](../.agents/skills/nexus-sidebar/.claude-plugin/plugin.json), its [module list](../.agents/skills/nexus-sidebar/hooks/hooks.json), the [module](../.agents/skills/nexus-sidebar/hooks/register.ts) and its [tests](../.agents/skills/nexus-sidebar/tests/sidebar.test.ts);
- the three GitHub workflows [`.github/workflows/nexus-ci.yml`](../.github/workflows/nexus-ci.yml), [`.github/workflows/nexus-sync-firstmate.yml`](../.github/workflows/nexus-sync-firstmate.yml) and [`.github/workflows/nexus-sync-pstack.yml`](../.github/workflows/nexus-sync-pstack.yml), described in [workflows](docs/workflows.md);
- [`.github/CODEOWNERS`](../.github/CODEOWNERS), the one line that names who approves a change; see [who may merge](docs/maintenance.md#who-may-merge);
- [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md), the license of the material Nexus adapts.

## Scripts

Each script's header and `--help` own what it does; `nexus --help` lists the subcommands present.

| Script | Reached as |
| --- | --- |
| [`bin/nexus`](bin/nexus) | `nexus`: the launcher |
| [`bin/nexus-axi-update.sh`](bin/nexus-axi-update.sh) | `nexus axi-update`; run by the daily updates |
| [`bin/nexus-board.sh`](bin/nexus-board.sh) | `nexus board`; run by herdr when a key of the Observatory is pressed |
| [`bin/nexus-cards.sh`](bin/nexus-cards.sh) | `nexus cards` |
| [`bin/nexus-daily-updates.sh`](bin/nexus-daily-updates.sh) | `nexus daily-updates`; its `check` is run by the watcher |
| [`bin/nexus-doctor.sh`](bin/nexus-doctor.sh) | `nexus doctor` |
| [`bin/nexus-fleet.sh`](bin/nexus-fleet.sh) | `nexus fleet` |
| [`bin/nexus-fleet-gate.sh`](bin/nexus-fleet-gate.sh) | `nexus fleet-gate`; run by the SSH server as the forced command of the key another machine reads this one with |
| [`bin/nexus-grok.sh`](bin/nexus-grok.sh) | `nexus grok`; run by Grok for its status line |
| [`bin/nexus-herdr-labels.sh`](bin/nexus-herdr-labels.sh) | `nexus herdr-labels` |
| [`bin/nexus-limits.sh`](bin/nexus-limits.sh) | `nexus limits`; run by the watcher of the primary's home once it is armed |
| [`bin/nexus-messages.sh`](bin/nexus-messages.sh) | `nexus messages`; run by the watcher of the primary's home once it is armed |
| [`bin/nexus-private.sh`](bin/nexus-private.sh) | `nexus private` |
| [`bin/nexus-publish-check.sh`](bin/nexus-publish-check.sh) | `nexus publish-check` |
| [`bin/nexus-quality.sh`](bin/nexus-quality.sh) | `nexus quality` |
| [`bin/nexus-settings.sh`](bin/nexus-settings.sh) | `nexus settings` |
| [`bin/nexus-sidebar.sh`](bin/nexus-sidebar.sh) | `nexus sidebar`; run by the sidebar's clock |
| [`bin/nexus-spawn-hook.sh`](bin/nexus-spawn-hook.sh) | `nexus spawn-hook`; run by `bin/fm-spawn.sh` at a worker's launch |
| [`bin/nexus-status.sh`](bin/nexus-status.sh) | `nexus status` |
| [`bin/nexus-sync.sh`](bin/nexus-sync.sh) | `nexus sync` |
| [`bin/nexus-waiting.sh`](bin/nexus-waiting.sh) | `nexus waiting` |
| [`bin/nexus-working.sh`](bin/nexus-working.sh) | `nexus working`; run by the Protoss screen |
| [`bin/nexus-board-lib.sh`](bin/nexus-board-lib.sh) | sourced for `bin/nexus_board.py`: types a line of the Observatory into the primary's chat |
| [`bin/nexus_board.py`](bin/nexus_board.py) | run by `nexus board`: what the Observatory shows, and the lines it sends |
| [`bin/nexus_board_messages.py`](bin/nexus_board_messages.py) | imported by `bin/nexus_board.py`: the tab with the messages, and its keys |
| [`bin/nexus_screen.py`](bin/nexus_screen.py) | imported by `bin/nexus_board.py`: the terminal, its keys and the small pictures |
| [`bin/nexus-cards-lib.sh`](bin/nexus-cards-lib.sh) | sourced by the cards and waiting commands, and asked by their Python modules |
| [`bin/nexus_cards.py`](bin/nexus_cards.py) | run by the cards and waiting commands: the cards and what is done with them |
| [`bin/nexus_columns.py`](bin/nexus_columns.py) | imported by `bin/nexus_cards.py` and `bin/nexus_board.py`: what is next, working and awaiting merge, over every home |
| [`bin/nexus-allowed-tools-lib.sh`](bin/nexus-allowed-tools-lib.sh) | sourced by the launch hook and the doctor, which read which project's work may go to which tool |
| [`bin/nexus-close-finished-lib.sh`](bin/nexus-close-finished-lib.sh) | sourced by `bin/fm-park.sh`, `bin/fm-send.sh`, `bin/fm-session-start.sh`, `bin/fm-fleet-snapshot.sh` and by the sidebar command |
| [`bin/nexus-daily-updates-lib.sh`](bin/nexus-daily-updates-lib.sh) | sourced by the daily updates, the axi update, the status command and the update notice fix |
| [`bin/nexus_messages.py`](bin/nexus_messages.py) | run by `nexus messages`: when a source is read, and what becomes a card, a line under a topic or nothing |
| [`bin/nexus_messages_store.py`](bin/nexus_messages_store.py) | imported by `bin/nexus_messages.py`: what is kept, and how a topic begins, goes and comes back |
| [`bin/nexus_messages_setup.py`](bin/nexus_messages_setup.py) | imported by `bin/nexus_messages.py`: the settings, the owner's page, the connections and the setup |
| [`bin/nexus_sources.py`](bin/nexus_sources.py) | imported by `bin/nexus_messages.py`: what Slack, Gmail and Linear are asked, and what their answers hold |
| [`bin/nexus_reader.py`](bin/nexus_reader.py) | imported by `bin/nexus_messages.py`: the separate session that can only read |
| [`bin/nexus-error-pause-lib.sh`](bin/nexus-error-pause-lib.sh) | sourced by `bin/fm-claude-stop-autoarm.sh` |
| [`bin/nexus-fleet-lib.sh`](bin/nexus-fleet-lib.sh) | sourced by the fleet and status commands, which read the machine list |
| [`bin/nexus-herdr-labels-lib.sh`](bin/nexus-herdr-labels-lib.sh) | sourced by `bin/backends/herdr.sh` and the command that renames a workspace |
| [`bin/nexus-primary-lib.sh`](bin/nexus-primary-lib.sh) | sourced by the launcher and the doctor, which read what the home starts |
| [`bin/nexus-private-lib.sh`](bin/nexus-private-lib.sh) | sourced by the scripts that read `config/nexus-private` or a home's id |
| [`bin/nexus-provenance-lib.sh`](bin/nexus-provenance-lib.sh) | sourced by the doctor, the status command and the sync, which read the provenance records |
| [`bin/nexus-update-notice-lib.sh`](bin/nexus-update-notice-lib.sh) | sourced by `bin/fm-tool-update-check.sh` |
| [`bin/nexus_recommended.py`](bin/nexus_recommended.py) | run by `nexus settings`: compares this computer with the recommended settings and changes it |
| [`bin/nexus_sidebar.py`](bin/nexus_sidebar.py) | run by `nexus sidebar`: what the sidebar shows, and how herdr is told |
| [`bin/nexus_base.py`](bin/nexus_base.py) | run by `nexus sidebar` in a window of its own: the Nexus with the second mates and tasks around it; `bin/nexus_board.py` draws the Nexus with it |
| [`bin/nexus_grok.py`](bin/nexus_grok.py) | run by `nexus grok settings`: the section in Grok's settings file |
| [`bin/nexus_settings.py`](bin/nexus_settings.py) | imported by `bin/nexus_board.py`, `bin/nexus_sidebar.py` and `bin/nexus_grok.py`: adds their lines to herdr's or Grok's settings file and takes them out |
| [`hooks/pre-push`](hooks/pre-push) | installed by hand as a development copy's pre-push hook |

## Commands

- `nexus [start] [<harness-arg>...]` starts the home's primary harness from any directory, and `nexus <name>` runs a subcommand.
- `updatenexus` updates a home from Nexus; `updatefirstmate` stays as its alias.
- `bash nexus/tests/run.sh`, from the repository root, runs every topic's tests, each alone in a clean environment, and names each that failed; its `--help` gives its options.
  Give the tests a temporary folder outside every git working copy, which the system's default is.
  The private layer refuses a private folder inside a repository, by design, so a test that builds one under `TMPDIR` fails when `TMPDIR` lies in a working copy, unless it is one of those that then use `/tmp`.
- `bash nexus/tests/<topic>.test.sh`, from the repository root, runs one topic's tests offline, prints one line per case and exits non-zero on any failure.

## Runbooks

The pages a person works from.
A runbook gives each step with the check before, the exact command, what to read back and the way back; the last two pages are references, one for every setting and one for every decision that is still a person's.

- Installation and activation: [`docs/activation.md`](docs/activation.md), which starts from the [cutover](docs/cutover.md) or, with no Firstmate to convert, from [a clone of Nexus](docs/activation.md#a-machine-or-folder-with-no-firstmate-to-convert).
- A new laptop with the recommended look: [`docs/new-laptop.md`](docs/new-laptop.md).
- Second-mate migration: [`docs/second-mates.md`](docs/second-mates.md).
- Rollback: [each step's own way back](docs/activation.md#rollback), [one Nexus change](docs/cutover.md#roll-back-a-nexus-change) and [Nexus as a whole](docs/cutover.md#leave-nexus).
- Maintenance: [`docs/maintenance.md`](docs/maintenance.md).
- Reviewing an upstream update: [`docs/upstream-review.md`](docs/upstream-review.md).
- Configuration: [`docs/configuration.md`](docs/configuration.md).
- What still awaits publication, activation or approval: [`docs/pending.md`](docs/pending.md).

## Settings

[Configuration](docs/configuration.md) lists every setting Nexus reads: the files in a home's ignored `config/` folder, the private folder's files, the environment variables, the repository variable and label, and the records in the repository, each with its default and what removing it does.
Without any of them a Nexus home behaves as a Firstmate home does, but for one line at its first session start, which says that [the messages](docs/launcher.md#setting-the-messages-up) can be set up.

## Integration points

- [`IP1`](integration-points/IP1): the line in `bin/fm-spawn.sh` that runs the launch hook before the launch file is rendered; see [launch hook](docs/spawn-hook.md).
- [`IP2`](integration-points/IP2): the identity section at the end of `AGENTS.md`; [compatibility](docs/compatibility.md#the-identity-section-in-agentsmd) says how to keep it intact through an upstream merge.
- [`IP5`](integration-points/IP5): the hooks in `bin/fm-tool-update-check.sh` that load the update notice repeat fix and leave out the axi tools the daily updates keep; see [update notice](docs/update-notice.md).
- [`IP6`](integration-points/IP6): the hook in `bin/fm-claude-stop-autoarm.sh` that loads the error pause; see [error pause](docs/error-pause.md).
- [`IP7`](integration-points/IP7): the block of Nexus prose files at the top of the surfaces list in `docs/documentation-audiences.json`, upstream's documentation inventory; [`tests/documentation-inventory.test.sh`](tests/documentation-inventory.test.sh) checks it.
- [`IP8`](integration-points/IP8): the hook in `bin/backends/herdr.sh` that gives the homes' and tasks' herdr workspaces their Nexus names, and has tasks open in the window of the probes; see [the names herdr shows](docs/second-mates.md#the-names-herdr-shows) and [the sidebar](docs/second-mates.md#the-sidebar).
- [`IP9`](integration-points/IP9), [`IP10`](integration-points/IP10), [`IP11`](integration-points/IP11) and [`IP12`](integration-points/IP12): the hooks in `bin/fm-park.sh`, `bin/fm-send.sh`, `bin/fm-session-start.sh` and `bin/fm-fleet-snapshot.sh` that close a finished worker's window, open it again, and keep a closed one from being reported as lost; see [the windows of finished workers](docs/second-mates.md#the-windows-of-finished-workers).
- [`IP13`](integration-points/IP13): the hook in `bin/fm-startup-network.sh`, the deferred part of a session start, that looks which message sources the Claude account has; see [the messages](docs/launcher.md#how-often-and-which-connections).
- [`IP14`](integration-points/IP14): two stand-ins for herdr in `tests/fm-backend-herdr.test.sh`: one writes each call to its log in one write, so two calls made at once cannot split a line, and the other really waits for a server that is starting.
- [`IP15`](integration-points/IP15) and [`IP16`](integration-points/IP16): the stop signal in `bin/fm-watch-checkpoint.sh` and its test in `tests/fm-watch-checkpoint.test.sh`: a quiet checkpoint stops its watcher with TERM, because bash 5.2 can lose the INT it used, and the watcher then kept its lock.
- [`IP17`](integration-points/IP17): the stand-in for a supervisor in `tests/fm-afk-inject-hc-smoke.test.sh` reads a key only once one is waiting, so the Enter that herdr-core sends after its paste is not dropped.
- [`IP18`](integration-points/IP18) and [`IP19`](integration-points/IP19): the removal of a dead lock in `bin/fm-remote-job-worker.sh` and its test in `tests/fm-remote-job.test.sh`: one worker at a time removes it, so two started at once cannot both serve one queue.

## Quality texts and rules

- [`quality/low.md`](quality/low.md), [`quality/standard.md`](quality/standard.md) and [`quality/high.md`](quality/high.md): the level texts the quality script appends to worker instructions.
- [`quality/blast-radius.md`](quality/blast-radius.md) and [`quality/benchmark.md`](quality/benchmark.md): the reference files a worker reads by path.
- [`quality/rules.default`](quality/rules.default): the default risk rules.

[Quality texts](docs/quality-texts.md) owns the texts and [the quality script](docs/quality-script.md) owns the rules' format.

## Provenance records

- [`provenance/firstmate.json`](provenance/firstmate.json): the original Firstmate repository and the Nexus repository, each with its branch.
- [`provenance/pstack.json`](provenance/pstack.json): the pstack material Nexus adapts, described in [provenance](docs/provenance.md).

## Documentation

- [`docs/activation.md`](docs/activation.md): installing and activating Nexus in a home, one step and one home at a time, with the way back for each step.
- [`docs/compatibility.md`](docs/compatibility.md): every identifier that keeps the Firstmate name, and why.
- [`docs/configuration.md`](docs/configuration.md): every setting Nexus reads, its default, what it may hold and what removing it does.
- [`docs/cutover.md`](docs/cutover.md): moving an installation onto Nexus, and back.
- [`docs/daily-updates.md`](docs/daily-updates.md): the daily check for what is new in the original, pstack, the axi tools and the plugins, what each notification asks for, and how each tool is updated; [`docs/watched-tools.example.json`](docs/watched-tools.example.json) is the list of watched tools a new home starts from.
- [`docs/error-pause.md`](docs/error-pause.md): the pause after error-ended turns.
- [`docs/fleet.md`](docs/fleet.md): `nexus fleet status`, the read-only view of several machines, and the setup on each.
- [`docs/harnesses.md`](docs/harnesses.md): what is shown for each part on Claude Code, Pi and the Codex CLI, and for the one row on Grok, and how it is known.
- [`docs/launcher.md`](docs/launcher.md): the launcher, the doctor, the update command, the Protoss screen, the cards and the messages.
- [`docs/maintenance.md`](docs/maintenance.md): the routine reading of the status report, who may merge and how that rule is set, how to add a part so the registry tests keep passing, what to check again when a tool changes version, and when to run the rehearsal again.
- [`docs/messages-page.example.md`](docs/messages-page.example.md): the empty page on which a person says what matters in their messages.
- [`docs/new-laptop.md`](docs/new-laptop.md): a new laptop from nothing to the recommended look of the terminal, herdr and the primary's window.
- [`docs/pending.md`](docs/pending.md): the decisions, actions and checks that await publication, activation or approval, and the statements only a real run can confirm.
- [`docs/private-layer.md`](docs/private-layer.md): the private layer and the publish check.
- [`docs/provenance.md`](docs/provenance.md): the pstack provenance record.
- [`docs/quality-script.md`](docs/quality-script.md): the quality script's complete interface.
- [`docs/quality-texts.md`](docs/quality-texts.md): the quality texts a worker reads.
- [`docs/responsibilities.md`](docs/responsibilities.md): what Firstmate, Nexus, the quality practices and the validation pipeline each own, and which guarantees are enforced by code.
- [`docs/second-mates.md`](docs/second-mates.md): what moves a second-mate home, what is done in each home, what never changes, when a finished worker's window closes, the names herdr shows for the homes, herdr's sidebar, the Observatory, and what to do with a home that lags, has diverged or is busy.
- [`docs/spawn-hook.md`](docs/spawn-hook.md): the launch hook, which keeps a project's work on the tools allowed for it and adds the quality section to a ship worker's instructions.
- [`docs/status.md`](docs/status.md): `nexus status` and what each of its lines means.
- [`docs/sync.md`](docs/sync.md): the upstream sync and how a person reviews an update.
- [`docs/update-notice.md`](docs/update-notice.md): the update notice repeat fix.
- [`docs/upstream-review.md`](docs/upstream-review.md): reviewing a sync pull request from the original or from pstack, step by step, through to the merge and the homes.
- [`docs/workflows.md`](docs/workflows.md): the GitHub workflows Nexus adds and the audit of the ones it inherits.
