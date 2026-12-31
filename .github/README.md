# Nexus

Nexus is a personal fork of [Firstmate](https://github.com/kunchenguid/firstmate), the agent orchestrator by Kun Chen.
It keeps Firstmate's orchestration as it is and adds a few things of its own on top.

## What Nexus adds

Nexus's three largest additions come first, and [`nexus/README.md`](../nexus/README.md) indexes the files of every part this copy holds:

- an identity layer that calls the product Nexus in chat while every internal Firstmate name keeps working;
- a quality layer that adds engineering guidance to a worker's instructions at the risk level its task declares, by a script and with no model call of its own;
- an upstream sync that proposes each Firstmate change for review and never merges one on its own, and that a home can run every day beside an update of the axi tools it works with.

Beside them it adds two opt-in reliability changes, a private layer with its publish check, a launcher with a doctor and a status report, a read-only fleet view of several machines, herdr labels that name the homes' and tasks' workspaces, an optional view of the homes and tasks in herdr's sidebar, an optional board over the chat, the Observatory, that takes answers and new tasks, an optional screen for the primary's Claude Code window with a list of what is waiting for its owner, cards of those questions beside what is next, working and awaiting merge over every home, opt-in message checks that read the owner's Slack, Gmail and Linear and turn what needs them into such cards, and recommended settings that give the terminal and herdr the look all this is drawn for.

Nexus keeps its files under `nexus/` wherever GitHub and the agent harnesses allow, and marks each of its few edits to upstream files.

## Documentation

- [`nexus/README.md`](../nexus/README.md): what lives under `nexus/`, its commands and settings, and the index of its documentation.
- [`nexus/docs/compatibility.md`](../nexus/docs/compatibility.md): every Firstmate name Nexus keeps, and why.
- [Upstream's README](../README.md): the guide to everything Nexus inherits from Firstmate, from setup to daily use.

## License

Firstmate's MIT license and its copyright notice are kept unchanged in [`LICENSE`](../LICENSE).
The license of the pstack material Nexus adapts is in [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md).
