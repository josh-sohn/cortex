# Configuration

This page lists every setting Cortex reads: who reads it, what happens without it, what it may hold, and what removing it does.
Each format is owned by the page or the script header linked beside it; this page owns the list.
Firstmate's own settings stay in upstream's [`docs/configuration.md`](../../docs/configuration.md), and only the ones a Cortex script reads or the cutover writes appear here.

[`cortex/tests/configuration.test.sh`](../tests/configuration.test.sh) reads the scripts and fails when one of them reads a `config/cortex-*` file or a `CORTEX_*` variable this page does not name, or when this page names one that nothing reads.

Unconfigured Cortex behaves as Firstmate does: every row below is off, absent or at its default until someone sets it.

## Files in a home's `config/` folder

Each is a file in the home's ignored `config/` folder, like Firstmate's own settings.
Every home has its own folder, and Firstmate copies none of these from the primary into a second mate's home.

| Setting | Read by | Without the file | May hold | Removing it |
| --- | --- | --- | --- | --- |
| `config/cortex-primary` | The [launcher](launcher.md) | The launcher starts `claude`. | One line with one command name: letters, digits, `.`, `_` and `-`, starting with a letter or digit. Anything else stops the launch, and so does `pi-signed` without `FM_PI_HARNESS=pi-signed` in the environment. | The launcher starts `claude` again. |
| `config/cortex-private` | Every script that uses the [private layer](private-layer.md), through `cortex/bin/cortex-private-lib.sh`: `cortex private`, `cortex quality`, the [launch hook](spawn-hook.md) and the publish check | The home has no private layer: the quality layer is off, no switch can be applied, and the publish check skips its deny list. | One line: the absolute path of the private folder, a directory outside every working copy or the top of its own. A file that does not meet this is an error, never a silent off. | The home is as without the file. The private skill links stay until removed, as [opting a home out](private-layer.md#opting-a-home-out) describes. |
| `config/cortex-update-notice-dedupe` | `bin/fm-tool-update-check.sh`, through integration point IP5 | The [update notice](update-notice.md) is Firstmate's, unchanged. | Nothing: a switch, on while the file exists. | Off from the next sweep. |
| `config/cortex-error-pause` | `bin/fm-claude-stop-autoarm.sh`, through integration point IP6 | The turn-end hook is Firstmate's, unchanged. | Nothing: a switch, on while the file exists. Its age is read, so switching it off and on again starts from a clean count. | Off at the next turn end; see [error pause](error-pause.md). |
| `config/cortex-fleet-text` | `cortex/bin/cortex-fleet-gate.sh`, in the home that is read | A machine that reads this home with [`cortex fleet status`](fleet.md) gets counts, states, times and pull request links, and no text. | Nothing: a switch, on while the regular file exists. A symbolic link does not count. | Counts only from the next read; see [fleet](fleet.md#the-second-level-text). |
| `config/self-update-source` | Firstmate's `bin/fm-update.sh`; `cortex doctor` checks it | The update follows `origin`: the original repository in an adopted home, Cortex in [a clone of it](activation.md#a-machine-or-folder-with-no-firstmate-to-convert). | The one line `cortex main`: the remote named `cortex` and Cortex's recorded branch. A malformed line stops the update. | The update follows `origin` again, reports a home that holds a Cortex commit as diverged and moves nothing; [cutover](cutover.md#after-the-cutover) has the details. |
| `config/watched-tools.json` | Firstmate's update notice; the [cutover](cutover.md) sets one field of this home's own entry | The cutover has nothing to change there and skips that step. | Firstmate's format; the cutover changes only `git.remote` of the entry for the home's own repository, to `cortex`. | Firstmate's behavior without the file. In an adopted home, an entry left on `origin` announces the original's commits. |

A switch is created by hand with `touch`, or from the private folder's `flags` file by [`cortex private switches`](private-layer.md#switches-for-a-home).
That command also reads whether a home holds Firstmate's `config/supervision-handoff-ack`, for the one pairing rule its page describes.

### Git settings of the primary's repository

The [cutover](cutover.md) writes these once, and `cortex doctor` reads them.
No script acts on the three `branch` and `pull` settings; they decide only where a `git pull` typed by hand goes.
A [clone of Cortex](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) has no remote `cortex` and keeps its push address, and its two `branch` settings name `origin`.

| Setting | Value after the cutover | Read by | Removing it |
| --- | --- | --- | --- |
| The remote `cortex` | The Cortex repository's address, following its one branch, without tags | `bin/fm-update.sh` through `config/self-update-source`; the doctor compares its address with the provenance record | The update stops, naming the remote it cannot find. |
| `branch.main.remote`, `branch.main.merge`, `pull.ff` | `cortex`, `refs/heads/main`, `only` | The doctor | A plain `git pull` follows `origin` again; the doctor names the setting. |
| The push address of `origin` and of `cortex` | `no-push` | git | The home can push again; an installation never needs to. |

## The private folder

One folder outside every repository copy, named by each home's `config/cortex-private`; [private layer](private-layer.md) owns its layout, the pointer and how a home opts in and out.

| File | Read by | Without it | Format |
| --- | --- | --- | --- |
| `skills/<name>/` | The harness, through the link in each home's `.agents/skills/`; that a harness lists and loads a skill through a link that leaves the repository is an untested assumption on Claude Code, Pi and the Codex CLI alike ([harnesses](harnesses.md#private-skill-links)) | The home has no private skill of that name. | A skill folder with a `SKILL.md`. |
| `skills.map` | `cortex private link` and `verify` | `link` stops and `verify` reports a problem; both name the missing file. | `cortex/bin/cortex-private.sh --help` |
| `flags` | `cortex private switches` | The command stops and names the missing file; no switch is created. | The same help text |
| `quality.conf` | `cortex quality resolve`, and through it the launch hook | The quality mode is `off` for every home and project. | [Quality script](quality-script.md#qualityconf) |
| `quality-rules` | `cortex quality floor`, and `cortex quality declared` only to validate it | Only the default rules in `cortex/quality/rules.default` apply. | [Quality script](quality-script.md#rule-files) |
| `publish-denylist` | `cortex publish-check` | The deny list is skipped and the report says so. | `cortex/bin/cortex-publish-check.sh --help` |
| `machines` | [`cortex fleet status`](fleet.md) and the `machines` line of `cortex status`, through `cortex/bin/cortex-fleet-lib.sh` | No machine is listed: `cortex fleet status` prints one line and contacts nothing, and `cortex status` says `none listed`. | `cortex/bin/cortex-fleet-lib.sh --help` |

The folder may hold other files that no script reads, such as the review instructions an owner keeps for the validation pipeline; [activation](activation.md#step-8-optional-review-instructions-for-the-validation-pipeline) describes that one.

## Environment variables

| Variable | Read by | Default | May hold |
| --- | --- | --- | --- |
| `CORTEX_PRIVATE_DIR` | `cortex quality`, also when the launch hook runs it | Unset: the pointer file is read. | An existing folder. When set and not empty, the pointer is not read. |
| `CORTEX_PRIVATE_POINTER` | `cortex quality` | `config/cortex-private` in the home's config folder | The path of a pointer file. |
| `CORTEX_QUALITY_DIR` | `cortex quality` | `cortex/quality/` beside the script | The folder that holds `rules.default` and the level texts. |
| `CORTEX_ERROR_PAUSE_MAX` | `cortex/bin/cortex-error-pause-lib.sh`, from the environment of the Claude Code session | `900` | Whole seconds: the longest pause. Never below Firstmate's own spacing and never above 14400; anything that is not a whole number means the default. |
| `CORTEX_FLEET_CONNECT_SECONDS` | `cortex fleet status` | `10` | Whole seconds from 1 to 3600: how long `ssh` may take to connect to one machine. Unset or empty means the default; anything else is a usage error. |
| `CORTEX_FLEET_TOTAL_SECONDS` | `cortex fleet status` | `90` | Whole seconds from 1 to 3600: how long the whole read of one machine may take before the call is ended and the machine is reported as not reachable. Unset or empty means the default; anything else is a usage error. |
| `CORTEX_SYNC_REPORT` | `cortex sync` | Unset: no file is written. | The path of a file that receives the computed report before any GitHub request; see [sync](sync.md#the-report-file). |
| `CORTEX_SYNC_FIRSTMATE_RECORD` | `cortex sync` | `cortex/provenance/firstmate.json` in the clone it runs in | The path of another Firstmate record. |
| `CORTEX_UPSTREAM_REF` | The sample hook `cortex/hooks/pre-push` | Unset | An upstream commit whose history counts as already public; see [private layer](private-layer.md#installing-the-pre-push-hook). |

The three `CORTEX_PRIVATE_*` and `CORTEX_QUALITY_DIR` variables exist so that tests never read a real home or private folder.

Cortex scripts also honor four of Firstmate's variables, with Firstmate's meaning:

- `FM_HOME`, the home a script acts on: the doctor, the status command, the fleet command, the quality script, the launch hook and the update notice fix read it, and the launcher refuses to start when it names another home than its own; for the fleet command it is the home whose machine list and record of reached machines are used.
- `FM_ROOT_OVERRIDE`, the code root: the doctor, the status command and the fleet command.
- `FM_CONFIG_OVERRIDE`, the home's config folder: the quality script, the launch hook and the update notice fix.
- `FM_SUPERVISION_HANDOFF_RETRY_SECONDS`, how often Firstmate's hand-back owner rings the primary again: the error pause reads it at a turn end that follows a failed turn and exports a longer one to what that turn end starts, never a shorter one; see [error pause](error-pause.md#with-firstmates-acknowledged-hand-back).

### For the tests

| Variable | Read by | Meaning |
| --- | --- | --- |
| `CORTEX_TEST_REQUIRE_TOOLS` | `cortex/tests/workflows.test.sh`; Cortex CI sets it to `1` | A case that would skip for a missing linter fails instead. |
| `CORTEX_REHEARSAL_INSTALLED`, `CORTEX_REHEARSAL_LAGGING` | The [rehearsal](cutover.md), when its test file is run directly | The commits the disposable homes start from; the fixture's header owns them. |
| `CORTEX_REHEARSAL_KEEP` | The same | `1` keeps the temporary folder. |

`bash cortex/tests/run.sh` removes every variable whose name starts with `CORTEX_` before it starts a test, except those that go on with `TEST_`, so the three rehearsal variables take effect only when that test file is run by itself.

## On the hosted repository

| Setting | Read by | Without it | May hold |
| --- | --- | --- | --- |
| The repository variable `CORTEX_SYNC` | The two sync [workflows](workflows.md), and `cortex status` for its schedule lines | Every sync job is skipped. | `on`, in any letter case; any other value is off. |
| The label `full-ci` | Firstmate's inherited CI, on a pull request from another repository | Only the quick jobs run on the Firstmate sync pull request, and `Full suite` fails naming the label. | A label on the pull request. |

Firstmate's own repository variables `FM_CI_SKIP_MACOS` and `FM_CI_SKIP_PUSH`, and the repository settings the sync needs, are described in [workflows](workflows.md#set-up-once-after-publication).

## Records in the repository

| Record | Read by | Holds | Owner of the format |
| --- | --- | --- | --- |
| `cortex/provenance/firstmate.json` | The doctor, the status command, the sync and the two sync workflows | `original.repository`, `original.branch`, `cortex.repository` and `cortex.branch`. A repository is `host/owner/repo`, a URL or an absolute path; GitHub is addressed only by the first two. | `cortex/bin/cortex-provenance-lib.sh` |
| `cortex/provenance/pstack.json` | The sync and the status command | What Cortex adapts from pstack, and which upstream state was detected, reviewed and integrated | [Provenance](provenance.md) |
| `cortex/provenance/pstack-inventory.json` | The status command; the sync writes it, on the proposal branch only | What changed in pstack since the last review | [Sync](sync.md#the-inventory) |
| `cortex/integration-points/<ID>` | The doctor, the sync and the tests | One upstream edit: the file, its marker, the purpose and the owning test | [The index](../README.md#integration-points) |
| `cortex/quality/rules.default` | `cortex quality floor`, and `cortex quality declared` only to validate it | The default risk rules | [Quality script](quality-script.md#rule-files) |

A Firstmate record that is missing or unusable fails the doctor's `provenance` check, shows as `broken:` in the status report and stops the sync with exit 1.

## Records Cortex keeps in a home

These are written by Cortex's own code and are not settings.

| Record | Written by | Removing it |
| --- | --- | --- |
| `state/.tool-updates-cortex` | The update notice fix | Harmless; the fix starts again from Firstmate's own record. See [update notice](update-notice.md#state). |
| `state/.cortex-error-pause` | The error pause | The next pause starts from Firstmate's fixed spacing. |
| `state/cortex-fleet-reached` | `cortex fleet status`, in the home it is run from | Only the times are lost: the next run shows each machine as never reached from this home until it answers. See [fleet](fleet.md#the-record-of-reached-machines). |
| `data/<task-id>/quality.record` and `data/<task-id>/quality/` | The [launch hook](spawn-hook.md), at a ship worker's first launch | They describe a section already in the worker's instructions; nothing reads them at a later launch. |
