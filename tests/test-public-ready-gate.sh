#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GATE="$ROOT/scripts/claudux-public-ready-grep-gate.py"
FIXTURE_ROOT=$(mktemp -d /tmp/claudux-public-ready-XXXXXX)
trap 'rm -rf "$FIXTURE_ROOT"' EXIT
pass=0; fail=0
pass() { echo "  PASS $1"; pass=$((pass+1)); }
fail() { echo "  FAIL $1"; fail=$((fail+1)); }

set +e
out=$(python3 -B "$GATE" 2>&1); rc=$?
set -e
[[ "$rc" == "0" ]] && pass "clean tree content scan exits 0" || fail "clean tree content scan exits 0 (rc=$rc)"
[[ "$out" == *"public-ready gate passed"* ]] && pass "clean tree message" || fail "clean tree message"

python3 -B - "$GATE" <<'PY' && pass "pattern contract" || fail "pattern contract"
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("g", Path(sys.argv[1]))
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
labels = {k: v for k, v in mod.PRIVACY_PATTERNS}
assert labels["employer email or domain"].search("wiki.snapchat.com")
assert labels["employer source path"].search("lkwan/box")
assert not labels["employer email or domain"].search("snapshot of docs")
assert mod.AI_IDENTITY_PATTERN.search("ChatGPT <chatgpt@users.noreply.github.com>")
assert mod.AI_IDENTITY_PATTERN.search("Cursor Agent <cursoragent@cursor.com>")
assert not mod.AI_IDENTITY_PATTERN.search("Alice Example <alice@example.com>")
assert mod.AI_GENERATION_FOOTER_PATTERN.search("Generated with Claude Code")
PY
[[ ! -e "$ROOT/scripts/__pycache__" ]] && pass "pattern import leaves no bytecode residue" || fail "pattern import leaves bytecode residue"

mkdir -p "$FIXTURE_ROOT/repo/scripts"
cp "$GATE" "$FIXTURE_ROOT/repo/scripts/"
(
  cd "$FIXTURE_ROOT/repo"
  git init -q
  git config user.name "Public Maintainer"
  git config user.email "maintainer@example.com"
  printf '# Public fixture\n' > README.md
  git add README.md scripts/claudux-public-ready-grep-gate.py
  git commit -q -m "fixture baseline"
  git commit -q --allow-empty \
    -m "fixture AI co-author" \
    -m "Co-authored-by: ChatGPT <chatgpt@users.noreply.github.com>"
)
set +e
out_ai=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py --metadata 2>&1)
rc_ai=$?
set -e
[[ "$rc_ai" == "1" ]] && pass "AI co-author trailer is rejected" || fail "AI co-author trailer is rejected (rc=$rc_ai out=$out_ai)"
[[ "$out_ai" == *"AI co-author trailer ChatGPT"* ]] && pass "AI co-author finding is named" || fail "AI co-author finding is named"

(
  cd "$FIXTURE_ROOT/repo"
  git commit -q --allow-empty \
    -m "fixture human co-author" \
    -m "Co-authored-by: Alice Example <alice@example.com>"
)
set +e
out_human=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py --metadata 2>&1)
rc_human=$?
set -e
[[ "$rc_human" == "0" ]] && pass "human co-author trailer remains allowed" || fail "human co-author trailer remains allowed (rc=$rc_human out=$out_human)"

(
  cd "$FIXTURE_ROOT/repo"
  git commit -q --allow-empty \
    -m "fixture generation footer" \
    -m "Generated with Claude Code"
)
set +e
out_footer=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py --metadata 2>&1)
rc_footer=$?
set -e
[[ "$rc_footer" == "1" ]] && pass "AI generation footer is rejected" || fail "AI generation footer is rejected (rc=$rc_footer out=$out_footer)"

set +e
outm=$(python3 -B "$GATE" --metadata 2>&1); rcm=$?
set -e
[[ "$rcm" == "0" ]] && pass "HEAD metadata scan exits 0" || fail "HEAD metadata scan exits 0 (rc=$rcm out=$outm)"

# Option injection via --range=-n0 must fail closed instead of bypassing commit metadata scan.
(
  cd "$FIXTURE_ROOT/repo"
  git commit -q --allow-empty \
    -m "fixture range bypass check" \
    -m "Co-authored-by: ChatGPT <chatgpt@users.noreply.github.com>"
)
set +e
out_opt=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py --metadata --range=-n0 2>&1)
rc_opt=$?
set -e
[[ "$rc_opt" == "1" ]] && pass "--range option injection fails closed" || fail "--range option injection fails closed (rc=$rc_opt out=$out_opt)"
[[ "$out_opt" == *"invalid --range"* ]] && pass "--range option injection reports invalid range" || fail "--range option injection reports invalid range"

# Passing --range without --metadata must still scan the requested commit range.
set +e
out_range_only=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py --range HEAD~1..HEAD 2>&1)
rc_range_only=$?
set -e
[[ "$rc_range_only" == "1" ]] && pass "--range without --metadata scans commit range" || fail "--range without --metadata scans commit range (rc=$rc_range_only out=$out_range_only)"

# Commit subject privacy leaks and AI generation footers must be rejected.
(
  cd "$FIXTURE_ROOT/repo"
  git commit -q --allow-empty -m "Generated with Claude Code"
)
set +e
out_subj_ai=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py --metadata 2>&1)
rc_subj_ai=$?
set -e
[[ "$rc_subj_ai" == "1" ]] && pass "AI generation footer in commit subject is rejected" || fail "AI generation footer in commit subject is rejected (rc=$rc_subj_ai out=$out_subj_ai)"

(
  cd "$FIXTURE_ROOT/repo"
  git commit -q --allow-empty -m "Link docs to wiki.snapchat.com"
)
set +e
out_subj_priv=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py --metadata 2>&1)
rc_subj_priv=$?
set -e
[[ "$rc_subj_priv" == "1" ]] && pass "privacy leak in commit subject is rejected" || fail "privacy leak in commit subject is rejected (rc=$rc_subj_priv out=$out_subj_priv)"

# Tracked symlink must be scanned by its link target without following outside the repo.
mkdir -p "$FIXTURE_ROOT/outside"
printf 'clean outside content\n' > "$FIXTURE_ROOT/outside/clean.txt"
(
  cd "$FIXTURE_ROOT/repo"
  ln -s "$FIXTURE_ROOT/outside/clean.txt" escape-clean-link
  ln -s "../lkwan/private-target" leak-dangling-link
  git add escape-clean-link leak-dangling-link
  git commit -q -m "clean commit subject for symlink scan"
)
set +e
out_sym=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py 2>&1)
rc_sym=$?
set -e
[[ "$rc_sym" == "1" ]] && pass "dangling symlink leaking private path in target is rejected" || fail "dangling symlink leaking private path in target is rejected (rc=$rc_sym out=$out_sym)"
[[ "$out_sym" == *"leak-dangling-link"* && "$out_sym" == *"employer source path"* ]] && pass "symlink target privacy finding is named" || fail "symlink target privacy finding is named (out=$out_sym)"

(
  cd "$FIXTURE_ROOT/repo"
  git rm -q leak-dangling-link
  git commit -q -m "remove leaking symlink"
)
# Even when pointing at an external file containing a leak, scanning must not follow the symlink.
printf 'wiki.snapchat.com\n' > "$FIXTURE_ROOT/outside/clean.txt"
set +e
out_sym_no_follow=$(cd "$FIXTURE_ROOT/repo" && python3 -B scripts/claudux-public-ready-grep-gate.py 2>&1)
rc_sym_no_follow=$?
set -e
[[ "$rc_sym_no_follow" == "0" ]] && pass "tracked symlink does not follow into external file content" || fail "tracked symlink does not follow into external file content (rc=$rc_sym_no_follow out=$out_sym_no_follow)"

echo ""; echo "public-ready-gate: $pass passed, $fail failed"; exit "$fail"
