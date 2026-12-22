<!-- Adapted from pstack skills/architect/SKILL.md, skills/blast-radius/SKILL.md, skills/principle-make-operations-idempotent/SKILL.md, skills/principle-prove-it-works/SKILL.md, skills/principle-separate-before-serializing-shared-state/SKILL.md and skills/tdd/SKILL.md at commit aa9d1dfec8a1e0a24e6cd71fb4f85d8ce66e75cb (MIT License, Copyright (c) 2026 Lauren Tan; see THIRD_PARTY_NOTICES.md). -->
# Quality: high
Evidence items: blast-radius, safety-fact, verification, twice-run, rollback
`blast-radius`: before editing, list what this can break beyond what a search shows: other readers and writers of the same data, background jobs, caches, other services, stored data, concurrent runs.
Method: `{QUALITY}/blast-radius.md`.
`safety-fact`: name the one fact that makes this change safe and prove it by running real code that fails loudly if you are wrong.
For an interface, schema or type others use, sketch two shapes and pick the one where each piece of state has one owner and callers need to know least; existing callers keep working unless the task says otherwise.
`verification`: run the changed behavior itself, not a proxy.
A bug fix adds `regression`: the check that failed for the reported reason before the fix, or why none is practical and the closest runnable check.
`twice-run`: run it twice, stop it halfway and rerun, race it against another writer.
`rollback`: show it can be turned off or undone.
Speed or size claims follow `{QUALITY}/benchmark.md`.
Record each in `{TASK_DATA}/evidence.md` as `<item> | pass | <commit it ran on> | <command>`, or `<item> | n/a: <reason>` if it truly does not apply.
`pass` means you ran it; reasoning alone is `unproven`.
Before `done`, run `{QUALITY}/../bin/cortex-quality.sh check {TASK_DATA}/evidence.md --level high --base <base>`, rerun what it calls stale, and report what still fails.
Below high, if the code touches sign-in, permissions, secrets, money, schemas, migrations, data deletion, retries, concurrency, caches, shared interfaces, infrastructure or deployment, append `working [at=<epoch>]: quality raised - <reason>` and follow `{QUALITY}/high.md`.
