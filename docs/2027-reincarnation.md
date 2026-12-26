# Claudux 2027: agent-legibility compiler, or archive

Leo does not use Claudux today. The public product still generates VitePress
sites. Coding agents in 2027 already read the repository. They do not read a
static docs site. This note decides whether to reincarnate the repo or archive
it, and records the smallest useful reincarnation if the proof holds.

## What a 2027 developer hits in 60 seconds

Measured on 2026-12-26 against public `main` (`ccf6d5b`) and the installed
CLI:

- `claudux check` passes when Node and a Claude CLI exist. That only proves
  the generator can start.
- `npx claudux` still resolves the stale npm package `1.1.1`. Current source
  is `2.0.7`. A first install from npm is the wrong product.
- The useful command, `claudux update`, spends model allowance to write
  VitePress pages. Nothing in that loop emits `AGENTS.md`, `llms.txt`, or a
  drift proof an agent can execute.
- Open PRs `#168` and `#169` polish VitePress setup and Ctrl+C. They do not
  change the product.

Stars: 4. Forks: 0. Leo's own fleet instructions live in `AGENTS.md` and
skills, not in Claudux output.

## Why archival can still win

Archive if any of these stay true after one bounded prototype:

1. A committed hand-written `AGENTS.md` plus CI is cheaper to keep true than
   a generator.
2. The generator needs a model to say anything an agent cannot already read
   from the tree.
3. Nobody runs the drift check in CI.

VitePress generation should not be the reason to keep the name. Agents and
humans already have `README.md`. A second HTML site is maintenance without a
reader.

## Reincarnation that can earn the repo

Keep the rails Claudux already got right: committed structure, bounded
patches, hash guards, fail-closed path checks. Point them at agent maps
instead of VitePress.

The 2027 product is a deterministic compiler:

| Output | Job |
| --- | --- |
| `AGENTS.md` | Short map: what this repo is, how to test, where the dangerous paths are |
| `llms.txt` | Stable URLs and file list for tools that fetch a site index |
| `walks.toml` | Named, executable checks (`command`, `cwd`, expected exit) |
| `legibility.json` | SHA-256 of the inputs the map was built from |

No model call is required for the first map. A model may propose wording
later. Code owns the file list, the hashes, and the walk commands.

`claudux check-legibility` fails CI when source files change and the map
hashes do not. That is the drift proof VitePress never had.

Rename is optional. The useful name is the job: an agent-legibility
compiler. `claudux` can stay as the CLI if the README stops promising a docs
site.

## Prototype in this branch

`scripts/legibility_map.py` is the deterministic slice:

```bash
python3 scripts/legibility_map.py --root . --out /tmp/claudux-legible
python3 scripts/legibility_map.py --root . --out /tmp/claudux-legible --check
```

It writes the four artifacts from the tree and CI files only. `--check`
rebuilds the input hash and fails if the committed map is stale.

This is not a release, not a rename, and not a VitePress rewrite.

## Decision rule

- If the prototype maps this repo and a second repo, and `--check` fails
  after a planted source edit, reincarnate along this path and stop
  generating VitePress by default.
- If the maps are no better than the existing `AGENTS.md` / `README.md`,
  archive the GitHub repo and leave the last release tagged.

Do not publish npm, Homebrew, or a GitHub Release for this work without
Leo's word.
