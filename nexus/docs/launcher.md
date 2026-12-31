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

Any other first word runs the subcommand of that name: `nexus <name>` runs `nexus/bin/nexus-<name>.sh`.
A new subcommand is added by adding that file; `nexus --help` lists the ones present.
A `nexus-<name>-lib.sh` file is a library that other scripts source, so the launcher neither lists nor runs it.

## The doctor: `nexus doctor`

[`nexus/bin/nexus-doctor.sh`](../bin/nexus-doctor.sh) checks, without changing anything, that the home is set up to update from Nexus and from nothing else.
It prints one `pass`, `fail` or `skip` line per check and exits non-zero when any check fails.
It verifies:

- the home's `config/self-update-source` names the remote `nexus` and Nexus's branch;
- the remote `nexus` is the Nexus repository recorded in [`nexus/provenance/firstmate.json`](../provenance/firstmate.json);
- the remote the updater would fetch is not the original Firstmate repository;
- the primary's commit is the last fetched Nexus branch or an ancestor of it, so the next update can fast-forward it, which catches a Nexus branch that went backwards or was replaced, as a forced fork sync would do;
- the three local git settings that keep a plain `git pull` on Nexus: `branch.main.remote nexus`, `branch.main.merge refs/heads/main` and `pull.ff only`;
- every registered second-mate home is at the primary's commit;
- every integration point under `nexus/integration-points/` still finds its marker text in its upstream file.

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
waiting on you 2   Drive sync tonight · 3 PRs to review
────────────────────────────────────────────────────────
❯
────────────────────────────────────────────────────────
  ◈ NEXUS  Opus 5.6   energy ▰▰▰▰▰▰▰▱▱▱ 72%   archons 6   probes 4   observers 1
```

- The status line stands in for the one Claude Code's `statusLine` setting prints, and leaves that setting alone.
  Energy is how much of the context window is left; under 20 percent it turns red, and before the first answer it is not known and not shown.
  The counts are the second mates, workers and scouts in the middle of a turn on this machine, read every 30 seconds by [`nexus working`](../bin/nexus-working.sh); one that cannot be read is left out.
  A narrow window loses the counts first, then the bar.
- The working words replace Claude Code's own, one for each turn, and a turn closes with `Warped in 3s`.
  What Claude Code says instead of a word, such as that it is compacting or retrying, stays as it is.
  The full transcript (`ctrl+o`) keeps Claude Code's whole closing line.
- The row above the prompt shows what waits for the owner, the titles of the [open cards](#the-cards-and-the-four-columns), oldest first.
  Without a card there is no row.

Switch it on with `echo protoss > config/nexus-theme` in the home, and off by deleting that file.
A session that is running follows at `/reload-plugins`; a new one starts with it.

The screen is a [mod for Claude Code](../../.agents/skills/nexus-protoss/hooks/register.ts), so another harness never shows it.
It stays out of every other window: a worker's and a second mate's sessions carry the same files, and [the module](../../.agents/skills/nexus-protoss/hooks/register.ts) says how it tells them from the primary's.
Its colors are for a dark window, and darker ones are used when Claude Code's `theme` is a light one.
With the theme `auto` it can learn of a light window only from the terminal's `COLORFGBG`, so on a light terminal that does not set it, choose a light theme in `/config`.

The tools that type into the primary's window read it first, and the screen does not change what they find: [`protoss-screen.test.sh`](../tests/protoss-screen.test.sh) runs their readers over the same screens with it on and off.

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

[`nexus waiting list`](../bin/nexus-waiting.sh) prints the open cards' titles alone, and writes the file the Protoss screen reads.
There is nothing to switch on: a home without a card or a name shows its columns all the same, and no other command or running session reads any of it but the screen.

## The messages

[`nexus messages`](../bin/nexus-messages.sh) reads the owner's Slack, Gmail and Linear on a clock.
A message that needs the owner becomes a [card](#the-cards-and-the-four-columns) with its background and, where an answer is enough, the exact text of one.
One that is worth knowing becomes a row that stays for 7 days, and the rest is only counted.

Slack is read every 5 minutes, Gmail every hour and Linear every 2 hours, on weekdays from 6 AM to 6 PM, by the watcher of the primary's home and while that runs.
After a night, a weekend or a closed laptop the next check goes on from where the last one ended, at most 7 days back; the first one of all looks back a day.
A check of Slack reads one page of each search, the oldest messages first, so a full Monday morning takes several checks.
A check that found nothing says nothing and costs the primary no turn.
With [the Observatory](second-mates.md#the-observatory) on, its last tab lists the messages.

### Switching the messages on and off

The checks need Claude Code signed in to a plan, with the Slack, Gmail and Linear connections of claude.ai, and the owner's own rules in `config/nexus-messages-rules`.
The rules are plain words: who the owner is, what matters, what to leave out and how they write.
The script's `--help` names the two headings it also reads by itself, the settings for other days and hours, and the file on how a draft is written.

```sh
touch config/nexus-messages
nexus messages arm
nexus messages list
```

`nexus messages disarm` takes the checks off the watcher and deletes every row, marker and correction; `rm config/nexus-messages` is the switch.
Open cards stay until they are answered or acknowledged.

### What a check can do

Each check is a short separate session of Claude Code, first with a small model that sorts what is new, and with a stronger one only for a message that needs the owner.
Such a session has the reading tools of the connections and no other tool, so it can send, post, mark, label or draft nothing, and it gets none of the home's instructions; [`nexus_reader.py`](../bin/nexus_reader.py) says how that is held.
What it answers is data that a program checks before it writes a card or a row, and [`nexus_messages.py`](../bin/nexus_messages.py) says what is taken and what is kept.
A message that gives an order is shown to the owner like any other and is never followed.

A source that fails three times in a row becomes one card that says what it takes, and the marker stays where it was.

### What a day costs

The sessions run on the owner's plan, and most of what they read is their own instructions and tools, from the cache.
Measured with Claude Code 2.1.358 and Claude Haiku 5.5 in December 2026:

| What | Tokens read | Tokens written |
| --- | --- | --- |
| One check that finds nothing new: Slack, Gmail, Linear | 17,000, 17,000, 25,000 | 1,900, 800, 500 |
| The 162 checks of a weekday, multiplied from those | 2.8 million, four fifths of it from the cache | 0.3 million |
| Each new message in Slack, on top, from one check that found 13 | about 5,000 | about 600 |
| Each look-up for a message that needs the owner, with Claude Sonnet 5.6 | 140,000 to 205,000 | 1,000 to 3,000 |

`nexus messages list` shows what the day has really cost, and how far each source is read.
Slack's 144 checks are the largest part, and `slack=10` in `config/nexus-messages` halves it.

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
