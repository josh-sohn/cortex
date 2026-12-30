# pstack provenance record

`cortex/provenance/pstack.json` records where Cortex's pstack-derived material comes from, which upstream state a person has reviewed and integrated, and which Cortex file each upstream file maps to.
This page owns the record's format.
`cortex/tests/provenance.test.sh` checks the rules that need no network; the rest are checked by hand at each review, as described under "Verify by hand".
pstack is tracked on its own, by hash: no pstack file is copied into this repository and its history is never merged with Cortex's.

## Terms

- Upstream is the repository at `repository`, and the tracked part of it is the directory `directory`.
- An upstream path is relative to that directory, for example `skills/tdd/SKILL.md`.
- A local path is relative to the root of the Cortex repository.
- A hash is the full 40-character lowercase SHA-1 that git prints for a commit, tree or blob.
- A date is an upstream commit's committer date in UTC, written `YYYY-MM-DDTHH:MM:SSZ`.
- A skill folder is a folder directly under `<directory>/skills/`, and a principle is a skill folder whose name starts with `principle-`.

## Layout

The file is written exactly as `jq .` prints it, with its keys in the order of the table below.
Every list is sorted and has no duplicates: strings by value, exclusions by `name`, behaviors by `id`, and files by `path`.
A tool that changes a field rewrites the file through `jq`, so its diff shows only that field.

## Fields

| Field | Type | Meaning | Changed by |
| --- | --- | --- | --- |
| `format` | number | Version of this format, now `1`. | A reviewed change that updates this page and the test with it |
| `repository` | string | Upstream's `https://` address. | A reviewed change |
| `directory` | string | The tracked directory inside upstream. | A reviewed change |
| `license.path` | string | Upstream's license file for the directory, as an upstream path. | A person |
| `license.blob` | hash | That file's blob at `last_reviewed.commit`. | A person |
| `license.copyright` | string | The copyright line exactly as that file has it. | A person |
| `license.notice` | string | The local file that carries the license text byte for byte, in the `text` code block under its `## pstack` heading. | A person |
| `last_reviewed.commit` | hash | The newest upstream commit up to which a person has reviewed every change to the directory: every skill folder is classified and every listed file is checked. | A person |
| `last_reviewed.committed_at` | date | That commit's date. | A person |
| `last_integrated` | `null`, or an object with `commit` (hash) and `committed_at` (date) | The newest reviewed commit whose adapted behaviors are all present in their local files and reviewed there; `null` until the first integration. | A person |
| `last_detected.commit` | hash | The newest commit on upstream's default branch that changed the directory, as of the last detection. | The sync automation |
| `last_detected.tree` | hash | The directory's tree at that commit, which is also its tree at the default branch's head when it was detected. | The sync automation |
| `selected.skills` | list of strings | The skill folders Cortex draws on; or, for one file of a skill whose folder is excluded, that file's path below `skills/`, such as `poteto-mode/playbooks/shipping.md`. | A person |
| `selected.principles` | list of strings | The principle folders Cortex draws on. | A person |
| `excluded.skills`, `excluded.principles` | lists of objects with `name`, `class` and `reason` | Every other skill or principle folder, with its class and a one-sentence reason. | A person |
| `adapted_behaviors` | list of objects with `id`, `behavior`, `upstream` and `local` | Each idea Cortex adapts: a kebab-case id, one sentence saying what Cortex does, the upstream files it comes from, and the local files that carry it. | A person |
| `files` | list of objects with `path`, `blob` and `local` | Each upstream file an adaptation draws on: its upstream path, its blob at `last_reviewed.commit`, and the local files that adapt it. | A person |

An exclusion's `class` is one of:

- `reuse-existing`: Firstmate, no-mistakes or an existing rule already covers it.
- `defer`: possibly worth adopting later, not adopted now.
- `exclude`: it conflicts with Firstmate's orchestration or rules, needs dependencies Cortex does not take, or adds nothing.

A local path may name a file that a later change has yet to write; `last_integrated` stays `null` until those files exist and are reviewed.

## Who changes which field

The sync automation changes only `last_detected.commit` and `last_detected.tree`, and changes them only when the directory's tree differs from `last_detected.tree`.
It never changes any other field, so nothing is ever marked reviewed or integrated by automation.
A person, or a change that a person reviews before it lands, changes every other field.
A person writes `last_detected` only when creating the record.
`last_reviewed` moves only after the review it records, and `last_integrated` moves only after the integration it records.

## Rules

Checked offline by `cortex/tests/provenance.test.sh`:

1. The record is a JSON object with exactly the fields above, each of its type and with no others.
2. Every commit, tree and blob hash is a full lowercase SHA-1.
3. Every local path is a relative path under `cortex/` with no empty, `.` or `..` segment.
4. `last_integrated` is `null`, or its `committed_at` is not later than `last_reviewed.committed_at`, and it carries the same date when it names the same commit.
   Offline, the dates stand in for ancestry; rule 12 is the exact check.
5. No folder is both selected and excluded, principles appear only in the principle lists, and a file entry in `selected.skills` lies inside an excluded skill.
6. The pairs of upstream file and local file named by `files` are exactly the pairs named by `adapted_behaviors`, where a behavior pairs each of its upstream files with each of its local files.
   Every file lies inside a selected skill or principle, and every selected entry has at least one file.
7. Every list is sorted and has no duplicates, and the file is in the layout `jq .` prints.
8. The `text` block under `## pstack` in `license.notice` hashes to `license.blob` with `git hash-object`, and contains `license.copyright` as a whole line.

Checked by hand against upstream, at every review:

9. `last_detected.tree` is the directory's tree at `last_detected.commit`.
10. Every recorded blob is its file's blob at `last_reviewed.commit`, and every `committed_at` is its commit's date.
11. Every skill folder at `last_reviewed.commit` is named exactly once, as a whole folder in a selected or an excluded list.
12. `last_integrated.commit`, when set, is `last_reviewed.commit` or an ancestor of it.

## Recording a review

When the sync reports that the directory changed, at a commit called X here:

1. Read the directory's changes from `last_reviewed.commit` to X.
2. Put each new skill folder in a selected or an excluded list, remove deleted folders, and move renamed ones.
3. Set `license.blob` and every `files[].blob` to their blobs at X, and decide for each changed file what its local files need.
4. Set `last_reviewed` to X and its date.
5. If every local change the review calls for is made and reviewed in the same change, or none is needed, set `last_integrated` to the same value as `last_reviewed`; otherwise leave it as it is.

A renamed upstream file keeps its entry under the new path.
This format cannot record an adapted file that upstream has deleted, so a review that reaches such a commit extends the format first.
If the license text changed, the same change updates the block in `license.notice`.

## Verify by hand

These commands read a throwaway clone that holds commits and trees, fetches a file's content only when asked, and checks out nothing.
Nothing in the clone is installed or run.
Run them from the root of the Cortex repository in bash.

```sh
record=cortex/provenance/pstack.json
dir=$(jq -r .directory "$record")
reviewed=$(jq -r .last_reviewed.commit "$record")
clone=$(mktemp -d)/upstream
git clone --quiet --no-checkout --filter=blob:none "$(jq -r .repository "$record")" "$clone"

# Rule 9: prints last_detected.tree.
git -C "$clone" rev-parse "$(jq -r .last_detected.commit "$record"):$dir"

# Whether the directory changed since: prints last_detected.commit until it does.
git -C "$clone" log -1 --format=%H origin/HEAD -- "$dir"

# Rule 10: no output from diff, then last_reviewed.committed_at.
diff <(jq -r '.license.path, .files[].path' "$record" | while IFS= read -r file; do
         printf '%s %s\n' "$(git -C "$clone" rev-parse "$reviewed:$dir/$file")" "$file"
       done) \
     <(jq -r '(.license | "\(.blob) \(.path)"), (.files[] | "\(.blob) \(.path)")' "$record")
TZ=UTC git -C "$clone" show -s --format=%cd --date=format-local:%Y-%m-%dT%H:%M:%SZ "$reviewed"

# Rule 11: no output.
diff <(git -C "$clone" ls-tree --name-only "$reviewed" "$dir/skills/" | sed 's|.*/||' | LC_ALL=C sort) \
     <({ jq -r '(.selected.skills + .selected.principles)[] | select(contains("/") | not)' "$record"
         jq -r '(.excluded.skills + .excluded.principles)[].name' "$record"; } | LC_ALL=C sort)

# Rule 12, when last_integrated is set: exits 0.
git -C "$clone" merge-base --is-ancestor "$(jq -r .last_integrated.commit "$record")" "$reviewed"
```

`git rev-parse` prints the hash git stored for a file; to recompute one from the file's bytes, pipe `git -C "$clone" show "$reviewed:$dir/<path>"` into `git hash-object --stdin`.
The offline rules run with `bash cortex/tests/provenance.test.sh`.
