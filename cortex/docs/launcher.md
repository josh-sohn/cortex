# Launcher, doctor and update command

Cortex adds three entry points on top of Firstmate's own scripts.
Each script's header and `--help` own its exact behavior; this page says what each piece is for and how they fit together.

## The launcher: `cortex`

[`cortex/bin/cortex`](../bin/cortex) starts a session in the home it belongs to.
With no argument, or with `start`, it changes to that home and starts the primary harness, passing any further arguments to it.
It is the same as typing `cd <home> && claude` by hand, with the home found from the launcher's own location.

The primary harness is the command named in the home's `config/cortex-primary`, one line such as `claude`, `codex` or `pi`.
Without that file the launcher starts `claude`.
A file that is not one plain command name stops the launch rather than falling back to the default.
So does the name `pi-signed` without `FM_PI_HARNESS=pi-signed` in the environment, as [harnesses](harnesses.md#the-launcher-and-the-other-cortex) explains.

Any other first word runs the subcommand of that name: `cortex <name>` runs `cortex/bin/cortex-<name>.sh`.
A new subcommand is added by adding that file; `cortex --help` lists the ones present.
A `cortex-<name>-lib.sh` file is a library that other scripts source, so the launcher neither lists nor runs it.

## The doctor: `cortex doctor`

[`cortex/bin/cortex-doctor.sh`](../bin/cortex-doctor.sh) checks, without changing anything, that the home is set up to update from Cortex and from nothing else.
It prints one `pass`, `fail` or `skip` line per check and exits non-zero when any check fails.
It verifies:

- the home's `config/self-update-source` names the remote `cortex` and Cortex's branch;
- the remote `cortex` is the Cortex repository recorded in [`cortex/provenance/firstmate.json`](../provenance/firstmate.json);
- the remote the updater would fetch is not the original Firstmate repository;
- the primary's commit is the last fetched Cortex branch or an ancestor of it, so the next update can fast-forward it, which catches a Cortex branch that went backwards or was replaced, as a forced fork sync would do;
- the three local git settings that keep a plain `git pull` on Cortex: `branch.main.remote cortex`, `branch.main.merge refs/heads/main` and `pull.ff only`;
- every registered second-mate home is at the primary's commit;
- every integration point under `cortex/integration-points/` still finds its marker text in its upstream file.

In a [clone of the Cortex repository](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) there is no settings file and no remote `cortex`: the same checks read `origin` instead, and `pull.ff`, which the cutover sets, is skipped while it is unset.

A home that has adopted none of this and is no such clone gets one `not adopted` line instead of a list of failures.
Adoption is the added remote `cortex` and the settings file holding `cortex main`, plus the three git settings above.

The provenance record names two repositories, each with its branch: `original`, the Firstmate repository Cortex is forked from, and `cortex`, the Cortex repository itself.

## The update command: `updatecortex`

The [`updatecortex`](../../.agents/skills/updatecortex/SKILL.md) skill runs the doctor and stops on any failure, then follows the [`updatefirstmate`](../../.agents/skills/updatefirstmate/SKILL.md) skill exactly.
`updatefirstmate` stays as the legacy name.
Both end in `bin/fm-update.sh`, which reads `config/self-update-source`, so either name updates from Cortex once that file names it.

Without the settings file, the updater follows `origin`: Cortex in a clone of it, and the original repository in an adopted home.
There its fast-forward-only rule reports a home that holds any Cortex commit as diverged and leaves it where it is, so neither name can put the original in place of Cortex.

## Putting `cortex` on the PATH

This is a step for the owner of the machine, done once by hand and kept with the rest of their shell setup; no script does it.
Make one symbolic link to the primary home's launcher from a directory already on the PATH, for example:

```sh
ln -s <home>/cortex/bin/cortex ~/.local/bin/cortex
```

The launcher follows the link back to its home, so `cortex` then starts that home from any directory.

### The other `cortex`

Firstmate also supports a worker runtime named `cortex`, Snowflake's Cortex Code.
It finds that runtime on the PATH by that name and recognizes it by a process of that name.
Two things keep the launcher from being taken for it:

- The launcher replaces itself with what it starts, so no process named `cortex` stays above a session it started.
- Started the way Firstmate starts that runtime, with `--dangerously-allow-all-tool-calls` or its alias `--bypass` first, it refuses with one line and starts nothing.

Whichever `cortex` comes first on the PATH answers to the name, so on a machine that runs Cortex Code workers, give the link another name.
