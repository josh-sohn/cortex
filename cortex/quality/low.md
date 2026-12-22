# Quality: low
Below high, if the code touches sign-in, permissions, secrets, money, schemas, migrations, data deletion, retries, concurrency, caches, shared interfaces, infrastructure or deployment, append `working [at=<epoch>]: quality raised - <reason>` and follow `{QUALITY}/high.md`.
Only then, evidence goes in `{TASK_DATA}/evidence.md`; `{QUALITY}/../bin/cortex-quality.sh check` verifies it.
