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
  flags               the supervision flags chosen for each home
  publish-denylist    private words the publish check refuses in outgoing commits
  machines            the machines `cortex fleet status` reads
```

| File | Read by | Purpose |
| --- | --- | --- |
| `skills/<name>/` | the harness, through the links in each home | The one copy of a private skill; homes link to it, so nothing is copied and nothing drifts. |
| `skills.map` | `cortex/bin/cortex-private.sh` | Gives each home id its skills; its format is in that script's `--help`. |
| `quality.conf` | the quality layer | The quality mode per home and project; the quality layer owns its format. |
| `quality-rules` | the quality layer | Private rules added to the public quality defaults; the quality layer owns its format. |
| `flags` | supervision | The supervision flags chosen for each home; the feature that reads them owns their format. |
| `publish-denylist` | `cortex/bin/cortex-publish-check.sh` | Private words that must never reach public history; its format is in that script's `--help`. |
| `machines` | `cortex/bin/cortex-fleet-lib.sh`, for `cortex fleet status` and `cortex status` | The machines the [fleet view](fleet.md) reads, each with a name, how it is reached and its home; its format is in that script's `--help`. |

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
