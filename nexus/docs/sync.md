# Upstream sync

[`nexus/bin/nexus-sync.sh`](../bin/nexus-sync.sh) finds what changed in the two upstreams Nexus follows and reports it as a pull request on the Nexus repository.
It has one subcommand per upstream, `firstmate` and `pstack`, and the two share no state, so one failing never stops the other.
Detection is git and hash comparison only: no model is called and no upstream code is run.
The script's header and `--help` own its usage; this page owns what each subcommand reads, writes and guarantees, the inventory format, and how a person reviews an update.

## Addresses

Both subcommands read the Nexus repository's address and branch from `nexus/provenance/firstmate.json` (`nexus.repository` and `nexus.branch`).
`firstmate` also reads the original's (`original.repository` and `original.branch`).
`pstack` reads pstack's repository and directory from [`nexus/provenance/pstack.json`](../provenance/pstack.json) on Nexus's branch.
A repository is written `host/owner/repo` or `https://host/owner/repo`.
Git fetches it as `https://host/owner/repo.git`, and GitHub requests go to `repos/owner/repo`.
No address is ever taken from a git remote, so a clone whose `origin` or `upstream` points elsewhere changes nothing.
A record that names the original as the Nexus repository, or the Nexus repository as pstack's, is refused before anything is fetched.
The variable `NEXUS_SYNC_FIRSTMATE_RECORD` names another Firstmate record to read instead.

## Where it runs

It runs in a full clone of the Nexus repository, a primary home's under the [daily updates](daily-updates.md) or the scheduled workflow's checkout, and compares against that clone's local branch named by `nexus.branch`.
With `--report`, as the two workflows run it, a run stops once its report is computed: it asks GitHub nothing, pushes nothing, and opens or changes no pull request, and its result line says so.
Its report goes where [the report file](#the-report-file) says.
With `--fresh`, as the daily updates run it, it fetches that branch by address into a temporary ref and compares against that, because a home's own branch is only as new as its last update.
A shallow clone is refused, because the comparison needs the whole history.
The clone's working tree, index, branches and configuration are never changed.
The run writes only new git objects and temporary refs under `refs/nexus-sync/` there, and removes the refs when it ends.
Every git command that reaches another repository goes through one function, `cs_net`.
Every GitHub request goes through another, `cs_gh`, which runs `gh api` with an explicit `repos/<owner>/<repo>` path, so `gh` never picks a repository from a remote.

## `firstmate`

It fetches the original's branch by address into a temporary ref and compares it with Nexus's branch.

1. When the original's tip is already in Nexus's branch, it prints `nothing new` and stops without asking GitHub anything.
2. Otherwise it merges the two in memory with `git merge-tree`, which touches no branch and no working tree.
3. It checks every integration point under `nexus/integration-points/` on Nexus's branch against the merged result.
   A point is kept when its file there carries its marker, conflicted when its file conflicts, lost when the file is there without the marker, and gone when the file is not there, for example because upstream renamed it.
4. It writes the report into the body of the one sync pull request on the Nexus repository, whose base is Nexus's branch and whose head is `<original owner>:<original branch>`.
   It opens that pull request when there is none, rewrites the body when the body's marker names an older upstream commit, and otherwise leaves it alone.
   Two or more such open pull requests are refused, so a person closes the extra ones.
   The request says that maintainers may not edit its head: GitHub takes a missing word on that as a yes, and refuses a yes from anyone who cannot push to the original.

It pushes nothing and merges nothing.
Because the head is the original's branch itself, GitHub moves the pull request along as upstream moves.
Regression tests run on that pull request through the repository's own CI.

The report gives:

- the upstream tip, the number of new commits and their range;
- whether the merge is clean;
- for each conflicting file: what happened, the integration point it carries and that point's marker, the Nexus behavior at stake, a recommended resolution, the point's test, and the two `git diff` commands that show each side;
- each integration point's state, and for a lost or gone point the file where its marker now is, when one carries it;
- a verdict.

The verdict is "ready to merge once this pull request's checks pass" only when the merge is clean and keeps every integration point; otherwise it is "not ready".
A not-ready report is a result, not a failure, and the run exits 0.
The report names the Nexus commit it was computed against, because a change to Nexus's branch alone does not rewrite it.

### The report's stable lines

Three lines of the report are a format other programs read: the sync itself reads the marker to decide whether to rewrite the body, and `nexus status` reads all three.
Each is a whole line and appears once.

| Line | Values |
| --- | --- |
| `<!-- nexus-sync firstmate <commit> -->` | The body's first line. `<commit>` is the full hash of the upstream commit the report was computed at. |
| `- Merge: <merge>` | `clean.`, or `<n> conflicting file.` for one file and `<n> conflicting files.` for more. |
| `- Integration points: <points>` | `none recorded.`, `<n> of <n> kept in the merged result.` when every point is kept, or `<k> of <n> at risk; see below.` |

The rest of the report is written for people and may change.
A change to these lines is a change to `nexus status` as well; `bash nexus/tests/status.test.sh` feeds this script's real report to the status command, so the two cannot drift apart unnoticed.

## `pstack`

It fetches upstream's default branch by address into a temporary repository that holds commits and trees but no file contents, with lazy fetching off, so the run reads hashes only.

1. It picks the base: the proposal branch `sync/pstack` of the Nexus repository while that branch holds commits Nexus's branch lacks, otherwise Nexus's branch.
   "The record" below is `nexus/provenance/pstack.json` on that base.
2. It finds the newest commit on upstream's first-parent line that changed the directory, and the directory's tree there.
3. When that tree equals the record's `last_detected.tree`, nothing changed.
   On Nexus's branch the run prints `nothing new` and stops without asking GitHub anything; on the proposal branch it only makes sure the proposal's pull request exists and shows that branch's inventory.
   A change elsewhere in the parent repository therefore does nothing.
4. Otherwise it writes the change inventory from the record's `last_reviewed.commit` to the new commit, sets `last_detected` to the new commit and tree, and commits those two files, and nothing else, onto the base.
5. It pushes that commit to `sync/pstack` as a fast-forward, never a forced push, and keeps exactly one open pull request for that branch, keyed on the detected commit as `firstmate` keys on the upstream tip.

It never changes `last_reviewed`, `last_integrated` or any other field of the record, never touches an adapted text, and never enables anything.
Those changes belong to a person, in the same pull request.

When opening or updating the pull request fails after the push, the run puts the branch back where it was.
That push succeeds only while the branch still holds the commit this run pushed, so it cannot remove anyone else's work.
If it fails too, the message says so, and the next run opens the pull request without a new commit.

### The inventory

The inventory is `nexus/provenance/pstack-inventory.json`, written as `jq .` prints it, with every list sorted.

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
- `blob` is the file's blob at `to`, and `local` lists the Nexus files the change affects.
- The script's header lists the file names that count as dependencies.
- A field that does not apply is `null`.

A folder renamed and edited in the same change shows as one removal and one addition, because hashes alone cannot pair the two.

## The report file

When the variable `NEXUS_SYNC_REPORT` names a file, a run that computes a report also writes it there, replacing what the file held.
The report is the pull request body: the Firstmate report, or the pstack proposal's body.
It is written before any GitHub request or push, so a refused or failed pull request request still leaves the whole report in that file.
The two sync workflows, which only report, put it into the run's summary ([workflows](workflows.md#who-opens-the-pull-request)).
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
A failure prints one line on stderr, `nexus-sync <subcommand>: <what failed>`, with every reason GitHub's answer lists when GitHub refused, and leaves the clone, the Nexus repository and its pull requests as they were.
There is no lock and no state between runs other than the Nexus repository itself, so a failed run never blocks the next one or the other subcommand.

## Reviewing an update

This section is the short form; [reviewing an upstream update](upstream-review.md) gives every step with its command.

### Firstmate, ready

1. Read the report and the pull request's commits.
2. Approve the checks if GitHub asks for it, and wait for them to pass.
3. Merge with a merge commit, never a squash or a rebase, so Nexus keeps upstream's history.

The next run then finds upstream's tip in Nexus's branch and does nothing.

### Firstmate, not ready

Nexus's branch is untouched.
Follow the steps in the report.
On a new branch from Nexus's branch, fetch the original's branch and merge its tip with a merge commit.
Resolve each conflicting file as recommended, make sure every integration point carries its marker again, and run the named tests and the tests in `nexus/tests/`.
Deliver that branch as its own pull request that names the sync pull request.
Once it is merged, the sync pull request has nothing left to merge, and the next run reports only newer commits.

### pstack

Review on the `sync/pstack` branch, in the proposal's own pull request, following "Recording a review" in [provenance.md](provenance.md):

1. Read the directory's changes from the inventory's `from` to its `to`.
2. Classify every new or renamed folder, update the blobs, and move `last_reviewed` to `to`.
3. Change an adapted text only where the review calls for it, and set `last_integrated` only once those changes are made and reviewed.
4. Merge with a merge commit.

The proposal enables nothing: a new skill stays out of Nexus until a person adopts it in the record and in a Nexus text.
To drop a proposal, close its pull request and delete the branch; the next detection starts again from Nexus's branch.

## Tests

`bash nexus/tests/sync.test.sh` runs the sync cases on disposable repositories that stand in for the original, the Nexus repository and the pstack parent, with `gh` replaced by a recorder.
Each case is labelled automated or simulated in its output line.
What the first runs on GitHub showed, and what is still untested there, is in [workflows](workflows.md#what-the-first-runs-showed).
