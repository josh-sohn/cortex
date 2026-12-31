# Second-mate migration

**Not yet run on any real installation.**
Every command block on this page has only been run by the rehearsal, [`nexus/tests/cutover-rehearsal.test.sh`](../tests/cutover-rehearsal.test.sh), against disposable homes in a temporary folder: one second-mate home that is a linked copy of the primary's repository, one that is a separate clone, and one in a worker pool slot.
The rehearsal has no live session, so what this page says about a running second mate is read from Firstmate's updater and not from a run, except under [the names herdr shows](#the-names-herdr-shows), which says what was run.

A second mate keeps its name, its home, its charter and its work when the installation moves to Nexus.
This page says what moves its home, what has to be done in each home, what never changes, how to check a home, and what to do with one that is behind, has diverged, is in the middle of a task or lives on another machine.

It covers the time from the cutover on.
A second mate whose home runs Nexus code while the primary still runs the original is not covered, and three things about it are read from Firstmate's code, `bin/fm-ff-lib.sh` and `bin/fm-home-seed.sh`, and not from a run:

- The primary compares that home with its own commit before each launch of the second mate and, while it holds the second mate's launch record, at each session start and in each update; it finds the home diverged, moves nothing, and writes a record under `state/.secondmate-update-reconcile/` in the primary.
- Nothing removes that record when the second mate is retired: only a later comparison that finds the home on the primary's commit clears it.
- Firstmate's seed script clones the primary's code into a home folder that does not exist yet and clones each project into that home the same way, and it registers a project it cloned itself with the validation pipeline when that project is delivered through the pipeline.
  A home folder and a project folder made first are used as they are; such a project must then already hold the pipeline's remote, or the seed stops.

Run the commands of this page in the primary home's folder, with `FM_HOME` set to that folder.
A worker's shell has `FM_HOME` exported, naming the home that launched the worker, and the doctor and the updater take their home from it and not from the folder they are run in.

## What moves a second-mate home

One thing: the update, run in the primary home, as [`updatenexus`](launcher.md#the-update-command-updatenexus) or its legacy name.
It moves the primary's code and then every registered local second-mate home, of every kind, in the same pass.
Nothing is run inside a second mate's home to move its code, and a home has no update source of its own; [cutover](cutover.md#after-the-cutover) owns what each update route does.

The update procedure then restarts every live second mate it left on the new commit, because a running session keeps the instructions it started with.
Before a restart the second mate is asked to write down the open work it holds only in its conversation, and one that is in the middle of a turn finishes that turn first.
Its workers keep running in their own sessions.

Between updates, a linked copy and a pool-slot home follow the primary's commit at the next session start, and a clone only at the next update.

## What is done in each home

The code arrives everywhere at once; the features do not.
Each of these is done once per home, the second mates' homes included, and [activation](activation.md) owns the commands:

| Per home | Step | Why it is per home |
| --- | --- | --- |
| The private pointer and the private skill links | [Step 4](activation.md#step-4-give-a-home-the-private-layer) | The pointer is a file in that home's `config/`, and the links are in that home's `.agents/skills/`. |
| The switches | [Step 6](activation.md#step-6-create-a-homes-switches) | Each home has its own `config/`. Firstmate copies none of Nexus's settings from the primary, and a switch it does copy belongs in the primary's line. |

The quality mode is not a file in the home: it is a line by home id in the private folder, [step 5](activation.md#step-5-set-the-quality-mode), which a home reads through its pointer.

In the private folder's files a second mate's home is named by its id, the one line of its `.fm-secondmate-home` marker, and the main home is `main`.

## What never changes

Neither the cutover, nor an update, nor any activation step writes these:

- the second mate's charter, in its home and in the primary's copy;
- its line in the primary's second-mate registry, with its home path, scope and projects;
- the model pins for second mates, in the primary;
- its backlog, its `data/` and its `state/`;
- its project clones under `projects/`, with their branches and uncommitted files;
- its identity markers, its home's path and the name of the worker pool.

The rehearsal is the evidence, on a disposable installation (simulated test): it records every file under `config/`, `data/`, `state/` and `projects/` of every home, with the markers, before and after, and compares them byte for byte.
Across the cutover only the two files the cutover writes in the primary differ.
Across the activation steps only the files those steps name differ, and with each step undone nothing differs.
What it cannot show is the size and content of a real home, or a live session.

Every name a second mate depends on also keeps its form; [compatibility](compatibility.md) lists them.
What herdr shows for its workspace is the one that changes, and only as the next section says.

## The windows of finished workers

With `config/nexus-close-finished` in the primary's home, herdr holds a window only for a worker that has something to do.
Every home on this machine follows that one file, the second mates' through the record that names their primary, and looks at its own ship tasks every five minutes:

| The lane | What happens |
| --- | --- |
| Its pull request is merged | The ordinary cleanup, never forced; a refusal is reported and the lane stays |
| Its pull request waits for a review or the merge, is held as a draft, or was closed | The agent is stopped and the window closes |
| It has no pull request and the backlog holds its item | The same |
| Anything else | It keeps its window |

- A window stays while its worker is in a turn, waits for a job of its own or until a time it named, or has an unread instruction or an open question.
  It also stays while somebody looks at it, and when a check fails, a conflict or a review thread is open, or something cannot be read.
- The branch, the local copy, the task's record and the pull request stay.
  A window closes only over a clean copy whose commit is the pull request's, or on a remote branch when there is none.
- A closed lane opens again by itself, in a window of its own under its home, on review activity, a failing check, a conflict, or an instruction sent with `bin/fm-send.sh` as to any worker.
  A fresh agent starts there with the lane's instructions and a note that says what brought it back.
- [The sidebar](#the-sidebar) leaves out a closed lane, in the list and in the counts, until it is open again.
- A base branch that moves on brings a conflict to a draft sooner or later, and each conflict starts a worker.

Look first, in any home: `bin/fm-park.sh would-close` changes nothing and says for each lane what would happen and why.
Then update every home, as above, and switch it on in the primary's home with `touch config/nexus-close-finished`, and off with `rm config/nexus-close-finished`.
`bin/fm-park.sh park <task>` closes one lane at once, also one without a pull request that the backlog does not hold, and `bin/fm-park.sh list` shows the closed ones.
[The library's header](../bin/nexus-close-finished-lib.sh) owns the rules.
Workers on another backend than herdr, scouts and second mates are left alone.

## The names herdr shows

On herdr each home's sessions stand in a workspace of their own, a task's own workspace stands under its home's, and Nexus gives them its own names:

| Workspace of | Label in herdr | Upstream's label |
| --- | --- | --- |
| The primary | `nexus` | `firstmate` |
| A second mate | `archon-<id>` | `2ndmate-<id>` |
| A ship task | `└ probe-<task> · p:<token>` | `└ <task> · p:<token>` |
| A scout | `└ observer-<task> · p:<token>` | `└ <task> · p:<token>` |

A workspace made for a home that runs this code gets the Nexus label.
A home's workspace that exists keeps the label it has until the command below renames it: no update, launch or session start does.
A task's workspace keeps the label it was made with, also when a scout is promoted to a ship, and no command renames it.
Launches, recovery and cleanup find a workspace under either name, so a home never gets a second one because the name differs.
The tab in a task's workspace stays `fm-<task>`.

The changeover of a running installation has two parts, in this order:

1. Update every home, as above, and read the doctor's `secondmate` lines: each home must be on the primary's commit.
2. Rename the workspaces, one home at a time, with `ONE_HOME` set to the home's folder: the primary's and each second mate's.
   Any order is safe, and so is stopping half way.

Look first; this changes nothing and prints the workspace it would rename:

<!-- rehearsed: labels-look -->
```sh
nexus/bin/nexus herdr-labels "$ONE_HOME"
```

Then rename it:

<!-- rehearsed: labels-rename -->
```sh
nexus/bin/nexus herdr-labels "$ONE_HOME" --apply
```

It prints `renamed workspace <id>` with both names, after reading the new one back, and a `way back:` line with the command that undoes it.
Run again, it says there is nothing to rename.
It acts in the herdr session a launch from the same shell would use, and refuses a home whose code, or whose primary's code, does not know the names; its [header](../bin/nexus-herdr-labels.sh) lists every refusal.

No session needs a restart: the label is read only when something is launched, recovered or listed, by a script that starts at that moment.
The workspace, its tabs and its panes keep their ids, which is what every task's record holds.
A task's own workspace keeps its label and its place under the home.

- Give the workspaces their old labels back before a home goes back to code without these names, with each `way back:` command: that code finds upstream's label alone.
  A task launched under a new name is then relaunched in its home's workspace instead of its own, and cleanup leaves its own workspace open; `herdr workspace rename <id> <label>` with upstream's label from the table prevents both.
- When it finds no workspace for a home that is running, that one carries another label; `herdr workspace rename <id> <label>` gives it the home's.
- Name no other workspace `nexus` or `archon-<id>`, nor `firstmate` or `2ndmate-<id>`.
  herdr labels a workspace opened without a name after its folder, so one opened in a folder called `nexus` counts too.
  With two candidates the command refuses, and so does a launch that has only the label to go by; both name the two.
- Upstream's messages go on saying `firstmate` and `2ndmate-<id>`, whatever herdr shows.

The rehearsal runs the two blocks against a stand-in for herdr (simulated test).
The whole changeover was also run with real launches on herdr 0.9.5, in an isolated session with disposable homes: a second mate renamed before the primary and one after it, a launch in every state between, a restart of herdr, and the cleanup of tasks started under the old names (live test, 2026-12-30).

## The sidebar

With `config/nexus-sidebar` in the primary's home, herdr's sidebar shows the homes above and their tasks below:

     spaces
       (the Nexus, over twelve lines)
     nexus
       - Probes 1
       - Observers 0
     archon-search
       - Probes 2
       - Observers 1
     probes
     ───────────────────────────────────────
     agents                           probes
       Live tickets in the demo     · nexus
       Search past 10,000 rows      · search
         - Read the paging code
         - Try the fix on a copy
       Why the search is slow       · search
       Footer on messages           · search

- The upper list has the picture, the primary and every second mate, with the number of their open probes and observers, and the window of the probes.
- The lower list has those probes and observers, each with its home: the stuck ones first, then the working ones, then the idle ones.
- Under a task stand the agents it is running itself right now, by the description each was started with; of more than four, three and a number.
  They come from the files Claude Code keeps beside its transcripts, so a task under another harness has none, and neither has one whose Claude Code uses another folder than the primary's.
- A click on the picture opens a window that shows the Nexus large, with every second mate and its tasks around it.
  A click on one of them there opens its window.
- A click on `nexus` or a second mate opens its window, a click on a task its tab in the window of the probes.
- The color of a name is its state, for the primary, the second mates and the tasks alike:

| Color | State | When |
| --- | --- | --- |
| Yellow | Working | Its agent is in a turn, or waits for a job of its own. |
| Blue | Idle | Everything else: finished, waiting for something, or put aside. |
| Red | Stuck | Its agent shows a question or a permission form, an open card says it needs the owner, its status is blocked or failed, or its agent is gone in the middle of its work. |

- A task's name is the text in `state/nexus-names/<task>` of its home, or else the title of its backlog item without the ticket id.
- herdr lists only panes with an agent below.
  A click on a task whose agent is gone therefore opens its second mate, or the primary.
- Any other workspace keeps its own name and stands after the second mates, before the window of the probes.
  A sync renames no workspace, and [the header](../bin/nexus_sidebar.py) says which record decides what.

The window of the Nexus is a workspace named `nexus-base`, so give no other that name.
It holds no agent and belongs to no task, so no cleanup, count or list of tasks takes it for one.
Closed by hand, it is back within 30 seconds.

The window of the probes is a workspace named `probes`, and new tasks of every home open there, each in a tab.
So `nexus` and every second mate have one tab, and herdr shows no row of tabs for them.
Its first tab draws the Nexus too and keeps the window open when no task is left.
A task opens in its home's own window instead when that window is not there, or when another home has a task of the same id in it.

Switch it on in the primary's home, with `HERDR_SETTINGS` set to herdr's settings file, usually `~/.config/herdr/config.toml`:

<!-- rehearsed: sidebar-on -->
```sh
nexus/bin/nexus sidebar settings --apply "$HERDR_SETTINGS"
echo off > config/herdr-presentation-spaces
touch config/nexus-sidebar
nexus/bin/nexus sidebar sync
herdr server reload-config
```

In the settings file, under `[ui]`, set `sidebar_width` and `sidebar_max_width` to 44, so that no line is cut, and `hide_tab_bar_when_single_tab` to `true`.
[`nexus settings recommended`](new-laptop.md) sets these three with the colors, and adds the rows as well.

The first command copies the file before it adds the rows, and refuses a file that has rows for the sidebar already.
From then on a [mod for Claude Code](../../.agents/skills/nexus-sidebar/hooks/register.ts) in the primary's window syncs every 30 seconds, which also fills the sidebar again after a restart of the primary or of herdr.
A session that was running before the mod arrived loads it at `/reload-plugins`.
With another harness as the primary, run `nexus sidebar sync` when the sidebar should change.

The second line has new tasks open in tabs, in the primary and in the second mates, which get that file from it; without it there is no window of the probes.
A task that has a window of its own leaves an empty line at the end of the upper list, and opening it scrolls the picture away.

Then drag the line above herdr's lower list, `agents`, up to `probes`, once.
herdr keeps the place after a restart.

Switch it off in the same home:

<!-- rehearsed: sidebar-off -->
```sh
rm config/nexus-sidebar
nexus/bin/nexus sidebar settings --remove "$HERDR_SETTINGS"
herdr server reload-config
nexus/bin/nexus sidebar clear
```

Tasks that still run stay in the window of the probes, which is then named `old probes` and gets no new ones.
`config/herdr-presentation-spaces` is [Firstmate's setting](../../docs/configuration.md); without the file, new tasks get windows of their own again.

- herdr puts a dim dot between two colors in one line, so the picture has some around the crystal.
- The rows cannot tell whether a sync has run, so with the rows in place and nothing reported yet, the lines of the homes are empty and the lower list has none.
  After a restart of herdr that lasts until the primary is started again.
- The rows and Firstmate's own [project groups](../../docs/herdr-backend.md#project-groups) are two uses of one place: choose one.

## The Observatory

With `config/nexus-board` in the primary's home, the prefix and then `a`, or `alt+a` alone, open the Observatory, a board over the chat, and escape gives the chat back as it was:

| Column | Holds |
| --- | --- |
| Gateway, next | Tasks that are free to start, or wait for another task or a date; the parked ones are counted, and `p` lists them |
| Warping In, working | Every probe and observer at work, and for how long |
| Hierarch, needs you | The [open cards](launcher.md#the-cards-and-the-four-columns), oldest first |
| Khala, awaiting merge | Finished pull requests, and what each waits for |

- The arrows or `h` `j` `k` `l` move, enter opens a card with its background, a number or the arrows choose an option, and enter sends the answer.
  The mouse does the same.
- `n` takes a new task in one line, with the home it goes to; tab shows one home after the other; `?` lists every key.
- When [the messages](launcher.md#the-messages) are read, the tab Messages has what needs the owner, a line for each topic worth knowing, and one line for the rest; enter opens a topic or that line to its messages.
  There, and on the card of a message, `m` shows the whole conversation, `o` opens it where it was written, `w` moves it to another place and `a` acknowledges it, which takes it off the list; `A` does that for everything that needs nothing.
  A card that is no message needs an answer.
- `E` shows the settings: how often each source of messages is read, which the left and right arrows change.
- A column longer than the window scrolls with the chosen card and says how many more there are.

Those keys act at once and type nothing.
For everything else the Observatory only talks to the primary.
An answer, a new task or a "start now" is one line typed into the primary's chat, starting with `Observatory:`, and the primary acts on it as on anything its owner writes; [its header](../bin/nexus_board.py) lists the forms.
The card stays, marked with the answer, until the primary closes it.

- A line goes only into the pane in which the holder of the home's session lock runs, and only into an empty prompt.
  While the prompt holds unsent text, the Observatory says so and keeps the answer; it is there again at the next opening, until it is sent or dropped with escape.
- An answer to a card with a drafted text names that exact text by the start of its SHA-256, so a draft that changed afterwards can be told apart.
- It reads the records again every ten seconds while it is open, and nothing of it runs while it is closed.
- In a window lower than 40 rows the pictures of the header make room for the cards, and a narrow one shows fewer columns at a time.

Switch it on in the primary's home, with `HERDR_SETTINGS` set as for [the sidebar](#the-sidebar):

<!-- rehearsed: board-on -->
```sh
nexus/bin/nexus board settings --apply "$HERDR_SETTINGS"
touch config/nexus-board
herdr server reload-config
```

The first command copies the file before it adds the two keys, and refuses a file that uses one of them already.
On a Mac, `alt` is the option key, and the terminal has to pass it on as alt.
To take a newer version of the keys into the file, run the command with `--remove` and then with `--apply`.

Switch it off in the same home:

<!-- rehearsed: board-off -->
```sh
rm config/nexus-board
nexus/bin/nexus board settings --remove "$HERDR_SETTINGS"
herdr server reload-config
rm -f state/nexus-board.json
```

herdr writes the word `popup` in the frame and leaves the sidebar beside the Observatory; it has no setting for either.

## Check each home

For the whole installation, the check after every activation step reads all homes at once: the doctor's `secondmate <id>` lines, and the `home <id>` lines of the status report.

<!-- rehearsed: fleet -->
```sh
nexus/bin/nexus doctor
```

For one home, with `ONE_HOME` set to its folder:

<!-- rehearsed: home-state -->
```sh
cat "$ONE_HOME/.fm-secondmate-home"
git -C "$ONE_HOME" rev-parse HEAD
git -C "$ONE_HOME" status --porcelain
```

It prints the home's id and its commit, and nothing more when the checkout is clean.
The commit is the primary's, which `git rev-parse main` prints in the primary.
Then read the home's features with the two read-only commands of activation: `nexus-private.sh verify` and the dry run of `nexus-private.sh switches`.

## A home that is behind

The doctor fails that home's line and names both commits.
This happens after a `git pull` typed in the primary, which moves no second-mate home, or when an update skipped the home.
In a [clone of Nexus](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) it also happens when an update skipped the primary, for an uncommitted edit for example: a home that shares its repository then went ahead of it.

Run the update again, in the primary:

<!-- rehearsed: update -->
```sh
bin/fm-update.sh
```

It prints `secondmate <id>: updated` for the home, or `skipped:` with the reason; follow the rest of the update procedure for the restarts it names.

## A home that has diverged

The update prints `secondmate <id>: skipped` and says the home has diverged: its checkout holds a commit the primary does not have.
Nothing is forced, and the home stays where it is until a person decides.

Look at what the home holds that the primary lacks.
The first command brings the primary's commit into the home's repository without moving anything:

<!-- rehearsed: diverged-look -->
```sh
git -C "$ONE_HOME" fetch --no-tags "$PWD" main
git -C "$ONE_HOME" log --oneline FETCH_HEAD..HEAD
git -C "$ONE_HOME" status --porcelain
```

The commits listed exist only in that home.
What becomes of them is the owner's decision; this keeps them and lets the home follow the primary again.
Set `KEEP_BRANCH` to a new branch name:

<!-- rehearsed: diverged-keep -->
```sh
git -C "$ONE_HOME" branch "$KEEP_BRANCH" HEAD
git -C "$ONE_HOME" reset --keep FETCH_HEAD
```

The branch holds the commits, and the second command moves the checkout to the primary's commit; it refuses to overwrite an uncommitted change.
Run the update again: the home is current, and the update clears the record of the divergence.
If the kept commits are a change Nexus should have, deliver them to the Nexus repository the normal way.

## A home in the middle of a task

An update does not wait for a home to be idle and does not need to.

- It changes tracked files only, so a second mate's backlog, records, settings and projects are as it left them.
- Its workers run in their own copies and sessions, which the update does not touch.
- A second mate that is in the middle of a turn is restarted only after that turn, and after it wrote down its open work.
- A home whose tracked files hold an uncommitted edit is skipped and named, and nothing is stashed or discarded.
  The `home-state` block above shows the edit.
  Whether it is work to commit on a branch in that home or a slip to undo is for a person to decide; the next update then moves the home.

Prefer a moment when the second mates are between tasks all the same: each live one is restarted, and a restart costs that session its context.

## A home on another machine

Firstmate's updater does not move a second mate's home on another machine from here.
That machine runs its own copy of the update, which reads the settings of its own code root, so the home follows Nexus only once that code root has been through the [cutover](cutover.md) as well, with the same Nexus address, or is itself a [clone of Nexus](activation.md#a-machine-or-folder-with-no-firstmate-to-convert).

- Run the cutover on that machine, in its own primary folder, unless that folder is a clone of Nexus.
- The private folder is named by a path on the machine, so that machine needs its own copy of it before step 4 of activation.
- The doctor and the status report skip such a home, because only its own machine can read it; run them there.

This is not rehearsed: the rehearsal has no second machine.
It is read from the updater's own description of a remote home.

## A second mate created after the cutover

In an adopted home, create it as a clone of the primary at a path you name, never from the worker pool, which cuts copies from the original's head; [cutover](cutover.md#after-the-cutover) has the reason.
Then give it its lines in the private folder's files and do steps 4 and 6 of activation in its home.

## A second home that is not a second mate

Never run a second home that has no parent against a project the main home also holds, unless every command of that home runs with `TREEHOUSE_ROOT` set to a pool folder of its own, as Firstmate's lab script `bin/fm-live-lab.sh` does.
Such a home is a root home, as the main home is, and a root home keeps the worker pool's default folder, where a project's pool is named from the repository's name and its origin address alone: two clones of one origin share one pool.
Each root home takes the lock that guards the pool's slots in its own `state/` folder, so the two homes do not wait for each other.
Every root home's herdr workspace has [one label](#the-names-herdr-shows), and its tmux session is named `firstmate` unless Firstmate itself runs inside tmux, so the two homes' workers stand under one name as well.
This is read from the code, `bin/fm-wake-lib.sh` and the two files under `bin/backends/`, and not from a run.
