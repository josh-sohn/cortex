---
name: updatenexus
description: >-
  Update a running Nexus home and its secondmates from the Nexus repository, after checking that nothing else can be the source.
  Use when the captain invokes /updatenexus (e.g. "/updatenexus", "update nexus", "pull the latest nexus").
user-invocable: true
metadata:
  internal: true
---

# updatenexus

The Nexus update command.
It is `updatefirstmate` with one check in front, and `updatefirstmate` stays its legacy alias: both end in `bin/fm-update.sh`, which reads the same `config/self-update-source`, or follows `origin` in a home cloned from the Nexus repository, which has no such file.

1. From this home's directory, run `nexus/bin/nexus doctor`.
   If it exits non-zero, stop and update nothing: report its `fail` lines, or its `not adopted` line, as the reason.
   A `secondmate <id>` failure that names two commits is repaired by the update itself: "A home that is behind" in [`nexus/docs/second-mates.md`](../../../nexus/docs/second-mates.md#a-home-that-is-behind) gives the command.
2. Otherwise load the `updatefirstmate` skill and follow it exactly, from its first step.
