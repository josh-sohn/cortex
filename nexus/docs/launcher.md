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
⣾⠁⣴⢋⡉⢀⠈⣷   needs you 2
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
  In a home with `config/nexus-board` the board, the Observatory, stands after the model with the keys that open it.
  The keys are the ones in the block that the board adds to herdr's settings, read when the session starts or at `/reload-plugins`: one that is pressed alone, such as `opt + a`, or else the one after the prefix.
  A narrow window loses the five hour limit first, then the time of the reset, the effort, the day, the weekly limit, the bar, the energy, and the Observatory last.
- The working words replace Claude Code's own, one for each turn, and a turn closes with `Warped in 3s`.
  What Claude Code says instead of a word, such as that it is compacting or retrying, stays as it is.
  The full transcript (`ctrl+o`) keeps Claude Code's whole closing line.
- Above the prompt stands a psi orb, two currents around a bright core, which fills from below with the energy and turns red when it is low, beside the titles of the [open cards](#the-cards-and-the-four-columns) of every home on this machine, newest first and in five rows at most.
  Without a card it stands there all the same, beside `The Khala is at peace`.
  It is one row without the orb in a narrow or low window.
  It stays while a turn runs.
  The tools that read the window know a running turn by `esc to interrupt`, which Claude Code's footer drops while text is typed or the window is narrow, so the status line says it then.
- A card that opens is marked `new` until the next turn begins, and is said once for eight seconds in the corner above the orb.
  That waits while the prompt holds typed text, writes nothing into the chat, and stands on the line under the prompt when Claude Code's `tui` setting is not fullscreen.
  The screen looks for changed cards every three seconds, and runs [`nexus waiting`](../bin/nexus-waiting.sh) only when it finds one.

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

[`nexus waiting list`](../bin/nexus-waiting.sh) prints the open cards' titles alone, as the Protoss screen shows them.
There is nothing to switch on: a home without a card or a name shows its columns all the same, and no other command or running session reads any of it but the screen.
