---
name: updatecortex
description: >-
  Update a running Cortex home and its secondmates from the Cortex repository, after checking that nothing else can be the source.
  Use when the captain invokes /updatecortex (e.g. "/updatecortex", "update cortex", "pull the latest cortex").
user-invocable: true
metadata:
  internal: true
---

# updatecortex

The Cortex update command.
It is `updatefirstmate` with one check in front, and `updatefirstmate` stays its legacy alias: both end in `bin/fm-update.sh`, which reads the same `config/self-update-source`, or follows `origin` in a home cloned from the Cortex repository, which has no such file.

1. From this home's directory, run `cortex/bin/cortex doctor`.
   If it exits non-zero, stop and update nothing: report its `fail` lines, or its `not adopted` line, as the reason.
   A `secondmate <id>` failure that names two commits is repaired by the update itself: "A home that is behind" in [`cortex/docs/second-mates.md`](../../../cortex/docs/second-mates.md#a-home-that-is-behind) gives the command.
2. Otherwise load the `updatefirstmate` skill and follow it exactly, from its first step.
