#!/bin/bash
# Tests for lib/project.sh config parsing (jq and non-jq paths, minified JSON,
# sibling-key isolation, nested project objects, legacy .claudux.json, malformed JSON)
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$SCRIPT_DIR/test-harness.sh"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/claudux-project-config.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT

# Create a PATH directory that exposes standard tools + node, but shadows jq out.
NO_JQ_BIN="$TMP_ROOT/no-jq-bin"
mkdir -p "$NO_JQ_BIN"
for tool in node bash sh awk sed grep head tr cat find rm mkdir printf; do
    tool_path="$(command -v "$tool" 2>/dev/null || true)"
    if [[ -n "$tool_path" ]]; then
        ln -sf "$tool_path" "$NO_JQ_BIN/$tool"
    fi
done

run_loader() {
    local dir="$1"
    local use_no_jq="$2"
    local extra_lib_dir="${3:-}"
    (
        cd "$dir" || exit 1
        if [[ "$use_no_jq" == "1" ]]; then
            export PATH="$NO_JQ_BIN"
        fi
        if [[ -n "$extra_lib_dir" ]]; then
            export LIB_DIR="$extra_lib_dir"
        fi
        source "$REPO_ROOT/lib/project.sh"
        load_project_config
        printf 'NAME=%s|TYPE=%s|MODEL=%s\n' "$PROJECT_NAME" "$PROJECT_TYPE" "$PROJECT_MODEL"
    )
}

echo "=== Project Config Parser Tests ==="

# 1. Standard claudux.json (both with jq and without jq)
case1="$TMP_ROOT/case1"
mkdir -p "$case1"
cat > "$case1/claudux.json" <<'JSON'
{
  "project": {
    "name": "Acme Docs",
    "type": "python",
    "model": "opus"
  }
}
JSON
out_jq="$(run_loader "$case1" 0 2>&1)"
assert_eq "standard claudux.json (default PATH)" "NAME=Acme Docs|TYPE=python|MODEL=opus" "$out_jq"
out_nojq="$(run_loader "$case1" 1 2>&1)"
assert_eq "standard claudux.json (no jq / node path)" "NAME=Acme Docs|TYPE=python|MODEL=opus" "$out_nojq"

# 2. Sibling-object key isolation: omitted project.model must NOT steal sibling model
case2="$TMP_ROOT/case2"
mkdir -p "$case2"
cat > "$case2/claudux.json" <<'JSON'
{
  "project": {
    "name": "Alpha",
    "type": "go"
  },
  "other": {
    "name": "WrongName",
    "type": "rust",
    "model": "stolen-model"
  }
}
JSON
out_jq="$(run_loader "$case2" 0 2>&1)"
assert_eq "sibling isolation (default PATH)" "NAME=Alpha|TYPE=go|MODEL=" "$out_jq"
out_nojq="$(run_loader "$case2" 1 2>&1)"
assert_eq "sibling isolation (no jq)" "NAME=Alpha|TYPE=go|MODEL=" "$out_nojq"

# 3. Minified single-line claudux.json with duplicate key names in sibling block
case3="$TMP_ROOT/case3"
mkdir -p "$case3"
printf '{"project":{"name":"App","type":"rust","model":"fable"},"other":{"name":"Wrong","type":"python","model":"bad"}}\n' > "$case3/claudux.json"
out_nojq="$(run_loader "$case3" 1 2>&1)"
assert_eq "minified JSON picks project fields, not trailing sibling (no jq)" "NAME=App|TYPE=rust|MODEL=fable" "$out_nojq"

# 4. Nested object inside project before type/model
case4="$TMP_ROOT/case4"
mkdir -p "$case4"
cat > "$case4/claudux.json" <<'JSON'
{
  "project": {
    "name": "NestedApp",
    "meta": {
      "owner": "team",
      "type": "not-project-type"
    },
    "type": "python",
    "model": "fable"
  }
}
JSON
out_nojq="$(run_loader "$case4" 1 2>&1)"
assert_eq "nested object inside project does not cut off later keys (no jq)" "NAME=NestedApp|TYPE=python|MODEL=fable" "$out_nojq"

# 5. Legacy .claudux.json loads name, type, and model consistently with and without jq
case5="$TMP_ROOT/case5"
mkdir -p "$case5"
cat > "$case5/.claudux.json" <<'JSON'
{
  "name": "LegacyApp",
  "type": "go",
  "model": "opus"
}
JSON
out_jq="$(run_loader "$case5" 0 2>&1)"
assert_eq "legacy .claudux.json loads name/type/model (default PATH)" "NAME=LegacyApp|TYPE=go|MODEL=opus" "$out_jq"
out_nojq="$(run_loader "$case5" 1 2>&1)"
assert_eq "legacy .claudux.json loads name/type/model (no jq)" "NAME=LegacyApp|TYPE=go|MODEL=opus" "$out_nojq"

# 6. Legacy .claudux.json with non-string name does not leak raw JSON line
case6="$TMP_ROOT/case6"
mkdir -p "$case6"
cat > "$case6/.claudux.json" <<'JSON'
{
  "name": 12345,
  "type": "python"
}
JSON
out_nojq="$(run_loader "$case6" 1 2>&1)"
assert_eq "non-string name in .claudux.json falls back cleanly (no jq)" "NAME=Your Project|TYPE=python|MODEL=" "$out_nojq"

# 7. Malformed claudux.json emits a warning and falls back to defaults + auto-detection
case7="$TMP_ROOT/case7"
mkdir -p "$case7"
printf '{"project": {"name": "Broken"' > "$case7/claudux.json"
touch "$case7/go.mod"
out_jq="$(run_loader "$case7" 0 2>&1)"
assert_contains "malformed claudux.json warns (default PATH)" "$out_jq" "Invalid JSON in claudux.json"
assert_contains "malformed claudux.json falls back to auto-detect go (default PATH)" "$out_jq" "NAME=Your Project|TYPE=go|MODEL="
out_nojq="$(run_loader "$case7" 1 2>&1)"
assert_contains "malformed claudux.json warns (no jq)" "$out_nojq" "Invalid JSON in claudux.json"
assert_contains "malformed claudux.json falls back to auto-detect go (no jq)" "$out_nojq" "NAME=Your Project|TYPE=go|MODEL="

# 8. Unknown project.type warns and falls back to auto-detection; template-backed type accepted
case8="$TMP_ROOT/case8"
mkdir -p "$case8"
cat > "$case8/claudux.json" <<'JSON'
{
  "project": {
    "name": "UnknownType",
    "type": "bogus-framework"
  }
}
JSON
touch "$case8/Cargo.toml"
out_unk="$(run_loader "$case8" 1 "$REPO_ROOT/lib" 2>&1)"
assert_contains "unknown project.type warns" "$out_unk" "Unknown project.type"
assert_contains "unknown project.type falls back to detected rust" "$out_unk" "NAME=UnknownType|TYPE=rust|MODEL="

case9="$TMP_ROOT/case9"
mkdir -p "$case9"
cat > "$case9/claudux.json" <<'JSON'
{
  "project": {
    "name": "FlutterApp",
    "type": "flutter"
  }
}
JSON
out_tpl="$(run_loader "$case9" 1 "$REPO_ROOT/lib" 2>&1)"
assert_eq "template-backed project.type accepted without warning" "NAME=FlutterApp|TYPE=flutter|MODEL=" "$out_tpl"

test_summary
