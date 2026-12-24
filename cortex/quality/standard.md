<!-- Adapted from pstack skills/principle-prove-it-works/SKILL.md and skills/tdd/SKILL.md at commit aa9d1dfec8a1e0a24e6cd71fb4f85d8ce66e75cb (MIT License, Copyright (c) 2026 Lauren Tan; see THIRD_PARTY_NOTICES.md). -->
# Quality: standard
Run the changed behavior itself, not a proxy, and record it in `{TASK_DATA}/evidence.md` as `verification | pass | <commit it ran on> | <command>`; an unrun check is `unproven`.
A bug fix adds `regression`: the check that failed for the reported reason before the fix, or why not and the closest runnable check.
Speed or size claims follow `{QUALITY}/benchmark.md`.
Evidence items: verification
Before every `done` or `paused` that reports finished work, run `{QUALITY_SCRIPT} check {TASK_DATA}/evidence.md --level standard --base <base>` and report what still fails.
If the code touches sign-in, permissions, secrets, money, schemas, migrations, data deletion, retries, concurrency, caches, shared interfaces, infrastructure or deployment, or `{QUALITY_SCRIPT} floor --diff <base>...HEAD` then prints `level=high`, add `raised | <reason>` to `{TASK_DATA}/evidence.md`, follow `{QUALITY}/high.md` and name the raise in that report.
