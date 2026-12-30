# Launcher, doctor and update command

Nexus adds three entry points on top of Firstmate's own scripts.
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
