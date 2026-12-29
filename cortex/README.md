# Cortex

Cortex is a personal fork of Firstmate.
This folder holds the files Cortex owns, apart from the few that GitHub or the agent harnesses need elsewhere.
Upstream's files stay as upstream wrote them, except a few marked integration points, each recorded under `integration-points/`.
Upstream's [README](../README.md) remains the guide to everything Cortex inherits.

This page is the index of what this copy holds; a part appears here once it is in the copy.
[`tests/readme-index.test.sh`](tests/readme-index.test.sh) fails when a script, document, quality text, integration point, file Cortex owns outside this folder or command of the tests is missing from it, or when it names a path that does not exist.

## What lives here

| Path | Holds |
| --- | --- |
| [`README.md`](README.md) | This page: the layout, commands, runbooks, integration points and documentation index |
| [`bin/`](bin/) | The `cortex` launcher, its `cortex-<name>.sh` subcommands and the `cortex-<name>-lib.sh` libraries that other scripts source |
| [`docs/`](docs/) | One documentation file per topic |
| [`hooks/`](hooks/) | Sample git hooks for a development copy |
| [`integration-points/`](integration-points/) | One file per upstream edit, holding one tab-separated line: the upstream file, its marker text, the purpose and the test that owns it |
| [`provenance/`](provenance/) | The records of each upstream repository and of the material adapted from it |
| [`quality/`](quality/) | The quality texts and the default risk rules |
| [`tests/`](tests/) | One standalone test per topic, `tests/<topic>.test.sh` |

Outside this folder Cortex owns:

- the landing page [`.github/README.md`](../.github/README.md);
- the identity section at the end of [`AGENTS.md`](../AGENTS.md);
- the update command, the [`updatecortex`](../.agents/skills/updatecortex/SKILL.md) skill;
- the three GitHub workflows [`.github/workflows/cortex-ci.yml`](../.github/workflows/cortex-ci.yml), [`.github/workflows/cortex-sync-firstmate.yml`](../.github/workflows/cortex-sync-firstmate.yml) and [`.github/workflows/cortex-sync-pstack.yml`](../.github/workflows/cortex-sync-pstack.yml), described in [workflows](docs/workflows.md);
- [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md), the license of the material Cortex adapts.

## Scripts

Each script's header and `--help` own what it does; `cortex --help` lists the subcommands present.

| Script | Reached as |
| --- | --- |
| [`bin/cortex`](bin/cortex) | `cortex`: the launcher |
| [`bin/cortex-doctor.sh`](bin/cortex-doctor.sh) | `cortex doctor` |
| [`bin/cortex-fleet.sh`](bin/cortex-fleet.sh) | `cortex fleet` |
| [`bin/cortex-fleet-gate.sh`](bin/cortex-fleet-gate.sh) | `cortex fleet-gate`; run by the SSH server as the forced command of the key another machine reads this one with |
| [`bin/cortex-private.sh`](bin/cortex-private.sh) | `cortex private` |
| [`bin/cortex-publish-check.sh`](bin/cortex-publish-check.sh) | `cortex publish-check` |
| [`bin/cortex-quality.sh`](bin/cortex-quality.sh) | `cortex quality` |
| [`bin/cortex-spawn-hook.sh`](bin/cortex-spawn-hook.sh) | `cortex spawn-hook`; run by `bin/fm-spawn.sh` at a ship worker's first launch |
| [`bin/cortex-status.sh`](bin/cortex-status.sh) | `cortex status` |
| [`bin/cortex-sync.sh`](bin/cortex-sync.sh) | `cortex sync` |
| [`bin/cortex-error-pause-lib.sh`](bin/cortex-error-pause-lib.sh) | sourced by `bin/fm-claude-stop-autoarm.sh` |
| [`bin/cortex-fleet-lib.sh`](bin/cortex-fleet-lib.sh) | sourced by the fleet and status commands, which read the machine list |
| [`bin/cortex-private-lib.sh`](bin/cortex-private-lib.sh) | sourced by the scripts that read `config/cortex-private` or a home's id |
| [`bin/cortex-provenance-lib.sh`](bin/cortex-provenance-lib.sh) | sourced by the doctor, the status command and the sync, which read the provenance records |
| [`bin/cortex-update-notice-lib.sh`](bin/cortex-update-notice-lib.sh) | sourced by `bin/fm-tool-update-check.sh` |
| [`hooks/pre-push`](hooks/pre-push) | installed by hand as a development copy's pre-push hook |

## Commands

- `cortex [start] [<harness-arg>...]` starts the home's primary harness from any directory, and `cortex <name>` runs a subcommand.
- `updatecortex` updates a home from Cortex; `updatefirstmate` stays as its alias.
- `bash cortex/tests/run.sh`, from the repository root, runs every topic's tests, each alone in a clean environment, and names each that failed; its `--help` gives its options.
  Give the tests a temporary folder outside every git working copy, which the system's default is.
  The private layer refuses a private folder inside a repository, by design, so a test that builds one under `TMPDIR` fails when `TMPDIR` lies in a working copy, unless it is one of those that then use `/tmp`.
- `bash cortex/tests/<topic>.test.sh`, from the repository root, runs one topic's tests offline, prints one line per case and exits non-zero on any failure.

## Runbooks

The pages a person works from.
A runbook gives each step with the check before, the exact command, what to read back and the way back; the last two pages are references, one for every setting and one for every decision that is still a person's.

- Installation and activation: [`docs/activation.md`](docs/activation.md), which starts from the [cutover](docs/cutover.md) or, with no Firstmate to convert, from [a clone of Cortex](docs/activation.md#a-machine-or-folder-with-no-firstmate-to-convert).
- Second-mate migration: [`docs/second-mates.md`](docs/second-mates.md).
- Rollback: [each step's own way back](docs/activation.md#rollback), [one Cortex change](docs/cutover.md#roll-back-a-cortex-change) and [Cortex as a whole](docs/cutover.md#leave-cortex).
- Maintenance: [`docs/maintenance.md`](docs/maintenance.md).
- Reviewing an upstream update: [`docs/upstream-review.md`](docs/upstream-review.md).
- Configuration: [`docs/configuration.md`](docs/configuration.md).
- What still awaits publication, activation or approval: [`docs/pending.md`](docs/pending.md).

## Settings

[Configuration](docs/configuration.md) lists every setting Cortex reads: the files in a home's ignored `config/` folder, the private folder's files, the environment variables, the repository variable and label, and the records in the repository, each with its default and what removing it does.
Without any of them a Cortex home behaves as a Firstmate home does.

## Integration points

- [`IP1`](integration-points/IP1): the line in `bin/fm-spawn.sh` that runs the launch hook before the launch file is rendered; see [launch hook](docs/spawn-hook.md).
- [`IP2`](integration-points/IP2): the identity section at the end of `AGENTS.md`; [compatibility](docs/compatibility.md#the-identity-section-in-agentsmd) says how to keep it intact through an upstream merge.
- [`IP5`](integration-points/IP5): the hooks in `bin/fm-tool-update-check.sh` that load the update notice repeat fix; see [update notice](docs/update-notice.md).
- [`IP6`](integration-points/IP6): the hook in `bin/fm-claude-stop-autoarm.sh` that loads the error pause; see [error pause](docs/error-pause.md).
- [`IP7`](integration-points/IP7): the block of Cortex prose files at the top of the surfaces list in `docs/documentation-audiences.json`, upstream's documentation inventory; [`tests/documentation-inventory.test.sh`](tests/documentation-inventory.test.sh) checks it.

## Quality texts and rules

- [`quality/low.md`](quality/low.md), [`quality/standard.md`](quality/standard.md) and [`quality/high.md`](quality/high.md): the level texts the quality script appends to worker instructions.
- [`quality/blast-radius.md`](quality/blast-radius.md) and [`quality/benchmark.md`](quality/benchmark.md): the reference files a worker reads by path.
- [`quality/rules.default`](quality/rules.default): the default risk rules.

[Quality texts](docs/quality-texts.md) owns the texts and [the quality script](docs/quality-script.md) owns the rules' format.

## Provenance records

- [`provenance/firstmate.json`](provenance/firstmate.json): the original Firstmate repository and the Cortex repository, each with its branch.
- [`provenance/pstack.json`](provenance/pstack.json): the pstack material Cortex adapts, described in [provenance](docs/provenance.md).

## Documentation

- [`docs/activation.md`](docs/activation.md): installing and activating Cortex in a home, one step and one home at a time, with the way back for each step.
- [`docs/compatibility.md`](docs/compatibility.md): every identifier that keeps the Firstmate name, and why.
- [`docs/configuration.md`](docs/configuration.md): every setting Cortex reads, its default, what it may hold and what removing it does.
- [`docs/cutover.md`](docs/cutover.md): moving an installation onto Cortex, and back.
- [`docs/error-pause.md`](docs/error-pause.md): the pause after error-ended turns.
- [`docs/fleet.md`](docs/fleet.md): `cortex fleet status`, the read-only view of several machines, and the setup on each.
- [`docs/harnesses.md`](docs/harnesses.md): what is shown for each part on Claude Code, Pi and the Codex CLI, and how it is known.
- [`docs/launcher.md`](docs/launcher.md): the launcher, the doctor and the update command.
- [`docs/maintenance.md`](docs/maintenance.md): the routine reading of the status report, how to add a part so the registry tests keep passing, what to check again when a tool changes version, and when to run the rehearsal again.
- [`docs/pending.md`](docs/pending.md): the decisions, actions and checks that await publication, activation or approval, and the statements only a real run can confirm.
- [`docs/private-layer.md`](docs/private-layer.md): the private layer and the publish check.
- [`docs/provenance.md`](docs/provenance.md): the pstack provenance record.
- [`docs/quality-script.md`](docs/quality-script.md): the quality script's complete interface.
- [`docs/quality-texts.md`](docs/quality-texts.md): the quality texts a worker reads.
- [`docs/responsibilities.md`](docs/responsibilities.md): what Firstmate, Cortex, the quality practices and the validation pipeline each own, and which guarantees are enforced by code.
- [`docs/second-mates.md`](docs/second-mates.md): what moves a second-mate home, what is done in each home, what never changes, and what to do with a home that lags, has diverged or is busy.
- [`docs/spawn-hook.md`](docs/spawn-hook.md): the launch hook that adds the quality section to a ship worker's instructions.
- [`docs/status.md`](docs/status.md): `cortex status` and what each of its lines means.
- [`docs/sync.md`](docs/sync.md): the upstream sync and how a person reviews an update.
- [`docs/update-notice.md`](docs/update-notice.md): the update notice repeat fix.
- [`docs/upstream-review.md`](docs/upstream-review.md): reviewing a sync pull request from the original or from pstack, step by step, through to the merge and the homes.
- [`docs/workflows.md`](docs/workflows.md): the GitHub workflows Cortex adds and the audit of the ones it inherits.
