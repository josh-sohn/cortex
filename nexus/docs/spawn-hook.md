# The launch hook

`nexus/bin/nexus-spawn-hook.sh` does two things when a worker is launched: it stops a launch on a tool the project's work may not go to, and it adds the quality section to a ship worker's instructions.
`bin/fm-spawn.sh` runs it through one line, integration point IP1, so both are done by the launch itself and not by anyone remembering them.
In a home that has neither a list of allowed tools nor the quality layer it does nothing at all.
[Which work may go to which tool](#which-work-may-go-to-which-tool) describes the first; the rest of this page is about the second.

In a home that has turned the quality layer on, every ship task's instructions must say which level the task is, in one line with a reason, and a launch without that line stops.

[`quality-script.md`](quality-script.md) owns the modes, the levels, the settings file and how a section is rendered.
The hook's own header, printed by `nexus/bin/nexus-spawn-hook.sh --help`, owns its arguments, its output lines and the format of the record it writes.

## Which work may go to which tool

A home's `config/nexus-allowed-tools` says, project by project, which tools and model providers a worker may start on besides Claude Code:

```
# <project> <tool>[/<provider>] ...
notes    pi/some-provider grok
website  claude
```

- `notes` may go to Pi with the models of `some-provider`, to Grok, and to Claude Code.
- `website` stays on Claude Code, and so does every project the list does not name; the line only says so.
- The project is named by its folder.
- The provider is what stands before the first slash of the launch's `--model`, as in `--model some-provider/some-model`.
  A tool listed with a provider is allowed with that one only, and a launch that names none is refused.
  A tool listed without a provider is allowed with any model.
- Claude Code is always allowed, and a launch on it never reads the list.

The check runs at every launch of a ship or a scout, a relaunch included, because a relaunch can change the tool.
A refused launch starts nothing and prints one line that names the project, the tool and the file:

```text
error: nexus-spawn-hook: launch of fix-menu stopped: project website may not go to grok with no model provider named; <home>/config/nexus-allowed-tools keeps it on Claude Code
```

A list with a line that cannot be read stops every launch on another tool until the line is fixed, and `nexus doctor` names it.
Without the file there is no rule, and every launch is Firstmate's.
Creating the file switches the rule on, removing it switches the rule off, and it is read at each launch.

A second mate's home without a list of its own follows its primary's, so one file covers the homes on this machine.
A second mate's home on another machine cannot read that file and needs a copy.

What the rule does not cover:

- the tool the main session or a second mate runs on, which `config/nexus-primary` and Firstmate's `config/secondmate-harness` decide;
- what a worker does once it runs, such as changing its model inside the tool or starting another program;
- a provider named only inside a launch command written out by hand: it counts as not named, so such a launch needs a tool listed without a provider.

[`nexus-allowed-tools-lib.sh`](../bin/nexus-allowed-tools-lib.sh) owns the list's exact format and which list a home follows.

## What it does

When a ship task is launched for the first time, the hook:

1. asks the quality script for the mode that applies to this home and project;
2. reads the level the task text declares in its `Quality:` line, described below, and takes the higher of that level and the configured minimum;
3. has it copy that level's text and the files it names into `data/<task-id>/quality/`, filled in, and append the section `# Quality: <level>`, which names those copies, to the task's instruction file, `data/<task-id>/brief.md`;
4. writes `data/<task-id>/quality.record`, which says which level was chosen and why;
5. prints one line naming the level and the reason.

The launch script then renders the launch file from the instruction file, as it always does.
The section therefore reaches the worker on every harness, with no step that is specific to one of them.

Every file the section sends a worker to is inside the task's own data folder.
On Claude Code a launch grants a worker's file tools that folder and not the code root's `nexus/quality/` folder, where a read can stop for a question or be refused.
Pi has no permission system and the Codex CLI's default launch has no sandbox, so neither needs a grant; [harnesses](harnesses.md#what-a-worker-can-read) says what is known for each.
The copies include the high text a worker follows when it raises its own level, with its paths filled in, and the files that text names.
The copy of the level's own text is the one the quality script's evidence check reads, so a task is judged by the text it was launched with.
The one path a section names outside the folder is the quality script, which a worker runs and does not read.

The hook names the home the way [`private-layer.md`](private-layer.md) does, as `main` or as the second mate's id, and names the project by its folder name, which is how the Firstmate registry spells it.

## The level line

The level of a task is the judgment of whoever writes its instructions, stated in one line of the task text:

```
Quality: standard - one screen and its own helper
```

The line is `Quality: <low|standard|high> - <reason>`, anywhere in the `# Task` section; [`quality-script.md`](quality-script.md#the-declaration-line) owns its exact form.
In a scaffolded brief it belongs under `## Firstmate spec`, with the supervising session's other instructions: it is that session's reading of the task, not part of what the owner asked for.

| Level | What it is for |
| --- | --- |
| `low` | Typographical changes, documentation, formatting, nonfunctional cleanup. |
| `standard` | Localized bug fixes, ordinary feature development, isolated business logic, routine refactoring, local UI behavior. |
| `high` | Authentication, authorization, financial calculations, payments, data migrations, schema changes, concurrency, distributed processing, retry behavior, idempotency, cache invalidation, public API contracts, shared infrastructure, production deployment, potential data loss. |

When unsure between two levels, take the higher.

A task text with no such line, or with a line that gives no reason, stops the launch before anything is written.
The one line the launch prints gives the format, the table above and the rule for the unsure case, so the line can be written from the message alone.

The words of the task text and the paths it names do not set the level, and nothing reads them.
A task text also carries limits, prohibitions and standing instructions, and those name risky things the task does not touch: "do not change the sign-in code" reads, by its words, as a sign-in task.
The quality script's rules are matched against a diff only, when a worker reads its own changes before it reports.

The declared level is not the last word on a task.
The configured minimum raises it at launch, and the level text a worker receives tells it to raise its own level when the code it meets is riskier than the line said.

## The strict mode

Under `strict`, a task at level high is launched only in the `no-mistakes` delivery mode, the one that runs the validation pipeline.
In any other delivery mode the launch is refused with one line that names the setting, the delivery mode and what made the task high: its line with the reason, or the configured minimum.
Nothing has been written or started at that point.
Scaffold the task for `no-mistakes`, or, when the line overstates the risk, correct the line.

Under `auto` the same task is launched, and the hook adds one `notice:` line saying that high-risk work is skipping the pipeline.

## When it adds nothing

- The home has no private layer, or its private layer has no `quality.conf`.
- The mode that applies is `off`.
- The launch is a scout launch or a secondmate launch.
- The launch is a relaunch.
- `nexus/bin/nexus-spawn-hook.sh` is not there.

In each case nothing is written, copied or printed, and the instruction file and the launch file are byte for byte what Firstmate produces.
For a scout, a secondmate and a relaunch the hook reads no quality setting either, so a mistake in a settings file cannot stop them.

A relaunch needs no second pass.
It renders the launch file from the same instruction file, which still holds the section the first launch added.
For the same reason, a task that was launched before the layer was turned on stays without a section when it is relaunched.

## When it stops the launch

- A tool or provider [the project may not go to](#which-work-may-go-to-which-tool), or a list that cannot be read.
- A malformed line in `quality.conf` or in a rule file, a pointer that does not name a folder, or a level text the quality script refuses.
- A rule of kind `word` in a rule file: that form is no longer read, and the line names the file and the rule's line to remove.
- A task text with no `Quality:` line, or with one that gives no reason.
- A task text with more than one `Quality:` line, or with one that names no level.
- The strict refusal above.
- In a home whose private layer has a `quality.conf`: a `.fm-secondmate-home` marker that does not hold a usable id, because a `home` line could then be applied to the wrong home.
- Reference copies that cannot be written into the task's data folder.
- A folder where `quality.record` belongs, because a record could not replace it.
- A `quality.record` that cannot be written.
  This is the one stop that comes after the section was added, so the next attempt finds the section and keeps it, as described below.

The launch prints one line starting with `error: nexus-spawn-hook:` and ends before the launch file is rendered and before any window, worktree or task record exists.
Fix what the line names and launch again.

## A first launch that is tried again

A launch can fail after the hook has run, for example when the terminal backend refuses.
The section is then already in the instruction file, so the next attempt leaves it and the copies as they are and says so.
When the task text changed in between and the level should be decided again, delete the `# Quality:` section from the instruction file before launching; the copies are then written again.
The line is read at every attempt, so it has to be there whether or not a section already is.

## Turning the quality section off

Add or change a line in `quality.conf` in the private layer.

```
default off
home docs-mate off
project notes off
```

- `default off` turns it off for every home and project that has no line of its own.
- A `home` or `project` line turns it off for that home or that project only.
- The setting is read at each launch, so nothing needs a restart.
- A task that already has its section keeps it: turning the layer off changes launches from then on.

A home that never opted in to the private layer has nothing to turn off.

## Limits to know

- A scout that is promoted to a ship task gets no section, because promotion hands the worker its new instructions without a launch.
- At launch there is no diff yet, so the level is what the line says, and the line can be wrong.
  A change that turns out riskier than its line counts only later, through the worker's own reading of the code and of the real diff, which the level texts ask for as [`quality-texts.md`](quality-texts.md) records.
- A home that turns the layer on changes what every ship launch from it needs.
  Instructions written before then have no line, and their launch stops until one is added.
- The copies are taken at launch.
  A text that changes in the code root afterwards does not reach a task that is under way: the worker reads its copies, and the evidence check reads the copy of the level's text.
  A task launched before the hook copied that text has no such copy, and its evidence is checked against the stored text.

## Where the line sits

The line is in the instruction validation block of `bin/fm-spawn.sh`, after every check on the instruction file has passed and immediately before the launch file is rendered from it.
Later would be too late, because the launch file is a copy of the instruction file taken at that point.
Earlier would let the hook read a task text that has not yet been checked for unfilled placeholders.
[`IP1`](../integration-points/IP1) records the file and the marker for upstream merges.

## Verify

```sh
bash nexus/tests/spawn-hook.test.sh
```

The cases run the real launch script in a temporary home with upstream's fake terminal and worktree pool.
They start no harness and no model, so what a real worker does with the section is not covered here.
