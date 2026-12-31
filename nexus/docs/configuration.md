# Configuration

This page lists every setting Nexus reads: who reads it, what happens without it, what it may hold, and what removing it does.
Each format is owned by the page or the script header linked beside it; this page owns the list.
Firstmate's own settings stay in upstream's [`docs/configuration.md`](../../docs/configuration.md), and only the ones a Nexus script reads or the cutover writes appear here.

[`nexus/tests/configuration.test.sh`](../tests/configuration.test.sh) reads the scripts and fails when one of them reads a `config/nexus-*` file or a `NEXUS_*` variable this page does not name, or when this page names one that nothing reads.

Unconfigured Nexus behaves as Firstmate does: every row below is off, absent or at its default until someone sets it.

## Files in a home's `config/` folder

Each is a file in the home's ignored `config/` folder, like Firstmate's own settings.
Every home has its own folder, and Firstmate copies none of these from the primary into a second mate's home.

| Setting | Read by | Without the file | May hold | Removing it |
| --- | --- | --- | --- | --- |
| `config/nexus-primary` | The [launcher](launcher.md) and `nexus doctor`, through `nexus/bin/nexus-primary-lib.sh` | The launcher starts `claude`. | One line with one command name: letters, digits, `.`, `_` and `-`, starting with a letter or digit. Anything else stops the launch, and so does `pi-signed` without `FM_PI_HARNESS=pi-signed` in the environment. | The launcher starts `claude` again. |
| `config/nexus-primary-args` | The [launcher](launcher.md), and `nexus doctor`, which shows the line; both through `nexus/bin/nexus-primary-lib.sh` | The harness gets only what is typed after `nexus start`. | One line of arguments separated by blanks: letters, digits and `.`, `_`, `-`, `/`, `=`, `:`, `,`, `+`, `@`, `%`, `[`, `]`. Anything else stops the launch, and no shell reads the line. | As without the file, from the next start. |
| `config/nexus-allowed-tools` | The [launch hook](spawn-hook.md#which-work-may-go-to-which-tool) and `nexus doctor`, through `nexus/bin/nexus-allowed-tools-lib.sh`; a second mate's home on this machine without the file follows its primary's | A worker may start on any tool. | One line per project: its folder's name, then the tools its work may go to, each `<tool>` or `<tool>/<provider>`. Claude Code is always allowed, and a project without a line stays on it. A line outside the format stops every launch on another tool. | A worker may start on any tool again, from the next launch. |
| `config/nexus-private` | Every script that uses the [private layer](private-layer.md), through `nexus/bin/nexus-private-lib.sh`: `nexus private`, `nexus quality`, the [launch hook](spawn-hook.md) and the publish check | The home has no private layer: the quality layer is off, no switch can be applied, and the publish check skips its deny list. | One line: the absolute path of the private folder, a directory outside every working copy or the top of its own. A file that does not meet this is an error, never a silent off. | The home is as without the file. The private skill links stay until removed, as [opting a home out](private-layer.md#opting-a-home-out) describes. |
| `config/nexus-update-notice-dedupe` | `bin/fm-tool-update-check.sh`, through integration point IP5 | The [update notice](update-notice.md) is Firstmate's, unchanged. | Nothing: a switch, on while the file exists. | Off from the next sweep. |
| `config/nexus-daily-updates` | `nexus daily-updates`, `nexus status`, and `bin/fm-tool-update-check.sh` through integration point IP5 | Nothing is checked daily and no tool is updated: the [daily updates](daily-updates.md) do nothing. | Nothing: a switch, on while the file exists. Only the primary home takes it. | `nexus daily-updates off` removes it with the watcher check it goes with; after an `rm` alone the check stays registered and does nothing. |
| `config/nexus-error-pause` | `bin/fm-claude-stop-autoarm.sh`, through integration point IP6 | The turn-end hook is Firstmate's, unchanged. | Nothing: a switch, on while the file exists. Its age is read, so switching it off and on again starts from a clean count. | Off at the next turn end; see [error pause](error-pause.md). |
| `config/nexus-close-finished` | `nexus/bin/nexus-close-finished-lib.sh`, through integration points IP9 to IP12; a second mate's home reads the primary's file | Nothing is closed: a finished worker keeps its window, as Firstmate has it. | Nothing: a switch, on while the regular file exists in the primary's home. In a second mate's home the file means nothing. | Off in every home from its next check, at most five minutes on. A lane that is closed stays closed and still opens again; see [the windows of finished workers](second-mates.md#the-windows-of-finished-workers). |
| `config/nexus-fleet-text` | `nexus/bin/nexus-fleet-gate.sh`, in the home that is read | A machine that reads this home with [`nexus fleet status`](fleet.md) gets counts, states, times and pull request links, and no text. | Nothing: a switch, on while the regular file exists. A symbolic link does not count. | Counts only from the next read; see [fleet](fleet.md#the-second-level-text). |
| `config/nexus-board` | [`nexus board`](second-mates.md#the-observatory), the Observatory, which herdr runs when one of its keys is pressed | The keys open nothing: the command says that it is switched off and ends. | Nothing: a switch, on while the file exists. Only the primary home's counts. | Off at the next press; an open one stays open until it is closed. |
| `config/nexus-sidebar` | [`nexus sidebar sync`](second-mates.md#the-sidebar), and the mod that runs it every 30 seconds in the primary's Claude Code window | herdr is not called and has no window of the Nexus; the mod looks for this file and starts no process. | Nothing: a switch, on while the file exists. Only the primary home's counts. | No further report. What herdr was told stays until `nexus sidebar clear`; see [the sidebar](second-mates.md#the-sidebar). |
| `config/nexus-theme` | The [Protoss screen](launcher.md#the-protoss-screen), in the primary's window on Claude Code and [on Pi](launcher.md#the-protoss-screen-on-pi): its pictures, its status line, the open cards and their alert; and [its one row on Grok](launcher.md#the-nexus-row-on-grok), once that is in Grok's settings. [`nexus limits`](launcher.md#the-limits), once armed, takes readings only with it. It names the keys of the board only in a home with `config/nexus-board` | The harness's own window: the screen draws nothing, runs no timer and reads no other file. | The one word `protoss`. Any other content is as without the file. | The harness's own window, from the next session, or `/reload-plugins` on Claude Code and `/reload` on Pi. |
| `config/nexus-grok-colors` | [`nexus grok row`](launcher.md#the-nexus-row-on-grok), which Grok runs for its status line | The Nexus row on Grok has the colors for a dark ground, which is Grok's own. | One word: `light` for a light theme of Grok's, `none` for no colors. Any other content is as without the file. | The colors for a dark ground from the next row. |
| `config/nexus-messages` | [`nexus messages`](launcher.md#the-messages), which the watcher of the primary's home runs once it is armed | No check runs, no session starts and nothing is read. | `nexus messages setup` writes it. Nothing, or one `name=value` line for each of days, hours, time zone and minutes between checks that is to differ; `nexus messages every` writes the minutes, and `nexus messages --help` lists them all. A line it does not know stops the checks and shows as a card. | Off from the next 5 minutes on; a check that runs ends by itself. `nexus messages disarm` also deletes what the checks keep. |
| `config/nexus-messages-rules` | The sessions that `nexus messages` starts, as part of their instructions; the script itself reads the channels under two of its headings | Every check fails, and a card says so after the third. | [The owner's page](launcher.md#the-owners-page), private: what they do, what is worth knowing, what is never worth a line, how they write. `nexus messages setup` writes the first one from [the empty example](messages-page.example.md), and `nexus messages move` adds a line to its last part. | The checks fail until it is back. |
| `config/nexus-messages-writing` | The session that writes a draft | Drafts are asked to be short and plain. | The owner's own words, private, on how a text of theirs reads. A symbolic link to such a text elsewhere will do. | The next draft is written without it. |
| `config/crew-harness` | Firstmate's launch script; `nexus doctor` checks it when `config/nexus-primary` names another tool than `claude` | A worker launched without a tool of its own copies the main session's. | Firstmate's format: one tool's name. | As without the file. |
| `config/self-update-source` | Firstmate's `bin/fm-update.sh`; `nexus doctor` checks it | The update follows `origin`: the original repository in an adopted home, Nexus in [a clone of it](activation.md#a-machine-or-folder-with-no-firstmate-to-convert). | The one line `nexus main`: the remote named `nexus` and Nexus's recorded branch. A malformed line stops the update. | The update follows `origin` again, reports a home that holds a Nexus commit as diverged and moves nothing; [cutover](cutover.md#after-the-cutover) has the details. |
| `config/watched-tools.json` | Firstmate's update notice; the doctor and `nexus status`; the [cutover](cutover.md) sets one field of this home's own entry | The cutover has nothing to change there and skips that step. | Firstmate's format, for which [the example](watched-tools.example.json) is a start; the cutover changes only `git.remote` of the entry for the home's own repository, to `nexus`. | Firstmate's behavior without the file. In an adopted home, an entry left on `origin` announces the original's commits. |

A switch is created by hand with `touch`, or from the private folder's `flags` file by [`nexus private switches`](private-layer.md#switches-for-a-home); the one of the daily updates goes on with `nexus daily-updates on`, which also registers its check.
That command also reads whether a home holds Firstmate's `config/supervision-handoff-ack`, for the one pairing rule its page describes.

### Git settings of the primary's repository

The [cutover](cutover.md) writes these once, and `nexus doctor` reads them.
No script acts on the three `branch` and `pull` settings; they decide only where a `git pull` typed by hand goes.
A [clone of Nexus](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) has no remote `nexus` and keeps its push address, and its two `branch` settings name `origin`.

| Setting | Value after the cutover | Read by | Removing it |
| --- | --- | --- | --- |
| The remote `nexus` | The Nexus repository's address, following its one branch, without tags | `bin/fm-update.sh` through `config/self-update-source`; the doctor compares its address with the provenance record | The update stops, naming the remote it cannot find. |
| `branch.main.remote`, `branch.main.merge`, `pull.ff` | `nexus`, `refs/heads/main`, `only` | The doctor | A plain `git pull` follows `origin` again; the doctor names the setting. |
| The push address of `origin` and of `nexus` | `no-push` | git | The home can push again; an installation never needs to. |

## The private folder

One folder outside every repository copy, named by each home's `config/nexus-private`; [private layer](private-layer.md) owns its layout, the pointer and how a home opts in and out.

| File | Read by | Without it | Format |
| --- | --- | --- | --- |
| `skills/<name>/` | The harness, through the link in each home's `.agents/skills/`; that a harness lists and loads a skill through a link that leaves the repository is an untested assumption on Claude Code, Pi and the Codex CLI alike ([harnesses](harnesses.md#private-skill-links)) | The home has no private skill of that name. | A skill folder with a `SKILL.md`. |
| `skills.map` | `nexus private link` and `verify` | `link` stops and `verify` reports a problem; both name the missing file. | `nexus/bin/nexus-private.sh --help` |
| `flags` | `nexus private switches` | The command stops and names the missing file; no switch is created. | The same help text |
| `quality.conf` | `nexus quality resolve`, and through it the launch hook | The quality mode is `off` for every home and project. | [Quality script](quality-script.md#qualityconf) |
| `quality-rules` | `nexus quality floor`, and `nexus quality declared` only to validate it | Only the default rules in `nexus/quality/rules.default` apply. | [Quality script](quality-script.md#rule-files) |
| `publish-denylist` | `nexus publish-check` | The deny list is skipped and the report says so. | `nexus/bin/nexus-publish-check.sh --help` |
| `machines` | [`nexus fleet status`](fleet.md) and the `machines` line of `nexus status`, through `nexus/bin/nexus-fleet-lib.sh` | No machine is listed: `nexus fleet status` prints one line and contacts nothing, and `nexus status` says `none listed`. | `nexus/bin/nexus-fleet-lib.sh --help` |

The folder may hold other files that no script reads, such as the review instructions an owner keeps for the validation pipeline; [activation](activation.md#step-8-optional-review-instructions-for-the-validation-pipeline) describes that one.

## Environment variables

| Variable | Read by | Default | May hold |
| --- | --- | --- | --- |
| `NEXUS_PRIVATE_DIR` | `nexus quality`, also when the launch hook runs it | Unset: the pointer file is read. | An existing folder. When set and not empty, the pointer is not read. |
| `NEXUS_PRIVATE_POINTER` | `nexus quality` | `config/nexus-private` in the home's config folder | The path of a pointer file. |
| `NEXUS_QUALITY_DIR` | `nexus quality` | `nexus/quality/` beside the script | The folder that holds `rules.default` and the level texts. |
| `NEXUS_ERROR_PAUSE_MAX` | `nexus/bin/nexus-error-pause-lib.sh`, from the environment of the Claude Code session | `900` | Whole seconds: the longest pause. Never below Firstmate's own spacing and never above 14400; anything that is not a whole number means the default. |
| `NEXUS_FLEET_CONNECT_SECONDS` | `nexus fleet status` | `10` | Whole seconds from 1 to 3600: how long `ssh` may take to connect to one machine. Unset or empty means the default; anything else is a usage error. |
| `NEXUS_FLEET_TOTAL_SECONDS` | `nexus fleet status` | `90` | Whole seconds from 1 to 3600: how long the whole read of one machine may take before the call is ended and the machine is reported as not reachable. Unset or empty means the default; anything else is a usage error. |
| `NEXUS_SYNC_REPORT` | `nexus sync` | Unset: no file is written. | The path of a file that receives the computed report before any GitHub request; see [sync](sync.md#the-report-file). |
| `NEXUS_SYNC_FIRSTMATE_RECORD` | `nexus sync` | `nexus/provenance/firstmate.json` in the clone it runs in | The path of another Firstmate record. |
| `NEXUS_UPSTREAM_REF` | The sample hook `nexus/hooks/pre-push` | Unset | An upstream commit whose history counts as already public; see [private layer](private-layer.md#installing-the-pre-push-hook). |

The three `NEXUS_PRIVATE_*` and `NEXUS_QUALITY_DIR` variables exist so that tests never read a real home or private folder.

Nexus scripts also honor four of Firstmate's variables, two of herdr's, one of Claude Code's, one of Grok's, one of WezTerm's and one of the desktop's, with the meaning they have there:

- `FM_HOME`, the home a script acts on: the doctor, the status command, the fleet command, `nexus daily-updates`, `nexus axi-update`, `nexus cards`, `nexus waiting`, `nexus working`, `nexus sidebar`, `nexus messages`, `nexus settings`, the quality script, the launch hook and the update notice fix read it, and the launcher refuses to start when it names another home than its own; for the fleet command it is the home whose machine list and record of reached machines are used.
- `FM_ROOT_OVERRIDE`, the code root: the doctor, the status command and the fleet command.
- `FM_CONFIG_OVERRIDE`, the home's config folder: the quality script, the launch hook, the update notice fix and `nexus daily-updates`.
- `HERDR_SESSION`, the herdr session: `nexus herdr-labels` looks in it for the home's workspace, as a launch does, `nexus sidebar` reports to it, and both use `default` without it.
- `CLAUDE_CONFIG_DIR`, Claude Code's folder: `nexus sidebar` reads there which agents a task's session is running, `nexus daily-updates` which plugins are installed, `nexus settings` whether a value is set, and all three use `~/.claude` without it.
- `GROK_HOME`, Grok's folder: `nexus grok` reads and changes the `config.toml` in it, and uses `~/.grok` without it.
- `HERDR_CONFIG_PATH`, `WEZTERM_CONFIG_FILE` and `XDG_CONFIG_HOME`, which say where herdr and WezTerm keep their settings: [`nexus settings`](../bin/nexus-settings.sh) changes the file they name.
- `FM_SUPERVISION_HANDOFF_RETRY_SECONDS`, how often Firstmate's hand-back owner rings the primary again: the error pause reads it at a turn end that follows a failed turn and exports a longer one to what that turn end starts, never a shorter one; see [error pause](error-pause.md#with-firstmates-acknowledged-hand-back).

### For the tests

| Variable | Read by | Meaning |
| --- | --- | --- |
| `NEXUS_TEST_REQUIRE_TOOLS` | `nexus/tests/workflows.test.sh`; Nexus CI sets it to `1` | A case that would skip for a missing linter fails instead. |
| `NEXUS_TEST_PI_TYPES` | `nexus/tests/pi-screen.test.sh` | `1` runs the type check, which downloads Pi's published packages into a temporary folder; `NEXUS_TEST_REQUIRE_TOOLS` runs it too. |
| `NEXUS_TEST_WRITE_WINDOWS` | The same | `1` stores the windows of Pi anew, as the extension draws them now. |
| `NEXUS_REHEARSAL_INSTALLED`, `NEXUS_REHEARSAL_LAGGING` | The [rehearsal](cutover.md), when its test file is run directly | The commits the disposable homes start from; the fixture's header owns them. |
| `NEXUS_REHEARSAL_KEEP` | The same | `1` keeps the temporary folder. |

`bash nexus/tests/run.sh` removes every variable whose name starts with `NEXUS_` before it starts a test, except those that go on with `TEST_`, so the three rehearsal variables take effect only when that test file is run by itself.

## On the hosted repository

| Setting | Read by | Without it | May hold |
| --- | --- | --- | --- |
| The repository variable `NEXUS_SYNC` | The two sync [workflows](workflows.md), and `nexus status` for its schedule lines | Every sync job is skipped. | `on`, in any letter case; any other value is off. |
| The label `full-ci` | Firstmate's inherited CI, on a pull request from another repository | Only the quick jobs run on the Firstmate sync pull request, and `Full suite` fails naming the label. | A label on the pull request. |

Firstmate's own repository variables `FM_CI_SKIP_MACOS` and `FM_CI_SKIP_PUSH`, and the repository settings the sync needs, are described in [workflows](workflows.md#set-up-once-after-publication).

## Records in the repository

| Record | Read by | Holds | Owner of the format |
| --- | --- | --- | --- |
| `nexus/provenance/firstmate.json` | The doctor, the status command, the sync and the two sync workflows | `original.repository`, `original.branch`, `nexus.repository` and `nexus.branch`. A repository is `host/owner/repo`, a URL or an absolute path; GitHub is addressed only by the first two. | `nexus/bin/nexus-provenance-lib.sh` |
| `nexus/provenance/pstack.json` | The sync and the status command | What Nexus adapts from pstack, and which upstream state was detected, reviewed and integrated | [Provenance](provenance.md) |
| `nexus/provenance/pstack-inventory.json` | The status command; the sync writes it, on the proposal branch only | What changed in pstack since the last review | [Sync](sync.md#the-inventory) |
| `nexus/integration-points/<ID>` | The doctor, the sync and the tests | One upstream edit: the file, its marker, the purpose and the owning test | [The index](../README.md#integration-points) |
| `nexus/quality/rules.default` | `nexus quality floor`, and `nexus quality declared` only to validate it | The default risk rules | [Quality script](quality-script.md#rule-files) |

A Firstmate record that is missing or unusable fails the doctor's `provenance` check, shows as `broken:` in the status report and stops the sync with exit 1.

## Records Nexus keeps in a home

These are written by Nexus's own code and are not settings.

| Record | Written by | Removing it |
| --- | --- | --- |
| `state/.tool-updates-nexus` | The update notice fix | Harmless; the fix starts again from Firstmate's own record. See [update notice](update-notice.md#state). |
| `state/.nexus-error-pause` | The error pause | The next pause starts from Firstmate's fixed spacing. |
| `state/nexus-fleet-reached` | `nexus fleet status`, in the home it is run from | Only the times are lost: the next run shows each machine as never reached from this home until it answers. See [fleet](fleet.md#the-record-of-reached-machines). |
| `state/<task>.nexus-merged`, `state/.nexus-close-next` | The [closing of finished workers' windows](second-mates.md#the-windows-of-finished-workers) | A refused cleanup of a merged lane is tried, and told, once more; the next look at the lanes starts with the first. |
| `state/nexus-board.json` | `nexus board`: an answer it could not send yet, and which open cards were answered | The answer is lost, and answered cards look unanswered until they close. |
| `state/nexus-cards/<key>.json` | `nexus cards`, one file per [open card](launcher.md#the-cards-and-the-four-columns) | The card is gone; a captain hold it stands for stays as it is. |
| `state/nexus-names/<task>` | `nexus cards name` | The task is shown by its backlog title again. |
| `state/nexus-sidebar.json`, with a lock beside it | `nexus sidebar sync`, for the window of the Nexus in [the sidebar](second-mates.md#the-sidebar) | The window closes and comes back with the next sync. |
| `state/nexus-messages/` | [`nexus messages`](launcher.md#the-messages): per source how far it is read, the topics with one line for each of their messages, what is nothing for the owner, and how each connection was when it was last looked at | The topics are gone, and the next check looks one day back. |
| `state/nexus-messages-offered` | `nexus messages detect`, in a home without the setup | The next session start says once more that there is a setup. |
| `state/nexus-message-checks.check.sh`, with its trust record | `nexus messages arm`; removed by `nexus messages disarm` | The watcher starts no check. |
| `data/<task-id>/quality.record` and `data/<task-id>/quality/` | The [launch hook](spawn-hook.md), at a ship worker's first launch | They describe a section already in the worker's instructions; nothing reads them at a later launch. |
