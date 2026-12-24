# Cortex

Cortex is a personal fork of [Firstmate](https://github.com/kunchenguid/firstmate), the agent orchestrator by Kun Chen.
It keeps Firstmate's orchestration as it is and adds a few things of its own on top.

## What Cortex adds

Cortex's three largest additions come first, and [`cortex/README.md`](../cortex/README.md) indexes the files of every part this copy holds:

- an identity layer that calls the product Cortex in chat while every internal Firstmate name keeps working;
- a quality layer that adds engineering guidance to a worker's instructions at the risk level its task declares, by a script and with no model call of its own;
- an upstream sync that proposes each Firstmate change for review and never merges one on its own.

Beside them it adds two opt-in reliability changes, a private layer with its publish check, a launcher with a doctor and a status report, and a read-only fleet view of several machines.

Cortex keeps its files under `cortex/` wherever GitHub and the agent harnesses allow, and marks each of its few edits to upstream files.

## Documentation

- [`cortex/README.md`](../cortex/README.md): what lives under `cortex/`, its commands and settings, and the index of its documentation.
- [`cortex/docs/compatibility.md`](../cortex/docs/compatibility.md): every Firstmate name Cortex keeps, and why.
- [Upstream's README](../README.md): the guide to everything Cortex inherits from Firstmate, from setup to daily use.

## License

Firstmate's MIT license and its copyright notice are kept unchanged in [`LICENSE`](../LICENSE).
The license of the pstack material Cortex adapts is in [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md).
