<!-- Adapted from pstack skills/blast-radius/SKILL.md at commit aa9d1dfec8a1e0a24e6cd71fb4f85d8ce66e75cb (MIT License, Copyright (c) 2026 Lauren Tan; see THIRD_PARTY_NOTICES.md). -->
# Blast radius

Use this before a high-risk edit, and again on the final diff.
A search lists the callers, so listing them is not the job.
The job is the breakage a search will not show, and one fact proven by a run instead of a write-up that only sounds right.

1. State the change: what it adds, changes and deletes, and what will behave differently that the diff does not spell out.
2. Find the safety fact.
   Most changes that look risky are safe because of one fact, such as "this call only drops entries that are already dead".
   If it holds, most risks clear at once, so spend your time here and not on a long list of maybes.
3. Look where a search stops.
   - What you depend on: the source of the library you call, its pinned version and any local patch.
   - When things run: startup, teardown, retries, scheduled and background jobs, and old and new code side by side during a rollout.
   - What a symbol search misses: the JSON an API returns, a database column, a message format, a cache entry, rows the old code already wrote, shared state such as a file or a queue, another service or integration reading the same bytes, a feature flag, prompt or configuration text, code three hops downstream.
4. When the fault is that something wrong gets created or written, list every code path that can create it and check each one.
   A case that does not fit the pattern is explained, never left out.
5. Sort what you found into three lists: risks a run confirmed, risks you checked and cleared, and risks you could not check.
   Give each its file and line, how likely and how costly it is, and the check that settles it.
   A search that finds nothing is an answer; never invent a caller or an API.
6. Prove the safety fact with a small script or test that calls the real code, on the library version the product ships, and fails loudly if you are wrong.
   Say how far the proof got: asserted, pointed at the line, shown unreachable step by step, run, or reproduced in the running product.
   Only the last two are a `pass`.

Keep the three lists in a note beside your evidence file.
The `blast-radius` evidence line names that note as its command, and is a `pass` only when no confirmed risk is left open.
The `safety-fact` line names the proof command, or is `unproven` with how far you got.
A confirmed risk you cannot remove inside this task is reported, with the cheapest check that would catch it.
