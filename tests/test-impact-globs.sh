#!/bin/bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/docs-manifest.sh"

fixture=$(mktemp -d "${TMPDIR:-/tmp}/claudux-impact-globs.XXXXXX")
trap 'rm -f -- "$fixture/docs-structure.json" "$fixture/impact.json"; rmdir -- "$fixture"' EXIT
export CLAUDUX_DOCS_STRUCTURE="$fixture/docs-structure.json"
export CLAUDUX_STATIC_INDEX_FILE="$fixture/no-index.json"
export CLAUDUX_IMPACT_ALLOWLIST_FILE="$fixture/impact.json"

cat > "$CLAUDUX_DOCS_STRUCTURE" <<'JSON'
{
  "pages": [{
    "id": "api", "path": "docs/api.md", "source_patterns": ["src/**/*.ts"],
    "sections": [
      { "id": "entry", "source_patterns": ["src/*.ts"] },
      { "id": "packages", "source_patterns": ["packages/*/src/**"] },
      { "id": "guides", "source_patterns": ["docs/**"] }
    ]
  }]
}
JSON

CLAUDUX_CHANGED_FILES='
src/index.ts
src/lib/deep/api.ts
src/index.js
src-old/index.ts
packages/web/src/view.ts
packages/web/src-old/view.ts
packages/web/test/src/view.ts
docs/guide/index.md
docs-structure.json
' resolve_impacted_docs_from_changed_files

node - "$CLAUDUX_IMPACT_ALLOWLIST_FILE" <<'NODE'
const assert = require('node:assert/strict');
const { pages, sections } = JSON.parse(require('node:fs').readFileSync(process.argv[2], 'utf8'));
assert.deepEqual(pages.map(p => [p.page_id, p.matched_files]), [
  ['api', ['src/index.ts', 'src/lib/deep/api.ts']]
]);
assert.deepEqual(sections.map(s => [s.section_id, s.matched_files]), [
  ['entry', ['src/index.ts']],
  ['packages', ['packages/web/src/view.ts']],
  ['guides', ['docs/guide/index.md']]
]);
NODE
