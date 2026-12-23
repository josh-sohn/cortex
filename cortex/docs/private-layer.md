# The private layer

Cortex keeps everything private to one owner in a single folder outside every copy of the repository.
That folder holds private skills, the map of which home gets which skill, private settings, and the words the publish check refuses.
A home uses it only when it opts in through one ignored pointer file, so a home without that file, including every disposable test home, has no private layer at all.

## The folder

The folder can live anywhere on the machine outside every git working copy, because a file inside one can be committed to that repository.
A plain local folder is enough; giving it local git history, or a private remote for backup, is the owner's choice, since a folder may be the top of its own working copy.

```
<private folder>/
  skills/<name>/      one copy of each private skill, with its SKILL.md
  skills.map          which home gets which skill, by home id
  quality.conf        the quality mode per home and project
  quality-rules       private path and word rules, added to the public defaults
  flags               the switches chosen for each home, by home id
  publish-denylist    private words the publish check refuses in outgoing commits
```

| File | Read by | Purpose |
| --- | --- | --- |
| `skills/<name>/` | the harness, through the links in each home | The one copy of a private skill; homes link to it, so nothing is copied and nothing drifts. |
| `skills.map` | `cortex/bin/cortex-private.sh` | Gives each home id its skills; its format is in that script's `--help`. |
| `quality.conf` | the quality layer | The quality mode per home and project; the quality layer owns its format. |
| `quality-rules` | the quality layer | Private rules added to the public quality defaults; the quality layer owns its format. |
| `flags` | `cortex/bin/cortex-private.sh` | Gives each home id its [switches](#switches-for-a-home); its format is in that script's `--help`. |
| `publish-denylist` | `cortex/bin/cortex-publish-check.sh` | Private words that must never reach public history; its format is in that script's `--help`. |

Without `publish-denylist` the publish check skips the deny list and says so.

## The pointer

A home opts in with `config/cortex-private`: one line holding the absolute path of the private folder.
Every Cortex script reads it through [`cortex/bin/cortex-private-lib.sh`](../bin/cortex-private-lib.sh), whose header owns the exact rules, so a pointer one script refuses, every script refuses for the same reason.
Upstream's ignore file already covers `config/`, so the pointer is never tracked.
Every home on the machine points at the same folder, so homes share the private layer by reference.
The home id is `main` for the main home and the second mate's id for a second mate's home; the same library reads it, and its header owns that rule as well.

## Opting a home in

Run, from the top level of any Cortex copy:

```sh
cortex/bin/cortex-private.sh link <home> --private <private folder>
cortex/bin/cortex-private.sh verify <home>
```

`link` makes a link in the home's `.agents/skills/` for each skill the map gives that home, hides each name in the local exclude file of that home's repository, and writes the pointer last.
It refuses, before changing anything, to replace anything it did not make, and running it again changes nothing.
`verify` changes nothing; it reports whether the pointer resolves, whether each skill is linked, missing or stale, and whether git can see any private name.
A home that is a linked copy of a repository shares that repository's exclude file, and a home that is a separate clone has its own; `link` writes to whichever one the home uses.

After the folder moves, run `link <home> --private <new folder>` for each home; it re-points the links it made and rewrites the pointer.

## Opting a home out

1. Run `verify <home>` to list the home's private links.
2. Remove each listed link with `rm <home>/.agents/skills/<name>`, which removes only the link and never the skill in the private folder.
3. Remove `<home>/config/cortex-private`.

The exclude lines can stay, because they only hide names; `verify` then reports that the home has no private layer.

## Switches for a home

A switch is a setting that is on while an empty file of its name exists in a home's `config/` folder, such as [`config/cortex-error-pause`](error-pause.md).
The private folder's `flags` file gives each home id the switches chosen for it, in the same form as `skills.map`.
A setting whose file must hold content cannot be written there.

Run, from the top level of any Cortex copy:

```sh
cortex/bin/cortex-private.sh switches <home>
cortex/bin/cortex-private.sh switches <home> --apply
```

The first is a dry run: it prints one line for each switch the file gives that home, `present`, `would create` or `refused` with the reason, and creates nothing.
The second creates each missing file, empty, and prints after each one the command that removes it again.
It never removes or rewrites a file and never touches a switch the file does not give that home, so running it again changes nothing.
When any switch is refused it creates none; correct the file or the home and run it again.

It is a subcommand of the script that links the private layer, so one script owns everything the private folder puts into a home and one reader owns the line form the two files share.
The script's `--help` owns the exact rules; the rest of this section says where its answers come from.

### What it refuses, and how it knows

Every answer about a home's code is read from that home's own checkout, so a home on an older commit is judged by what that commit reads.
The home must have the pointer, be the top level of a git working copy, and hold a `bin/` and a `cortex/bin/` that are exactly those of its commit; otherwise nothing is created.

| Refused | How it is established |
| --- | --- |
| A switch the home's code does not read | A file nobody reads is a false comfort. A switch counts as read when a tracked script under the home's `bin/` or `cortex/bin/` tests that file for existence, as in `[ -e "$CONFIG/<name>" ]`, directly or through a variable the same script gives that path. A mention in a comment or in a message does not count. |
| A setting whose file holds content | The same lines are read: one that opens the path, or uses it in any way other than an existence test or a comparison of file ages, shows that the code expects more than an empty file. |
| A switch the primary mirrors into a second mate's home | Firstmate copies a declared list of settings from the primary into every second mate's home, and removes there what the primary does not set. The list is asked of the home's own `bin/fm-config-inherit-lib.sh` and never restated. Such a switch belongs in the primary's line. |
| A path that exists and is not an empty regular file | Read from the file system; nothing is overwritten. |
| `supervision-handoff-ack` together with `cortex-error-pause` in one home | Allowed only when the home's `cortex/bin/cortex-error-pause-lib.sh` sets `FM_SUPERVISION_HANDOFF_RETRY_SECONDS` on a line that is not a comment. Without that line the retry of the first switch starts a failing turn in every gap of the [pause](error-pause.md) the second one grows, so the pause saves nothing. |

The search reads text, and its limits follow from that.
A real switch that a script tests only through a helper function, or writes into a command it generates, is refused; create that one by hand, as its own documentation says.
A setting whose content a script reads through some other expression than a path in its config folder is not recognized as one, so keep `flags` to switches and read the dry run before applying.

## Four layers that keep private material out of public history

1. Location: the private folder is outside every working copy, so nothing in it can be added to a commit by accident.
2. The publish check as a pre-push hook in the development copy: `cortex/bin/cortex-publish-check.sh` refuses outgoing commits that add a path under `config/`, `data/`, `state/` or `projects/`, add a skill link upstream does not have, contain a word from the private deny list, or match a secret pattern.
3. The same check in public CI with `--public`, which runs every rule that needs no private list and never looks for a private layer.
4. GitHub's own secret scanning and push protection on the public repository, a repository setting the owner enables.

The check's `--help` owns its exact rules, including how it finds the deny list and why a merge is judged only by what it adds.

### Installing the pre-push hook

The sample hook is `cortex/hooks/pre-push`; nothing installs it for you.
Install it with this one command, run from the top level of the development copy:

```sh
hook=$(git rev-parse --git-path hooks/pre-push) && if [ -e "$hook" ]; then echo "a pre-push hook already exists: $hook"; else mkdir -p "$(dirname "$hook")" && install -m 0755 cortex/hooks/pre-push "$hook"; fi
```

The command never overwrites an existing hook; merge the two by hand if it reports one.
Hooks live in the repository's shared store, so the one install covers every linked copy of the development copy.
The hook checks only the commits that no remote-tracking ref already holds, using the check from the copy being pushed, and it refuses the push when that check is missing.
When a push carries upstream history that no remote-tracking ref holds yet, set `CORTEX_UPSTREAM_REF` to upstream's commit so that history counts as already public.

### Limits

`git push --no-verify` skips the hook, which is why layers 3 and 4 exist.
The check reads commits, so branch and tag names and the message of an annotated tag are not scanned.
A secret pattern only catches the well-known token formats the check lists; the deny list and layer 4 cover the rest.
