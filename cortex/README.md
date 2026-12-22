# Cortex

Cortex is a personal fork of Firstmate.
This folder holds the files Cortex owns, apart from the few that GitHub or the agent harnesses need elsewhere.
Upstream's files stay as upstream wrote them, except a few marked integration points, each recorded under `integration-points/`.
Upstream's [README](../README.md) remains the guide to everything Cortex inherits.

Each part below is marked built when it exists in this copy, or planned when it is designed but not here yet.

## Status

| Addition | Status |
| --- | --- |
| Identity: the landing page, this documentation and the identity section in `AGENTS.md` | built |
| Identity: the `cortex` launcher and the `updatecortex` update command | planned |
| Quality layer: risk-scaled guidance added to worker instructions, and an evidence check | planned |
| Upstream sync: a daily proposal for each Firstmate or pstack change, never merged automatically | planned |

## What lives here

| Path | Holds | Status |
| --- | --- | --- |
| [`README.md`](README.md) | This page: the layout, commands, settings and documentation index | built |
| `docs/` | One documentation file per topic | built |
| `integration-points/` | One file per upstream edit, holding one tab-separated line: the upstream file, its marker text, the purpose and the test that owns it | built |
| `tests/` | One standalone test per topic, `tests/<topic>.test.sh` | built |
| `bin/` | The `cortex` launcher and its `cortex-<name>.sh` subcommands | planned |
| `quality/` | The quality texts and the default risk rules | planned |
| `provenance/` | The records of each upstream repository and of the material adapted from it | planned |
| `hooks/` | Sample git hooks for a development copy | planned |

Outside this folder Cortex owns the landing page [`.github/README.md`](../.github/README.md) and the identity section at the end of [`AGENTS.md`](../AGENTS.md).
Planned there: the `updatecortex` skill under `.agents/skills/`, `THIRD_PARTY_NOTICES.md` and the Cortex workflows under `.github/workflows/`.

## Commands

Built:

- `bash cortex/tests/<topic>.test.sh`, from the repository root: runs one topic's tests offline, prints one line per case and exits non-zero on any failure.

Planned:

- `cortex`: starts the home's primary harness from any directory, with `status` and `doctor` subcommands.
- `updatecortex`: the update command, with `updatefirstmate` kept as its alias.
- `cortex/tests/run.sh`: runs every Cortex test.

## Settings

Built: none; Cortex reads no setting yet.

Planned, each in the home's ignored `config/` folder like Firstmate's own settings:

- `config/cortex-primary`: the harness the launcher starts.
- `config/cortex-private`: the pointer to the owner's private folder, which also holds the quality mode for each home and project.
- `config/self-update-source`: upstream's existing setting, holding `cortex main` once a home updates from Cortex.

## Integration points

Built:

- [`IP2`](integration-points/IP2): the identity section at the end of `AGENTS.md`.

Each planned hook into an upstream file adds its own file here, and [`docs/compatibility.md`](docs/compatibility.md#the-identity-section-in-agentsmd) describes how to keep `IP2` intact through an upstream merge.

## Documentation

Built:

- [`docs/compatibility.md`](docs/compatibility.md): every identifier that keeps the Firstmate name, and why.

Planned, each as its own file under `docs/`:

- the launcher, the doctor and the update command;
- the private layer and the publish check;
- the provenance records and third-party notices;
- the quality script, its texts and its rules;
- maintenance: reviewing upstream updates, and runbooks.
