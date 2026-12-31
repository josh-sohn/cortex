# Responsibilities

Four parties act on a change in a Nexus home: the original Firstmate, Nexus, the quality practices Nexus adopted, and the validation pipeline.
This page says what each one owns, which guarantees are enforced by code and which are advice a worker is asked to follow, and where two of them do not line up.
It holds only the boundaries between them: each owner's page or script header holds its own mechanics.

## The four owners

| Owner | What it is | What it owns |
| --- | --- | --- |
| The original Firstmate | Upstream's files, which Nexus leaves as upstream wrote them except at the recorded [integration points](../README.md#integration-points) | Launching and supervising workers, the delivery modes, whether a ready claim is accepted, who may merge and when a merge is refused, and where a question the pipeline raises for a person goes |
| Nexus | The files under `nexus/`, and the few the [index](../README.md) lists outside it | Its name and launcher, the private layer and the publish check, the upstream sync and the status report, two opt-in reliability changes, and the script side of the quality layer: the mode, the level, adding the quality section once with copies of the level's text and the files it names, and the verdict on a worker's evidence |
| The adopted quality practices | The texts under `nexus/quality/`, adapted from pstack as [quality texts](quality-texts.md) records | What a worker is asked to do at each level, and which evidence to leave |
| The validation pipeline | `no-mistakes`, a separate program with its own settings, which Firstmate's `no-mistakes` delivery mode hands a change to | Review, fixes, tests, documentation, lint, push, the pull request and CI for that change |

Nexus takes nothing over from the first or the last.
It edits no file that decides a ready claim, a merge or the routing of a pipeline question, and it neither reads nor writes the pipeline's settings.

## Enforced by code, or advice

A guarantee is enforced by code when a script refuses, or computes the result, whatever the worker does.
It is advice when it is text in a worker's instructions: a worker can skip it, and nothing notices by itself.

| Guarantee | Kind | Owner |
| --- | --- | --- |
| A ready claim for a commit that exists only in the worker's own copy, or only on the pipeline's local mirror, is refused | Code: `bin/fm-dod-lib.sh` | Firstmate |
| A merge is refused while a check is failing or a required check has not reported | Code: `bin/fm-pr-merge.sh` | Firstmate |
| A local landing moves the branch only to the commit recorded when its ready claim was accepted, and only as a fast-forward | Code: `bin/fm-merge-local.sh` | Firstmate |
| A worker does not answer a question the pipeline raises for a person, and reports it to its supervisor instead | Advice, written into every pipeline worker's instructions by `bin/fm-dod-lib.sh` | Firstmate |
| The supervisor's reading of a task shows a run that waits on such a question, from the pipeline's own record of it | Code: `bin/fm-crew-state.sh` | Firstmate |
| The review, tests and lint of a change handed to the pipeline | Code, the pipeline's own | The pipeline |
| With the quality layer off, a worker's instructions are byte for byte Firstmate's | Code: the [launch hook](spawn-hook.md) | Nexus |
| The quality section is added once, at a ship worker's first launch | Code: the launch hook and the [quality script](quality-script.md) | Nexus |
| The level is the one the task text declares in its `Quality:` line, which must give a reason, raised to the configured minimum; a ship launch without such a line is stopped, and nothing else in the task text is read for the level | Code requires the line and applies the minimum; whether the declared level fits the task, and whether its reason is a good one, nothing checks | Nexus |
| In a home with a list of allowed tools, a worker starts on a tool or model provider other than Claude Code only where the list lets its project go there | Code: the [launch hook](spawn-hook.md#which-work-may-go-to-which-tool) | Nexus |
| Under `strict`, a high-level task in a delivery mode that does not run the pipeline is refused at launch | Code: the launch hook | Nexus |
| Under `auto`, the same task is launched with a notice | Advice, to whoever launches it | Nexus |
| A worker raises its level when the code touches a listed surface or the script rates its diff high, records the raise as a line in its evidence file and names it in its report | Advice | The quality practices |
| Blast radius, the safety fact, two shapes, the run-twice check, the rollback and the benchmark check | Advice | The quality practices |
| The verdict on an evidence file: each required item has a passing line that still covers the current patch, or a reasoned `n/a` | Code, when someone runs `nexus-quality.sh check`; the required items are read from the copy of the level's text in the task's data folder when there is one, a file a worker can change, and the check prints which text it read; a raise line in the evidence file makes that level high, whatever level the caller names | Nexus |
| A worker runs the diff floor and the evidence check before it reports ready | Advice | The quality practices |
| A worker ran what its evidence line says | Not checked: the check reads what was recorded | Nobody |
| An unchanged patch is not reviewed a second time | Not enforced by anything: see [below](#an-unchanged-patch-can-be-reviewed-again) | The operator |

The rows that act at a launch do not reach a scout that is promoted to a ship task, because promotion starts no launch: such a task gets no quality section, needs no `Quality:` line and meets no `strict` refusal, so launch high-risk work as a ship task.

## The quality section is advice

The launch hook copies the level's text and the files it names into the task's data folder, appends a `# Quality: <level>` section that names the copied files to the end of a worker's instructions, and writes the quality record; that is where the code stops.
What the section asks for, a worker may do, do badly or skip.
No Firstmate gate reads the quality record, the evidence file or the check's verdict: a ready claim is accepted or refused by Firstmate's own rule alone, with the quality layer on or off.
The layer stops a launch in two cases, a task text that declares no level with a reason and, under `strict`, a high-level task outside the pipeline's delivery mode, and it stops nothing after the launch.
So the layer raises what a careful worker does and leaves behind something a person can check.
It is not a gate.
A change that must not land without a check belongs in the pipeline's delivery mode, where the check is enforced.

## The pipeline stays the only reviewer

Nexus adds no reviewer, no panel and no second opinion at any level.
The independent review of high-level work is the pipeline's review.
When such work is launched in a delivery mode that skips the pipeline, the answer is to move it to the pipeline's mode, which `strict` enforces and `auto` suggests, and never a review step of Nexus's own.

Nothing Nexus adds starts a review or a pipeline run, or a worker of its own, and only the message checks below start a model:

- No script under `nexus/bin/` or `nexus/hooks/` runs the pipeline's command or a harness, and none runs a command of upstream's, with these exceptions: the fleet view's gate, which runs the three read-only ones that [Reading other machines](#reading-other-machines) names, the library that closes finished workers' windows, which runs the three named below, and the daily updates and the message checks, which each put their own check on the watcher and take it off again with the two commands upstream has for that.
  Beyond the standard tools they run `git`, `jq` and `gh api`, the fleet command also runs `ssh` to ask another machine its one fixed question, and they source a few of upstream's libraries.
- The lines Nexus adds to upstream's scripts run only Nexus's own scripts and functions.
  The line in the launch script runs inside a launch Firstmate has already begun: it can stop that launch and cannot begin one.
- The quality texts ask a worker for evidence, never for a reviewer.
- The [workflows](workflows.md) Nexus adds run lint, the Nexus tests, the publish check and the sync script, and use no action but the checkout.

Four things do start something, and none is a review:

- The library that closes [the windows of finished workers](second-mates.md#the-windows-of-finished-workers) has upstream's `bin/fm-park.sh` start an agent again in a lane Firstmate had launched, when that lane's window was closed and there is something to do in it.
  It runs that script's `run`, `bin/fm-tasks-axi.sh show` and `bin/fm-pr-check.sh`, and no other command of upstream's, and only while `config/nexus-close-finished` is there or a lane is still closed.
- The launcher, `nexus`, replaces itself with the home's primary harness when a person runs it, which is the session that person would otherwise start by typing the harness's name; [launcher](launcher.md) owns it.
  No other Nexus script runs the launcher.
- The [message checks](launcher.md#the-messages), once the owner has switched them on, start short sessions of Claude Code that read the owner's messages and can do nothing else.
  They read no code and no task, and what they answer can become a card or a row and never work.
  `nexus/bin/nexus_reader.py` is the one file that starts them.
- The [sync](sync.md) opens or updates a pull request on the Nexus repository, and the repository's CI then runs for it as for any pull request.
  It asks nobody for a review.

A worker starts a pipeline run because Firstmate's delivery contract tells it to, and the pipeline starts its own review sessions.
Both happen exactly as they do without Nexus.

## Reading other machines

The [fleet view](fleet.md) is the one place where a Nexus script reaches another machine, and it runs commands of upstream's to be read there.
Both are held to reading.

- `nexus/bin/nexus-fleet-gate.sh` runs three of upstream's commands and no other: `bin/fm-inbox.sh status`, `bin/fm-inbox.sh ready` and `bin/fm-fleet-snapshot.sh --contribution-input`.
  Each reads a home's records and sends no wake; none starts a worker, a review, a pipeline run or a model, and none leaves a note.
- `nexus/bin/nexus-fleet.sh` runs `ssh`, once for each listed machine, with one fixed request that the gate on the far side compares as data.
  It runs no other program that reaches another machine, and nothing of upstream's.

So nothing travels down: another machine is asked what it holds and is never told to do anything.
The scan below admits exactly those three commands, each with exactly that argument, in the gate, and `ssh` in the fleet script.
Either file running anything else of that kind fails it, and so does `ssh`, `scp`, `sftp` or `rsync` in any other Nexus file.
What the gate lets cross to the machine that asked, and what each machine's SSH server is assumed to do, are in [fleet](fleet.md).

## Where the quality layer and the pipeline do not line up

Both layers can treat a change differently because of the paths it touches, and they do not agree on which paths those are.

The quality script's path rules are regular expressions, matched without regard to case anywhere in a changed path, and its line rules read the changed lines themselves; [quality script](quality-script.md#rule-files) owns the format.
No rule is matched at launch: the level of a launch is the one its task text declares.
A rule can therefore name a folder at any depth, or a word between separators inside a file name.
The default rules use that for several classes of sensitive path, among them migrations, sign-in and permissions, secret files, money, caches, public contracts, CI and deployment.

The pipeline can add instructions to its review when a changed file matches a path, through its `review.path_instructions` setting.
Its matcher is neither a regular expression nor a recursive glob.
It reads a pattern in one of three ways, chosen by the pattern's shape:

| Pattern shape | What it matches |
| --- | --- |
| No slash, such as `*.sql` | The file name alone, at any depth |
| Ends in `/**`, such as `migrations/**` | Everything under that one folder, named literally from the repository root |
| Anything else with a slash, such as `*/migrations/*` | The whole path, where `*` never crosses a `/`, so the number of path segments is fixed |

So a folder name at any depth cannot be written.
Each depth needs its own entry, and `**/migrations/**` is accepted and never matches, because it reads as a folder literally named `**/migrations`.
A word inside a path is reachable only where a file name pattern can express it.
The list is bounded as well, at 32 entries and 16,384 bytes of text added to the review, counted over the machine's list, a repository's list in the machine's settings and the repository's own list together.
Writing every class of the quality rules as patterns of fixed depth takes more entries than that.

What follows from it:

- A change the quality script rates high by its paths can reach the reviewer with no path instruction at all.
  The pipeline's built-in review still runs on it, because a path instruction only ever adds to that review.
- Neither layer reports the difference.
  The quality script does not know which entries the pipeline holds, and the pipeline does not read the quality rules.
- Which entries exist is the operator's choice, made in the pipeline's settings.
  Nexus ships none and applies none.
- The two layers judge at different moments.
  The level a worker is launched with is the one its task text declares, before any diff exists, while the pipeline sees the diff.
  The quality script's own reading of the diff, `floor --diff`, is advice to run.

These are the matcher's rules in pipeline version 1.106.
The pipeline's own reference owns them, so read it before writing an entry.

## An unchanged patch can be reviewed again

The pipeline reviews the change of every run it is given.
A new run on a branch that was rebased reviews it again, even when the rebase changed nothing in the patch.

The pipeline has a setting that carries an approval across such a rebase, `ci.carry_review_on_replay`.
It is read in one place: the pipeline's own CI step, when that step itself rebases a pull request to repair it.
A setup whose runs skip that step never reaches it, and a new run never asks the question.
In such a setup no pipeline setting prevents the second review.

Nexus does not prevent it either.
What Nexus knows about an unchanged patch is on the worker's side only: the evidence check compares patches, not commits, so a worker's evidence stays fresh across a rebase that changes nothing.
That says nothing about the pipeline's review.

Avoiding a second review is therefore a procedure an operator gives workers, such as bringing a branch up to date with its base without starting a new pipeline run.
It is advice like the rest, and nothing in Nexus enforces or checks it.
It is worth having, because a second review is not only spent time: two reviews of one patch do not always return the same findings, so a repeat can stop on something the first one passed.

## The gates Nexus leaves as they were

Nexus changes upstream's files only at its integration points, and none of them is a file that decides a ready claim, a merge or the routing of a pipeline question.
[`tests/integration-points.test.sh`](../tests/integration-points.test.sh) fails when the working tree changes an upstream file that no record names.

One integration point lies on a worker's path, the line in `bin/fm-spawn.sh`.
With the quality layer off it changes nothing.
With it on, it appends one section to the end of the instructions, writes the copies of the level's text and of the files it names and the quality record into the task's data folder, and leaves every generated section above it as Firstmate wrote it, the rule about pipeline questions included; [`tests/spawn-hook.test.sh`](../tests/spawn-hook.test.sh) compares them byte for byte.

Upstream's own suites are the proof that the refusals hold, and they run unchanged in a Nexus copy:

| Refusal | Upstream suite |
| --- | --- |
| A ready claim on a commit that never left the worker's copy or the pipeline's local mirror | `tests/fm-dod-lib.test.sh` |
| A merge with a failing check, or with a required check that has not reported | `tests/fm-pr-merge.test.sh` |
| A pipeline question that is not the worker's to answer, and that the supervisor is shown | `tests/fm-ask-user-authority.test.sh`, `tests/fm-brief.test.sh`, `tests/fm-crew-state.test.sh` |

## Verify

```sh
bash nexus/tests/responsibilities.test.sh
```

The test reads the code and runs none of it.
It fails when a script under `nexus/bin/` or `nexus/hooks/`, a line Nexus adds to an upstream script, or a step of a workflow Nexus adds runs the pipeline's command, a harness, one of upstream's commands, a forge command other than `gh api`, a `gh api` request that asks for a review or starts a run, or a program that reaches the network without `git` or `gh`, with the exceptions this page names: the library that closes finished workers' windows may run its three commands of upstream's, a script may register a watcher check and take it away again, the fleet gate may run three of upstream's read-only commands, each with exactly its argument, and the fleet command may run `ssh`, while neither may run what the other may and no other file may run either.
It also fails when such a workflow uses an action the test does not list.
It reads commands by name, so a command held in a variable or assembled at run time is beyond it.
The launcher's start of the primary harness is such a call; the others run one Nexus script from another.
What a real worker does with its quality section, and what a hosting service is set up to do when a pull request opens, no test here can show.
