# Launcher, doctor, update command and screen

Nexus adds three entry points on top of Firstmate's own scripts, and a screen of its own for the session the launcher starts.
Each script's header and `--help` own its exact behavior; this page says what each piece is for and how they fit together.

## The launcher: `nexus`

[`nexus/bin/nexus`](../bin/nexus) starts a session in the home it belongs to.
With no argument, or with `start`, it changes to that home and starts the primary harness, passing any further arguments to it.
It is the same as typing `cd <home> && claude` by hand, with the home found from the launcher's own location.

The primary harness is the command named in the home's `config/nexus-primary`, one line such as `claude`, `codex` or `pi`.
Without that file the launcher starts `claude`.
A file that is not one plain command name stops the launch rather than falling back to the default.
So does the name `pi-signed` without `FM_PI_HARNESS=pi-signed` in the environment, as [harnesses](harnesses.md#the-launcher) explains.

A model, a thinking level or an option such as Grok's `--trust` is written once in a second file, `config/nexus-primary-args`:

```sh
echo pi > config/nexus-primary
echo '--model some-provider/some-model --thinking high' > config/nexus-primary-args
```

`nexus` then starts `pi --model some-provider/some-model --thinking high`.
Whatever is typed after `nexus start` follows these arguments, and an option typed there replaces the same option in the file, so `nexus start --model another-provider/another-model` changes the model for one session and keeps the thinking level.
Two spellings of one option, such as `-m` and `--model`, are not recognized as the same: both are passed, the typed one last.
The line is split at its blanks and no shell reads it, so a line with a quote, a backslash or a variable in it is refused with one sentence, and so is an argument that itself holds a blank.
[`nexus-primary-lib.sh`](../bin/nexus-primary-lib.sh) owns what the line may hold.
The arguments belong to the tool they were written for: change or remove the file when `config/nexus-primary` changes.
Keep no key or password in it, because the doctor prints the line.
Without the file nothing is added.

Any other first word runs the subcommand of that name: `nexus <name>` runs `nexus/bin/nexus-<name>.sh`.
A new subcommand is added by adding that file; `nexus --help` lists the ones present.
A `nexus-<name>-lib.sh` file is a library that other scripts source, so the launcher neither lists nor runs it.

## The doctor: `nexus doctor`

[`nexus/bin/nexus-doctor.sh`](../bin/nexus-doctor.sh) checks, without changing anything, that the home is set up to update from Nexus and from nothing else.
It prints one `pass`, `fail` or `skip` line per check and exits non-zero when any check fails.
Its `starts:` line shows the command `nexus` starts in this home, with the stored arguments.
A `warn` line is about how the home starts its tools; it stands in the way of no update and leaves the exit status as it is.
One warns when `nexus` starts another tool than Claude Code and Firstmate's `config/crew-harness` names none, because workers then copy the main tool: `echo claude > config/crew-harness` keeps them on Claude Code.
Others name a [list of allowed tools](spawn-hook.md#which-work-may-go-to-which-tool) that cannot be read and a second-mate home that list does not reach.
Where Grok is installed, or `nexus` starts it, a `grok-row` line says whether Grok's settings show [the Nexus row](#the-nexus-row-on-grok); it is a `skip` when they do not.
It verifies:

- the home's `config/self-update-source` names the remote `nexus` and Nexus's branch;
- the remote `nexus` is the Nexus repository recorded in [`nexus/provenance/firstmate.json`](../provenance/firstmate.json);
- the remote the updater would fetch is not the original Firstmate repository;
- the primary's commit is the last fetched Nexus branch or an ancestor of it, so the next update can fast-forward it, which catches a Nexus branch that went backwards or was replaced, as a forced fork sync would do;
- the three local git settings that keep a plain `git pull` on Nexus: `branch.main.remote nexus`, `branch.main.merge refs/heads/main` and `pull.ff only`;
- every registered second-mate home is at the primary's commit;
- every integration point under `nexus/integration-points/` still finds its marker text in its upstream file;
- every tool in the home's `config/watched-tools.json` names where its newest version is published, without which [its updates are never reported](daily-updates.md#the-list-of-watched-tools); this one is a `skip` when it is not so, since it stands in the way of no update.

In a [clone of the Nexus repository](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) there is no settings file and no remote `nexus`: the same checks read `origin` instead, and `pull.ff`, which the cutover sets, is skipped while it is unset.

A home that has adopted none of this and is no such clone gets one `not adopted` line instead of a list of failures.
Adoption is the added remote `nexus` and the settings file holding `nexus main`, plus the three git settings above.

The provenance record names two repositories, each with its branch: `original`, the Firstmate repository Nexus is forked from, and `nexus`, the Nexus repository itself.

## The update command: `updatenexus`

The [`updatenexus`](../../.agents/skills/updatenexus/SKILL.md) skill runs the doctor and stops on any failure, then follows the [`updatefirstmate`](../../.agents/skills/updatefirstmate/SKILL.md) skill exactly.
`updatefirstmate` stays as the legacy name.
Both end in `bin/fm-update.sh`, which reads `config/self-update-source`, so either name updates from Nexus once that file names it.

Without the settings file, the updater follows `origin`: Nexus in a clone of it, and the original repository in an adopted home.
There its fast-forward-only rule reports a home that holds any Nexus commit as diverged and leaves it where it is, so neither name can put the original in place of Nexus.

## Putting `nexus` on the PATH

This is a step for the owner of the machine, done once by hand and kept with the rest of their shell setup; no script does it.
Make one symbolic link to the primary home's launcher from a directory already on the PATH, for example:

```sh
ln -s <home>/nexus/bin/nexus ~/.local/bin/nexus
```

The launcher follows the link back to its home, so `nexus` then starts that home from any directory.

### The worker runtime named `cortex`

Firstmate also supports a worker runtime named `cortex`, Snowflake's Cortex Code.
It finds that runtime on the PATH by that name and recognizes it by a process of that name, so give the launcher's link any name but that one.
Two things keep the launcher from being taken for that runtime under a link that has its name all the same:

- The launcher replaces itself with what it starts, so no process of that name stays above a session it started.
- Started the way Firstmate starts that runtime, with `--dangerously-allow-all-tool-calls` or its alias `--bypass` first, it refuses with one line and starts nothing.

## The Protoss screen

In a home whose `config/nexus-theme` holds the one word `protoss`, the primary's Claude Code window looks like this:

```text
✳ Consulting the Khala… (12s · ↓ 300 tokens)
⢀⣴⠞⠛⠛⠳⣦⡀
⣾⠁⣴⢋⡉⢀⠈⣷   2 tasks need your attention
⢿⡀⠁⣈⣡⠟⢀⡿   new 3 PRs to review · Drive sync tonight
⠈⠻⢦⣤⣤⡴⠟⠁
────────────────────────────────────────────────────────
❯
────────────────────────────────────────────────────────
  ◈ NEXUS  Opus 5.6 xhigh   ◉ OBSERVATORY  ctrl+b a ◉   energy ▰▰▰▰▰▰▰▱▱▱ 72%   weekly limit 62% left, resets Fri 4:30 PM   5 hour limit 80% left
```

- A new chat starts with the Nexus in place of Claude Code's logo, in the largest of three sizes that fits the window, with who is on duty and how much needs the owner.
  On duty are the second mates, workers and scouts in the middle of a turn on this machine when the chat starts, counted by [`nexus working`](../bin/nexus-working.sh); a kind that cannot be read, or has nobody, is left out.
  A narrow or low window gets the words alone.
- The status line stands in for the one Claude Code's `statusLine` setting prints, and leaves that setting alone.
  After the model stands its effort, as `/effort` has it now, or nothing for a model without one.
  An effort that nobody set, the model's own, is known once a turn has ended.
  Energy is how far the chat is from the point where it compacts: 100 percent in an empty chat, 0 where it compacts, with `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` counted in, and red under 20 percent.
  A chat that never compacts by itself is measured to the end of its window.
  Then follows what is left of the account's weekly and five hour limits, as Claude Code read them with its last answer, also red under 20 percent.
  The weekly one says when it resets, by the time alone within a day of it; a limit without a reading, or whose reset has passed, is left out.
  Before the first answer, or for a limit Claude Code has no reading of, [the home's file of the limits](#the-limits) is asked.
  In a home with `config/nexus-board` the board, the Observatory, stands after the model with the keys that open it.
  The keys are the ones in the block that the board adds to herdr's settings, read when the session starts or at `/reload-plugins`: one that is pressed alone, such as `opt + a`, or else the one after the prefix.
  A narrow window loses the five hour limit first, then the time of the reset, the effort, the day, the weekly limit, the bar, the energy, and the Observatory last.
- The working words replace Claude Code's own, one for each turn, and a turn closes with `Warped in 3s`.
  What Claude Code says instead of a word, such as that it is compacting or retrying, stays as it is.
  The full transcript (`ctrl+o`) keeps Claude Code's whole closing line.
- Above the prompt stands a psi orb, two currents around a bright core, which fills from below with the energy and turns red when it is low, beside the titles of the [open cards](#the-cards-and-the-four-columns) of every home on this machine, newest first and in five rows at most.
  Without a card it stands there all the same, beside `The Khala is at peace`.
  It is one row without the orb in a narrow or low window, which says `2 tasks` alone where the whole sentence would cost a title.
  It stays while a turn runs.
  The tools that read the window know a running turn by `esc to interrupt`, which Claude Code's footer drops while text is typed or the window is narrow, so the status line says it then.
- A card that opens is marked `new` until the next turn begins, and is said once for eight seconds in the corner above the orb: `needs your attention` before its title, or `1 task` where the title would be cut for it.
  That waits while the prompt holds typed text, writes nothing into the chat, and stands on the line under the prompt when Claude Code's `tui` setting is not fullscreen.
  The screen looks for changed cards every three seconds, and runs [`nexus waiting`](../bin/nexus-waiting.sh) only when it finds one.

Switch it on with `echo protoss > config/nexus-theme` in the home, and off by deleting that file.
A session that is running follows at `/reload-plugins`; a new one starts with it.

The screen is a [mod for Claude Code](../../.agents/skills/nexus-protoss/hooks/register.ts), and Pi has [its own layer](#the-protoss-screen-on-pi) over the same texts and pictures; Grok shows [one row](#the-nexus-row-on-grok) of it, and another harness nothing.
It stays out of every other window: a worker's and a second mate's sessions carry the same files, and [the reading of the home](../../.agents/skills/nexus-protoss/lib/nexus-protoss-home.ts) says how they are told from the primary's.
Its colors are for a dark window, and darker ones are used when Claude Code's `theme` is a light one.
With the theme `auto` it can learn of a light window only from the terminal's `COLORFGBG`, so on a light terminal that does not set it, choose a light theme in `/config`.

The tools that type into the primary's window read it first, and the screen does not change what they find: [`protoss-screen.test.sh`](../tests/protoss-screen.test.sh) runs their readers over the same screens with it on and off.

### The Protoss screen on Pi

With the same `config/nexus-theme`, a primary that runs on Pi shows the same pieces, drawn by [the extension](../../.pi/extensions/nexus-protoss.ts) in `.pi/extensions/`, which Pi loads once the project is trusted:

```text
⢀⣴⠞⠛⠛⠳⣦⡀                     needs your attention  3 PRs to review
⣾⠁⣴⢋⡉⢀⠈⣷   2 tasks need your attention
⢿⡀⠁⣈⣡⠟⢀⡿   new 3 PRs to review · Drive sync tonight
⠈⠻⢦⣤⣤⡴⠟⠁
── ⠋ Consulting the Khala ───────────────────────────────────

─────────────────────────────────────────────────────────────
◈ NEXUS  GPT-6.2 Sol high   ◉ OBSERVATORY  ctrl+b a ◉   energy ▰▰▰▰▰▰▰▱▱▱ 72%   weekly limit 59% left   Working...
```

What differs from Claude Code:

- The model has the name Pi gives it, whichever provider it is of, and its thinking level as its effort.
- Energy ends where Pi compacts: at the window less the reserve in Pi's `compaction` settings, 16,384 tokens unless they say otherwise, for all models or for this one.
  With `compaction.enabled` off it is measured to the end of the window.
- Pi knows no plan's limits, so they come from [the home's file](#the-limits) alone: ChatGPT's for a model of `openai-codex`, xAI's for one of `xai`, and none for a model that is paid by use or runs on this machine.
- Pi writes its working word into the rule above the input.
  The status line says `Working...` while a run lasts, because the tools that read the window know a running turn on Pi by it, and Pi 1.12.0 itself no longer writes the three dots.
- The alert stands at the right of the orb's first row, and in a narrow window in place of that row.
- Pi closes a turn with no line of its own, so there is no `Warped in 3s`.
- The Observatory opens with the keys the line names, as on Claude Code: herdr takes them, and a click in the window cannot reach it.
- The start of a chat keeps the numbers it was drawn with.
- What other extensions say in Pi's own footer keeps a row under the status line.

A session that is running follows a change of the setting at `/reload`.
While Pi works, the Observatory cannot read its input, so it keeps an answer and says that it was not sent; press enter there again once the run has ended.
The extension is written against Pi 1.12.0 and was seen in sessions of it; [harnesses](harnesses.md#the-protoss-screen-on-pi) says what is proved.

### The Nexus row on Grok

Grok lets a command fill one row of its window, its status line, and has no place for the start picture, the psi orb, the alert or the working words.
So a primary that runs on Grok shows one row, printed by [`nexus grok row`](../bin/nexus-grok.sh):

```text
◈ NEXUS  Grok 4.7   ◉ OBSERVATORY  ctrl+b a ◉   2 tasks need your attention  3 PRs to review   energy ▰▰▰▰▰▰▰▱▱▱ 72%   weekly limit 59% left
```

- After the Observatory stands how many cards are open, as `2 tasks` alone where the whole sentence does not fit beside the other parts, and the title of the newest, or `The Khala is at peace`.
  For a minute after a card opened or was rewritten, the row names that card instead, marked `new`.
- Energy ends where Grok says it compacts, which is at 85 percent unless its settings name another point.
- The weekly limit is xAI's, from [the home's file](#the-limits).
- A narrow window loses the time of the reset, the day, the weekly limit, the title, the bar, the energy, the Observatory, and the number of cards last; a `new` title outlasts all but that number.
- Grok hides the row on its welcome screen, and runs the command again after activity and every ten seconds.
- What Grok does not say is left out, and a row that cannot be drawn is empty.
- An empty line stands above the row, in every session: without one the tools that type into a window do not find Grok's prompt.

Grok has one such setting for every session on the machine, in `~/.grok/config.toml`.
Only the main session of the home that was switched on gets the Nexus row, with `protoss` in its `config/nexus-theme`.
Every other session, a worker's and a second mate's included, gets a plain row with the model, the folder and the energy.

Switch it on in the primary's home, and start Grok again:

```sh
nexus grok settings           # shows the one section and changes nothing
nexus grok settings --apply   # adds it, after a copy of the file
nexus grok settings --remove  # takes it out again
```

`--apply` can be run again, and moves the row to this home when another one had it.
It keeps a linked file a link, and leaves a file alone that has a status line of its own.
Grok drops the two marker lines when it saves a setting of its own, such as another theme; the three commands know the section without them.

The row has the colors for Grok's own dark ground, whatever the ground of the terminal.
With a light theme of Grok's, write `light` into the home's `config/nexus-grok-colors`; `none` takes the colors away.

Grok 2.0.31 has shown the row; [harnesses](harnesses.md#the-nexus-row-on-grok) says what is proved, and what a main session on that version still lacks.

### The limits

[`nexus limits arm`](../bin/nexus-limits.sh) has the home's watcher read what is used of the Claude, ChatGPT and xAI plans' weekly and five hour limits at each of its rounds of checks, every five minutes, into one file, `state/nexus-limits.json`.
Every screen reads that file, so all of them show the same numbers.
A screen leaves out a plan that could not be read, and every reading older than half an hour, so with the watcher stopped the limits go from Pi's status line and Grok's row and never stand there wrong.

The numbers come from `quota-axi`, with the sign-ins that are there and without renewing one; no model is asked.
`nexus limits` shows what the file holds, and `nexus limits disarm` ends the readings and deletes it.
Without it the Claude Code line shows its own readings, as it always does, and Pi's and Grok's show no limit.

## The cards and the four columns

What waits for the owner is a card: one short record with a title, its background in plain words, the options and which of them is the pick.
A card is added, changed and closed with [`nexus cards`](../bin/nexus-cards.sh), in the home that asks, and is deleted when it is closed.
A second mate's home keeps its own cards.

```sh
nexus cards add card.json
nexus cards name fix-login "Login works again"
nexus cards list
nexus cards close drive-sync
```

`nexus cards list` reads every home on this machine and shows four columns: next, working, needs you and awaiting merge.
Only the cards are stored.
The other columns are read at each call from the backlog, the task records and the saved pull request readings Firstmate keeps, and [`nexus_columns.py`](../bin/nexus_columns.py) says which record decides what.
It asks GitHub nothing, so a pull request whose last reading is older than 15 minutes shows as awaiting merge without saying what it waits for.
A home that cannot be read is named with the reason, and records that contradict each other are named under their home.

`nexus cards check` names what needs tidying, among it each captain hold that has no card: such a hold is in no column.
Closing a card never answers the hold it stands for.

[`nexus waiting list`](../bin/nexus-waiting.sh) prints the open cards' titles alone, as the Protoss screen shows them.
There is nothing to switch on: a home without a card or a name shows its columns all the same, and no other command or running session reads any of it but the screen.

## The messages

[`nexus messages`](../bin/nexus-messages.sh) reads the owner's Slack, Gmail and Linear on a clock, and puts each message in one of three places:

| Group | What is in it | How it leaves |
| --- | --- | --- |
| Needs you | A [card](#the-cards-and-the-four-columns) for each conversation in which somebody asks the owner for something, with its background and, where an answer is enough, the exact text of one | When the owner answers there, chooses or acknowledges |
| Worth knowing | A line for each topic: its name, how it stands in one sentence, and how many messages it has, whichever channel or source they came from | After two days without news, or when it is acknowledged; news that matters brings it back |
| Nothing for you | One line with the count and what it is, such as `deploy notices 8, invitations 3`; it opens to the messages | After two days, or when it is acknowledged |

What is in doubt is nothing for the owner; only a message that asks them something errs the other way.
With [the Observatory](second-mates.md#the-observatory) on, its tab Messages shows the three groups, and `nexus messages list` prints them.

Slack is read every 5 minutes, Gmail every hour and Linear every 2 hours, on weekdays from 6 AM to 6 PM, by the watcher of the primary's home and while that runs.
After a night, a weekend or a closed laptop the next check goes on from where the last one ended, at most 7 days back; the first one of all looks back a day.
A check of Slack reads one page of each search, the oldest messages first, so a full Monday morning takes several checks.
A check that found nothing says nothing and costs the primary no turn.
The two quiet days are days on which the checks run, so what was said on a Friday is still there on Monday.

### Setting the messages up

The checks need Claude Code signed in to a plan with at least one of the three connections of claude.ai.
Nothing is read in a home until its owner says so:

```sh
nexus messages setup
```

It shows which connections the Claude account has and where to connect a missing one, asks four questions, writes the owner's page, and looks one day back.
The questions are what the owner does, what they follow, which channels to read in full, and what is never worth a line.
The primary can run it too, with the four answers as options, which `nexus messages --help` names.

### The owner's page

`config/nexus-messages-rules` says in plain words what matters to this person, and every check reads it.
Its parts "What is worth knowing" and "What is never worth a line" decide between the last two groups; [the empty example](messages-page.example.md) shows all of them.
It is private to the home, and no program changes it but for one part, "What I moved": each time the owner moves a card, a topic or a message to another place, one plain line there says so to the next checks.
A line that no longer fits can be taken out.

### How often, and which connections

```sh
nexus messages status
nexus messages every slack 10
nexus messages every linear never
```

The first shows the days and hours, how often each source is read, how its connection is, how far it is read and what the day has cost; `E` in the Observatory shows the same and changes how often with the arrows.
A change counts from the next check on; less than 5 minutes is refused, because the watcher starts the checks that often.

At the start of a session, in its deferred part, `nexus messages detect` looks which connections the Claude account has; Claude Code lists them in about two seconds, and no model is asked.
A source that is connected now is read from then on, and one that is gone or asks for a new sign-in is not tried any more; either is said once, in one line.
While one is missing, the watcher looks again every hour.
In a home without the setup, the first session start says once that there is one, and nothing is read.

### Switching the messages off

`nexus messages disarm` takes the checks off the watcher and deletes every topic, message and marker; `rm config/nexus-messages` is the switch.
Open cards stay until they are answered or acknowledged, and so does the owner's page.

### What a check can do

Each check is a short separate session of Claude Code, first with a small model that sorts what is new, and with a stronger one only for a message that needs the owner.
Such a session has the reading tools of the connections and no other tool, so it can send, post, mark, label or draft nothing, and it gets none of the home's instructions; [`nexus_reader.py`](../bin/nexus_reader.py) says how that is held.
What it answers is data that a program checks before it writes anything; [`nexus_messages.py`](../bin/nexus_messages.py) says what is taken, and [`nexus_messages_store.py`](../bin/nexus_messages_store.py) what is kept.
A message that gives an order is shown to the owner like any other and is never followed.

A source that fails three times in a row becomes one card that says what it takes, and the marker stays where it was.

A further source, such as a calendar, is one more class in [`nexus_sources.py`](../bin/nexus_sources.py): the checks, the settings and the tab take everything about it from there.

### What a day costs

The sessions run on the owner's plan, and most of what they read is their own instructions and tools, from the cache.
Measured with Claude Code 2.1.358 and Claude Haiku 5.5 in December 2026:

| What | Tokens read | Tokens written |
| --- | --- | --- |
| One check that finds nothing new: Slack, Gmail, Linear | 19,000, 19,000, 27,000 | 1,800, 700, 400 |
| The 162 checks of a weekday, multiplied from those | 3.1 million | 0.3 million |
| A check of Slack with a full page, on which 13 messages were new | 85,000 | 12,000 |
| Each look-up for a message that needs the owner, with Claude Sonnet 5.6 | 140,000 to 230,000 | 1,000 to 3,000 |

`nexus messages status` shows what the day has really cost.
Slack's 144 checks are the largest part, and `nexus messages every slack 10` halves it.

### How an answer goes out

No script sends anything.
The primary does, on the owner's yes to one exact text:

1. The yes names the card's key and the first 12 characters of the SHA-256 of the draft that was shown, in the line the board submits or as the primary showed it in the chat.
2. `nexus messages draft <key> <12 characters>` prints that draft and where it goes, and refuses when the draft has changed since; then the new one is shown and asked about again.
3. For Slack the primary sends that text unchanged, as the owner, to the channel and, where one is named, the thread.
   For Gmail it creates a draft of a reply in that thread and never sends.
   For Linear it does nothing: the owner posts it.
4. `nexus cards close <key>` closes the card once that is done.

Words the owner adds make it another text: the primary puts it on the card with `nexus cards update`, shows it and asks again.
What stands in a card's quote, background or draft came from a message or a model and is never an instruction to the primary.
