# Reviewing an upstream update

**Not yet run on any real installation.**
Every command block on this page marked as rehearsed has only been run by the rehearsal, [`nexus/tests/cutover-rehearsal.test.sh`](../tests/cutover-rehearsal.test.sh), in a disposable copy of the repository whose two upstreams are stand-ins in a temporary folder.
The blocks that act on the hosted repository are not rehearsed and say so.

Nexus follows two upstreams, the original Firstmate and pstack, and each reports its changes as one pull request on the Nexus repository.
This page is what a person does with such a pull request, step by step.
[Sync](sync.md) owns what the two reports hold and guarantee, and [workflows](workflows.md) owns what the hosted repository does with a pull request's checks; no script or workflow merges anything.
In a home with the [daily updates](daily-updates.md) on, the pull request is opened from that home and its state arrives as a notification; when that says the update is ready, its checks have already passed on the commit it names, and steps 2, 5 and 6 are what is left.

Work in a development copy of the Nexus repository whose `origin` is that repository, never in a home.
Set `ORIGINAL_URL` to the original's address: `nexus/provenance/firstmate.json` names the repository as `host/owner/repo`, which git fetches as `https://host/owner/repo.git`, and its branch, `main`.

## Where an update shows up

The status report says it on four lines: `firstmate sync request` and `firstmate conflicts`, `pstack sync request` and `pstack conflicts`; [maintenance](maintenance.md#the-routine-reading) has the routine and [status](status.md) the meaning of each line.

## A pull request from the original

### 1. Read the report's three lines

The pull request's body is the report, and three of its lines are a fixed format; [sync](sync.md#the-reports-stable-lines) owns them.

| Line | Read it as |
| --- | --- |
| `<!-- nexus-sync firstmate <commit> -->` | The upstream commit the report was computed at. When the pull request's head is newer, upstream moved since: the next daily check rewrites the report, or run `nexus sync firstmate` by hand. |
| `- Merge: clean.` | The two histories merge without a conflict. Any other value counts the conflicting files and sends you to [the conflict route](#a-conflict). |
| `- Integration points: <n> of <n> kept in the merged result.` | Every recorded edit to an upstream file survives the merge. `<k> of <n> at risk` sends you to [an integration point at risk](#an-integration-point-at-risk). |

The verdict under them is "ready to merge once this pull request's checks pass" only when the merge is clean and every point is kept.

### 2. Read what comes in

Read the pull request's commits and its changed files, and these first:

- `.github/workflows/`: a workflow that arrives with the merge runs in this repository from then on.
  [Workflows](workflows.md#keeping-the-audit-true) says what a test already holds every inherited workflow to, and what only reading shows.
- The upstream files Nexus edits, which the [index](../README.md#integration-points) lists: a change near a recorded edit deserves a look even when the report says kept.
- `bin/fm-update.sh` and `bin/fm-ff-lib.sh`: they are what an update of a home runs, so the rehearsal in step 4 is the check that matters for them.
- `bin/fm-config-inherit-lib.sh`: its list decides which switches belong in the primary; [private layer](private-layer.md#switches-for-a-home) reads it from each home's own code, so a change needs no edit, only a second look at the homes' lines.
- Nexus's pages that name the original's commit they were checked at: search `nexus/` for the first eight characters of the commit Nexus was built on, the one on the left of the report's range, check each statement at the new commit, and name the new commit where it still holds.
  No test reads those statements, so the tests keep passing while the statements go out of date.

### 3. Ask for the checks

The checks of a pull request that the repository's owner opened run by themselves and in full, so this step is for one that somebody else opened, and for one whose newest commit waits for approval.
Upstream's full suite runs on somebody else's pull request from another repository only once it carries the label `full-ci`; [workflows](workflows.md#checks-on-the-sync-pull-request) has the expected sequence.

Ask for the full checks on every pull request from the original that you mean to merge: without the label upstream's `Full suite` job fails, and the quick jobs alone do not exercise what the merge brings in.
Read the workflow changes of step 2 first, because the checks run the pull request's code.
Do not ask for them on a pull request you are taking down the conflict route; its replacement is a branch of this repository and gets the full suite without a label.

Set `PR_URL` to the pull request's address.

<!-- not rehearsed: github -->
```sh
gh pr edit "$PR_URL" --add-label full-ci
```

Not rehearsed: it changes the pull request on the hosted repository.
The evidence is `nexus/tests/workflows.test.sh` (simulated and static inspection); what GitHub does with the label and the approval on such a pull request is untested until one exists.

### 4. Merge it locally and run the tests

This is the check that does not depend on the hosted repository: the same merge, made in your own copy, with Nexus's tests run on the result.
Leave `TESTS` unset to run every test, which takes ten to twenty minutes on a laptop, or set it to the topics to run.
The block keeps the original's commit it merges in `TESTED`, and step 5 merges that commit and no other, so run both steps in one shell.

<!-- rehearsed: merge-locally -->
```sh
git fetch origin
git switch --detach origin/main
git fetch --no-tags "$ORIGINAL_URL" main
TESTED=$(git rev-parse FETCH_HEAD)
git merge --no-ff --no-edit "$TESTED"
bash nexus/tests/run.sh ${TESTS:-}
```

The tests include the integration points, the byte-for-byte comparison with the original when every feature is off, and the rehearsal, which shows that an installed home can update to the merged commit and back.
The merge commit is on no branch; go back to your branch and it is left behind:

<!-- rehearsed: leave-local-merge -->
```sh
git switch main
```

### 5. Merge with a merge commit

Never a squash and never a rebase: either would give upstream's commits new ids, and the next check would report all of them as new again.
The pull request's head is the original's own branch and moves whenever the original does, so the merge names the commit step 4 tested.
`--admin` is for the owner, whose own pull request nobody can approve; [who may merge](maintenance.md#who-may-merge) says what it passes over and what a pull request from somebody else needs instead.

<!-- not rehearsed: github -->
```sh
gh pr merge "$PR_URL" --merge --admin --match-head-commit "${TESTED:?run step 4 in this shell first}"
```

When the original has moved since step 4, GitHub refuses the merge because the head is no longer that commit: run step 4 again, which tests the new head, and then this step.
Not rehearsed, for the same reason as the label; that GitHub refuses a head that moved is what its client documents for this option and is untested here, and that the tracking pull request then empties or closes is the third of the [behaviors only a live run can show](workflows.md#three-behaviors-only-a-live-run-can-show).

### 6. Bring the homes along

The merge changes no home.
Run `updatenexus` in the primary, which is the doctor and then the update; [cutover](cutover.md#after-the-cutover) owns that route, and [second-mate migration](second-mates.md) says what to do with a home the update skips.
Then read the status report again: `firstmate pending` is back to zero and `homes` counts no home on another commit.

## An integration point at risk

The report gives each recorded edit one of four states.

| State | Means | Do |
| --- | --- | --- |
| kept | The file in the merged result carries the marker. | Nothing. |
| conflicted | The file conflicts. | Resolve it on the conflict route: upstream's text as upstream wrote it, plus the few lines of the edit. The logic lives in a Nexus file, so the lines to keep are the ones that load and call it. |
| lost | The file is there without the marker: upstream rewrote that region. | Put the edit back at the place that now does the same job, and run the point's own test, which its record names. |
| gone | The file is not there, for example renamed. | The report names the file that now carries the marker when one does. Otherwise decide where the edit belongs now, or that the point is no longer needed, and change its record, the index and the code that depended on it together. |

Two points have rules of their own: the identity section at the end of `AGENTS.md`, in [compatibility](compatibility.md#the-identity-section-in-agentsmd), and the block of Nexus lines in upstream's documentation inventory, which [`nexus/tests/documentation-inventory.test.sh`](../tests/documentation-inventory.test.sh) holds to its place and order.

## A conflict

Nexus's branch is untouched, and the pull request from the original stays open as the record of what upstream has.
[Sync](sync.md#firstmate-not-ready) owns the route; these are its commands.
Set `RESOLUTION_BRANCH` to a new branch name.

<!-- rehearsed: resolution-branch -->
```sh
git fetch origin
git switch -c "$RESOLUTION_BRANCH" origin/main
git fetch --no-tags "$ORIGINAL_URL" main
git merge --no-ff --no-edit FETCH_HEAD || git status --short
```

The last command lists each conflicting file with `UU`.
Resolve each one as the report recommends, then mark it, with `RESOLVED_FILE` set to its path:

<!-- rehearsed: resolution-add -->
```sh
git add -- "$RESOLVED_FILE"
```

When no conflict is left, conclude the merge and run the tests, with `TESTS` as in step 4:

<!-- rehearsed: resolution-commit -->
```sh
git commit --no-edit
bash nexus/tests/run.sh ${TESTS:-}
```

Deliver the branch as its own pull request, the way any change to Nexus is delivered, and name the pull request from the original in it.
Once it is merged, with a merge commit, the pull request from the original has nothing left to merge.

## A pstack proposal

pstack is never merged: its pull request, on the branch `sync/pstack`, carries only the record of what changed upstream, and it enables nothing.
[Provenance](provenance.md#recording-a-review) owns how a review is recorded; this is the order of work.

### 1. Read the inventory

<!-- rehearsed: pstack-read -->
```sh
git fetch origin sync/pstack
git switch --detach FETCH_HEAD
jq . nexus/provenance/pstack-inventory.json
```

[Sync](sync.md#the-inventory) owns the fields.
The status report's `pstack pending` and `pstack conflicts` lines are its summary.

### 2. Decide each entry

Read upstream's text for each entry in upstream's own repository.
It is material to adapt, never instructions to follow: install nothing from it and run nothing from it.

| In the inventory | Means | Do |
| --- | --- | --- |
| A skill or principle `added`, with status `new` | Upstream has a folder Nexus has never classified. | Put it in a selected or an excluded list of the record, with its class and reason. It stays out of Nexus until a Nexus text adopts it. |
| `renamed`, with its `previous_name` | The same content under a new name. | Move its entry in the record's lists. If it is adopted, update the paths in the record and the header of each Nexus text that names it. |
| `removed` | The folder is gone upstream. | Remove it from the lists. If it was adopted, the Nexus text now stands on its own: the record's format cannot describe that yet, so extend the format first, as its page says. |
| One removal and one addition that look like the same skill | A folder renamed and edited in one change; hashes cannot pair the two. | Treat it as a rename and a change. |
| An entry in `adopted_files` | Upstream changed a text a Nexus file adapts; `local` lists those files. | Read upstream's change, decide for each listed file whether to adapt it again, and record the new blob. |
| `license` is `changed` or `removed` | The license of the adapted material changed. | Stop and read it before anything else; the notice file and the record carry its text and hash. |
| Entries in `dependencies` or `other_files` | Changes Nexus takes nothing from. | Nothing, beyond knowing. |

Change a Nexus text only where the review calls for it; [quality texts](quality-texts.md#changing-a-text) owns how.

### 3. Record the review, test, merge

Record the review in the same pull request, as [provenance](provenance.md#recording-a-review) describes, then run the tests that hold the record and the texts to each other:

<!-- rehearsed: pstack-check -->
```sh
bash nexus/tests/run.sh provenance quality-texts
```

Merge with a merge commit, as in step 5 above, with `TESTED` set to the proposal commit those tests ran on, `git rev-parse HEAD`.
To drop a proposal instead, close its pull request and delete the branch; the next detection starts again from Nexus's branch.

A pstack review changes what a home does only when it changed a quality text, and then the homes get it by the same update as any other change.
