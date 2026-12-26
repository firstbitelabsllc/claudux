# Claudux in 2027

## Decision

Test one job for a coding agent entering an unfamiliar checkout. **Find a real
check, show the file that defines it, and tell the agent when the evidence
has changed.** Keep the documentation generator available during the trial.
A rename or a second documentation site would not answer this question.

The baseline is a short hand-written `AGENTS.md`, `git ls-files` and the
project's CI. A generator earns its upkeep only when it helps a new developer
choose a working command more often or faster than that baseline.

## Try the prototype

Use a Git checkout of this branch and Python 3.11 or newer. No install,
account, model or network access is needed.

```sh
python3 scripts/legibility_map.py
cat .legible/AGENTS.md
python3 scripts/legibility_map.py --check
```

Read the source beside each proposed command before you run it. For example,
this repository lists `npm test` from `package.json`. That script runs only
the core suite. A maintainer can see why passing it would leave other checks
open. The mapper never runs candidate commands or claims they passed.

To watch the check catch an edit without changing your checkout, run
`python3 tests/test_legibility_map.py`. The tests create disposable Git
projects. They add and remove check entry points, change a source file, edit
the generated instructions and try to redirect writes through symbolic links.

## What the files mean

| Local file under `.legible/` | What an agent gets |
| --- | --- |
| `AGENTS.md` | A short directory map and each candidate command with its source. Open it explicitly. The root instructions stay in place. |
| `llms.txt` | Local links from the map to the indexed files. Nothing is uploaded or served. |
| `walks.toml` | Candidate checks with a name, command, source, working directory relative to the checkout, and expected exit code. |
| `legibility.json` | The input paths and content hashes, the combined digest, and hashes of the generated text files. |

Git's index determines membership. The working files supply the bytes, so
an unstaged edit counts. Inputs include selected source extensions, root
manifests and GitHub workflows. The prototype skips untracked files, links,
submodules, the selected output directory, root docs and generated directories.
It hashes workflows but does not interpret their jobs. The small command
detector recognizes npm test and lint scripts, two shell suite paths and a
Python demo. An unrecognized project gets an empty list.

Use `--root PATH` for another checkout. `--out PATH` is relative to the
calling directory. Choose an empty directory on a physical path with no
symbolic links. Keep maps local because filenames alone can be sensitive.
If a person edited a generated text file, write to a different empty directory
and compare the two before replacing anything.

| Exit | Meaning of `--check` |
| --- | --- |
| 0 | All four files match the selected inputs. |
| 1 | A file is missing or stale. The report names changed inputs when the previous manifest is readable. |
| 2 | The checkout, output path or input format cannot be used safely. |

Keep this first check advisory. When a map goes stale, the report distinguishes
a changed command list, a changed file that defines a command, and an edit
elsewhere. For example, changing the script behind `npm test` warrants review
even though the command looks the same. Any edit to its `package.json` triggers
that reminder. A routine change to application code still makes the map stale.
It should never block a merge on its own.

## How to decide whether to keep it

1. **Measure discovery.** Use five different repositories and two unfamiliar
   tasks per repository. Give fresh sessions the same commit and task. Half
   start with the baseline and half with the map, then swap on the second
   task. Record time to the first relevant command and whether its expected
   tests actually ran. A zero-test result fails. Save only the revision,
   command, duration, test count and result locally.
2. **Prove the difference.** Plant a renamed test script, a removed entry
   point and a harmless implementation-only edit in disposable copies.
   Require both broken entry points to be identified for every repository.
   The harmless edit must not become a blocking instruction change.
3. **Earn continued maintenance.** Continue only if at least two independent
   maintainers use the check on two subsequent changes each, the map gets
   at least eight of ten tasks right in under a minute, and its median time
   to a correct command is at least 30% lower without a lower success rate.
   These are proposed thresholds. The automated tests establish file and
   drift behavior only.

If the trial succeeds, add a local `claudux map` command with an explicit
`--check` mode. Let maintainers approve a small list of checks and attach a
CI result with its exact revision, command, exit code and test count. Reject
a result from another revision. Reuse the existing patcher's protection for
handwritten sections. Keep command execution in the project's test runner.

If the trial fails, fold any useful checks into each project's existing CI.
Document the last working source revision, how to preserve pinned sections,
and how to remove local generated maps. Leave tags and history available.
After maintainer approval, mark the repository read-only and point existing
users to the migration note. Package deprecation and distribution changes
need separate approval.
