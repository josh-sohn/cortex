# Cutover and rollback

**Not yet run on any real installation.**
Every command on this page has only been run by the rehearsal, [`nexus/tests/cutover-rehearsal.test.sh`](../tests/cutover-rehearsal.test.sh), against a disposable installation built in a temporary folder.
The rehearsal reads each command block from this page and runs it as written, and it fails when the page holds a block it did not run.

The cutover makes a running Firstmate home update from Nexus.
The home keeps its folder, its name and its `origin` remote, which stays the original repository.
What changes is one added remote, one settings file, three git settings, two push addresses and one field of `config/watched-tools.json`.
The cutover itself writes nothing under `data/`, `state/` or `projects/` of any home, and nothing else under `config/`.

A folder cloned from the Nexus repository needs no cutover; [activation](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) covers it.

## What the rehearsal shows, and what it cannot

The rehearsal builds a primary home and one second-mate home of each kind: a linked copy of the primary's repository, a separate clone whose origin is the primary's path, and a linked copy in a worker pool slot.
It then runs the steps below and checks that every home ends on the Nexus commit with its private folders unchanged byte for byte.
Two more installations go through the cutover, the doctor, a later update and the way back side by side, one of them with a third remote on its primary, named `no-mistakes` as the validation pipeline names the one it adds.
Every step prints and does the same in both, and none fetches from that remote, pushes to it or changes its settings.

It does not cover:

- Restarting live second mates.
  The rehearsal has none, because the restart drives real terminal sessions.
  The update procedure owns that step, see [step 9](#step-9-update).
- The branch rule on the hosted Nexus repository that stops a fork sync from overwriting its `main`.
  The rehearsal only shows what the homes do if that overwrite happens: they refuse it.
- A second-mate home on another machine.
- The size and content of a real home.

## Before you start

- Work in a plain terminal, in the primary home's folder.
  If the shell has `FM_HOME` set, it must name this home.
  A worker's shell has it set, to the home that launched the worker, and the updater and the doctor take their home from it, so type each command of this page with `FM_HOME` set to this folder.
- Set `NEXUS_URL` to the address of the Nexus repository.
- The steps need `git` and `jq`.
- Run the blocks in order.
  Every command must succeed.
  Stop at the first one that fails, except in step 4, where a failure is an answer.
- The update in step 9 moves the primary and every registered local second-mate home in one pass.
  Workers keep running in their own copies.

## Cutover

### Step 1. Check the home

The home is on `main` with nothing uncommitted.

<!-- rehearsed: preflight -->
```sh
test "$(git symbolic-ref --short HEAD)" = main
test -z "$(git status --porcelain)"
```

### Step 2. Add the remote

The remote follows the one branch the home will update from, and brings no tags.
Fetching moves no checkout.

<!-- rehearsed: add-remote -->
```sh
git remote add --no-tags -t main nexus "$NEXUS_URL"
git fetch nexus
git fetch origin
```

### Step 3. Check that Nexus contains this home's commit

The update is fast-forward only, so the commit the home is on must already be part of Nexus.

<!-- rehearsed: contained -->
```sh
git merge-base --is-ancestor HEAD nexus/main
```

If this fails, stop.
The home holds a commit that Nexus lacks, and no update can reach Nexus from it.

### Step 4. Catch up with the original first, only when that is safe

A normal update before the cutover brings every home to the original's head, so that the Nexus update then carries only the Nexus difference.
It is safe only while the original's head is already part of Nexus.

<!-- rehearsed: catch-up-check -->
```sh
git merge-base --is-ancestor origin/main nexus/main
```

When the check succeeds, run the normal update:

<!-- rehearsed: catch-up -->
```sh
bin/fm-update.sh
```

It prints which live second mates to restart.
Leave that for step 9, which prints the list again.

When the check fails, skip the catch-up and go on to step 5.
The original has moved past the commit Nexus is built on.
A catch-up would put every home on a commit Nexus does not have yet, and step 9 would then report the primary as diverged and move nothing.
Without the catch-up, step 9 goes from the home's present commit to Nexus in one fast-forward.

### Step 5. Note the present settings

The rollback puts these back.

<!-- rehearsed: record -->
```sh
git config --local --get branch.main.remote
git config --local --get branch.main.merge
git config --local --get pull.ff || echo "pull.ff is not set"
git config --local --get remote.origin.pushurl || echo "remote.origin.pushurl is not set"
```

A home cloned in the usual way prints `origin`, `refs/heads/main` and the two "not set" lines.

### Step 6. Write the update source

<!-- rehearsed: settings-file -->
```sh
printf 'nexus main\n' > config/self-update-source
```

From here on `bin/fm-update.sh` follows the `main` branch of the remote `nexus`, under either update command.

### Step 7. Point a plain pull at Nexus

<!-- rehearsed: git-settings -->
```sh
git config branch.main.remote nexus
git config branch.main.merge refs/heads/main
git config pull.ff only
```

A `git pull` typed in the primary now fetches Nexus and only ever fast-forwards.
No script acts on these three settings; the doctor in step 10 checks that they are in place.

### Step 8. Close the push addresses and move the update notice

An adopted installation never pushes; [a clone of Nexus](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) keeps its push address.

<!-- rehearsed: no-push -->
```sh
git remote set-url --push origin no-push
git remote set-url --push nexus no-push
```

If `config/watched-tools.json` exists and watches this home's own repository, point that entry at the new remote.
Otherwise the update notice keeps announcing every commit the original gains.

<!-- rehearsed: watched-tools -->
```sh
jq --arg home "$PWD" '(.tools[] | select(.git.repo == $home) | .git.remote) = "nexus"' config/watched-tools.json > config/watched-tools.json.new
mv config/watched-tools.json.new config/watched-tools.json
jq -e --arg home "$PWD" 'any(.tools[]; .git.repo == $home and .git.remote == "nexus")' config/watched-tools.json
```

The last command prints `true` when the entry was found and changed.

### Step 9. Update

<!-- rehearsed: update -->
```sh
bin/fm-update.sh
```

Expect a first line `self-update source: nexus main (config/self-update-source)`, then `firstmate: updated` and one `secondmate <id>: updated` line per home.
A `skipped` line names a home that was left where it is, with the reason.

The command also prints which live second mates to restart.
Follow the rest of the [`updatefirstmate`](../../.agents/skills/updatefirstmate/SKILL.md) procedure for that, from its step 2.
The restart asks each second mate to write down its open work before it is replaced.

### Step 10. Check

The doctor arrives with the update, so this is the first moment it can run.

<!-- rehearsed: doctor -->
```sh
nexus/bin/nexus doctor
```

It must exit 0: its `summary:` line reads `0 failed`.
[Launcher, doctor and update command](launcher.md) says what each line checks.
The doctor reads local state only and fetches nothing, so it sees a change on the Nexus repository only once an update or a pull has fetched it.

## After the cutover

- Update with `updatenexus`, which is step 10 followed by step 9, or with `updatefirstmate`, which is step 9.
  Both follow Nexus.
  A session that was already running during the cutover learns the name `updatenexus` only when it is restarted.
- Always update through one of them.
  A `git pull` typed in the primary lands on Nexus, but it moves no second-mate home.
  The linked copies and the pool slot home catch up at the next session start, and a clone only at the next update.
  The doctor names every home that is behind.
- If `config/self-update-source` is removed, the update follows `origin` again, reports the primary as diverged and moves nothing.
  It also records each linked copy and pool slot home as diverged under `state/.secondmate-update-reconcile/`.
  An update with the file back in place clears those records.
- If the file is malformed, the update stops before anything moves and names the file.
- A second-mate home has no update source of its own and needs none.
  An update started by mistake inside one moves nothing toward the original: a linked copy or pool slot home is skipped, and a clone follows the primary.
- Create a new second mate as a clone of the primary at a path you name, never from the worker pool.
  A pool copy of an adopted home is cut from the original's head, not from Nexus; in [a clone of Nexus](activation.md#a-machine-or-folder-with-no-firstmate-to-convert) it is cut from Nexus.

## Roll back a Nexus change

Revert the change on the Nexus repository's `main`, through the same delivery path as any other change.
Then run step 10 and step 9 in the home.
Before reverting the change that names the homes' herdr workspaces, [give them their old labels back](second-mates.md#the-names-herdr-shows).
The revert is one more commit, so it reaches every home the way any update does.

## Leave Nexus

This is a procedure by hand, run only on the owner's word.
It is written for an adopted home and does not apply to [a clone of Nexus](activation.md#a-machine-or-folder-with-no-firstmate-to-convert).
It takes every home back to the original commit Nexus was built on and restores the settings noted in step 5.
Run it when no second mate is in the middle of work, and restart the second mates afterwards.
On herdr, first [give the homes' workspaces their old labels back](second-mates.md#the-names-herdr-shows): the original's code finds no other.

Find the commit to return to.
The second command prints it.

<!-- rehearsed: exit-commit -->
```sh
git fetch origin
git merge-base HEAD origin/main
```

Set `ORIGINAL_COMMIT` to that commit.
Remove the update source:

<!-- rehearsed: exit-settings-file -->
```sh
rm config/self-update-source
```

Move each home back.
Run this once with `ONE_HOME` set to the primary's folder and once for every second-mate home.
It refuses to overwrite an uncommitted change.

<!-- rehearsed: exit-home -->
```sh
git -C "$ONE_HOME" reset --keep "$ORIGINAL_COMMIT"
```

Restore the git settings of step 5 and remove the remote.
The block puts back what a home cloned in the usual way had; if step 5 printed other values, put those back instead.

<!-- rehearsed: exit-git-settings -->
```sh
git config branch.main.remote origin
git config branch.main.merge refs/heads/main
git config --unset pull.ff
git config --unset remote.origin.pushurl
git remote remove nexus
```

If step 8 changed `config/watched-tools.json`, point the entry back:

<!-- rehearsed: exit-watched-tools -->
```sh
jq --arg home "$PWD" '(.tools[] | select(.git.repo == $home) | .git.remote) = "origin"' config/watched-tools.json > config/watched-tools.json.new
mv config/watched-tools.json.new config/watched-tools.json
```

Check that the home is a plain Firstmate home again:

<!-- rehearsed: exit-verify -->
```sh
test ! -e nexus
bin/fm-update.sh
```

The update follows `origin` and reports every home as updated or already current, with no `diverged` line.
