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

Read the source beside each proposed command before you run it. In this
checkout, `npm test` calls `tests/run-tests.sh`. That runs only the core
suite. The map lists the extended suite separately as `bash tests/run-all.sh`.
The mapper never runs candidate commands or claims they passed.

To watch the check catch an edit without changing your checkout, run
`python3 tests/test_legibility_map.py`. The tests create disposable Git
projects. They add and remove check entry points, change a source file, edit
the generated instructions and try to redirect writes through symbolic links.

## What the files mean

| Local file under `.legible/` | What an agent gets |
| --- | --- |
| `AGENTS.md` | Declared runtime versions, a short directory map and each candidate command with its source. Open it explicitly. The root instructions stay in place. |
| `llms.txt` | Local links from the map to the indexed files. Nothing is uploaded or served. |
| `walks.toml` | Candidate checks with name, command, source, optional script entry point, working directory and expected exit code. |
| `legibility.json` | The input paths and content hashes, the combined digest, and hashes of the generated text files. |

Git's index determines membership. The working files supply the bytes, so
an unstaged edit counts. Inputs include selected source extensions, root
manifests and GitHub workflows. The prototype skips untracked files, links,
submodules, the selected output directory, root docs and generated directories.
It hashes workflows but does not interpret their jobs. The small command
detector recognizes npm test and lint scripts, three shell suite paths and a
Python demo. An unrecognized project gets an empty list. When a package
script exactly wraps a known command, the map records both files and lists
the command once. It omits that wrapper if the target disappears. It does
not parse arbitrary shell scripts.

Check your interpreter before you run the suite. The map shows simple
numeric ranges declared in `project.requires-python` or `engines.node`.
It does not inspect your system or infer missing requirements. For example,
a system Python 3.9 can start a shell suite that requires Python 3.11 and
then fail midway through it. A runtime edit gets its own drift warning.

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

## Proposed January 2027 trial

One maintainer prepares the comparisons in week one. In weeks two and
three, two other maintainers each try the same ten tasks in fresh checkouts.
Swap which maintainer gets the map for the second task in each repository.
Include time to generate and read the map. Stop the timer at the first
correct command, then verify its outcome independently. Record a miss if
no correct command was chosen within 60 seconds. Count a skipped or empty
test run as a miss when the task calls for tests.

| Checkout | First task | Second task |
| --- | --- | --- |
| A documentation generator | Run just the core tests | Find and run the extended suite |
| A local skill manager | Choose a compatible Python and run the demo | Run its suite with a disposable home |
| A storage CLI | Run the project-folder tests | Check the full suite without scanning user data |
| A voice harness | Run the offline tests | Check a second feed on one fake microphone |
| A currency worker | Reproduce a missing-day quote offline | Run the contract suite |

Some tasks deliberately need more than the current map covers. Inspecting
the README or CI is allowed in both groups. A maintainer records whether
the map actually helped. In week four, compare the results and decide.

1. **Measure discovery.** Pin the same commit and prerequisites for both
   maintainers. Save the task, revision, comparison group, command, duration,
   test count and result locally. Compare medians across all ten tasks per
   group, counting a miss as 60 seconds. Report misses separately.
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
