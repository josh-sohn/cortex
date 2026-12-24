# Quality texts

`cortex/quality/` holds the five texts a worker reads under the Cortex quality layer.
Three are level texts, `low.md`, `standard.md` and `high.md`: the quality script appends one of them to a worker's instructions as the section `# Quality: <level>`.
Two are reference files, `blast-radius.md` and `benchmark.md`: a worker opens one by path only when a level text sends it there.
This page records where each sentence group comes from, what was deliberately left out, and what to keep true when a text changes.
`cortex/docs/quality-script.md` owns the script that delivers and checks them, including the level text contract and the evidence file format.

Everything these texts ask for is advisory: a worker can skip it.
What is mechanical is the script's side: which level a task gets, that the section is appended once, and the verdict on the evidence file.

## The files

| File | How it reaches a worker | Word limit |
| --- | --- | --- |
| `low.md` | appended to the instructions of a low-risk task | 50 |
| `standard.md` | appended to the instructions of a standard task | 130 |
| `high.md` | appended to the instructions of a high-risk task, or read by path after a raise | 250 |
| `blast-radius.md` | read by path from the high text | none |
| `benchmark.md` | read by path from the standard and high texts | none |

`cortex/tests/quality-texts.test.sh` enforces the limits and every rule below that a script can check.
A limit counts the appended text, so a leading comment header costs a worker nothing.
A new sentence has to fit under the limit or displace an old one.
A limit is a ceiling, not a target: a requirement is never dropped to save words, and a text is not padded to reach its limit.

## Rules the texts follow

- A text says what to do and what evidence to leave, in imperative sentences a worker can act on with the task and the repository alone.
- A level text names an evidence item by the id the worker writes in the evidence file, so the instruction and the checked line share one word.
- The raise rule is one line in the low text and one in the standard text, for the same list of surfaces.
  The high text has none: no level is above it, so the rule could never apply there.
- The low text is its raise rule and nothing else.
- A raise is recorded as the line `raised | <reason>` in the evidence file, which the evidence check reads, and named in the report of finished work, which is the only place the supervising session learns of it.
  No text asks for a status line: each one wakes the supervising session, and a raise asks nothing of it.
- Both raise rules name the script's reading of the real diff, `floor --diff`, as a second condition, to be run before finished work is reported.
  A verdict of `standard` on a low task's diff asks nothing: the low text has no rule for it.
- The surfaces the raise rule lists are the high-risk categories of `cortex/quality/rules.default` in plain words, so a worker's reading of the code and the script's rules look for the same things, and two more that no path or line shows, retries and concurrency, which only the worker's reading can find.
- The low text names one file to read, `high.md`, and the high text names two reference files.
- The standard and high texts carry the pointer to `benchmark.md`, because those are the levels a task that claims speed or size belongs at; a task declared low gets no pointer, whatever its text claims.
- The evidence check is asked for before every `done` or `paused` that reports finished work, not before `done` alone.
  A worker's first report of finished work is not always `done` and not always its last line: one told to hold a draft for approval reports it with `paused`, and a pipeline worker reports `done` more than once.
- No text asks for a second reviewer: the validation pipeline is the only reviewer.

## Where each sentence group comes from

Upstream paths are relative to the `pstack/` directory recorded in `cortex/provenance/pstack.json`.
"Local" marks a sentence that adapts no upstream text.

### low.md

| Sentence group | Source |
| --- | --- |
| The raise rule | Local: the worker's own reading of the code is the second chance to catch risk the task's line did not show. |
| The diff floor, as the raise rule's second condition | Local: a task declared low gets one mechanical reading of its real diff before it is reported, the same one the standard text asks for. |

### standard.md

| Sentence group | Source |
| --- | --- |
| Run the changed behavior itself, not a proxy; an unrun check is `unproven` | `skills/principle-prove-it-works/SKILL.md`: verify the real thing, and a proxy or a self-report does not count. |
| A bug fix adds `regression`, or says why not and records the closest runnable check | `skills/tdd/SKILL.md`: the failing-before and passing-after evidence, and its rule against forcing a test where none is practical. |
| The evidence line with its commit, the required item, the check before every report of finished work | Local: the script's evidence contract, whose idea that evidence covers a patch comes from `skills/poteto-mode/playbooks/shipping.md`. |
| The diff floor, as the raise rule's second condition | Local: the script's verdict on the real diff is the third chance to catch risk. |
| The benchmark pointer and the raise rule | Local. |

### high.md

| Sentence group | Source |
| --- | --- |
| `blast-radius`: what can break beyond what a search shows | `skills/blast-radius/SKILL.md`: listing callers is not the job. |
| `safety-fact`: one fact, proven by a run that fails loudly | `skills/blast-radius/SKILL.md`: the one fact a change is safe because of. |
| Two shapes for an interface, schema or type others use | `skills/architect/SKILL.md`: two shapes, one owner per piece of state, callers need to know least. |
| Existing callers keep working unless the task says otherwise | Local: backward compatibility is the default for a shared surface. |
| `verification` and `regression` | As in `standard.md`. |
| `twice-run`: run twice, stop halfway and rerun | `skills/principle-make-operations-idempotent/SKILL.md`: its test of an operation that must converge. |
| `twice-run`: race it against another writer | `skills/principle-separate-before-serializing-shared-state/SKILL.md`: concurrent writers to one target. |
| `rollback`: show it can be turned off or undone | Local: a way back that was never exercised is a hope, so the text asks for the run, not the statement. |
| `n/a: <reason>` only when an item truly does not apply | Local: an item is answered, never skipped, and trivial cases stay cheap. |
| `pass` means you ran it; reasoning alone is `unproven` | `skills/blast-radius/SKILL.md`: its five steps of certainty, reduced to the two results the check can read. |
| The check before every report of finished work, rerunning stale lines | Local: evidence has to match the revision being delivered. |

### blast-radius.md

| Sentence group | Source |
| --- | --- |
| The opening and steps 1, 2, 5 and 6 | `skills/blast-radius/SKILL.md`, steps 1 to 5 and its list of how sure you are. |
| Step 3, where a search stops | The same file, with its front-end timing examples replaced by general ones, and these local additions: old and new code during a rollout, a cache entry, rows the old code already wrote, shared state, an integration, prompt or configuration text. |
| Step 4, every code path that can create the fault | Local: when something wrong gets created, the cause is often a second path nobody listed. |
| Three lists that keep confirmed risks apart from cleared and unchecked ones | The same file's confirmed and cleared lists, with the unchecked list added locally. |
| What the two evidence lines hold | Local. |

### benchmark.md

| Sentence group | Source |
| --- | --- |
| Before running, questions 1 to 7, and the report | `skills/benchmark-checklist/SKILL.md`. |
| The result that would change your decision | `skills/principle-explain-the-number/SKILL.md`. |
| "Not measured" for a number nobody measured | Local. |
| The baseline as a side, measured the same way | Local wording of the upstream rule that both sides run alike. |
| Question 8, what the gain cost and what else it touched | Local: resource use and regressions on neighbouring paths. |
| The `benchmark` evidence line | Local. |

## Attribution

Each file that adapts upstream text starts with one HTML comment naming the upstream files, the upstream commit, the license and its copyright line, and the notice file.
The commit is the one the text was adapted from, and it changes only when the text is adapted again.
`low.md` has no header because it adapts nothing.
`cortex/provenance/pstack.json` maps every upstream file to the local files that draw on it, and the test checks each header against that record.
When a text starts or stops drawing on an upstream file, the same change updates the record and the header.

## Left out, and why

- A second reviewer or an adversary text: the pipeline's review is the independent review, and a file that exists invites use.
- Panels of several models, in `skills/blast-radius/SKILL.md` step 6 and the hand-off in `skills/architect/SKILL.md`: they are model calls, which this layer never adds.
- General engineering rules such as writing the failing test first, running the existing tests, stating the rollback path, writing a design note and reporting honestly: a project's and an operator's own conventions own those, so the texts ask only for the evidence such rules produce.
- The rest of `skills/tdd/SKILL.md`, its workflow and guardrails: the same reason.
- The design advice in the two principle files, such as deriving each step from existing state or giving each writer its own target: the high text keeps their tests, not their designs.
- "Each task has one way" and "redesign instead of patching" from `skills/architect/SKILL.md`: the first is another general rule left to conventions, and the second invites rework a task did not ask for.
- "Suspect the observation method first" and "script the check" from `skills/principle-prove-it-works/SKILL.md`: the evidence line already asks for a command.
- The five steps of certainty inside the high text: the reference file carries them, and the level text needs only the line between a run and reasoning.
- Named profiling tools, the rank-sum test and the pull request advice in `skills/benchmark-checklist/SKILL.md`: tools differ per project, and pull request shape belongs to the project.
- The `n/a` form in the standard text, and the result words `fail` and `stale` everywhere: the check names them in its own output when a worker needs them.
- A list of what to verify per technology, and any project or product name: the texts are generic and publishable.

## Reading the high text by path

A worker that raises its level reads the high text at the path its own section names.
When the launch hook delivered the section, that path is a copy in the task's data folder with every placeholder filled in, beside copies of the two reference files (`cortex/docs/quality-script.md`, "Reference copies").
When a section was rendered without reference copies, the path is `high.md` as stored, with `{QUALITY}`, `{QUALITY_SCRIPT}` and `{TASK_DATA}` not filled in.
`{QUALITY}` is then the folder that file is in, `{QUALITY_SCRIPT}` is the quality script its own section named, and `{TASK_DATA}/evidence.md` is the evidence file its own section named.
The low and standard texts each give all three rendered paths for that second case.

## Changing a text

1. Edit the text, one sentence per line.
2. Update the item table in `cortex/tests/quality-texts.test.sh` when a required phrase changes.
3. Keep the raise rule's list of surfaces the same in the low and the standard text, and keep the rule out of the high text.
4. Update the header and `cortex/provenance/pstack.json` together when an upstream source is added or dropped.
5. Run `bash cortex/tests/quality-texts.test.sh`.
