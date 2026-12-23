# Upstream sync

[`cortex/bin/cortex-sync.sh`](../bin/cortex-sync.sh) finds what changed in the two upstreams Cortex follows and reports it as a pull request on the Cortex repository.
It has one subcommand per upstream, `firstmate` and `pstack`, and the two share no state, so one failing never stops the other.
Detection is git and hash comparison only: no model is called and no upstream code is run.
The script's header and `--help` own its usage; this page owns what each subcommand reads, writes and guarantees, the inventory format, and how a person reviews an update.

## Addresses

Both subcommands read the Cortex repository's address and branch from `cortex/provenance/firstmate.json` (`cortex.repository` and `cortex.branch`).
`firstmate` also reads the original's (`original.repository` and `original.branch`).
`pstack` reads pstack's repository and directory from [`cortex/provenance/pstack.json`](../provenance/pstack.json) on Cortex's branch.
A repository is written `host/owner/repo` or `https://host/owner/repo`.
Git fetches it as `https://host/owner/repo.git`, and GitHub requests go to `repos/owner/repo`.
No address is ever taken from a git remote, so a clone whose `origin` or `upstream` points elsewhere changes nothing.
A record that names the original as the Cortex repository, or the Cortex repository as pstack's, is refused before anything is fetched.
The variable `CORTEX_SYNC_FIRSTMATE_RECORD` names another Firstmate record to read instead.

## Where it runs

It runs in a full clone of the Cortex repository, normally the scheduled workflow's checkout, and compares against that clone's local branch named by `cortex.branch`.
A shallow clone is refused, because the comparison needs the whole history.
The clone's working tree, index, branches and configuration are never changed.
The run writes only new git objects and temporary refs under `refs/cortex-sync/` there, and removes the refs when it ends.
Every git command that reaches another repository goes through one function, `cs_net`.
Every GitHub request goes through another, `cs_gh`, which runs `gh api` with an explicit `repos/<owner>/<repo>` path, so `gh` never picks a repository from a remote.

## `firstmate`

It fetches the original's branch by address into a temporary ref and compares it with Cortex's branch.

1. When the original's tip is already in Cortex's branch, it prints `nothing new` and stops without asking GitHub anything.
2. Otherwise it merges the two in memory with `git merge-tree`, which touches no branch and no working tree.
3. It checks every integration point under `cortex/integration-points/` on Cortex's branch against the merged result.
   A point is kept when its file there carries its marker, conflicted when its file conflicts, lost when the file is there without the marker, and gone when the file is not there, for example because upstream renamed it.
4. It writes the report into the body of the one sync pull request on the Cortex repository, whose base is Cortex's branch and whose head is `<original owner>:<original branch>`.
   It opens that pull request when there is none, rewrites the body when the body's marker names an older upstream commit, and otherwise leaves it alone.
   Two or more such open pull requests are refused, so a person closes the extra ones.

It pushes nothing and merges nothing.
Because the head is the original's branch itself, GitHub moves the pull request along as upstream moves.
Regression tests run on that pull request through the repository's own CI.

The report gives:

- the upstream tip, the number of new commits and their range;
- whether the merge is clean;
- for each conflicting file: what happened, the integration point it carries and that point's marker, the Cortex behavior at stake, a recommended resolution, the point's test, and the two `git diff` commands that show each side;
- each integration point's state, and for a lost or gone point the file where its marker now is, when one carries it;
- a verdict.

The verdict is "ready to merge once this pull request's checks pass" only when the merge is clean and keeps every integration point; otherwise it is "not ready".
A not-ready report is a result, not a failure, and the run exits 0.
The report names the Cortex commit it was computed against, because a change to Cortex's branch alone does not rewrite it.

### The report's stable lines

Three lines of the report are a format other programs read: the sync itself reads the marker to decide whether to rewrite the body, and `cortex status` reads all three.
Each is a whole line and appears once.

| Line | Values |
| --- | --- |
| `<!-- cortex-sync firstmate <commit> -->` | The body's first line. `<commit>` is the full hash of the upstream commit the report was computed at. |
| `- Merge: <merge>` | `clean.`, or `<n> conflicting file.` for one file and `<n> conflicting files.` for more. |
| `- Integration points: <points>` | `none recorded.`, `<n> of <n> kept in the merged result.` when every point is kept, or `<k> of <n> at risk; see below.` |

The rest of the report is written for people and may change.
A change to these lines is a change to `cortex status` as well; `bash cortex/tests/status.test.sh` feeds this script's real report to the status command, so the two cannot drift apart unnoticed.

## `pstack`

It fetches upstream's default branch by address into a temporary repository that holds commits and trees but no file contents, with lazy fetching off, so the run reads hashes only.

1. It picks the base: the proposal branch `sync/pstack` of the Cortex repository while that branch holds commits Cortex's branch lacks, otherwise Cortex's branch.
   "The record" below is `cortex/provenance/pstack.json` on that base.
2. It finds the newest commit on upstream's first-parent line that changed the directory, and the directory's tree there.
3. When that tree equals the record's `last_detected.tree`, nothing changed.
   On Cortex's branch the run prints `nothing new` and stops without asking GitHub anything; on the proposal branch it only makes sure the proposal's pull request exists and shows that branch's inventory.
   A change elsewhere in the parent repository therefore does nothing.
4. Otherwise it writes the change inventory from the record's `last_reviewed.commit` to the new commit, sets `last_detected` to the new commit and tree, and commits those two files, and nothing else, onto the base.
5. It pushes that commit to `sync/pstack` as a fast-forward, never a forced push, and keeps exactly one open pull request for that branch, keyed on the detected commit as `firstmate` keys on the upstream tip.

It never changes `last_reviewed`, `last_integrated` or any other field of the record, never touches an adapted text, and never enables anything.
Those changes belong to a person, in the same pull request.

When opening or updating the pull request fails after the push, the run puts the branch back where it was.
That push succeeds only while the branch still holds the commit this run pushed, so it cannot remove anyone else's work.
If it fails too, the message says so, and the next run opens the pull request without a new commit.

### The inventory

The inventory is `cortex/provenance/pstack-inventory.json`, written as `jq .` prints it, with every list sorted.

| Field | Meaning |
| --- | --- |
| `format` | `1`. |
| `repository`, `directory` | As in the record. |
| `from` | `commit` and `tree`: the record's `last_reviewed.commit` and the directory's tree there. |
| `to` | `commit` and `tree`: the detected commit and the directory's tree there. |
| `license` | `unchanged`, `changed` or `removed`: the record's license file at `to`, against `license.blob`. |
| `skills` | Each changed folder under `skills/`, with `name`, `kind`, `change`, `previous_name`, `status` and `class`. |
| `adopted_files` | Each file of the record's `files` whose blob differs at `to`, with `path`, `change`, `new_path`, `blob` and `local`. |
| `dependencies` | Each added, removed or changed package manifest, lock file or tool-version file, with `path` and `change`. |
| `other_files` | Every other changed file outside `skills/` except the license, with `path`, `change` and `previous_path`. |

The values:

- `kind` is `principle` for a folder whose name starts with `principle-`, otherwise `skill`.
- `change` is `added`, `removed`, `changed`, or `renamed` when the same content appears under a new name; for an adopted file it is `changed`, `moved` (the same blob at another path, named in `new_path`) or `removed`.
- `status` is `adopted`, `excluded` (with the record's `class`) or `new`, read from the record's lists, by the old name for a renamed folder.
- `blob` is the file's blob at `to`, and `local` lists the Cortex files the change affects.
- The script's header lists the file names that count as dependencies.
- A field that does not apply is `null`.

A folder renamed and edited in the same change shows as one removal and one addition, because hashes alone cannot pair the two.

## The report file

When the variable `CORTEX_SYNC_REPORT` names a file, a run that computes a report also writes it there, replacing what the file held.
The report is the pull request body: the Firstmate report, or the pstack proposal's body.
It is written before any GitHub request or push, so a refused or failed pull request request still leaves the whole report in that file.
A caller that cannot open pull requests, such as a workflow whose token GitHub refuses, can therefore still deliver the report; the two sync workflows append it to the failed run's summary ([workflows.md](workflows.md#when-a-run-fails)).
A run that computes no report, because nothing is new or because it failed earlier, leaves the file as it was, so a caller gives each run a fresh path.
A file that cannot be written stops the run, with exit 1, before it asks GitHub anything or pushes anything.
Without the variable, or with it empty, no file is written.

## Exit codes

| Exit | Meaning |
| --- | --- |
| 0 | Done: nothing new, or the report or proposal is in place, including a report of conflicts. |
| 1 | A fetch, push or GitHub request failed or was refused, or an input cannot be used. |
| 2 | Usage error. |

Inputs that cannot be used include a malformed record, a shallow clone, a tracked directory missing upstream, and two open sync pull requests.
A failure prints one line on stderr, `cortex-sync <subcommand>: <what failed>`, and leaves the clone, the Cortex repository and its pull requests as they were.
There is no lock and no state between runs other than the Cortex repository itself, so a failed run never blocks the next one or the other subcommand.

## Reviewing an update

This section is the short form; [reviewing an upstream update](upstream-review.md) gives every step with its command.

### Firstmate, ready

1. Read the report and the pull request's commits.
2. Approve the checks if GitHub asks for it, and wait for them to pass.
3. Merge with a merge commit, never a squash or a rebase, so Cortex keeps upstream's history.

The next run then finds upstream's tip in Cortex's branch and does nothing.

### Firstmate, not ready

Cortex's branch is untouched.
Follow the steps in the report.
On a new branch from Cortex's branch, fetch the original's branch and merge its tip with a merge commit.
Resolve each conflicting file as recommended, make sure every integration point carries its marker again, and run the named tests and the tests in `cortex/tests/`.
Deliver that branch as its own pull request that names the sync pull request.
Once it is merged, the sync pull request has nothing left to merge, and the next run reports only newer commits.

### pstack

Review on the `sync/pstack` branch, in the proposal's own pull request, following "Recording a review" in [provenance.md](provenance.md):

1. Read the directory's changes from the inventory's `from` to its `to`.
2. Classify every new or renamed folder, update the blobs, and move `last_reviewed` to `to`.
3. Change an adapted text only where the review calls for it, and set `last_integrated` only once those changes are made and reviewed.
4. Merge with a merge commit.

The proposal enables nothing: a new skill stays out of Cortex until a person adopts it in the record and in a Cortex text.
To drop a proposal, close its pull request and delete the branch; the next detection starts again from Cortex's branch.

## Tests

`bash cortex/tests/sync.test.sh` runs the fourteen sync cases E1 to E14 on disposable repositories that stand in for the original, the Cortex repository and the pstack parent, with `gh` replaced by a recorder.
Each case is labelled automated or simulated in its output line.
Whether GitHub accepts these requests from the fork's workflow token is checked only by a live run after publication.
