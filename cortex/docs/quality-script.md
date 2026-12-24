# cortex-quality.sh

`cortex/bin/cortex-quality.sh` is the deterministic half of the Cortex quality layer.
It answers five questions with no model call: which quality mode applies to a home and project, which level a task text declares, which risk level a diff implies, how a level's text is added to worker instructions exactly once, and whether a worker's evidence still matches the code being delivered.
This document is the complete interface: arguments, output lines, exit codes, file formats and environment overrides.
Anything that calls the script, such as the launch hook, is built from this document alone.

The script starts no model, no agent, no watcher and no network request.
It reads files and runs `git`.
It writes only the instruction file passed to `render` and, when `render` is given `--references`, the copies in that folder.
It needs bash (stock macOS Bash 3.2 or newer), git and the standard POSIX tools.
It sources `bin/fm-brief-heading-lib.sh`, upstream's single owner of how instruction sections are read, and `cortex/bin/cortex-private-lib.sh`, the single reader of the private layer pointer.

## Conventions

```
cortex-quality.sh resolve [--home-id <id>] [--project <name>]
cortex-quality.sh declared <task-text-file>
cortex-quality.sh floor --diff <range> [--repo <dir>]
cortex-quality.sh render <instruction-file> <level> [--task-data <dir>] [--references <dir>]
cortex-quality.sh check <evidence-file> --level <level> --base <ref> [--repo <dir>]
cortex-quality.sh -h | --help
```

Results go to standard output as one `key=value` line per fact, in the order each section's output table lists them.
The value is the rest of the line and may contain spaces.
Lines that can repeat, such as `match=` and `item=`, appear zero or more times.
Errors go to standard error as one line starting with `cortex-quality: `, naming the file and line number when a file is at fault.

| Exit | Meaning |
| --- | --- |
| 0 | Done. For `check`: every required item is fresh or `n/a`. |
| 1 | `check` only: at least one item failed, is stale, is unproven, is missing, or a line is unreadable. |
| 2 | Usage error; malformed settings, rules, declaration line or level text; a broken private layer pointer; or a git failure. No instruction file was changed. |

Levels are `low`, `standard` and `high`, in that order.
Modes are `off`, `auto` and `strict`.

## Environment

| Variable | Meaning | Default |
| --- | --- | --- |
| `CORTEX_QUALITY_DIR` | The folder holding `rules.default` and the level texts `low.md`, `standard.md` and `high.md`. | `cortex/quality/`, beside the script's `bin/` |
| `CORTEX_PRIVATE_DIR` | The private layer folder. When set and non-empty the pointer file is not read; it must be a folder. | unset |
| `CORTEX_PRIVATE_POINTER` | The pointer file that names the private layer. | `<config>/cortex-private` |
| `FM_HOME` | The home whose config folder holds the pointer. | the repository root above `cortex/` |
| `FM_CONFIG_OVERRIDE` | That home's config folder, as elsewhere in Firstmate. | `$FM_HOME/config` |

Tests set `CORTEX_QUALITY_DIR` to fixture texts and `CORTEX_PRIVATE_DIR` or `CORTEX_PRIVATE_POINTER` to temporary folders, so no test reads a real home or private layer.

## The private layer

The private layer is found in this order:

1. `CORTEX_PRIVATE_DIR`, when set and non-empty.
2. The pointer file, `CORTEX_PRIVATE_POINTER` or `<config>/cortex-private`.

When the pointer file does not exist, the home has no private layer: `resolve` reports `off` and `floor` uses only the default rules.
A pointer that exists but does not resolve by the rules of `cortex/bin/cortex-private-lib.sh` is an error (exit 2) naming the reason, never a silent `off`.
Two files in the private layer are read: `quality.conf` by `resolve`, and `quality-rules` by `floor` and, only to validate it, by `declared`.

## resolve

```
cortex-quality.sh resolve [--home-id <id>] [--project <name>]
```

Prints the quality mode and the minimum level for one home and project, from `quality.conf` in the private layer.
`--home-id` is the home's id as the private layer uses it: `main` for the main home, the second mate's id for a second-mate home.
`--project` is the project name as the Firstmate registry spells it.
Either may be left out, and then no line of that kind can match.

### quality.conf

```
# comments and blank lines are ignored
default auto
home docs-mate off
home main auto min=standard
project payments strict
project notes off
project core strict min=high
```

Each line is `default <mode> [min=<level>]`, `home <id> <mode> [min=<level>]` or `project <name> <mode> [min=<level>]`, with fields separated by blanks.
A comment is a whole line starting with `#`; there are no trailing comments.

Every line is validated on every run, including lines for other homes and projects, and each of these is an error naming the file and line:

- an unknown keyword, mode or level, or a missing name or mode;
- anything other than `min=<level>` after the mode, or anything after it;
- `min=` under `off`, which has no effect;
- `strict min=low`, which contradicts strict's minimum of standard;
- a second `default` line, or a second line for the same home or project.

### Precedence and result

A `project` line for the given project wins over a `home` line for the given home id, which wins over the `default` line.
With no private layer, no `quality.conf`, or no matching line and no `default` line, the mode is `off`.
The minimum is `none` under `off`; under `auto` it is the line's `min=` or `low`; under `strict` it is the line's `min=` or `standard`.

| Line | Meaning |
| --- | --- |
| `mode=<off\|auto\|strict>` | The mode. |
| `min=<none\|low\|standard\|high>` | The lowest level any task in this home and project may get. |
| `source=<where>` | `project <name>`, `home <id>`, `default`, `none (no private layer)`, `none (no quality.conf)` or `none (no matching line)`. |

## declared

```
cortex-quality.sh declared <task-text-file>
```

Prints the level a task text declares in its one `Quality:` line, with the reason the line gives.
Nothing else in the text is read: no word of it and no path it names sets or changes a level.

### The task text

When the file has an unfenced `# Task` heading, as every scaffolded ship instruction does, the task text is that section: from the heading to the next unfenced top-level heading, read with `bin/fm-brief-heading-lib.sh`.
A `Quality:` line in the scaffold's boilerplate is therefore never read as a declaration.
A file without a `# Task` heading is read whole.

### The declaration line

The task text may hold one line that declares a level:

```
Quality: high - the export reads the billing schema
- Quality: standard - only the visible label changes
**Quality:** low - wording only
```

The line starts, after optional blanks, an optional list marker (`-`, `*` or `+`) and optional `**` bold, with `Quality:`, followed by a level and optionally ` - <reason>`.
A mention of `Quality:` inside a sentence is not a declaration.
More than one declaration line, an unknown level, an empty reason, or anything other than ` - <reason>` after the level is an error (exit 2).

A text with no declaration line is no error here: `scope` is printed alone.
A line without a reason prints `declared` and no `reason`.
The launch hook asks for more: it takes the task's level from `declared`, and only when `reason` is printed with it, and stops a launch whose task text has no reasoned line (see "Composing the pieces").

### The rule files

`declared` matches no rule.
It still reads both rule files, only to validate them: a malformed rule then stops the launch of a task, where a person can correct it, and is not first met by a worker's `floor --diff` (see "Rule files").

### Output

| Line | Meaning |
| --- | --- |
| `scope=<task-section\|whole-file>` | Which part of the file was read. |
| `declared=<level>` | Only when a declaration line is present. |
| `reason=<text>` | Only when the declaration has a reason. |

The result does not include the project minimum, which a caller applies itself (see "Composing the pieces").

## floor --diff

```
cortex-quality.sh floor --diff <range> [--repo <dir>]
```

Prints the level the changed paths and lines of a diff imply, whatever the diff's size.
`<range>` is one argument passed to `git diff` as-is, for example `main...HEAD`, `main..HEAD`, or a single revision, which compares it with the working tree.
`--repo` names the repository folder; the default is the current directory.
Renames are read as a deletion and an addition, so both paths are classified.

Path rules are matched against each changed path, and line rules against each added or removed line, so deleting a guarded line counts as much as adding one.
Each file is `low` when it matches a `low` path rule and no `standard` or `high` rule matches it or one of its changed lines.
The level is:

1. `high` when any `high` path or line rule matches: a one-line change under a listed path is `high`;
2. otherwise `low` when the diff changes at least one file and every changed file is `low`;
3. otherwise `standard`, including for an empty diff.

| Line | Meaning |
| --- | --- |
| `level=<level>` | The result. |
| `files=<n>` | The number of changed paths. |
| `low-files=<n>` | How many of them are `low`. |
| `match=<class> path <label>: <path>` | One line per path rule and matching path. |
| `match=<class> line <label>: <path>: <line>` | One line per line rule and file, with the first matching changed line, trimmed to 120 characters. |

A range git does not accept is an error (exit 2) carrying git's first message line.

## Rule files

Rules come from `rules.default` in `CORTEX_QUALITY_DIR`, which is required, followed by `quality-rules` in the private layer when that file exists.
Private rules only add to the defaults; there is no way to remove a default rule.
Both files share one format:

```
# <class> <kind> <label> <pattern>
high path ci (^|/)\.github/workflows/
high line sql-ddl (create|alter|drop)[[:space:]]+table
low path documentation \.(md|mdx|rst|adoc)$
```

| Field | Values |
| --- | --- |
| class | `low`, `standard` or `high` |
| kind | `path` (the changed paths of a diff) or `line` (its changed lines) |
| label | lowercase letters, digits and hyphens; shown in `match=` lines |
| pattern | the rest of the line: a POSIX extended regular expression |

Every pattern is matched case-insensitively.
Line patterns match whole words: the match may not be preceded or followed by a letter, digit or underscore, so `drop table` does not match `backdrop tables`.
Path patterns match anywhere in the path unless the pattern anchors itself.
A line rule must be `high` or `standard`.
An unknown class or kind, a bad label, an empty pattern, an invalid regular expression, or a pattern that matches the empty string is an error naming the file and line.

A rule of kind `word` is refused (exit 2) with one line that names the file and the rule's line and says that word rules are no longer read.
That form matched the words of a task text, which no longer set a level, and nothing reads past such a line, so a launch from a home whose `quality-rules` still holds one stops until the line is removed.

`rules.default` is generic and publishable: it names categories, never a project.
Its comments say which category each rule covers.

### Text an agent is told

A prompt, a skill or an instruction file reads as prose and changes behavior.
The default path rule `agent-instructions` therefore rates a change to one `standard`, where the `documentation` rule alone would call it `low`.
That changes the printed level only: the level texts tell a worker to act on `level=high` and on nothing lower, so to protect such paths, add a private rule at `high`.
It knows such a text by a name that says what it is:

- the instruction files the harnesses read, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md` and `SKILL.md`, and anything under `.agents/`, `.claude/`, `.codex/` or `.cursor/`;
- anything under a folder named `prompts`, `instructions`, `skills` or `agents`, in the singular or the plural, as in `instructions/session.md`;
- a file ending in `.md`, `.mdx` or `.txt` whose name holds `prompt` or `instruction`, as in `config/system-prompt.md`.

The price is that documentation kept under such a name, as in `docs/agents/overview.md`, is rated `standard` too.

No default rule can know a text by a name only one project uses: a folder of reply templates, or a page an agent reads as its contract.
Such a file ends in `.md`, so a change to it is rated `low`, as documentation.
A project that keeps behavior in text names its text paths in `quality-rules` in the private layer, at `standard`, or at `high` where the text governs something consequential:

```
high path product-text (^|/)playbooks/
```

## render

```
cortex-quality.sh render <instruction-file> <level> [--task-data <dir>] [--references <dir>]
```

Appends one top-level section, `# Quality: <level>`, holding that level's text, to the end of the instruction file.

- Under level `off` it prints `render=off` and reads and writes nothing, so the file stays byte-identical.
- When the file already holds an unfenced `# Quality: low`, `# Quality: standard` or `# Quality: high` heading, it writes nothing and prints `render=present <that level>`, whatever level was asked for.
  A caller that wanted a different level compares the two.
- Otherwise it appends, in one write, a newline if the file does not end with one, a blank line, and the level text, ending with a newline, then prints `render=added <level>`.

Any error (exit 2) leaves the instruction file unchanged.

### Reference copies

A level text names other files in the quality folder, such as `{QUALITY}/benchmark.md`, and a worker opens them by path.
Without `--references` the section names them where they are stored.
With `--references <dir>`, an absolute path, `render` first copies them into `<dir>` and the section names the copies, so a caller can put them in a folder the worker is allowed to read.

- The level's own text is copied first, as `<level>.md`.
  It is the record of the text the section was made from, and `check` reads the required items from it (see "Which text is read").
- Every file the level text names is copied, and every file a copied file names in turn, each once.
  A low text that names the high text therefore brings the files the high text names.
- A copy is the stored file with its placeholders filled in as in the section, `{QUALITY}` standing for `<dir>`, so a worker sent to a copy finds real paths in it.
  A leading attribution block stays in a copy.
- `<dir>` is created when it is missing, and a copy left there by an earlier run is replaced.
- After `render=added <level>` it prints one `reference=<path>` line per copy, the level's own text first.
- Nothing is copied under `off`, or when the file already holds a quality section.
- Every copy is prepared before the first is written.
  A `{QUALITY}` that is not followed by the name of a file in the quality folder, an unknown placeholder in a named file, `{TASK_DATA}` in one without `--task-data`, or a `<dir>` that is a file or the quality folder itself is an error that writes nothing.
- When a copy cannot be written, the copies written before it stay and the instruction file is unchanged.

### Level texts

The text for a level is `<level>.md` in `CORTEX_QUALITY_DIR`.
The level texts are owned by their own task; this script defines only the contract they meet:

- A leading attribution block is not part of the text, so a text can name the upstream file it adapts.
  The block is present when line 1 starts with `<!--`; it runs through the first line that ends with `-->` and takes the blank lines right after it.
  `render` and `check` read the text without it, so a text with the block appends exactly the section the same text without it would.
  A block that no line closes is an error.
- After any such block, the first line is exactly `# Quality: <level>`.
- No other unfenced line is a top-level heading, so the text is one section.
- `{QUALITY}` stands for the absolute path of the folder the worker reads the named files from: the quality folder, or the `--references` folder (see "Reference copies").
  It is followed by the name of a file in the quality folder, for example `{QUALITY}/benchmark.md`.
  A file named this way may use the same three placeholders and name further files the same way.
- `{QUALITY_SCRIPT}` stands for the absolute path of this script, for example `{QUALITY_SCRIPT} check`, so no rendered path depends on where the quality folder sits.
- `{TASK_DATA}` stands for the task's data folder, for example `{TASK_DATA}/evidence.md`.
  A text that uses it needs `--task-data <dir>`, an absolute path; a trailing slash is dropped.
- Any other placeholder of the form `{NAME}`, in capitals, is an error, so a text and the script cannot drift apart silently.
  The text is read for placeholders as written, once: a path that is filled in may itself hold an upper-case word in braces, as a home under a folder named `{NAME}` does, and that word is part of the path, never a placeholder.
- A text that asks for evidence names the items on one line, `Evidence items: <id>, <id>, ...` (see `check`).
  It also tells the worker the evidence line format, because the worker never reads this document.
  No item is named `raised`: that word starts a raise line (see "A raise").
- The standard and high texts carry the benchmark pointer, `{QUALITY}/benchmark.md`; a task declared `low` gets none, even when its text claims speed or size.

## check

```
cortex-quality.sh check <evidence-file> --level <level> --base <ref> [--repo <dir>]
```

Gives a verdict on a worker's evidence file: whether every required item has a passing line for the code being delivered.
`--level` is the task's level, `--base` the branch the work started from and will land on, and `--repo` the worker's repository folder (default: the current directory).
A raise line in the evidence file makes the level `high`, whatever `--level` names (see "A raise").

### Required items

The required items are those the level's text names on its `Evidence items:` line, an optional list marker first, ids separated by commas or blanks, backticks and a final full stop ignored.
A level text without that line requires nothing.
When nothing is required and the evidence file does not exist, the verdict is a pass.

### Which text is read

A worker is judged by the text it was given, not by what the stored text says later.
`check` looks for `quality/<level>.md` in the folder that holds the evidence file.
That is where `render --references <task-data>/quality` leaves a copy of the level's text when a task is launched, for the level it is launched at and for the high text a raise leads to.

- **A copy is there.**
  The required items are read from it, by the same contract as a stored text.
  The stored text is not needed, so a home that was updated while the task was under way changes nothing for it.
- **No copy is there.**
  The stored text `<level>.md` in `CORTEX_QUALITY_DIR` is read.
  That is the case for a task launched before copies existed, for a level the launch never copied, and for an evidence file kept somewhere else.
- **The copy was edited.**
  `check` cannot tell an edited copy from an older text, so it reads the copy as it stands.
  It always prints which text it read, and when the stored text names other items than the copy it prints one `note=` line with both lists, so whoever reads the verdict can see that the two differ.
- **The copy is no longer a level text.**
  A copy that breaks the level text contract, or a folder or a link in its place, is an error (exit 2).
  The verdict is never handed to the stored text in silence.

### The evidence file

```
# Evidence for this task
blast-radius | pass | 3f2a9c1e0b7d4a65 | grep -rn 'order_total' src/
safety-fact | pass | 3f2a9c1e0b7d4a65 | bash tests/totals.test.sh | tee run.log
rollback | n/a: the change adds a read-only report
twice-run | fail | 3f2a9c1e0b7d4a65 | bash tests/twice.test.sh
```

- An item line is `<item> | <result> | <commit> | <command>`.
  The command is everything after the third `|`, so it may contain `|` itself.
- An `n/a` line is `<item> | n/a: <reason>`, with a non-empty reason, and passes without a commit.
- `<item>` is letters, digits and hyphens, read as lowercase.
- `<result>` is `pass`, `fail`, `stale` or `unproven`, read as lowercase.
- `<commit>` is the full or abbreviated hexadecimal id printed by `git rev-parse HEAD` when the command ran, 7 to 64 characters.
  A symbolic name such as `HEAD` is refused, because it would always look fresh.
- A raise line is `raised | <reason>`, with a non-empty reason; it is no item (see "A raise").
- A line may start with `- ` or `* `, and blank lines and lines starting with `#` are ignored.
- Any other line is unreadable: it is reported and fails the check, so no prose can stand in for evidence.
- When an item has several lines, the last one counts, so a rerun is recorded by adding a line.

### A raise

A worker whose level text tells it to raise its level records that in its evidence file, in one line:

```
raised | the change rewrites the sign-in redirect
```

A file that holds such a line is the evidence of a high task, whatever level `--level` names.
`check` reads the required items of the high text, found by the rule of "Which text is read", and prints one `raised=` line with the reason.
A caller that passes the level a task was launched at, as the task's record holds it, therefore still gets the verdict for the level the work is held to.

- The word is read as an item's is: in any case, and after an optional `- ` or `* `.
- Everything after the first `|` is the reason. When several lines raise, the last reason given is the one printed.
- A raise line without a reason is unreadable and fails the check, and the file is still judged as `high`.
- A sentence about a raise, with no `|`, is not a raise line: it is unreadable like any other prose, and the level stays.
- Because the word is taken, a level text that names `raised` as an evidence item is an error (exit 2).

The raise is a line here and not a status line because every status line wakes the supervising session, and nothing read that line afterwards.
The evidence file is where `check` and a reader of the task's folder already look.
Nothing tells the supervising session at the moment of a raise: it learns of one from the worker's report of finished work, which the level texts ask to name the raise, and from this line.

### Freshness

The patch id of a commit is `git patch-id --stable` of the diff from the commit's merge base with `--base` to the commit.
A `pass` line is fresh when the patch id at its commit equals the patch id at `HEAD`.
The same patch after a rebase is therefore still fresh, while any later change to the branch's diff makes every earlier line stale.
A commit that does not exist, or an abbreviation that is ambiguous, is stale.

### Output

| Line | Meaning |
| --- | --- |
| `head=<commit>` | The `HEAD` commit checked against. |
| `patch=<id\|none>` | The patch id at `HEAD`; `none` for an empty branch diff. |
| `raised=<reason>` | Only when the evidence file holds a raise line: the file is judged as `high`. `(no reason given)` stands for a raise line without a reason. |
| `text=<path>` | The level text the required items were read from: the copy beside the evidence file, or the stored text. |
| `note=the stored text for <level> names other evidence items (<ids>) than this copy (<ids>)` | Only when a copy was read and the stored text names a different list; `none` stands for an empty list. |
| `item=<id> fresh at <commit>` | A passing line for the current patch. |
| `item=<id> n/a: <reason>` | An `n/a` line. |
| `item=<id> failed at <commit>: <command>` | A `fail` line. |
| `item=<id> unproven at <commit>: <command>` | An `unproven` line. |
| `item=<id> stale at <commit>: <why>` | Marked `stale`, a different patch, or a commit not found. |
| `item=<id> missing` | A required item with no line. |
| `line=<n> unreadable: <why>` | A line that is not an item line. |
| `verdict=pass: <n> fresh, <n> n/a` | Every item is fresh or `n/a`, and none is missing. |
| `verdict=pass: no evidence required at <level> and no evidence file` | Nothing was required and there is no file. |
| `verdict=fail: <n> failed, <n> stale, <n> unproven, <n> missing, <n> unreadable` | Anything else; the exit status is 1. |

Item lines come in the order items first appear in the file, then the missing items in the order the level text names them, then unreadable lines.
A missing `--level` or `--base`, an unknown level, a base that is not a commit, a folder that is not a repository, or no merge base is a usage error (exit 2).

## Composing the pieces

The launch hook, the worker and a ready-claim gate use the subcommands together like this:

1. `resolve` with the home id and project.
   Under `mode=off` stop: write nothing, add nothing.
2. `declared` on the instruction file.
   The launch hook takes the task's level from the declaration line: it needs `declared` and `reason`, and stops the launch when either is missing.
   The task's level is the higher of `resolve`'s `min` and `declared`.
3. `render` the instruction file at that level, with `--task-data` set to the task's data folder and `--references` set to `quality` inside it, so every file the section names is one the worker may read, and `check` later finds the copy of the level's text beside the evidence file.
   On a relaunch it prints `render=present <level>` and changes nothing.
4. Before calling the work ready, the worker runs `floor --diff <base>...HEAD`; a level above the recorded one means the work deserves the higher level's checks, and the worker writes a raise line into its evidence file.
5. `check <task-data>/evidence.md --level <level> --base <base>` gives the evidence verdict, by the copy of the level's text that step 3 left in `<task-data>/quality/`, or by the copy of the high text there when the evidence file holds a raise line.

What is mechanical here: `off` leaves instructions untouched, a launch needs a declared level with a reason, a section is added at most once, the floor from the paths and lines of a diff, and the evidence verdict on presence, results and freshness.
What stays advisory: whether the declared level fits the task, whether its reason is a good one, and whether the worker ran what its evidence line says, since `check` can only read what was recorded.
