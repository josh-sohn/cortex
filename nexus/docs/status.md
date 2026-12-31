# Status: `nexus status`

[`nexus/bin/nexus-status.sh`](../bin/nexus-status.sh), reached as `nexus status`, shows in one screen where Nexus stands against its two upstreams, whether the daily sync checks run, and what each home and live worker runs.
The script's header and `--help` own its usage; this page owns what each line means and where its value comes from.

## What it touches

It only reads.
It changes no file, no git reference and no setting in any repository or home, fetches nothing, and starts no model, agent or background job.
It contacts no other machine: its `machines` line only counts a list.
When it asks GitHub anything, it keeps GitHub's answers in a temporary folder of its own and removes it before it ends.

Every GitHub request is a read (`gh api --method GET`) addressed to the Nexus repository, and all of them go through one function, `st_gh`.
What GitHub knows about the originals is read through the Nexus repository: its comparison with the original's branch, its two sync pull requests and its two sync workflows.
Neither original's repository is ever asked.
The Nexus repository's address comes from [`nexus/provenance/firstmate.json`](../provenance/firstmate.json), never from a git remote, so a home or a development copy without any remote still gets every GitHub line.

`nexus status --offline` asks GitHub nothing, and every line that needs GitHub says so.

## The lines

The report starts with one line naming the home and the code root.
Then come the lines below, all of them and always in this order, apart from the three only [a home with the daily updates](#this-homes-daily-updates) has, one `<label>: <value>` per line, so a script can read a value by its label.

### Nexus

| Line | Value | Source |
| --- | --- | --- |
| `nexus revision` | The commit of this home's default branch, and the checked-out commit when it differs. | Local git. |
| `nexus repository` | The commit of Nexus's branch on the Nexus repository, and how it stands to this home: the same commit, ahead, behind, not fetched yet, or on another line of history. | GitHub's comparison, else the branch as this home last fetched it from a remote whose address is the Nexus repository. |

### Firstmate

| Line | Value | Source |
| --- | --- | --- |
| `firstmate source` | The original's repository and branch. | `nexus/provenance/firstmate.json`. |
| `firstmate integrated` | The newest commit of the original's branch that Nexus's branch holds: what Nexus is built on. | GitHub's comparison of Nexus's branch with the original's, else the merge base of this home's branch with the original's branch as this home last fetched it. |
| `firstmate detected` | The upstream commit the last sync check reported, and where the original's branch is now when it has moved since; or that no sync pull request is open. | The open sync pull request: its report's marker, and its head, which GitHub keeps on the original's branch. |
| `firstmate pending` | How many commits of the original's branch Nexus's branch lacks. | GitHub's comparison, else this home's branch against the original's branch as last fetched. |
| `firstmate sync request` | The open sync pull request's address and the upstream commit its report was computed at, or `none open`. | The pull requests on the Nexus repository whose head is the original's branch and whose base is Nexus's branch, found as the sync check finds its own. |
| `firstmate conflicts` | The report's merge result and integration points, such as `2 conflicting files, integration points 1 of 3 at risk`; `none: ...` when the merge is clean and keeps every point. | The `- Merge:` and `- Integration points:` lines of the report in that pull request's body, in the format [sync.md](sync.md#the-reports-stable-lines) states. |
| `firstmate last check` | How the newest finished check ended, when it started and its address; the last success when the newest did not succeed; a run under way. | The runs of the workflow `nexus-sync-firstmate.yml`. |
| `firstmate failed checks` | How many checks failed since the last success, and the newest of them. | The same runs. |
| `firstmate schedule` | Whether the daily check is operational: `on`, `off` with the reason and the command that fixes it, or `late`. | The workflow's state, the repository variable `NEXUS_SYNC`, and the newest scheduled run. |

A report whose marker names an older commit than the pull request's head was computed before the original moved again; the next check rewrites it.

### pstack

| Line | Value | Source |
| --- | --- | --- |
| `pstack source` | pstack's repository and directory. | `nexus/provenance/pstack.json`. |
| `pstack integrated` | The record's `last_integrated` commit and its date, or `none yet`. | The record. |
| `pstack reviewed` | The record's `last_reviewed` commit and its date. | The record. |
| `pstack detected` | The record's `last_detected` commit and directory tree, and the newer detection of the open proposal when there is one. | The record, and the change inventory on the proposal's branch. |
| `pstack pending` | What the open proposal lists (skills and principles added, removed, renamed and changed, how many are new to Nexus, and the adopted, dependency and other files changed), and in the record a detection not yet reviewed or a review not yet integrated. | The inventory, read at the proposal's head commit, and the record. |
| `pstack sync request` | The open proposal's address and the commit it detected, or `none open`. | The pull requests on the Nexus repository whose head is its `sync/pstack` branch. |
| `pstack conflicts` | The adopted upstream files that changed, each with the Nexus files that adapt it, and a changed license file; `none: ...` otherwise. | The inventory's `adopted_files` and `license`. |
| `pstack last check`, `pstack failed checks`, `pstack schedule` | As for Firstmate. | The workflow `nexus-sync-pstack.yml`, and the same variable. |

pstack is never merged, so its conflicts are the adopted files whose upstream text changed: a person has to revisit each Nexus adaptation listed there before the change is integrated.
The inventory's format is in [sync.md](sync.md) and the record's in [provenance.md](provenance.md).

Detected and integrated are always separate lines, so an update that has been seen but not taken in shows as a difference between them.

### This home's daily updates

In a home with the switch of the [daily updates](daily-updates.md), the home itself makes the daily checks, so five things differ:

| Line | Value | Source |
| --- | --- | --- |
| `firstmate last check`, `pstack last check` | `nothing to do`, `waiting` (for a pull request's checks), `needs attention` or `not checked`, with the time and what was found, in the words of the notification. | The home's `state/.nexus-daily.json`. |
| `firstmate failed checks`, `pstack failed checks` | `none since the last success`, or since when every check failed. | The same record. |
| `firstmate schedule`, `pstack schedule` | Whether this home checks each day; see [schedules](#schedules). | The record, the watcher's registered check, and the repository variable `NEXUS_SYNC`. |
| `axi tools`, `plugins` | The same for the two parts that keep the axi tools and look at the Claude Code plugins. | The same record. |
| `watched tools` | What Firstmate's check of the watched tools last reported, or `none has a newer version`. | `config/watched-tools.json` and `state/.tool-updates`. |

The last three lines follow pstack's and exist only in such a home.
The two workflows are then not asked about.

### Workers

`workers` gives how many task records the home's `state/` folder holds, and each record gets one indented `worker <id>` line with its kind, worker tool, the model recorded for it and its effort.
A record exists from a worker's launch until its cleanup.
Whether the worker's terminal session still runs is not asked, so no terminal backend is touched.
`model default` means the worker was started without a model of its own and runs its tool's default; `model not recorded` means the record has no model field.

### Homes

`homes` gives how many homes the installation has and how many are on another commit than the primary.
Each home gets one indented `home <id>` line: `home primary` for the code root's default branch, then one line for every second-mate home in the home's `data/secondmates.md`, read as `nexus doctor` reads it.
A home on another commit than the primary says `differs from the primary's <commit>`.
A home on another machine is not checked, because only its own machine can read it.

### Machines

`machines` gives how many machines the private layer's list names for [`nexus fleet status`](fleet.md), the one command that reads them, and the list's file.
The line only counts the list: this report contacts no machine, and runs neither `ssh` nor the fleet command.
Without a private layer, without the list or with a list that names no machine it says `none listed` and why.
[`nexus/bin/nexus-fleet-lib.sh`](../bin/nexus-fleet-lib.sh) reads the list for both commands, so both give the same count and refuse the same malformed line.

### Summary

The last line counts the lines with something not checked, the broken lines, and the homes on another commit than the primary.

## "not checked" and "broken"

A value that starts with `not checked:`, or contains it after what could be read, gives the reason.
The reasons are:

| Reason | Meaning |
| --- | --- |
| `--offline asks GitHub nothing` | The run was started with `--offline`. |
| `gh is not installed` | No `gh` on the PATH. |
| `GitHub cannot be reached: <gh's message>` | The first request got no answer at all, for example without a network or without a GitHub login; the run asks nothing more. |
| `GitHub answered <message> (HTTP <status>)` | GitHub refused that one request, for example for lack of permission. |
| `this repository has no remote`, `no remote of this repository is <repository>`, `remote <name> has never fetched <branch>` | A line that falls back on local git has nothing to read. |
| `the Firstmate provenance record is unusable`, `the pstack provenance record is unusable` | The line needs that record, and the record's own line says what is wrong with it. |

A line that falls back on local git when GitHub cannot answer says what it read, for example `origin/main as fetched at <time>`, followed by `GitHub is not checked: <reason>`.
A local value is only as fresh as the last fetch into this home, and the time of that fetch comes from the reference's own log when git kept one.

A value that starts with `broken:` means the installation itself is wrong, not that something could not be reached:

- a provenance record that is missing or unusable, named on its `source` line with the field or the problem, once;
- the code root's default-branch commit that cannot be read;
- a registered local home whose folder is missing or whose commit cannot be read, or a registry entry that cannot be read;
- a machine list that cannot be used: an unusable private-layer pointer, a list that is not a readable regular file, or a malformed line, named by its file and line number.

Without git or jq, or outside a git working tree, the report is one `broken:` line.

## Schedules

| Value | Meaning | What to do |
| --- | --- | --- |
| `on: enabled, NEXUS_SYNC is on, and the newest scheduled run started <time>` | The daily check runs. | Nothing. |
| `on: enabled and NEXUS_SYNC is on; no scheduled run yet` | Switched on, waiting for its first scheduled run. | Nothing, or start one by hand: `gh workflow run <file> --repo <owner>/<repo>`. |
| `late: ...` | The newest scheduled run started more than two days ago. | Look at the workflow's runs; GitHub can delay scheduled runs, but not by days. |
| `off: the workflow is enabled, but the repository variable NEXUS_SYNC is not on, so every run is skipped` | The workflows are inert until the variable is `on`, in any letter case, as the workflows compare it. | The `gh variable set` command the line gives. |
| `off: disabled, as GitHub does for the scheduled workflows of a new fork ...` | GitHub disables scheduled workflows in a new fork until someone enables them. | The `gh workflow enable` command the line gives. |
| `off: GitHub disabled it after 60 days without activity in the repository ...` | GitHub disables the scheduled workflows of a public repository with no activity in 60 days. | The same command. |
| `off: disabled by hand ...` | Someone disabled it. | The same command. |
| `off: <owner>/<repo> has no workflow <file>` | The workflow is not on the Nexus repository's default branch. | Publish it. |
| `on: this home checks it each day, last at <time>`, or `at the next round of its watcher` | The [daily updates](daily-updates.md) are on in this home. | Nothing. |
| The same, then `GitHub's workflow is on as well` | Both check, and a pull request the workflow opens first has its checks held for approval. | The `gh variable delete` command the line gives. |
| `late: this home checked it last at <time>` | No session has run its watcher for two days. | Nothing: the next session checks. In a session that runs, look at its supervision. |
| `off: config/nexus-daily-updates is there, but the watcher's check is not` | The switch was created by hand. | The command the line gives. |

When the variable cannot be read, a newest run that was skipped still shows the schedule as off, and a newest run that ran shows it as on.

## Exit status

| Exit | Meaning |
| --- | --- |
| 0 | Every line was read or marked not checked, including offline and without any remote. |
| 1 | At least one line starts with `broken:`. |
| 2 | Usage error. |

A network that is down never makes the exit status non-zero.

## Tests

`bash nexus/tests/status.test.sh` builds disposable repositories and homes, replaces `gh` with a stand-in that logs every request and answers from files, and checks every line online and offline, with and without remotes, with homes on other commits, with malformed records, and that a run changes nothing.
The `machines` line is checked with no list, one and two machines, a malformed list and an unusable pointer, with a guard in place of `ssh` that fails the case when anything runs it.
Each case is labelled automated or simulated in its output line.
The stand-in's answers follow GitHub's documented responses; that GitHub answers these requests in this form, for example that a workflow's state tells a fork's disabled workflow from an inactive repository's, is checked only by a live run on the published repository.
