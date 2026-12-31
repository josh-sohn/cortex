# Maintenance

**Not yet run on any real installation.**
The command block on this page marked as rehearsed has only been run by the rehearsal, [`nexus/tests/cutover-rehearsal.test.sh`](../tests/cutover-rehearsal.test.sh), in a disposable copy of the repository; the blocks that ask the hosted repository are not rehearsed and say so.

This page is the recurring work of keeping a Nexus installation and its repository in order: what to read, who may merge, how to add a part so the registries stay complete, what to check again when a tool changes version, and when to run the rehearsal again.
[Upstream review](upstream-review.md) is the page for an update from either upstream.

## The routine reading

One report shows where everything stands:

<!-- not rehearsed: github -->
```sh
nexus/bin/nexus status
```

[Status](status.md) owns what each line means and where its value comes from.
Read it at the start of a working day and after every merge on the Nexus repository.
Type it in the home's folder with `FM_HOME` set to that folder: a worker's shell has `FM_HOME` exported, naming the home that launched the worker, and the report reads the home it names.

| The report says | Do |
| --- | --- |
| `nexus repository` is ahead of this home | Update the homes: `updatenexus` in the primary, which runs the doctor first. |
| `firstmate pending` is not zero, or a `sync request` is open | Review it: [upstream review](upstream-review.md). |
| `firstmate conflicts` or `pstack conflicts` names something | The same page, by its conflict or its pstack section. |
| `last check` did not succeed, or `failed checks` is not zero | Open the run it names, or read the reason it gives when this home checks; [workflows](workflows.md#when-a-run-fails) lists the causes. |
| `last check` says `needs attention`, or `axi tools`, `plugins` or `watched tools` names something | [Daily updates](daily-updates.md#what-a-notification-asks-for) says what to do, and [how each tool is updated](daily-updates.md#how-each-tool-is-updated). |
| A `schedule` line reads `off` or `late` | [Status](status.md#schedules) gives the command for each value. A public repository with no activity for 60 days stops checking without a word. |
| `homes` counts a home on another commit | [Second-mate migration](second-mates.md#a-home-that-is-behind). |
| A `worker` line shows a model you did not intend | The worker was launched that way; nothing in Nexus chooses a model. |
| `machines` counts listed machines | Nothing here: the report only counts the private layer's list and contacts no machine, and `nexus fleet status` is the command that reads them; [fleet](fleet.md) owns it and the list. |
| A line reads `broken:` | The installation itself is wrong; the line names the record or home. |

Not rehearsed: most lines ask the hosted repository.
The evidence is `nexus/tests/status.test.sh`, which checks every line against stand-in answers (simulated); the offline form, `nexus status --offline`, is rehearsed as the check after each [activation](activation.md#step-2-the-cutover) step.

The doctor is the other routine reading and needs no network; `updatenexus` runs it before every update and stops on a failure.

## Who may merge

Nothing reaches `main` of the Nexus repository without its owner.
[`.github/CODEOWNERS`](../../.github/CODEOWNERS) names the owner for every file, and one rule on the hosted repository asks for that person's approval.
A person who runs their own copy puts their own name in that file, on their `main`, and sets the rule there: GitHub copies no rule into a fork, and takes as code owner only someone who may write to the repository.

The rule, in Settings, Rules, Rulesets, as a branch ruleset that is active for the branch `main` alone:

| Setting | Value |
| --- | --- |
| Bypass list | "Repository admin", for pull requests only |
| "Restrict deletions", "Block force pushes" | On |
| "Require a pull request before merging" | On, with one required approval |
| "Dismiss stale pull request approvals when new commits are pushed" | On |
| "Require review from Code Owners" | On |

Beside it, "Allow GitHub Actions to create and approve pull requests" is off, in Settings, Actions, General.

What that means for a merge:

- **A pull request from anyone else** needs the owner's approval, and again after each new commit.
- **The owner's own pull request**, which includes every one that a home opens under the owner's sign-in, can have no such approval: "Pull request authors cannot approve their own pull requests."
  The bypass list is for these: the owner merges with `gh pr merge <url> --merge --admin`, or on the page by choosing to bypass the rule.
  Without `--admin`, `gh` answers that the rule prohibits the merge.
- `--admin` passes over every requirement of the rule, so whoever uses it reads the checks first and names the commit they read with `--match-head-commit`.
- Nobody can push to `main` directly, the owner included.

The primary uses the owner's sign-in, so it merges on the owner's word or standing permission and never because the command would work.

<!-- not rehearsed: github -->
```sh
gh api repos/<owner>/<repo>/rulesets
```

Not rehearsed: it asks the hosted repository, and lists the rule with its number, whose own address shows each setting.
The settings above were read there on 2026-12-31 (live test); that `--admin` merges under them is what GitHub and its client document, and is untested here until the first such merge.

## Adding a part

Nexus's index, upstream's documentation inventory, the integration point records and the harness page's table of parts are held complete by tests, so a new part lands together with its lines.

| Adding | Goes in | With it, in the same change |
| --- | --- | --- |
| An edit to an upstream file | The fewest lines that load and call a Nexus file, marked `nexus:<ID>`; with the Nexus file absent the upstream file must behave as upstream's. | A record `nexus/integration-points/<ID>`, one tab-separated line: the file, the marker, the purpose, the owning test. A line under "Integration points" in the [index](../README.md#integration-points). The owning test. A row in [harnesses](harnesses.md#the-parts) whose Parts cell links the record, or the record added to the row of the part it belongs to. |
| A script | `nexus/bin/nexus-<name>.sh`, or `nexus-<name>-lib.sh` for a file that is only sourced. Line 2 is its one-sentence summary; its header says what it owns, and it answers `--help`. | A row under "Scripts" in the index. A row in [harnesses](harnesses.md#the-parts) whose Parts cell links the script, with one label for each harness, or the script added to the row of the part it belongs to. A command a person runs, which the index reaches as `nexus <name>` and nothing more, is also named in the list of the [landing page](../../.github/README.md), which `nexus/tests/identity.test.sh` holds. |
| A document | `nexus/docs/<name>.md`, one sentence per line. | A line under "Documentation" in the index, and one line in Nexus's block of `docs/documentation-audiences.json`, in path order, with the marker `nexus:IP7`. |
| A setting | A file named `nexus-<name>` in a home's `config/`, or a variable named `NEXUS_<NAME>`. Without it a home must behave as a Firstmate home does. | A row in [configuration](configuration.md). |
| A risk rule | `nexus/quality/rules.default` for a rule any project could use, naming a category and never a project; the private folder's `quality-rules` for the rest. | Nothing to register; [quality script](quality-script.md) owns the format. A new high-risk category also belongs in the raise rule of the level texts, as [quality texts](quality-texts.md) explains. Only a `high` path or line rule changes what a worker is told to do, and no rule is matched at launch, where the level is the declared one, as [launch hook](spawn-hook.md#the-level-line) explains. |
| A switch for the `flags` file | Nothing: the command reads from each home's own code whether a name is a switch. | - |

No Nexus script may start a review, a pipeline run, a worker or a model, but for what [responsibilities](responsibilities.md) lists, which also names the test that reads every script for it.

Then run the registry tests, in the copy that holds the change:

<!-- rehearsed: registries -->
```sh
bash nexus/tests/run.sh readme-index documentation-inventory integration-points script-summaries configuration harnesses
```

Each names what is missing.
Run the whole suite, `bash nexus/tests/run.sh`, before the change is delivered; Nexus's CI runs it on every pull request.
The suite runs from a repository, and with a temporary folder, whose path holds a blank, or an equals sign and an upper-case word in braces: it was run whole under each of the two, and under no other odd character (automated test).
That shows the tests are safe there, not every script: where a rule of Nexus's own asks for a plain path a test takes one under `/tmp`, the fleet test for its homes and for the path it reaches the gate by, and three fixtures for the address of a stand-in repository, which a provenance record refuses with a blank; and the searches that are expected to find a word were not surveyed for a path that would satisfy them (untested assumption).
On a laptop, run upstream's lint of the launch script, `bin/fm-spawn.sh`, alone and never beside the suite: ShellCheck with source following needs several gigabytes of memory for some minutes on that one file (14 GB was seen on one machine), and the suite writes many temporary files of its own.
Nexus's own lint step asks for nothing like it, because it hands ShellCheck only files under `nexus/`.

## When a tool changes version

Some statements in these pages are true for a version that was read or measured.
When the tool moves, check the statement again and correct the page that makes it.

| When this changes | These statements depend on it | Stated in | Check again by |
| --- | --- | --- | --- |
| The validation pipeline | How its path patterns match, its limits of 32 entries and 16,384 bytes, and that an approval is carried only by its own CI step; all read at version 1.106. | [Responsibilities](responsibilities.md#where-the-quality-layer-and-the-pipeline-do-not-line-up), [activation step 8](activation.md#step-8-optional-review-instructions-for-the-validation-pipeline) | Reading the pipeline's own reference for the two settings, then loading the kept review block in a throwaway instance, as step 8 does. |
| ShellCheck or the workflow linter, at the versions upstream pins | Nexus's scripts and workflows are clean under them. An upstream change to the pin arrives in a sync pull request. | [Workflows](workflows.md#what-nexus-ci-checks) | Nexus's CI on that pull request, which installs the pinned versions; locally `bash nexus/tests/run.sh workflows` with `NEXUS_TEST_REQUIRE_TOOLS=1`, with both linters installed. |
| Claude Code | The value `authentication_failed` in the hook's input, that an error-ended turn is given another turn, and the time a hook may run; the wording of a real sign-in failure was recorded at 2.1.317. The three further values that need a person, `oauth_org_not_allowed`, `account_on_hold` and `cloud_credential_error`, were read from the hook documentation and the error reference, and what `authentication_failed` covers from the text of 2.1.353; none of the four was seen in a real hook input. | [Error pause](error-pause.md) | Reading the release's hook documentation and error reference; `bash nexus/tests/run.sh error-pause`, which simulates the hook and does not start Claude Code; and the first real error episode in a home that has the switch. |
| Claude Code, for the daily updates | The lists `installed_plugins.json`, version 2, `known_marketplaces.json` and a marketplace's `marketplace.json` in its plugin folder; seen at 2.1.358 with a plugin that has a version and one pinned to a commit. A list of another version is reported and not guessed at. | [Daily updates](daily-updates.md#what-is-followed) | Installing a plugin from a folder made for it, under a `CLAUDE_CONFIG_DIR` of its own, and reading the two lists. |
| npm | Its answer to `npm view <package> time versions dist-tags --json`, and that `--before` holds what a package brings along to a date; seen at 11.21.3. | [Daily updates](daily-updates.md#the-axi-tools) | `nexus axi-update` with `npm_config_prefix` naming an empty folder that holds an older version of each tool, first on the PATH. |
| Pi, for the Protoss screen | The extension loads, Pi's published types still take it, and the tools that read the primary's window find the same with the screen on and off; written against 1.12.0 and seen in it, whose layout the stand-in in the tests copies. | [The Protoss screen on Pi](harnesses.md#the-protoss-screen-on-pi) | `NEXUS_TEST_PI_TYPES=1 bash nexus/tests/run.sh pi-screen` after setting the new version in that test, then a look at the window: idle, working and with a card waiting. |
| Grok, for the Nexus row | The fields it hands to a status line's command, the section that names the command, the compaction point of 85 percent and its setting; read on xAI's pages on 2026-12-30, and seen in no session. | [The Nexus row on Grok](harnesses.md#the-nexus-row-on-grok) | Reading the [status line's page](https://docs.x.ai/build/features/status-line) again, `bash nexus/tests/run.sh grok`, then a look at the row in the home and in another folder. |
| Claude Code, for the Protoss screen | The mod loads, and the tools that read the primary's window find the same with the screen on and off; both seen at 2.1.358. | [The Protoss screen](launcher.md#the-protoss-screen) | `bash nexus/tests/run.sh protoss-screen` with Claude Code installed, then a look at the window: idle, working and with an item waiting. |
| The hosted repository's rules | Every rule quoted from its documentation as read in December 2026, and three behaviors that only a live run shows. | [Workflows](workflows.md#what-githubs-rules-mean-here) | Reading the quoted pages again when a run behaves otherwise; the first runs by hand. |
| The checkout action | It is pinned to a full commit id. | The three workflow files | Changing the pin on purpose, in one change, and letting `nexus/tests/workflows.test.sh` check its inputs. |
| herdr | Renaming a workspace changes no id, and `workspace list` gives each workspace's label; both seen at 0.9.5. | [Second-mate migration](second-mates.md#the-names-herdr-shows) | Renaming a workspace in an isolated session, `bin/fm-herdr-lab.sh`, and comparing `workspace list`, `tab list` and `pane list`. |
| herdr, for the sidebar | A rule on a row can hide a value only by that value, two colors in a line stand three columns apart, one report takes 16 tokens and one workspace or pane 32, the lower list holds only panes with an agent, in the order the agents view asks for, a restart forgets the tokens and the agents view, keeps the workspaces' ids and leaves a shell where a program ran, a new pane can lose what is typed at once, and a workspace closes with its last tab; all seen at 0.9.5. | [The sidebar](second-mates.md#the-sidebar) | In an isolated session, `bin/fm-herdr-lab.sh`: applying the rows, a sync, a look, a restart and another sync. |
| herdr, for the Observatory | A popup of 100% covers everything beside the sidebar, passes on escape, the mouse and pasted text, and leaves the pane under it as it was, which can be read and typed into meanwhile; all seen at 0.9.5. | [The Observatory](second-mates.md#the-observatory) | In an isolated session, `bin/fm-herdr-lab.sh`: adding the key, opening it over a chat, answering a card, and once more with text left in the prompt. |
| herdr or WezTerm, for the recommended settings | Each still takes every setting in `nexus/settings/`; seen at herdr 0.9.5 and WezTerm 20240203. | [A new laptop](new-laptop.md) | `nexus settings recommended --apply` with `HERDR_CONFIG_PATH` and `WEZTERM_CONFIG_FILE` naming new files and `FM_HOME` a temporary folder, then `herdr config check` with the first and `wezterm --config-file <file> ls-fonts` with the second. |
| Claude Code, for the sidebar | `sessions/<process>.json` names a running session and when it began, and `projects/*/<session>/subagents/` has two files for each agent the session started; [the class that reads them](../bin/nexus_sidebar.py) says what running, ended, woken and stopped look like; seen at 2.1.358. | [The sidebar](second-mates.md#the-sidebar) | In a session of one's own: start an agent that waits a minute and one that is stopped, and compare their files with that description. |
| git | The sync needs 2.38 or newer. | `nexus/bin/nexus-sync.sh` | `bash nexus/tests/run.sh sync`. |
| bash | Every script runs under the stock macOS bash 3.2. | [Quality script](quality-script.md) | `/bin/bash nexus/tests/run.sh` on macOS. |
| The original, at every sync | The inherited workflows were audited at one commit and are held to the audit's rule by a test; the launcher refuses the two flags upstream starts one worker runtime with. | [Workflows](workflows.md#the-inherited-workflows), [launcher](launcher.md#the-worker-runtime-named-cortex) | The tests on the sync pull request; reading `bin/fm-spawn.sh` when upstream changes how it starts that runtime. |
| pstack | Each adapted text names the upstream commit it was adapted from. | [Provenance](provenance.md#verify-by-hand) | The commands of that section, at each review. |

## Running the rehearsal again

The rehearsal builds a disposable installation and runs every rehearsed block of [cutover](cutover.md), [activation](activation.md), [a new laptop](new-laptop.md), [second-mate migration](second-mates.md), [upstream review](upstream-review.md) and this page as written.
Its command is `bash nexus/tests/cutover-rehearsal.test.sh`, from the repository root; it is the one command these pages give that it cannot run, being the rehearsal itself.

Run it again:

- before the cutover of a real installation, with `NEXUS_REHEARSAL_INSTALLED` set to the commit that installation is on, so the rehearsal starts from the same code;
- after every merged update from the original, because the commit Nexus is built on has moved and upstream's updater may have changed;
- after any change to one of those five pages or to a script their blocks run.

`NEXUS_REHEARSAL_KEEP=1` keeps the temporary folder for a look at the homes it built; [configuration](configuration.md#for-the-tests) lists its variables, and the test's own header owns them.
It runs with the rest of the suite in Nexus's CI, from the default commits.
