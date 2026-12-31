#!/usr/bin/env bash
set -u
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-harness.sh"

REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TEST_TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/claudux-interrupt-test.XXXXXX") || exit 1
trap 'rm -rf "$TEST_TMP_ROOT"' EXIT

PROJECT_DIR="$TEST_TMP_ROOT/project"
STUB_BIN="$TEST_TMP_ROOT/bin"
mkdir -p "$PROJECT_DIR/docs/node_modules/vitepress" "$STUB_BIN"
git -C "$PROJECT_DIR" init -q
printf '{"scripts":{"docs:dev":"vitepress dev"}}\n' > "$PROJECT_DIR/docs/package.json"
printf '# Docs\n' > "$PROJECT_DIR/docs/index.md"
cat > "$STUB_BIN/npm" <<'STUB'
#!/usr/bin/env bash
if [[ "$*" == *docs:dev* ]]; then
    : > "$PREVIEW_READY"
    exec sleep 60
fi
printf 'docs:dev\n'
STUB
chmod +x "$STUB_BIN/npm"

for signal in INT TERM QUIT; do
    export PREVIEW_READY="$TEST_TMP_ROOT/ready-$signal"
    output_file="$TEST_TMP_ROOT/output-$signal"
    set -m
    (cd "$PROJECT_DIR" && PATH="$STUB_BIN:$PATH" exec "$REPO_ROOT/bin/claudux" serve) > "$output_file" 2>&1 < /dev/null &
    preview_pid=$!
    set +m
    for _ in {1..100}; do
        [[ -f "$PREVIEW_READY" ]] && break
        sleep 0.1
    done
    assert_file_exists "preview starts before SIG$signal" "$PREVIEW_READY"
    kill -s "$signal" -- "-$preview_pid"
    wait "$preview_pid" 2>/dev/null
    assert_eq "SIG$signal exits the preview with status 130" "130" "$?"
    assert_eq "SIG$signal is handled once" "1" "$(grep -c 'Script interrupted' "$output_file")"
done

test_summary
