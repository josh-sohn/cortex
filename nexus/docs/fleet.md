# Fleet: `nexus fleet status`

[`nexus/bin/nexus-fleet.sh`](../bin/nexus-fleet.sh), reached as `nexus fleet status`, reads every machine in a private list and prints one digest per machine: whether it was reached, what waits on its owner, its pull requests, its workers, and whether its primary session can take input now.
It only reads.
The script's header and `--help` own its usage, [`nexus/bin/nexus-fleet-gate.sh`](../bin/nexus-fleet-gate.sh) owns the far side and its reply, and [`nexus/bin/nexus-fleet-lib.sh`](../bin/nexus-fleet-lib.sh) owns the list's format.
This page owns what each line means, the setup on each machine, and how much of all this has been tested.

Every claim below carries one of four labels.
**Automated test** means a case of [`nexus/tests/fleet.test.sh`](../tests/fleet.test.sh) runs the real scripts, and upstream's real views, on the machine that runs the test.
**Simulated test** means the case rests on a stand-in for `ssh` or on prepared output.
**Static inspection** means the code was read, not run.
**Untested assumption** means neither.
No real second machine was used for any of it: every remote call in the tests goes to a stand-in, and no host, key or SSH setting was touched.
[What a real trial has to show](#what-a-real-two-machine-trial-has-to-show) lists what that leaves open.

## What it is, and what it is not

It is one command, run by hand on one machine, that asks other machines of the same owner the same fixed question and prints what they answer.
Each machine keeps its own home, its own primary session, its own backlog and its own workers.

- It is not a hierarchy. No machine supervises another, launches work on another or owns another's backlog: there are not three levels here, and nothing in these scripts builds one. (Static inspection.)
- Nothing is sent down. The only words that leave the reading machine are the fixed request `nexus-fleet-status-1 <home>`; no note, instruction, task or wake reaches another machine, and `status` and `--help` are the command's only words. (Automated test for the two words; simulated test for the request and the call.)
- It is not upstream's remote second mate. That feature, described in [`docs/remote-secondmates.md`](../../docs/remote-secondmates.md), runs a second mate on another host under one home's supervision, with its own route, services and recovery. This command uses none of it and changes none of it: it calls three of upstream's read-only views and reads their output. (Static inspection.)
- It runs no model, starts no session and no background job, and leaves nothing running. (Static inspection by the no-start scan in [`nexus/tests/responsibilities.test.sh`](../tests/responsibilities.test.sh), which lets `nexus-fleet.sh` run `ssh` and nothing else of that kind; simulated test that a call that never answers is ended.)

## The machine list

The machines are listed in one file of the [private layer](private-layer.md), `<private folder>/machines`, on the machine that reads.
[`nexus-fleet-lib.sh`](../bin/nexus-fleet-lib.sh) owns its format, and its `--help` prints it.
One machine per line: a name to show, how it is reached, and the absolute path of its home.

```
# name   reach       home
desk-1   local       /srv/nexus
lap-a    ssh:lap-a   /srv/nexus
mini-b   ssh:mini-b  /srv/firstmate
```

`local` is the machine the command runs on.
`ssh:<alias>` names a `Host` of the user's own SSH configuration, which holds the address, the user name, the port and the key; none of those belongs in the list.
Every value is a plain word of letters, digits, `.`, `_`, `-` and, in the home, `/`, because it is passed to `ssh` as an argument.

| The list | What the command does | Exit |
| --- | --- | --- |
| The home has no private layer, the folder has no `machines` file, or the file names no machine | Prints one line, `nexus fleet status: no machine is listed: <reason>; nothing was contacted`. | 0 |
| The pointer or the file cannot be used, or one line is malformed | Prints one line, `nexus fleet status: broken: <file> line <n>: <what is wrong>; nothing was contacted`, and reads no machine, not even the well-formed ones. | 3 |

(Automated test, with a stand-in `ssh` that logs any call.)

`nexus status` counts the same list in its `machines` line and names this command; it contacts nothing. (Simulated test.)

## How a machine is asked

The reading machine always asks; nothing is pushed to it and nothing listens on it.
Machines are read one after another, each to its end.

A machine listed as `local` is asked by running the gate for its home directly, without `ssh`. (Automated test.)

Any other machine is asked with exactly one `ssh` call, whose options are given on the command line, where they take precedence over the user's SSH configuration:

| Option | Effect |
| --- | --- |
| `-T`, `RequestTTY=no` | No terminal. |
| `BatchMode=yes` | Never a password or passphrase prompt: a key that needs one fails instead. |
| `StrictHostKeyChecking=yes`, `UpdateHostKeys=no` | An unknown or changed host key ends the call. The command never accepts a key and never writes the known hosts file. |
| `ForwardAgent=no`, `ForwardX11=no`, `ClearAllForwardings=yes`, `SendEnv=-*` | No agent, display, port or environment variable is sent. |
| `PermitLocalCommand=no`, `ControlMaster=no`, `ControlPath=none` | No command from the configuration runs locally, and no shared connection is left behind. |
| `ConnectTimeout`, `ServerAliveInterval=5`, `ServerAliveCountMax=3` | The connection is bounded. |

The words sent are the fixed request word and the home the list gives, and standard input is closed.
No word of any call comes from anything a machine answered.
(Simulated test: the stand-in logs each call's arguments, and the case compares them. That the real `ssh` honors each option as its manual states is an untested assumption.)

Each machine is bounded twice: `NEXUS_FLEET_CONNECT_SECONDS` for the connection, 10 by default, and `NEXUS_FLEET_TOTAL_SECONDS` for the whole read, 90 by default, after which the call is ended and the machine is reported as not reachable.
Both take whole seconds from 1 to 3600.
(Simulated test for the total bound and for the ended call; the connection bound is passed to `ssh` and is its to keep.)

## The gate on the machine that is read

[`nexus-fleet-gate.sh`](../bin/nexus-fleet-gate.sh) is the only thing the reading machine's key can run.
It is one file that needs no other Nexus file, so a machine whose home still runs the original Firstmate can be read by copying that one file to it. (Automated test: a copy of the gate, alone in a folder of its own, serves a home that holds only upstream's files.)

It takes one argument, the one home it may read, written once by the machine's owner on the key's line in `authorized_keys`.
The SSH server puts whatever the caller asked for in `SSH_ORIGINAL_COMMAND`; the gate reads that as data and compares it, as one string, with the single form it serves, `nexus-fleet-status-1 <home>`, where the home must be its own argument character for character.
It never evaluates, expands or splits the request, and never prints it back.
Everything else is refused with one fixed line and exit status 2, before anything in the home is run: another upstream script, `fm-inbox.sh note`, a second command after `;`, `&&`, `|` or a line break, a command substitution, backticks, a `..`, an option-like word, a request over 2048 characters, an empty request, no request, and another home. (Automated test, 34 requests.)

For the one request it serves, the gate runs three of upstream's read-only views in that home, each with a clean environment and bounded at 20 seconds:

| View | What it reads |
| --- | --- |
| `bin/fm-inbox.sh status` | Notes waiting for the primary, the backlog's rows in flight, and each task record's last status line. |
| `bin/fm-inbox.sh ready` | Whether the primary session can take input now: its session lock, its wake consumer and the owner's posture. |
| `bin/fm-fleet-snapshot.sh --contribution-input` | The backlog's rows with upstream's own hold classification, and each task's pull request link. |

All three exist at the original's commit `127ad25a` and at its newer commits `ed7ea46a`, `707711ae`, `9fdf7b98` and `76a8cb17`, the last of which this copy's `bin/` holds, and at all five they read records and send no wake. (Static inspection of the two scripts behind them at the first two commits, and of the changes since, of which one, at the newest, touches them: `bin/fm-fleet-snapshot.sh` reads the approved commit of a local-only task from the task's record in a new way, and still only reads. Automated test at the newest: the whole tree of a home is compared file for file, and by modification time, before and after. The same test file was also run once by hand against the scripts of the oldest commit and passed; that run is not part of the suite.)

Two limits of that statement are deliberate.
The readiness view loads a library that creates the home's `state/` folder when it is missing, so the gate refuses a home without one before any view runs. (Automated test.)
The third view and upstream's bounding library keep scratch files in the system's temporary folder while they run, and remove them. (Static inspection.)

Upstream's fuller fleet view, `bin/fm-fleet-snapshot.sh --json`, is not used: it may refresh a cache in the home, and for a remote second mate it opens its own connection. (Static inspection.)

The gate works from a bare non-interactive shell: it sets its own `PATH`, takes no variable from the caller, and gives each view only `PATH`, `HOME` and `FM_HOME`. (Automated test, on a machine whose `/usr/bin` and `/bin` hold bash, jq and python3.)
A view that fails there, for example for want of a tool the fixed `PATH` does not reach, costs only its own lines: they say `not checked` with the reason, and the others are still read. (Simulated test, with prepared failing views and prepared replies. The gate's own handling of a missing jq is static inspection, because the test cannot hide jq from the gate's fixed `PATH`.)

## What crosses, and who decides

The machine that is read decides how much leaves it.
The request cannot raise the level, and neither can any variable of the caller's. (Automated test.)

### The default level: counts

By default the reply holds numbers, words from fixed lists, times and pull request links, and no free text.

| What crosses | Why it crosses by default | What it reveals |
| --- | --- | --- |
| That machine's clock at the reading | Dates the answer, and shows a clock that differs from the reader's. | The time. |
| For each of the three views, whether it could be read | So a view that failed shows as `not checked`, never as a zero. | Nothing about the work. |
| How many notes wait for the primary | "Is anything waiting to be read there" is the question the digest exists for. | A number. |
| How many backlog rows are in flight and queued | The size of the work under way. | Two numbers. |
| One record per task record: its kind (`ship`, `scout`, `secondmate` or `other`), the first word of its last status line (one of seven known words, `other` or `none`), and that line's time stamp | Which workers exist and how they last reported, without naming any. The records are sorted, so their order says nothing about the tasks they came from. | How many workers that home has, of which kind, how each last reported, and when. |
| Whether the primary can take input now, and the three words behind that verdict: the session lock (`held`, `free`, `stale`, ...), the wake consumer (`healthy`, `down`, ...) and the owner's posture (`present`, `away`, `quiet`, ...) | A note or approval left there is read only if the primary can take input; the three words say why it cannot. | Whether a session is open on that machine and whether its owner marked themselves away. |
| How many holds wait on the owner now and the age in days of the oldest, and how many holds are blocked, dated or aged | What waits on the owner is the first thing the digest must answer. | Four numbers and an age. |
| Each pull request link a task record holds, with that task's last reported word and time | A ready pull request is only useful with its address. A link must be `https`, a host, a path of plain words and a number, at most 300 characters; any other recorded link is counted as withheld and not sent. | The host, the owner, the repository and the number of each pull request. This is the one field at this level that names a project. |

What never crosses at this level: task ids, titles, hold reasons, the text of notes, the text of status lines, branch names, delivery modes, worker tools and models, file paths, and the home's own path.
(Automated test: a sample home is built with a marker word in each of those places, and none reaches the reply. Simulated test: an odd kind, state, time or link in a home crosses only as a word from the lists, a number, or a count of what was withheld.)

At most 200 task records and 100 links are sent; the rest are counted. (Simulated test.)

### The second level: text

When the home holds the regular file `config/nexus-fleet-text`, the gate also sends each of the three views exactly as it prints.
The file is created and removed on the machine that is read, by its owner:

```sh
touch /srv/nexus/config/nexus-fleet-text   # send text too
rm /srv/nexus/config/nexus-fleet-text      # back to counts
```

A symbolic link in its place does not count. (Automated test.)

At this level the reply holds everything those views print: every task's id, the whole of its last status line, every backlog row with its title, hold reason and dates, each task's pull request head and merge authority, the home's path and the session's process id.
The digest shows the status view's lines and each hold that waits on the owner, by id, title and reason; the rest crosses all the same and can be read by whoever holds the key.
A view whose lines would take more than 524288 bytes to send is left out and said to be, so a whole reply stays under the 2097152 bytes a reader takes. (Simulated test.)

### What a holder of the key can learn

| | At the counts level | At the text level |
| --- | --- | --- |
| Can learn | Everything in the table above, as often as they ask, for the one home on the key's line. | Everything the three views print about that home. |
| Cannot learn | Any name, title, reason, note, status text, path or branch; anything about another home or another folder of that machine. | Anything the three views do not print: file contents, project code, credentials, other homes, the private layer. |

(Automated test for the counts column and for the refusal of another home. The text column rests on what upstream's views print: static inspection.)

## The digest

```
nexus fleet status: home /srv/nexus
machines: 3 listed in /srv/private/machines
machine desk-1: reached at 2026-12-01T10:00:03Z, this machine, counts only; its clock read 2026-12-01T10:00:03Z
  desk-1 session: cannot take input now (session lock free, wake consumer unknown, owner present)
  desk-1 waiting: 1 on the owner now, the oldest for 1 day; 1 more held and not asking now: 0 blocked, 1 dated, 0 aged
  desk-1 pull requests: 1 ready, 0 other: https://git.example.com/team/app/pull/7 (its task last reported done at 2026-12-01T08:20:00Z)
  desk-1 workers: 2 task records: 1 ship, 1 scout; last reported: 1 done, 1 needs-decision; the newest report at 2026-12-01T08:20:00Z
  desk-1 queue: 1 note waiting for its primary, 2 rows in flight, 3 queued
machine lap-a: not reachable since 2026-11-30T22:14:09Z (last reached 2026-11-30T18:02:44Z): ssh: connect to host lap-a.example port 22: Operation timed out
machine mini-b: refused since 2026-12-01T10:00:14Z (never reached from this home): the request names another home than the one this key may read
summary: 1 of 3 machines read, 1 not reachable, 1 refused, 0 not understood
```

The first line names the home, then every line is `<label>: <value>`, always in this order, so a script can read a value by its label.

| Line | Meaning |
| --- | --- |
| `machines` | How many machines the list names, and the file. |
| `machine <name>` | `reached at <time>` with how it was reached, the level it sent and its own clock; or one of the three lines below. |
| `<name> session` | Whether that machine's primary session can take input now, with the three words behind the verdict. |
| `<name> waiting` | How many holds wait on the owner now and the oldest's age, then the holds that exist but are not asking now. |
| `<name> pull requests` | The links its task records hold, the ready ones first. A link is `ready` when its task's last status line starts with `done`: that is what the worker last reported, not what the forge says, and the forge is never asked. |
| `<name> workers` | Its task records by kind and by last reported word, and the newest report's time. The last word is history, not current state: a worker that stopped without reporting still shows its last word. |
| `<name> queue` | Notes waiting for its primary, backlog rows in flight, and queued rows. |
| `<name> text`, `<name> hold` | Only from a machine at the text level: its status view, and each hold that waits on the owner. |
| `summary` | How many machines were read, not reachable, refused and not understood. |

A machine's digest is the digest of the one home its line names.
A second mate of that home shows in its `workers` line with its last reported word, but a hold kept in a second mate's own backlog is not counted in `waiting`.
To see such a home, give it a line of its own: `local` on its own machine, and on another machine a key of its own, because a key's line binds one home.
(Static inspection: upstream's views read one home's records.)

A machine that was not read gets one line and no digest:

| Line | When |
| --- | --- |
| `not reachable since <time> (last reached <time>): <why>` | `ssh` could not connect or authenticate, or the read passed its bound. |
| `refused since ...: <the gate's reason>` | The gate answered and refused, for example because the list names another home than the key's line. |
| `not understood since ...: <why>` | Something answered that is not a gate's reply: no gate behind that key, a shell that prints before the gate, a reply in a newer form, a reply cut short, or one that breaks the reply's rules. |

A machine that does not answer is never called stopped or dead: the command cannot tell a sleeping machine from a closed network or a changed address. (Simulated test, each case beside a healthy machine that is still read.)

A view the far machine could not read shows `not checked: <reason>` on the lines that needed it, and the other lines are still printed. (Simulated test.)

Times are UTC.
`since` is the first run that did not read the machine, and it stays until a run reads it again.

### An answer is untrusted

At most 2097152 bytes of an answer are read.
It must be the gate's reply, record for record, every value a number, a word from a fixed list or a link of the plain shape above; anything else makes that machine's whole answer `not understood`, and the other machines are still read.
No part of an answer is run, used as an argument or read as an option.
Text sent at the text level is shown with control characters removed, every byte that is not printable ASCII shown as `?`, and each line cut at 240 characters.
(Simulated test: answers holding escape sequences, option-like lines, command substitutions, three million bytes, extra, repeated and missing records and malformed links, each beside a healthy machine.)

## The record of reached machines

`<home>/state/nexus-fleet-reached`, in the reading home, holds one line per listed machine: its name, when it was last read and since when it has not answered.
It is the only file the command keeps, and it is rewritten at the end of every run; the scratch folder it works in is removed when it ends. (Automated test.)

Deleting it loses only those times: the next run shows each machine as `never reached from this home` until it answers, and counts `since` from that run.
A machine removed from the list drops out of the file at the next run. (Simulated test.)

## Setting up: the machine owner's steps

Every step in this section is done by hand by the owner of each machine.
No Nexus script reads or changes a key, an `authorized_keys` file, an SSH configuration or a sharing setting. (Static inspection.)
None of these steps has been carried out on a real machine: they follow OpenSSH's documented behavior and are an untested assumption until the trial below.

On the machine that will be read, here `lap-a`:

1. Turn on remote login over SSH for the account that owns the home (on macOS, Remote Login in the sharing settings), limited to that account.
2. Make sure the gate is on that machine and executable. A home that runs Nexus already has it at `<home>/nexus/bin/nexus-fleet-gate.sh`. For a home that runs the original Firstmate, copy that one file to the machine.
3. Add one line to that account's `~/.ssh/authorized_keys`, with the public half of the dedicated key from the next list:

   ```
   restrict,command="/srv/nexus/nexus/bin/nexus-fleet-gate.sh /srv/nexus" ssh-ed25519 AAAA... desk-1 reads lap-a
   ```

   `command=` makes the server run the gate, with that one home, whatever the caller asks for.
   `restrict` turns off port, agent and X11 forwarding, terminal allocation and the account's `~/.ssh/rc` for that key.
   Both paths must be absolute and hold only letters, digits, `.`, `_`, `-` and `/`.
4. Choose the level: nothing to do for counts, or create `config/nexus-fleet-text` in the home to send text too.

On the machine that reads, here `desk-1`:

1. Create a key used for nothing else, for example `ssh-keygen -t ed25519 -f ~/.ssh/nexus-fleet-lap-a -C "desk-1 reads lap-a"`. The command never prompts, so a key with a passphrase works only while an agent holds it; a key without one can be used by anyone who can read that file, for exactly what the gate serves.
2. Add a `Host` to `~/.ssh/config` that holds the address, the user, and that key:

   ```
   Host lap-a
     HostName lap-a.example
     User owner
     IdentityFile ~/.ssh/nexus-fleet-lap-a
     IdentitiesOnly yes
   ```

3. Connect once by hand with `ssh lap-a` and check the host key's fingerprint before accepting it: the command itself never accepts a host key. With the line above in place the answer is `nexus-fleet-gate: refused: no request: this gate answers only as the forced command of an SSH key`, which shows the key runs the gate and nothing else.
4. Add the machine to `<private folder>/machines`: `lap-a ssh:lap-a /srv/nexus`.
5. Run `nexus fleet status`.

## Sleep

A sleeping machine does not answer, and this command does not wake one.
It shows as `not reachable since <time>`, with the time it was last read, and the next run that reaches it clears that.
Whether a machine answers while it sleeps, and how long it takes to wake for a connection, depends on that machine's own energy settings, which are its owner's. (Untested assumption.)
The reading machine needs to be awake only while the command runs: nothing is scheduled and nothing watches. (Static inspection.)

## What the key can and cannot do

With the `authorized_keys` line above, a holder of the private key:

- can ask for the one home on that line, as often as they like, and each ask runs the three read-only views there for at most 20 seconds each; (automated test for the gate, untested assumption for the server)
- cannot get a shell, run any other command, name another home or raise the level: the server runs the gate whatever was asked, and the gate refuses everything but its one request; (automated test for the gate's refusals, untested assumption that the server always runs the forced command)
- cannot write a file, leave a note or wake a session through it; (automated test: the home is unchanged, file for file, after each served request)
- cannot forward a port, an agent or a display, or get a terminal: `restrict` turns those off. (Untested assumption.)

Three things the gate cannot do for the machine's owner:

- The account's shell still runs its start-up files for non-interactive commands before the gate. A file that prints anything there makes the answer `not understood`; a file that does more than that does it for this key too. (Simulated test for the printing; untested assumption for the rest.)
- A server set to accept environment variables from the caller beyond its default could let a caller influence the shell before the gate's first line. The gate clears the environment for the views it runs, but cannot undo what ran before it. Leave the server's accepted variables at their default. (Untested assumption.)
- The key is as safe as its file. Whoever copies it can read what it reads, until its line is removed.

## Removing it

On the machine that reads:

1. Delete the machine's line from `<private folder>/machines`. The next run no longer contacts it and drops it from `state/nexus-fleet-reached`.
2. Delete its `Host` from `~/.ssh/config` and its entry from `~/.ssh/known_hosts`, and delete the dedicated key's two files.
3. To remove every trace of the view from that home, delete `state/nexus-fleet-reached`.

On the machine that was read:

1. Delete the key's line from `~/.ssh/authorized_keys`. From that moment the key opens nothing.
2. Delete `config/nexus-fleet-text` from the home if it was created.
3. Delete the copied gate file if the gate was copied there alone.
4. Turn remote login off again if nothing else uses it.

Nothing else was installed: no service, no scheduled job, no setting in any home. (Static inspection.)

## Exit status

| Exit | Meaning |
| --- | --- |
| 0 | Every listed machine was read, or no machine is listed. |
| 1 | At least one listed machine was not read. |
| 2 | Usage error: any word but `status` and `--help`, or a bound that is not 1 to 3600 seconds. |
| 3 | The list cannot be used; nothing was contacted. |

(Simulated test for 0 and 1 with machines; automated test for the others.)

## What a real two-machine trial has to show

No real second machine was used.
Before relying on any of this, one trial between two real machines, with a disposable account and home, has to show:

1. That the server runs the gate for that key whatever is asked, including a file-transfer request, and that `restrict` holds: no shell, no forwarding, no terminal.
2. That the request arrives in `SSH_ORIGINAL_COMMAND` as the words joined by single blanks, as the stand-in assumes.
3. That the account's shell prints nothing before the gate, and what the digest says when it does.
4. That the fixed `PATH` reaches bash, jq, python3 and a bounding tool on that machine, and what the digest shows where one is missing. On a machine without them the affected views read `not checked`.
5. That a remote login session may read the home at all: an operating system's privacy protection can hide folders from remote sessions that a local terminal can read.
6. The first contact: an unknown host key ends the call until the owner has accepted it by hand, and a changed one ends it again.
7. A key with a passphrase, with and without an agent holding it, and after a restart.
8. A sleeping, waking and roaming machine: what `not reachable` looks like in each case and how long each takes against the two bounds.
9. How long a real home with a full backlog takes against the 20 second bound per view and the 90 second bound per machine.
10. Reading a home while its own primary session and workers are busy, and the readiness verdict as seen from a remote session.
11. Two clocks that differ, and what that does to hold ages and to the times shown.
12. A home on the older upstream commit read by a reader on the newer one, with real records.

## Tests

`bash nexus/tests/fleet.test.sh`, from the repository root, runs offline and labels each case `automated` or `simulated` in its output line.
A stand-in named `ssh` is first on the `PATH`; for a machine with a gate it does what the server does with a forced command: it runs that command through `/bin/sh -c` in an empty environment with the server's default `PATH`, with the caller's words in `SSH_ORIGINAL_COMMAND`.
The real `ssh` is never run, and guard stubs for other network programs, the worker tools, the validation pipeline and the terminal tools record any use, which each case that contacts anything checks is none.
Fixture homes are built as upstream's own tests of these views build theirs.
`bash nexus/tests/status.test.sh` checks the `machines` line of `nexus status`.
