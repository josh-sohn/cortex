# GitHub workflows

Nexus adds three workflow files to the three it inherits from Firstmate.
This page owns what each Nexus workflow may touch, the audit of the inherited ones, what the repository's owner sets up once, what GitHub's rules for forks mean in practice, and what to do when a run fails.
[sync.md](sync.md) owns what the sync script reads, writes and guarantees, and how a person reviews an update.

The two sync workflows first ran on GitHub on 2026-12-31, and Nexus CI runs there on every pull request; [what the first runs showed](#what-the-first-runs-showed) lists what is now known.
Every other statement about GitHub's behavior is either quoted from GitHub's documentation as read in December 2026, or marked as untested.
"What is checked, and how" at the end says which statements a test backs.

## The three Nexus workflows

| File | Starts | Token permissions | Runs | May change |
| --- | --- | --- | --- | --- |
| [`nexus-sync-firstmate.yml`](../../.github/workflows/nexus-sync-firstmate.yml) | Daily, and by hand | `contents: read`, `pull-requests: write` | `nexus/bin/nexus-sync.sh firstmate` | One pull request on this repository: it opens it, or rewrites its body. Nothing else. |
| [`nexus-sync-pstack.yml`](../../.github/workflows/nexus-sync-pstack.yml) | Daily, and by hand | `contents: write`, `pull-requests: write` | `nexus/bin/nexus-sync.sh pstack` | The branch `sync/pstack` of this repository, and one pull request for it. Nothing else. |
| [`nexus-ci.yml`](../../.github/workflows/nexus-ci.yml) | Every pull request into `main`, every push to `main` | `contents: read` | ShellCheck over `nexus/`, every Nexus test through `nexus/tests/run.sh`, the public rules of the publish check | Nothing. |

The two sync workflows are separate files with separate concurrency groups, and neither waits for, calls or reads anything from the other.
A failure of one therefore cannot stop or delay the other.
Each allows one run at a time, so two runs can never both open the same pull request.

### Who opens the pull request

The daily check needs one opener, and there are two:

- **The primary home**, with the [daily updates](daily-updates.md) on: `nexus sync` runs there under a person's own GitHub sign-in.
  The checks of a pull request that person opens run at once, and upstream's CI runs its full suite without a label when that person owns the repository.
  This is the way to use where a primary home runs every day, with `NEXUS_SYNC` left unset or deleted.
- **The two workflows here**, for a repository without such a home.
  GitHub holds the checks of a pull request the built-in token opens until a person approves them, as [its rules](#what-githubs-rules-mean-here) say, so each one needs a person before anything is known about it.

With both on nothing breaks, because each finds the other's pull request and keeps it, but a request the workflow opened first has its checks held.

### Rules they keep

- **Off until switched on.**
  Each sync job runs only when the repository variable `NEXUS_SYNC` is `on`, in any letter case: "GitHub ignores case when comparing strings."
  With the variable unset the job is skipped, no runner starts, and the run's title says the variable is not on.
  The files therefore do nothing in a fork that copied them.
- **No secret.**
  The only credential is the token GitHub creates for each run.
  It expires when the job ends, and its permissions are limited to this repository.
- **Least permission.**
  Each workflow grants nothing by default, and each job names exactly the permissions in the table.
- **No upstream code where a token can write.**
  A job that can write starts only from the schedule or by hand, never from a pull request or any other outside event.
  It refuses to start from any branch but the default one, checks out only this repository, and runs only the sync script from that checkout.
  The script fetches the original as git objects and reads pstack as hashes; it checks out and executes neither.
  Once the owner merges a sync pull request, upstream's commits are part of the default branch and are no longer incoming code.
- **This repository only.**
  A sync step first compares the repository it runs in with the one `nexus/provenance/firstmate.json` names as Nexus, and stops when they differ.
  The script itself refuses a record that names the original as Nexus.
  The original repository and pstack's are only ever fetched from: no pull request, push or other write is addressed to either.
- **No pasted expressions.**
  No script in these files contains a `${{ }}` expression; values reach a script as environment variables.
- **Pinned action.**
  The only action used is GitHub's own checkout action, pinned to a full commit id.
  The workflow linter checks an action's inputs only for a version tag it knows, so the test checks the inputs of each checkout instead.
- **No model.**
  Detection is git and hash comparison, so a routine check costs no model tokens.

Only the pstack job keeps the token in git's configuration, because only it pushes.
The firstmate job has no permission to push at all, which is why it reports through a pull request whose head is the original's own branch.

### What Nexus CI checks

- `lint` runs ShellCheck, at the version upstream pins, on every tracked file under `nexus/` that is named `*.sh` or starts with a `sh` or `bash` interpreter line.
- `tests` runs `bash nexus/tests/run.sh`, the one owner of running every `nexus/tests/*.test.sh`: it continues after a failure, and the job fails when any test failed or none was found.
  The runner's report goes to the log and the job summary, and each failed test file is an error annotation.
  It sets `NEXUS_TEST_REQUIRE_TOOLS=1`, so a test that would skip a case for a missing linter fails instead.
  One case does not run there: the rehearsal's case that takes a worker copy from the pool needs the pool tool, `treehouse`, which the job does not install, so that case is skipped.
  The runner counts a skipped case apart from the cases that ran, so the report says `1 skipped` beside that file and in the total.
- `publish-check` runs the publish check with its public rules over the commits the change adds.
  It fetches the original's branch first and leaves that history out, because upstream's own commits are already public.
  Without that, a sync pull request would be refused for upstream's own test fixtures.

On a pull request from another repository, which includes the Firstmate sync pull request, these jobs run that pull request's code.
That is safe only because they are read-only and the repository stores no secret; keep both true.

## The inherited workflows

Audited at the original's commit `9fdf7b98`, by reading the files.

| Workflow | Starts | Token permissions | Secrets | Code from outside the repository | In this repository | Decision |
| --- | --- | --- | --- | --- | --- | --- |
| `ci.yml` | Pushes to `main`; pull requests into `main` when opened, updated, reopened or labeled | `contents: read` for every job | None | GitHub's own actions at a version tag; tools downloaded by `bin/fm-install-*.sh` with pinned checksums; two npm packages and their dependencies at the versions and checksums of the lockfile under `.github/ci-npm/` | About 32 jobs for each run, one of them on macOS. A pull request from another repository, by an author without write access, gets only two quick jobs until it carries the label `full-ci`, and the job `Full suite` fails until then. | Keep unchanged. |
| `no-mistakes-required.yml` | Pull requests into `main` when opened, edited, updated or reopened | `contents: read`, `pull-requests: read` | None | One third-party action, pinned to a full commit id | Fails every pull request that was not raised through the no-mistakes pipeline. It skips a pull request whose author is the Actions bot, so it skips both sync pull requests. It exempts the upstream owner's account by name, which matters here only if that account opens a pull request. | Keep unchanged. |
| `windows-herdr-spike.yml` | By hand only | `contents: read` | None | GitHub's own actions at a version tag; an installer script fetched from the web and run as is; a package from Chocolatey | Never starts by itself. Only a person with write access can start it. | Leave it alone and do not start it. |

None of the three starts on an event that hands a write token or a secret to code from a pull request.
None is edited in Nexus, so upstream's changes to them merge without conflict.

Two repository variables, both upstream's, reduce the cost of `ci.yml` without an edit: `FM_CI_SKIP_MACOS=1` skips the macOS job and `FM_CI_SKIP_PUSH=1` skips the run on pushes to `main`.

### Keeping the audit true

Upstream changes its workflows often, and a merged sync pull request brings those changes in.
An audit that is only a table would be out of date after the first merge.
`nexus/tests/workflows.test.sh` therefore holds every workflow file that is not Nexus's to one rule, on every pull request: no job may hold a write permission, every job's permissions must be stated rather than left to the repository's default, no secret may be referenced, and any action that is not GitHub's own must be pinned to a full commit id.
A workflow that arrives or changes in a sync and breaks the rule turns the `tests` job of that pull request red and names the file and the reason.
A person then reads the workflow and decides.
The test has no list of exceptions; the first workflow that needs one is the moment to add it, with its reason, in the pull request that takes the change in.

The rule does not see what a read-only workflow does with its runner time, so read the `.github/workflows/` part of a sync pull request before merging it.
The same applies before pushing any branch that contains unmerged upstream commits to this repository: a workflow file on a branch of this repository runs with the permissions it asks for.

## Set up once, after publication

These are the owner's steps; no workflow or script performs them.
In a clone of a fork, `gh` can take the parent repository as its target, so every command below names the repository.
Replace `<owner>/<repo>` with the Nexus repository.

1. **Let workflows open pull requests, and keep the default token read-only.**
   In Settings, Actions, General, Workflow permissions: choose "Read repository contents and packages permissions" and tick "Allow GitHub Actions to create and approve pull requests".
   GitHub's documentation: "By default, when you create a new repository in your personal account, workflows are not allowed to create or approve pull requests."
   Without this, both sync workflows fail when they try to open their pull request.
   The setting also lets a workflow approve a pull request; only the two sync jobs hold `pull-requests: write`, and the script they run never approves or merges.
2. **Allow merge commits only.**
   `gh repo edit <owner>/<repo> --enable-merge-commit --enable-squash-merge=false --enable-rebase-merge=false`
   A squash or a rebase would give upstream's commits new ids, so the next check would report all of them as new again.
3. **Protect `main`.**
   Add a rule for the branch `main` only: require a pull request before merging, and block force pushes and deletion.
   The rule is there to keep GitHub's "Sync fork" button and `gh repo sync` from moving `main` directly; whether it stops both is untested until it is read on the repository.
   Do not include `sync/pstack` in the rule; the pstack job must be able to push it.
   Requiring status checks is optional and has a consequence described under "Checks on the sync pull request".
4. **Create the label `full-ci`** if the repository does not have it: `gh label create full-ci --repo <owner>/<repo>`.
   Upstream's CI runs its full suite on a pull request from another repository only once that label is on it.
5. **Enable the two scheduled workflows.**
   `gh workflow enable nexus-sync-firstmate.yml --repo <owner>/<repo>` and the same for `nexus-sync-pstack.yml`.
   `gh workflow list --all --repo <owner>/<repo>` shows each workflow's state.
6. **Switch the sync on**, unless a primary home does it: `gh variable set NEXUS_SYNC --body on --repo <owner>/<repo>`.
   `gh variable delete NEXUS_SYNC --repo <owner>/<repo>` switches it off again; so does any other value.
7. **Run each sync workflow once by hand** and read its result, as described next.
   For the Firstmate workflow this is also the test of the behaviors under "Three behaviors only a live run can show".

## Running one by hand

- On GitHub: `gh workflow run nexus-sync-firstmate.yml --repo <owner>/<repo>`, or "Run workflow" on the workflow's page under Actions.
  Start it from the default branch; a run started from another branch refuses.
  `gh run list --workflow nexus-sync-firstmate.yml --repo <owner>/<repo> --limit 1` shows the run, and its summary page shows the script's result line.
- A failed run can be started again with `gh run rerun <run-id> --failed --repo <owner>/<repo>`.
- On a machine: `bash nexus/bin/nexus-sync.sh firstmate` or `pstack`, in a full clone of the Nexus repository whose local default branch is up to date, with `gh` signed in as someone who may open pull requests there.
  The pull request is then yours, not the Actions bot's, so the inherited `Require no-mistakes` check applies to it and, as that workflow reads, fails, unless that workflow is disabled in the repository.
- Nexus CI has no manual trigger; it runs on pull requests and on pushes to `main`.

## What GitHub's rules mean here

- "When a public repository is forked, scheduled workflows are disabled by default."
  Publishing the files does not start the schedule; step 5 does.
- "In a public repository, scheduled workflows are automatically disabled when no repository activity has occurred in 60 days."
  A repository that neither merges nor commits for two months stops checking, silently.
  Step 5's command enables a workflow again, and `gh workflow list --all` shows which are disabled.
- "Scheduled workflows will only run on the default branch."
  A change to a sync workflow takes effect only once it is on `main`.
- "The `schedule` event can be delayed during periods of high loads of GitHub Actions workflow runs."
  "High load times include the start of every hour."
  Hence a minute away from the top of the hour; a run may still start late.
  The `cron` line in each file is the time, in UTC.
- "Events triggered by the `GITHUB_TOKEN` will not create a new workflow run", with the exception that "when a workflow using `GITHUB_TOKEN` creates or updates a pull request, the resulting `pull_request` event creates workflow runs in an approval-required state."
  The checks on a sync pull request therefore wait for a person with write access to approve them.
- "The `GITHUB_TOKEN` has read-only permissions in pull requests from forked repositories."
  The Firstmate sync pull request comes from another repository, so its checks should not be able to write anything here, whatever their workflow files ask for.
  The rule is written for forks; that it holds for a pull request whose head is the parent repository is part of the second behavior below.
- The permissions a workflow can give the built-in token include none for workflow files, and GitHub's documentation tells an app that needs to "access or edit Actions files in the `.github/workflows` directory" to "request the "Workflows" repository permission".
  So no job can be given the right to push a change to a workflow file, and a push of upstream's commits would be refused on any day upstream changed one; that conclusion is drawn from the documentation and is untested.
  This is why no Nexus workflow pushes upstream's commits anywhere.

### Checks on the sync pull request

For a pull request the Firstmate workflow opened; untested until one exists, and built from the rules above.
One that a primary home opened starts at step 2's checks, with nothing to approve and no label, which is untested as well.

1. The firstmate workflow opens the pull request, and its checks wait for approval.
2. A person approves them.
   Nexus CI and upstream's two quick jobs run; upstream's `Full suite` job fails, naming the label.
3. A person adds the label `full-ci`, which starts upstream's full suite.
4. `Require no-mistakes` reports its job as skipped, because the Actions bot is the author.
5. When upstream's branch moves, GitHub moves the pull request and its checks start again; they may wait for approval again.

The pstack proposal's branch is this repository's own, so upstream's CI runs its full suite on it without the label; its checks wait for the same approval.

If the rule for `main` requires status checks, a sync pull request whose checks never ran cannot be merged without an administrator's override.
That is the safe direction, and it sends the update down the "not ready" route in [sync.md](sync.md), which works without any of this.

## What the first runs showed

Both sync workflows were started by hand on 2026-12-31, from the commit `77b0bef0` (live test).

- With `NEXUS_SYNC` unset both jobs were skipped and the titles said why; with it `on` both ran.
- The pstack job's token had exactly the two write permissions it asks for and read access to the metadata, and the job ended well with `nothing new`.
- The Firstmate job read both repositories, computed its report, and was refused at its last step: `cannot open a pull request ...: Validation Failed (HTTP 422)`.
  The request left out `maintainer_can_modify`, which GitHub then takes as true.
  Granting that needs the right to push to the head's repository, here the original, which neither the token nor a person outside the original has; other projects report the same refusal under the name `fork_collab` (static inspection: the refused run printed no reason, because the script dropped it).
  The script now sends `false`, and prints every reason GitHub gives.
- Nexus CI and upstream's CI have run on pull requests from this repository's own branches and passed.

Still untested: that GitHub accepts the corrected request, from the workflow or from a home, that a proposal for pstack can be pushed and opened, and the second and third behavior below.

## Three behaviors only a live run can show

The design rests on three things GitHub's documentation does not settle.
Each has a fallback, and none can damage the repository when it fails, because no workflow merges, the firstmate job cannot push, and merging is always a person's act.

### 1. The built-in token can open a pull request whose head is the original's branch

The first run failed here, by all signs for the reason above; that the corrected request passes is untested.

- If it fails: the firstmate run fails with `nexus-sync firstmate: cannot open a pull request on <repository>: <GitHub's reason>`, in the log, as the run's error, and in its summary.
  First rule out step 1 of the setup: there, GitHub's reason is "GitHub Actions is not permitted to create or approve pull requests".
- What stays true: nothing was pushed, and nothing was changed.
  The failed run each day is the signal that upstream has something new, and its summary holds the whole report the script computed before the request.
- Fallback: take upstream's commits in by the "not ready" route in [sync.md](sync.md): a branch from `main` with upstream's tip merged in, tested, and delivered as its own pull request the normal way.
  After that merge the daily run reports nothing new until upstream moves again.
- The better way where a primary home runs every day: the [daily updates](daily-updates.md), which open the same pull request under a person's own sign-in.
- Not built: a mode in which the script only reports and opens nothing.
  If this behavior fails for good, the report still reaches each run's summary, but every daily run ends as a failure; such a mode would make it a plain report.

### 2. Checks on that pull request run read-only after one approval, and again when the original's branch moves

- If checks never start: the pull request shows none, and the report's verdict "ready to merge once this pull request's checks pass" has not been met.
  Do not merge it.
  Closing and reopening the pull request by hand, or adding the label, are events from a person and start runs without the restriction on the token's own events.
- If checks do not start again after upstream moves: GitHub shows checks for the head commit, so the new head shows none.
  The same two actions apply.
- If a check's token turns out to hold more than read access: GitHub prints the token's permissions at the top of each job's log, under "Set up job".
  Switch `NEXUS_SYNC` off and use the route on a machine only.
  The repository stores no secret, so even then there is none to take.
- Fallback in every case: the "not ready" route, where the branch is this repository's own and its checks run as for any pull request.

### 3. After a resolution pull request merges, the tracking one shows only newer commits, or closes as merged

- If the tracking pull request stays open and stale: it is harmless, since everything in it is already in `main`, but its report is old, because the script rewrites a report only when upstream moves.
  Close it by hand.
  The next run opens a new one when upstream has something new.
- If two end up open: the script refuses to choose, and its message names both.
  Close all but one.
- Merge commits are what make this work at all: with a squash, upstream's commits would never be in `main`, and the tracking pull request would never empty.

## When a run fails

A failed sync run shows one line three times: in the log, as the run's error annotation, and in the run's summary.
The line is the script's own, and [sync.md](sync.md) owns its meanings; "Exit codes" there says what a failure leaves behind.
The step names a file in `NEXUS_SYNC_REPORT`, so a run that failed after the script computed its report, for example because GitHub refused the pull request, also has that whole report in its summary, under the line; [sync.md](sync.md#the-report-file) says when the script writes it.
This table adds the causes that lie in the repository's settings or in the workflow.

| What you see | Cause | What to do |
| --- | --- | --- |
| The run is listed as skipped, and its title ends in "off: repository variable NEXUS_SYNC is not on" | The variable is unset or has another value | Step 6 of the setup, when you mean to switch it on. |
| No run at the scheduled time | The workflow is disabled, as in every new fork and after 60 quiet days | Step 5 of the setup. |
| `Start this workflow from <branch>, not from <other>` | The run was started by hand from another branch | Start it from the default branch. |
| `... names '<x>' as the Nexus repository, but this run is in <y>` | The provenance record does not name the repository the workflow runs in | In a fork that should not sync, delete the variable. In the Nexus repository, correct the record. |
| `cannot fetch ...` | The original, or pstack's repository, could not be reached | Nothing; the next daily run tries again, or run it again by hand. |
| `cannot list the pull requests of ...` | GitHub refused or dropped a read | As above. |
| `cannot open a pull request ...` with "not permitted to create or approve pull requests" | Step 1 of the setup has not been done | Do it, then run again. |
| `cannot open a pull request ...` with `Fork collab can't be granted by someone without permission` | A copy of the script from before the correction above | Update it. |
| `cannot open a pull request ...` with another reason, in the firstmate run | The first behavior above | Its fallback. |
| `cannot push branch sync/pstack ...` | The rule for `main` also covers `sync/pstack`, or the token was denied `contents: write` | Take `sync/pstack` out of the rule; check the workflow permissions setting. |
| `...; branch sync/pstack is back as it was` | The pstack pull request was refused after the push, and the script undid its push | Fix the cause the line names, then run again. |
| `...; putting branch sync/pstack back also failed` | As above, and the undo failed too | Nothing is lost: the branch holds the detection commit, and the next run opens the pull request for it. |
| `N open pull requests ... close all but one` | Someone opened a second pull request with the same head and base | Close the extra ones. |
| `this clone has no local branch <name>` | The repository's default branch is not the branch the record names as Nexus's | Make the two agree. |

A run that reports conflicts is not a failure.
It exits 0, and its line says "not ready".

## What is checked, and how

`bash nexus/tests/workflows.test.sh` runs offline and labels each case.

| Statement | Evidence |
| --- | --- |
| The three files are well-formed YAML with the expected structure | Automated: parsed by a YAML parser. |
| They are valid workflow files by GitHub's schema, expression syntax and context rules | Automated where actionlint at upstream's pinned version is installed, through `bin/fm-lint-workflows.sh`. Nexus CI installs it and requires the case; elsewhere the case is skipped and says so. |
| Every script in them parses and is ShellCheck clean | Automated, with the same proviso for ShellCheck. |
| Schedule and manual trigger only, daily, off the hour; different groups; exact permissions; no secret; pinned action and its inputs; one checkout of this repository; full history where a job reads it; token kept only where a push needs it; timeouts | Static inspection of the parsed files. |
| A sync job is skipped unless `NEXUS_SYNC` is `on`; a run from another branch is refused; Nexus CI's groups | Simulated: the conditions are resolved by the test's own evaluator of GitHub's expression language, not by GitHub. |
| A sync step reports the result, fails with the script's line and exit status, adds the report the script computed before failing, and refuses another repository | Simulated: the step's script is run under the runner's shell options with the sync script replaced by a stand-in, and once with the real script against stand-in repositories and a stand-in for GitHub. |
| The Nexus CI steps select the right files, tests and commit ranges | Simulated in the same way. |
| The inherited workflows are read-only, secret-free and pin third-party actions | Static inspection of the parsed files, on every run. |
| GitHub accepts the files, honors the variable and grants the pstack job the listed permissions | Live test: [the first runs](#what-the-first-runs-showed). |
| GitHub opens the pull requests and runs their checks as described | Untested. |
