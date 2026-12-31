# What still awaits publication, activation or approval

Nexus is built so that nothing reaches a hosted repository, a home or a pipeline without a person's word.
This page is the checklist of those words: what has to be decided or checked before the code is published, at each activation step, and every time after, and which statements in these pages stay unconfirmed until something real has run.
It names kinds of decision and never one installation's answers.

## The list for one installation is private

The real list names homes, paths, an order and its owner's answers, so it belongs in the installation's private records and never in this repository; the [publish check](private-layer.md#four-layers-that-keep-private-material-out-of-public-history) refuses a commit that carries a private word.
Keep it as one line per item, each marked as one of three kinds:

- a decision, which only the owner takes;
- an action, which the operator performs once the owner has said so, with its exact command;
- a check, which reads something back and changes nothing.

An item is closed by the owner's recorded answer or by the check's output, not by time passing.

## Before anything is published

| Kind | Item | Where |
| --- | --- | --- |
| Decision | The commits to publish, read by the owner. Local history is not pushed as it stands: only what was reviewed goes out. | - |
| Check | The publish check passes over exactly those commits, with the private deny list and again with the public rules. | [Private layer](private-layer.md#four-layers-that-keep-private-material-out-of-public-history) |
| Check | The whole test suite passes on the commit to publish, and the rehearsal with it. | [Maintenance](maintenance.md#running-the-rehearsal-again) |
| Decision | Any standing rule of the installation that forbids a push or a pull request to this repository is narrowed by the owner, for the Nexus repository only. The original stays out of reach: no Nexus part pushes to it or opens a pull request on it. | - |
| Action | The development copy gets its first remote, the Nexus repository, and the pre-push hook is installed there before the first push. | [Private layer](private-layer.md#installing-the-pre-push-hook) |
| Action | The settings of the hosted repository: workflows may write nothing, merge commits only, the rule on `main` with the owner's name in `.github/CODEOWNERS`, the label for upstream's full checks. | [Workflows](workflows.md#set-up-once-after-publication), steps 1 to 4 |
| Decision | Secret scanning and push protection on the hosted repository, which only its owner can enable. | [Private layer](private-layer.md#four-layers-that-keep-private-material-out-of-public-history) |
| Action | The first push, by the owner or on the owner's word. | - |

## At activation

Each row is one step of [installation and activation](activation.md), which has the check before, the command and the way back.

| Kind | Item | Step |
| --- | --- | --- |
| Decision | The moment of the cutover: it moves the primary and every local second-mate home in one pass and restarts the second mates that are running. | 2 |
| Decision | What to do first with a home that is behind, has commits of its own, is in the middle of a task or sits on another machine. | [Second-mate migration](second-mates.md) |
| Decision | The name of the launcher link, normally `nexus`, or another where a program already answers to that one. | 3 |
| Decision | Where the private folder lives, whether it gets a private backup remote, and which home gets which private skill. | 4 |
| Decision | Any private text that steers production work, read by the owner before a home is linked to it. | 4 |
| Decision | Which home, then which project, leaves quality mode `off`, and when. | 5 |
| Action | Before a home leaves `off`: the text paths of each project that keeps behavior in text go into the private folder's `quality-rules`, and whoever writes that home's task instructions knows the `Quality:` line every ship launch then needs. | 5 |
| Decision | Which switches each home gets. Two of them may share a home only on code that carries the change the switch command checks for. | 6 |
| Action | The switch command's dry run for one home, then its apply, on the owner's word for that home. | 6 |
| Decision | Turning the two daily sync workflows on, for an installation whose primary home does not check by itself. | 7 |
| Decision | Whether the validation pipeline gets path-scoped review instructions, and who answers the runs they stop. | 8 |
| Decision | Turning the daily updates on in the primary home, which then opens the sync pull requests under its owner's sign-in and installs new versions of the axi tools. | 9 |
| Check | After every step: the doctor and the status report, and the watching the step names for the one home that went first. | Each step |

Firstmate's own per-home settings are outside this list, but activation is a natural moment to decide them; its configuration reference owns them.

## Every time after

These never become automatic; [responsibilities](responsibilities.md) lists what is enforced by code and what is advice.

| Kind | Item | Where |
| --- | --- | --- |
| Decision | Merging a sync pull request from the original, after its checks and the local merge. | [Upstream review](upstream-review.md) |
| Decision | Classifying what a pstack proposal lists, and recording the review; the sync never marks anything reviewed or integrated. | [Provenance](provenance.md#recording-a-review) |
| Decision | Merging any other change to Nexus. No workflow merges, the validation pipeline stays the only reviewer, and nothing merges without the owner. | [Maintenance](maintenance.md#who-may-merge) |
| Action | Updating the homes after a merge, with `updatenexus` in the primary. | [Cutover](cutover.md#after-the-cutover) |
| Decision | Removing anything a step moved aside or kept, such as a branch that holds a home's own commits. | [Second-mate migration](second-mates.md#a-home-that-has-diverged) |
| Decision | Leaving Nexus. | [Cutover](cutover.md#leave-nexus) |

## What only a real run can confirm

Each of these is stated in its page as untested, or as tested only against stand-ins.
The first real run is the test, so read the result then and correct the page if it differs.

| Statement | Evidence today | Confirmed by | Where |
| --- | --- | --- | --- |
| The steps of the runbook pages work on a real installation. | The rehearsal, on a disposable installation (simulated test). | The first cutover and each activation step. | [Activation](activation.md) |
| The updater restarts running second mates and each picks its work up again. | Upstream's own procedure; the rehearsal has no live session (untested here). | The first update with second mates running. | [Cutover](cutover.md#what-the-rehearsal-shows-and-what-it-cannot) |
| Renaming the herdr workspaces of a running installation loses no session. | Real herdr and real launches in an isolated session, with disposable homes and a sleeping shell for the agent (live test). | The first home renamed on a real installation. | [Second-mate migration](second-mates.md#the-names-herdr-shows) |
| A second-mate home on another machine follows an update. | Not rehearsed (untested). | The first such home. | [Second-mate migration](second-mates.md#a-home-on-another-machine) |
| The hosted repository takes the two pull requests a primary home opens, and runs their checks at once. | It refused the first request, from a workflow (live test); the corrected request is tested against stand-ins (simulated test). | The first run of a home's daily updates when the original has something new. | [Workflows](workflows.md#what-the-first-runs-showed) |
| Every kind of Claude Code plugin is compared rightly. | The format of its lists, seen for a plugin with a version and one pinned to a commit (live test); the comparison, against such lists (simulated test). | The first newer version of an installed plugin. | [Daily updates](daily-updates.md) |
| The owner's `gh pr merge --admin` passes the rule on `main`, and nothing else does. | The rule as read on the repository (live test), and GitHub's documentation (untested). | The first merge of a sync pull request. | [Maintenance](maintenance.md#who-may-merge) |
| The rule on `main` stops a fork sync from moving it. | GitHub's documentation (untested). | Reading the rule on the repository. | [Workflows](workflows.md#set-up-once-after-publication) |
| Every line of the status report reads GitHub's real answers. | Stand-in answers that follow GitHub's documentation (simulated test). | The first report after publication. | [Status](status.md#tests) |
| The review instructions load in the pipeline's shared settings and stop the runs they should. | A trial in a separate instance of the pipeline, at one version (live test, on a throwaway repository). | The first real runs after step 8. | [Activation](activation.md#step-8-optional-review-instructions-for-the-validation-pipeline) |
| A real sign-in failure is recognized, and an error-ended turn is given another turn, on the installed Claude Code. | Tests that simulate the hook (simulated test); the release's documentation (static inspection). | The first real error episode in a home that has the switch. | [Error pause](error-pause.md) |
| The three other errors that need a person, `oauth_org_not_allowed`, `account_on_hold` and `cloud_credential_error`, reach the hook under those values, and each gets the ceiling and its own line. | Tests that write the hook's input themselves (simulated test); Claude Code's hook documentation and error reference (static inspection). None of the values was seen in a real hook input. | The first real occurrence of each in a home that has the switch. | [Error pause](error-pause.md#errors-that-need-a-person) |
| In a home with both `config/nexus-error-pause` and Firstmate's `config/supervision-handoff-ack`, the hand-back's ring comes no sooner than the paused retry was due, and still comes when a retry starts no turn. | The real hook, supervision host, hand-back owner and watcher with a stand-in session and pane, at four seconds for Firstmate's five minutes (simulated test). No home has run with both switches, and what Claude Code does with a ring typed into a session whose turn just failed was not observed. | The first error episode in a home that has both switches. | [Error pause](error-pause.md#with-firstmates-acknowledged-hand-back) |
| A pause that spans a system sleep still ends when due. | The wait is the hook's own `sleep` for the seconds that remain, and what a system sleep does to it was never observed (untested assumption); Firstmate's fixed pause rests on the same wait. | The first system sleep during a pause in a home that has the switch. | [Error pause](error-pause.md) |
| A worker acts on the quality section it is given. | Tests of what the launch writes (automated test); no worker is started. | The first real tasks of the home that leaves `off` first. | [Launch hook](spawn-hook.md) |
| A supervising session writes the `Quality:` line a ship launch needs, at a level that fits the task. | The launch stops without the line and prints its format (automated test); no session has written one (untested assumption). | The first launches of the home that leaves `off` first. | [Launch hook](spawn-hook.md#the-level-line) |
| The agent program lists a private skill whose folder is a link to a place outside the home. | The file is readable at the linked path (simulated test); no session was started (untested assumption). | Opening the skill in the first home linked. | [Activation](activation.md#step-4-give-a-home-the-private-layer) |
| What the parts that meet a harness do in a real session of Claude Code, Pi or the Codex CLI, claim by claim in that page's tables. | Reading of the code and of upstream's adapter documents, and tests against stand-ins, as each cell there says (static inspection, simulated test, untested assumption); the launcher and the Protoss screen were seen in real sessions of Pi, with fixed answers in place of a model (live test). | One run for each open claim, as that page lists them, recorded there as a live run. | [Harnesses](harnesses.md#what-would-turn-each-open-claim-into-a-tested-one) |
| What `nexus fleet status` assumes about a real second machine, point by point in that page's list. | The real scripts against a stand-in for `ssh` and for the far machine's server (simulated test), and the gate with upstream's real views on one machine (automated test); no machine was contacted. | One trial between two real machines, with a disposable account and home, before a real machine is listed. | [Fleet](fleet.md#what-a-real-two-machine-trial-has-to-show) |
