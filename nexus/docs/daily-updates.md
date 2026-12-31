# Daily updates

In a home with the switch `config/nexus-daily-updates`, Nexus learns once a day what is new in everything it is built on, and says each new thing once.
[`nexus/bin/nexus-daily-updates.sh`](../bin/nexus-daily-updates.sh) does the daily check and [`nexus/bin/nexus-axi-update.sh`](../bin/nexus-axi-update.sh) updates the axi tools; their headers own usage, bounds, records and exit statuses.
This page owns what is followed, what the primary does with each notification, and how each tool is updated.

## What is followed

| What | How it is learned | What happens by itself | What is left to do |
| --- | --- | --- | --- |
| The original Firstmate | The daily check runs `nexus sync firstmate --fresh`, then reads the pull request's checks | One pull request on the Nexus repository, with the original's own commits | The primary merges it, or starts a worker |
| pstack | The daily check runs `nexus sync pstack --fresh` | One proposal pull request that lists what changed | A worker reviews it |
| `gh-axi`, `tasks-axi`, `quota-axi`, `lavish-axi`, `chrome-devtools-axi` | The daily check runs `nexus axi-update` | Each is brought to its newest version that is at least two days old, and put back when it does not start | Nothing, unless a notification says so |
| Claude Code plugins installed from a marketplace | The daily check compares Claude Code's two lists, what is installed and what the marketplace offers | Nothing | See [below](#how-each-tool-is-updated) |
| herdr, treehouse, no-mistakes, Claude Code, and this home against the Nexus repository | Firstmate's own check of the [watched tools](../../docs/configuration.md#watched-tool-updates-configwatched-toolsjson), every quarter of an hour | Nothing | See [below](#how-each-tool-is-updated) |

No model runs for any of it.
The daily check is a registered check of the watcher: it starts its work in the background and returns, so nothing waits for it, a session start included.
A registered check also makes the first turn of every session arm the watcher, so what came due while no session ran is checked then.

## On and off

`nexus daily-updates on`, in the primary home, creates the switch and registers the watcher's check; `nexus daily-updates off` removes both and the records.
[Activation, step 9](activation.md#step-9-turn-the-daily-updates-on) has the commands with their checks.
Without the switch nothing of this page happens.
A switch created with `touch` alone has no registered check, and `nexus status` says so.

The home opens the pull request under a person's own sign-in, because on the Nexus repository no workflow may; the two sync workflows on GitHub only report, and may be on or off beside this ([workflows](workflows.md#who-opens-the-pull-request)).

`nexus status` shows the same record the notifications come from: the `last check`, `failed checks` and `schedule` lines of both upstreams, and the lines `axi tools`, `plugins` and `watched tools`.

## What a notification asks for

Each reads `Nexus daily updates: <part>: <text>`.
The same news is not repeated while it stays the same, and a part that could not be reached is news only after a day.

| The text says | Do |
| --- | --- |
| `the original's update is ready` | Read what it changes under `.github/workflows/`, then run the merge command it gives and `updatenexus` for every home. The command merges exactly the commit whose checks passed, and holds `--admin` because the owner cannot approve their own pull request; under another sign-in the merge waits for the owner's approval instead ([who may merge](maintenance.md#who-may-merge)). When GitHub refuses because the original moved on, run `nexus daily-updates run firstmate`: it waits for the new commit's checks and says when they are green. |
| `cannot be merged as it is` | Start a worker on [the conflict route](upstream-review.md#a-conflict). It names the files and the integration points in the way. |
| `checks failed` | Open the runs it names. Start a worker when the failure is real; run a failed job again when it is not. |
| `wait for approval` | GitHub asks for approval of the original's newest commit. Read the changes under `.github/workflows/`, then approve the runs. |
| `have not started` | Close the pull request and reopen it, which starts them. |
| `several sync pull requests are open` | Close all but one. |
| `pstack changed` | Start a worker on [a pstack proposal](upstream-review.md#a-pstack-proposal). |
| `the sync failed` | The text holds GitHub's or git's own reason; [workflows](workflows.md#when-a-run-fails) lists the known ones. |
| A tool `did not start`, with the version before `back` | Nothing now: that version is not tried again, and the next one is. Report it to the tool's author when it lasts. |
| A tool `does not start` | Run the command it gives. |
| A tool `left alone`, or `not on the PATH` | Another copy is first on the PATH, or none is there: install it with the command it gives, or take the other copy off the PATH. |
| `newer Claude Code plugins are listed` | The next section. |
| `not checked since` | Whatever the reason names: the network, the sign-in of `gh`, or the registry. |

## How each tool is updated

| Tool | How | Why not by itself |
| --- | --- | --- |
| The five axi tools | By the daily updates, or at once with `nexus axi-update`. By hand: `npm install --global <tool>@<version>`. A session that is running keeps what it has loaded: `lavish-axi`'s page server is the old version until it is started again. | - |
| herdr | Where Homebrew installed it, `brew upgrade herdr`, by whoever owns the machine's list of packages. A running herdr server stays on the old version until it restarts, which ends its terminal sessions. | It holds every running session. |
| treehouse | `treehouse update`, or the package manager that installed it. | It manages the working copies of running workers. |
| no-mistakes | `no-mistakes update`, by the owner, when no pipeline run is under way in any home. It restarts the one daemon every home shares. | Restarting the daemon ends every run that is under way, and an agent's own safety check refuses the command. |
| Claude Code | An installation by its own installer updates itself in the background. `claude update` does it at once, and for a package manager's copy goes through that package manager. A new session starts on the new version. | A package belongs to the owner's list of packages. |
| Claude Code plugins | Built-in ones come with Claude Code, and the ones in this repository with `updatenexus`. One installed from a marketplace: `claude plugin update <name>@<marketplace>`, then a new session. | A plugin runs code in every session, so a person decides. |
| The homes | `updatenexus` in the primary, which runs the [doctor](launcher.md#the-doctor-nexus-doctor) first. | - |

While the daily updates are on, Firstmate's check says nothing of a newer version of the five axi tools, since they are updated anyway; it still says when an older copy hides the new one on the PATH.

## The axi tools

A version is installed only when it is a plain release, not above the package's `latest` tag, and published at least two days ago, and the packages it brings along are held to the same two days.
Two days is the time in which a bad or a hostile release is usually noticed and withdrawn.
The age is counted from the date GitHub answers with, so a wrong clock on this machine cannot make a version old enough.
npm installs from the public registry under the exact version and runs no package script.
Afterwards the tool must name that version and print its help.
Each change leaves one line in the home's `data/nexus-tool-updates.log`:

```text
2027-01-10T12:00:03Z gh-axi 0.1.57 -> 0.1.58
2027-01-11T12:00:04Z gh-axi 0.1.58 -> 0.1.59 did not start (--version ended with status 7); 0.1.58 is back
```

## The list of watched tools

A new home starts from [the example](watched-tools.example.json), which names for each tool where its newest version is published.
Without that, Firstmate's check compares nothing for the tool and says nothing.
The doctor's `tools` line names every such tool, and says so when there is no list at all.

## Tests

`bash nexus/tests/daily-updates.test.sh` and `bash nexus/tests/axi-update.test.sh` run offline, with stand-ins for `gh`, `npm`, the clock and the tools.
Each case of the first says whether it is automated or simulated; those of the second are simulated for npm and GitHub.
What was seen for real on 2026-12-31: `nexus axi-update` with npm 11.21.3 and the public registry in a throwaway npm folder, where four older tools were updated; and the daily check under Firstmate's real watcher in a disposable home, with GitHub's real answers and every write refused by a guard (live test).
Still untested is that GitHub accepts the pull request the home opens, and that its checks run without an approval, also after the original moves on; the first run in a real home shows it.
