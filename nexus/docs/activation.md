# Installation and activation

**Not yet run on any real installation.**
Every command block on this page marked as rehearsed has only been run by the rehearsal, [`nexus/tests/cutover-rehearsal.test.sh`](../tests/cutover-rehearsal.test.sh), against a disposable installation in a temporary folder.
The rehearsal reads each such block from this page and runs it as written, and it fails when the page holds a block it did not run.
Two kinds of step cannot be rehearsed offline, the settings on the hosted repository and the validation pipeline; each such block says so, with the evidence that exists for it.

This page takes a home from the original Firstmate to Nexus with the features its owner chose, one step at a time.
Each step says what to check before, the exact command, what to read back after, and the way back for that step alone.
Nothing here is done by a script on its own: every step is a person's decision.
A machine or folder with no Firstmate to convert starts from [a clone of Nexus](#a-machine-or-folder-with-no-firstmate-to-convert) instead.

## The order

| Step | What it does | Moves | Staged by |
| --- | --- | --- | --- |
| 1 | Checks what must exist first | Nothing | - |
| 2 | The [cutover](cutover.md): the home updates from Nexus | The code of the primary and of every local second-mate home, in one pass | The rehearsal, and code that changes nothing until a home is configured |
| 3 | Puts the launcher on the PATH | One link on the machine | - |
| 4 | Gives a home the private layer | One home | Home by home |
| 5 | Sets the quality mode | One line in the private folder | Home by home, or project by project |
| 6 | Creates a home's switches | Empty files in one home's `config/` | Home by home |
| 7 | Turns the two sync workflows on | The hosted repository | - |
| 8 | Optional: review instructions for the validation pipeline | The pipeline's settings on the machine | - |
| 9 | Turns the daily updates on | The primary home, the Nexus repository's sync pull requests and the machine's axi tools | - |

The code cannot be staged home by home: Firstmate's updater moves every local home in one pass, and a home left behind is the drift an update exists to remove.
The rollout is staged by feature instead.
After step 2 every home runs Nexus's code with every Nexus feature off, and such a home behaves as a Firstmate home does.
Each later step turns one thing on in one home, so "one home first" always means: do the step in one home, watch that home through the work named in the step, and only then do the next home.

Work in a plain terminal, in the primary home's folder, unless a step says otherwise.
A worker's shell has `FM_HOME` exported, naming the home that launched the worker, and the doctor, the status report and the quality script take their home from it and not from the folder they are run in.
Type each command of this page with `FM_HOME` set to the folder of the home the command is meant for.
The steps need `git` and `jq`.
A block's variables are named in the text above it; set them before running the block.

## A machine or folder with no Firstmate to convert

Clone the Nexus repository and start a session in the clone.
Steps 1 and 2 are for a home that is converted and do not apply; steps 3 to 9 do.

Set `NEXUS_URL` to the repository's address and `CLONE_DIR` to the folder to make:

<!-- rehearsed: clone -->
```sh
git clone "$NEXUS_URL" "$CLONE_DIR"
```

Then set two things in the clone:

<!-- rehearsed: clone-settings -->
```sh
git -C "$CLONE_DIR" config pull.ff only
git -C "$CLONE_DIR" config remote.origin.gh-resolved base
```

The first keeps a `git pull` typed by hand to a fast-forward.
The second marks `origin` as the repository a pull request goes to, so that `gh` and a task that publishes do not choose the original, which is the fork's parent.

Check, with `FM_HOME` set to the clone's folder:

<!-- rehearsed: clone-check -->
```sh
"$CLONE_DIR/nexus/bin/nexus" doctor
```

It must report `0 failed`.
Its `tools` line reads `skip` as long as the home watches no tool, so give it the list a new home starts from, with `CLONE_DIR` as a full path, and have the watcher read it:

<!-- rehearsed: clone-watch-list -->
```sh
mkdir -p "$CLONE_DIR/config"
jq --arg home "$CLONE_DIR" '(.tools[] | select(.name == "nexus") | .git.repo) = $home' "$CLONE_DIR/nexus/docs/watched-tools.example.json" > "$CLONE_DIR/config/watched-tools.json"
"$CLONE_DIR/bin/fm-tool-update-check.sh" arm
```

Take out what the machine does not have; [daily updates](daily-updates.md#how-each-tool-is-updated) says how each tool is updated.

The doctor's `source`, `address`, `not-original` and `lineage` lines name `origin`, the only remote such a home needs; without the first setting the `pull.ff` line reads `skip`, which is no fault.
Then start a session in that folder, by hand or with [the launcher](launcher.md#the-launcher-nexus).

Updates arrive with `updatenexus`, as in every Nexus home: the doctor, then Firstmate's updater, which follows `origin` where a home has no `config/self-update-source`.

A clone brings the code and nothing private.
`config/`, `data/`, `state/` and `projects/` are ignored by git, and a harness's own memory, such as Claude Code's, lives outside the repository, so none of them comes with it.

Three statements of the [cutover](cutover.md) page are about a converted home and differ here:

- If `config/watched-tools.json` watches this installation's own repository, its entry keeps the remote `origin` and names this folder, where step 8 of that page sets `nexus`.
- The step that closes the push address of `origin` is not applied, because worker copies of this folder carry Nexus work and share its settings; what protects Nexus's `main` is the hosted repository's [rule on that branch](workflows.md#set-up-once-after-publication).
- A second mate may be created from the worker pool, because a pool copy of this folder is cut from Nexus; update first, so that it starts on the primary's commit.

That page's [Leave Nexus](cutover.md#leave-nexus) is written for an adopted home and does not apply to a clone, and no runbook covers leaving from a clone.

## Step 1. What must exist first

- The Nexus repository is published and its `main` branch holds the Nexus code this home will run.
- On that repository, `main` is protected against a direct move, and only merge commits are allowed; [workflows](workflows.md#set-up-once-after-publication) owns those settings, in its steps 1 to 4.
  The two sync workflows stay off, and the repository variable that switches them on stays unset, until [step 7](#step-7-turn-the-two-sync-workflows-on).
- The rehearsal passes on that code, in a development copy: `bash nexus/tests/cutover-rehearsal.test.sh`.
- `NEXUS_URL` is set to the repository's address.

Check that the address answers and names the branch:

<!-- rehearsed: published -->
```sh
git ls-remote --exit-code "$NEXUS_URL" refs/heads/main
```

It prints the commit the home will move to.
The command only reads, so there is nothing to undo.

## Step 2. The cutover

Follow [cutover](cutover.md), steps 1 to 10.
That page owns every command of the cutover and of the way back.

- Before: its own steps 1, 3 and 4 are the checks.
- After: its step 10, the doctor, must report `0 failed`.
  Then read the homes:

<!-- rehearsed: check -->
```sh
nexus/bin/nexus doctor
nexus/bin/nexus status --offline
```

The doctor passes every `secondmate` line, and the status report's `homes` line counts no home on another commit than the primary; [status](status.md) says what each line means.
The same block is the check after every later step.
It checks a home that has been through the cutover or is a clone of Nexus.
In a clone of the original that has not, the doctor prints one `not adopted:` line and exits 3 whatever the step did, so there each step's own read-back is the check; the status report reads such a clone all the same.

- One home first: not possible for this step, as said above.
  What stands in for it is the rehearsal, which runs this cutover from an installed commit you can name, and the fact that the new code is inert until steps 4 to 6.
- Watch before going on: one ordinary cycle of work with nothing turned on, which is a worker launched and finished, a turn end, and an update check.
  They should look exactly as before.
- The way back: [roll back a Nexus change](cutover.md#roll-back-a-nexus-change) for one bad change, or [leave Nexus](cutover.md#leave-nexus) for the whole installation.

### How an update reaches a home, and what it leaves alone

This is what Firstmate's updater does, read from `bin/fm-update.sh` and the `updatefirstmate` procedure at the commit Nexus is built on, and what the rehearsal shows.

- It fast-forwards the tracked files of the primary's checkout and of each registered local second-mate home, and nothing else.
  The rehearsal compares `config/`, `data/`, `state/` and `projects/` of every home before and after, byte for byte.
- A worker runs in its own copy of the project it works on, in its own terminal session.
  The updater does not touch that copy or that session, so a worker that is running when the update lands keeps running.
  The rehearsal has no live session, so this rests on reading the updater, not on a run.
- A worker's instructions were written when it was launched, and a relaunch renders them from the same file, so an update does not change what a running worker was asked to do.
- A home with uncommitted changes to tracked files, or with commits of its own, is skipped and named; nothing is forced, stashed or discarded.
- Every live second mate is restarted after a successful update, because a running session keeps the instructions it started with.
  The restart first asks the second mate to write down the open work it holds only in its conversation, and a second mate in the middle of a turn finishes that turn first.
  Its workers keep running through the restart.
  The rehearsal has no live second mate, so it does not cover the restart.
- The scripts a running worker calls by path in the home's `bin/` are the new ones from its next call.

## Step 3. Put the launcher on the PATH

One link per machine, to the primary home's launcher; [launcher](launcher.md#putting-nexus-on-the-path) owns what the link does.
Second mates are started by the primary, so this step has no second home.

Before: see what answers to the name now.

<!-- rehearsed: launcher-name -->
```sh
command -v nexus || echo "no nexus on the PATH"
```

If this prints a program that is not a link to a Nexus launcher, another program owns the name, and the link needs a different one.

Set `LINK_DIR` to a folder that is on the PATH and `LINK_NAME` to the name, normally `nexus`.
Any free name will do except that of [the one worker runtime](launcher.md#the-worker-runtime-named-cortex) the launcher could be taken for.

<!-- rehearsed: launcher-link -->
```sh
ln -s "$PWD/nexus/bin/nexus" "$LINK_DIR/$LINK_NAME"
```

After: the link finds its home from any folder.

<!-- rehearsed: launcher-check -->
```sh
"$LINK_DIR/$LINK_NAME" --help
```

Its `home:` line names this home's folder.

The way back removes the link and nothing else:

<!-- rehearsed: launcher-unlink -->
```sh
rm "$LINK_DIR/$LINK_NAME"
```

## Step 4. Give a home the private layer

[Private layer](private-layer.md) owns the folder, the pointer and what the two commands do.
Set `PRIVATE_DIR` to the private folder and `ONE_HOME` to the home's folder.

Before: the private folder exists outside every working copy, and its `skills.map` has the line for this home's id.
It also holds a `skills/` folder, which `link` asks for before it reads the map: a private folder without one is refused, even when the map gives this home no skill.

<!-- rehearsed: private-link -->
```sh
nexus/bin/nexus-private.sh link "$ONE_HOME" --private "$PRIVATE_DIR"
```

After:

<!-- rehearsed: private-verify -->
```sh
nexus/bin/nexus-private.sh verify "$ONE_HOME"
```

It ends with `ok`, lists each skill as `linked`, and reports each link as `hidden` from git.

- One home first: a home where you can start a session and see the skills listed.
- Watch before the next home: a new session there finds the private skills, and `git status` in that home shows nothing new.

The way back is by hand, because the tool never removes anything.
Remove each link `verify` listed, with `SKILL` set to its name, and then the pointer:

<!-- rehearsed: private-unlink-skill -->
```sh
rm "$ONE_HOME/.agents/skills/$SKILL"
```

<!-- rehearsed: private-unlink-pointer -->
```sh
rm "$ONE_HOME/config/nexus-private"
```

`verify` then reports that the home has no private layer.
Both commands remove only what is in the home; the private folder keeps every skill.

## Step 5. Set the quality mode

The mode is one file in the private folder, `quality.conf`; [quality script](quality-script.md#qualityconf) owns its format and [launch hook](spawn-hook.md) owns what a mode does to a launch.
A home needs step 4 first, because the file is found through the home's pointer.

Start with the layer off everywhere.
If the private folder has no `quality.conf` yet, create it with that one line:

<!-- rehearsed: quality-off -->
```sh
test ! -e "$PRIVATE_DIR/quality.conf"
printf 'default off\n' > "$PRIVATE_DIR/quality.conf"
```

Read what applies to a home, in that home's folder, with `HOME_ID` set to `main` for the main home or to the second mate's id:

<!-- rehearsed: quality-read -->
```sh
nexus/bin/nexus-quality.sh resolve --home-id "$HOME_ID"
```

It prints `mode=off` and `source=default`.

Before a home leaves `off`, each project it works on that keeps behavior in text, such as prompts or reply templates, gets its text paths into the private folder's `quality-rules`.
The default rules know such a file only by a generic name and rate any other text file as documentation; [quality script](quality-script.md#text-an-agent-is-told) owns the rule and the form of the line.

Turn one home on:

<!-- rehearsed: quality-on -->
```sh
printf 'home %s auto\n' "$HOME_ID" >> "$PRIVATE_DIR/quality.conf"
```

After: the same read prints `mode=auto` and `source=home <id>` for that home, and still `mode=off` for every other home.
The file is read at each launch, so nothing needs a restart, and a task that is already running keeps the instructions it has.
From this step on, every ship launch under `auto` or `strict`, which is now every ship launch from that home, needs one line in its task text, `Quality: <low|standard|high> - <reason>`, and stops without it before anything is started.
The one line the stop prints gives the format and says what each level is for, and [launch hook](spawn-hook.md#the-level-line) owns the rule.
Instructions written before this step have no such line, so their first launch stops until one is added.
A scout promoted to a ship task is outside the layer, because promotion starts no launch: it gets no quality section, needs no line and meets no `strict` refusal, so launch high-risk work as a ship task.

- One home first: a home that launches ship workers often enough to show all three levels within days.
- Watch before the next home: the line each launch prints, which names the level and the reason its line gave, and the `quality.record` in each task's data folder, which keeps both.
  Go on when the levels are the ones you would have chosen, and when a worker's evidence file shows the text was acted on.
- A `project <name>` line does the same for one project in every home, and `strict` refuses a high-risk task outside the pipeline's delivery mode; try `strict` on one project only after `auto` has run there.

The way back removes that home's line:

<!-- rehearsed: quality-back -->
```sh
grep -v -x "home $HOME_ID auto" "$PRIVATE_DIR/quality.conf" > "$PRIVATE_DIR/quality.conf.new"
mv "$PRIVATE_DIR/quality.conf.new" "$PRIVATE_DIR/quality.conf"
```

The read prints `mode=off` again, from the next launch on.

## Step 6. Create a home's switches

A switch is an empty file in a home's `config/` folder; the private folder's `flags` file lists the ones chosen for each home.
[Private layer](private-layer.md#switches-for-a-home) owns the command and what it refuses, and each switch's own documentation says what it changes: [Firstmate's configuration](../../docs/configuration.md) for Firstmate's, [error pause](error-pause.md), [update notice](update-notice.md) and [fleet](fleet.md#the-second-level-text) for the three Nexus adds.

Before: the home passed step 2 and step 4, and `flags` has the line for its id.
Look first; this creates nothing:

<!-- rehearsed: switches-dry-run -->
```sh
nexus/bin/nexus-private.sh switches "$ONE_HOME"
```

Every line must read `present` or `would create`.
A `refused` line names its reason, and while one stands the next command creates nothing:

- A switch the home's code does not read: the home runs a commit that does not know the switch, or the name is wrong.
  A file there would change nothing and look like protection.
- A switch the primary mirrors into second mates: move it to the primary's line.
- `supervision-handoff-ack` and `nexus-error-pause` in the same home: allowed only once the home's code carries the change that lets the two work together.
  Until then give a home one of the two.
  Once the home has updated to code that carries it, the same command creates both.

Then create them:

<!-- rehearsed: switches-apply -->
```sh
nexus/bin/nexus-private.sh switches "$ONE_HOME" --apply
```

After: the dry run again prints `present` for every switch, and a second `--apply` changes nothing.

- One home first: the home whose supervision you watch yourself, then the homes that hold workers, one at a time.
- Watch before the next home: each switch through the event it is for.
  For the three Nexus switches that is an update notice that repeats after a failed probe, a run of turns that end in an API error, and a read of the home by `nexus fleet status` from another machine.
  A switch is read where it is used, so creating or removing the file needs no restart unless its own documentation says so.

The way back for one switch is the `rm` line the command printed when it created the file, with `SWITCH` set to its name:

<!-- rehearsed: switches-back -->
```sh
rm "$ONE_HOME/config/$SWITCH"
```

Remove the name from the home's line in `flags` as well, or the next `--apply` creates it again.

## Step 7. Turn the two sync workflows on

Skip this step where the primary home does the daily check itself, [step 9](#step-9-turn-the-daily-updates-on); [workflows](workflows.md#who-opens-the-pull-request) compares the two.

These are settings on the hosted repository, done by its owner: [workflows](workflows.md#set-up-once-after-publication), steps 5 to 7, with each command.
Before: its steps 1 to 4 are done, and [reviewing an upstream update](upstream-review.md) has been read, because the first run may open a pull request.

After, read the two schedule lines:

<!-- not rehearsed: github -->
```sh
nexus/bin/nexus status
```

`firstmate schedule` and `pstack schedule` read `on`, and after the first run by hand `last check` names it; [status](status.md#schedules) lists every other value with what to do.

Not rehearsed: the report asks the hosted repository, and the settings exist only there.
The evidence is offline: `nexus/tests/status.test.sh` checks every line against stand-in answers (simulated), and `nexus/tests/workflows.test.sh` checks the workflow files (static inspection and simulated).
What the first runs by hand showed of GitHub is in [workflows](workflows.md#what-the-first-runs-showed).

The way back is the one command in step 6 of that page that deletes the variable `NEXUS_SYNC`; both workflows are then skipped again.

## Step 8. Optional: review instructions for the validation pipeline

The validation pipeline can add instructions to its review when a change touches a listed path.
Nexus ships no such instructions and applies none; [responsibilities](responsibilities.md#where-the-quality-layer-and-the-pipeline-do-not-line-up) owns what the pipeline's matcher can and cannot express, and why the list cannot mirror the quality rules.
Read that section before writing an entry: a pattern can load without error and never match.

This step is documented and not scripted, because nothing in Nexus runs the pipeline's command.
It changes the pipeline's settings for every repository the machine validates, and a file that does not load stops every new run on the machine, so the order below matters.

Not rehearsed: every block of this step runs the pipeline's command or changes its settings.
The evidence is one trial in a separate instance of the pipeline, version 1.106 (live test): a block of this form loaded, changed what the review reported for a change to a listed path, and a faulty block was refused before any run started.

Keep the block as one file in the private folder, holding only the lines to add.
Set `REVIEW_BLOCK` to that file and `PIPELINE_CONFIG` to the pipeline's settings file for the machine, normally `~/.no-mistakes/config.yaml`.

First check that the settings file has no review block yet, since a second one stops the file loading, and build the combined file in a temporary folder.
The first command must print nothing.

<!-- not rehearsed: pipeline -->
```sh
grep -n '^review:' "$PIPELINE_CONFIG"
NM_CHECK=$(mktemp -d)
cat "$PIPELINE_CONFIG" "$REVIEW_BLOCK" > "$NM_CHECK/config.yaml"
```

Load the combined file in a throwaway instance.
Never run the tool bare for this and never against the shared instance: every invocation writes under its home folder.
The environment below is the trial's: nothing is inherited, the home is the temporary folder, and the update check and telemetry are off.

<!-- not rehearsed: pipeline -->
```sh
env -i HOME="$HOME" USER="$USER" LOGNAME="$LOGNAME" PATH="$PATH" LANG="${LANG:-C}" TERM=dumb NM_HOME="$NM_CHECK" NM_TEST_START_DAEMON=1 NO_MISTAKES_NO_UPDATE_CHECK=1 NO_MISTAKES_TELEMETRY=0 no-mistakes doctor
```

A file that loads gets the tool's ordinary report; a file that does not is refused with the reason, such as too many entries.
`NM_TEST_START_DAEMON` is not in the tool's user documentation; it only keeps a background process, should one start, out of the system's service manager.

Compare, and keep a copy of the settings as they are.
The comparison must show the block as added lines at the end and nothing else.

<!-- not rehearsed: pipeline -->
```sh
diff "$PIPELINE_CONFIG" "$NM_CHECK/config.yaml" || true
cp -p "$PIPELINE_CONFIG" "$PIPELINE_CONFIG.before-review"
```

The append itself is the owner's act:

<!-- not rehearsed: pipeline -->
```sh
cat "$REVIEW_BLOCK" >> "$PIPELINE_CONFIG"
```

Read that it took: the settings file is now, byte for byte, the file the throwaway instance loaded.

<!-- not rehearsed: pipeline -->
```sh
cmp "$PIPELINE_CONFIG" "$NM_CHECK/config.yaml"
```

The change applies from the next run, with no restart.
That run's review step names the entries it applied and the ones that matched no changed path, which is the only place a pattern that never matches shows.
Watch the first runs that touch a listed path: an instruction can stop a run for a decision that the review would otherwise have passed.

The way back puts the kept copy in place:

<!-- not rehearsed: pipeline -->
```sh
cp -p "$PIPELINE_CONFIG.before-review" "$PIPELINE_CONFIG"
```

## Step 9. Turn the daily updates on

[Daily updates](daily-updates.md) says what is followed, what each notification asks for and how each tool is updated.
This step is for the primary home alone; the command refuses a second mate's.

Before: `gh` is signed in as someone who may open pull requests on the Nexus repository, `npm` installs the axi tools into a folder this user can write, and the doctor's `tools` line passes.
When that line is a `skip`, put the list of watched tools right first: the line names what is missing, and [the example](watched-tools.example.json) holds each tool's source.
`nexus axi-update --dry-run` says what the axi tools would get and installs nothing.
Read who `gh` is signed in as:

<!-- not rehearsed: github -->
```sh
gh auth status
```

If step 7 was done, switch the workflows off, so that the home opens the pull requests:

<!-- not rehearsed: github -->
```sh
gh variable delete NEXUS_SYNC --repo <owner>/<repo>
```

Then switch the daily updates on:

<!-- rehearsed: daily-updates-on -->
```sh
nexus/bin/nexus daily-updates on
```

After: the watcher starts the first run at its next round of checks, some minutes later, or at the first turn's end of the next session.
Then `nexus status` reads `on: this home checks it each day` on both `schedule` lines, and says on each `last check` line what was found.

Not rehearsed: the two blocks that need the hosted repository.
The evidence is [the tests that page names](daily-updates.md#tests), and what only the first real run shows is there as well.

- Watch before relying on it: the first pull request the home opens, that its checks start without an approval, and the first line in `data/nexus-tool-updates.log`.

The way back:

<!-- rehearsed: daily-updates-off -->
```sh
nexus/bin/nexus daily-updates off
```

An open pull request stays open, and the tools stay at the versions they have.

## Rollback

Each step's own way back undoes that step in that home and nothing else.

| To undo | Do |
| --- | --- |
| One switch in one home | The `rm` line of [step 6](#step-6-create-a-homes-switches). |
| The quality layer in one home or project | The removal in [step 5](#step-5-set-the-quality-mode), or `default off` for every home at once. |
| The private layer in one home | The two removals of [step 4](#step-4-give-a-home-the-private-layer). |
| The launcher's name on the PATH | The removal in [step 3](#step-3-put-the-launcher-on-the-path). |
| The daily sync checks on GitHub | Delete the repository variable, [step 7](#step-7-turn-the-two-sync-workflows-on). |
| The daily updates | `nexus daily-updates off`, [step 9](#step-9-turn-the-daily-updates-on). |
| The pipeline's review instructions | The kept copy, [step 8](#step-8-optional-review-instructions-for-the-validation-pipeline). |
| One Nexus change that turned out wrong | A revert on the Nexus repository, then an update: [roll back a Nexus change](cutover.md#roll-back-a-nexus-change). |
| Nexus as a whole | [Leave Nexus](cutover.md#leave-nexus), by hand, on the owner's word. Turn off steps 4 to 6 in each home first, so no home is left with switches its code no longer reads. |

Removing a feature's setting returns that home to Firstmate's behavior for that feature; [configuration](configuration.md) says for each setting what removing it does.
