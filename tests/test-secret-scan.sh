#!/bin/bash
# Regression tests for scripts/secret-scan.sh:
# - detects PEM private key headers (patterns starting with '-')
# - scans full repo root when invoked from a subdirectory
# - catches mixed-case /Users/<Name>/ and /home/<Name>/ home-path leaks
# - fails closed outside a git worktree and passes cleanly on a clean repo
# - never reports a pass when git could not read the tree
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SCANNER="$REPO_ROOT/scripts/secret-scan.sh"

source "$SCRIPT_DIR/test-harness.sh"

echo "Testing scripts/secret-scan.sh..."

TMP_BASE="$(mktemp -d "${TMPDIR:-/tmp}/claudux-secret-scan.XXXXXX")"
trap 'rm -rf "$TMP_BASE"' EXIT

make_fixture_repo() {
    local dir="$1"
    mkdir -p "$dir/subdir" "$dir/scripts"
    cp "$SCANNER" "$dir/scripts/secret-scan.sh"
    git -C "$dir" init -q -b main
    git -C "$dir" config user.email "test@example.com"
    git -C "$dir" config user.name "Test"
    git -C "$dir" config commit.gpgsign false
    printf 'hello world\n' > "$dir/README.md"
    printf 'sub doc\n' > "$dir/subdir/note.md"
    git -C "$dir" add -A
    git -C "$dir" commit -q -m "init"
}

# 1. Clean repo passes from both root and subdirectory
clean_repo="$TMP_BASE/clean"
make_fixture_repo "$clean_repo"
clean_out="$(cd "$clean_repo" && bash "$SCANNER" 2>&1)"
clean_rc=$?
assert_exit_code "clean repo passes secret-scan.sh" "0" "$clean_rc"
assert_contains "clean repo reports pass message" "$clean_out" "Secret scan passed."

clean_sub_out="$(cd "$clean_repo/subdir" && bash "$SCANNER" 2>&1)"
clean_sub_rc=$?
assert_exit_code "clean repo passes secret-scan.sh from subdirectory" "0" "$clean_sub_rc"

# 2. PEM private key headers (including ENCRYPTED, RSA, PGP) must be caught
for key_kind in "PRIVATE KEY" "RSA PRIVATE KEY" "ENCRYPTED PRIVATE KEY" "PGP PRIVATE KEY BLOCK"; do
    pem_repo="$TMP_BASE/pem-${key_kind// /-}"
    make_fixture_repo "$pem_repo"
    # Construct synthetic header dynamically so this test file itself stays clean.
    printf '%sBEGIN %s%s\nfake-body\n' '-----' "$key_kind" '-----' > "$pem_repo/key.txt"
    git -C "$pem_repo" add key.txt
    git -C "$pem_repo" commit -q -m "add synthetic pem header"
    pem_out="$(cd "$pem_repo" && bash "$SCANNER" 2>&1)"
    pem_rc=$?
    assert_exit_code "detects synthetic $key_kind header" "1" "$pem_rc"
    assert_contains "reports offending file for $key_kind" "$pem_out" "key.txt"
done

# 3. Subdirectory invocation must still scan files at repository root
sub_repo="$TMP_BASE/subdir-scan"
make_fixture_repo "$sub_repo"
# Construct synthetic token dynamically so this test file itself stays clean.
printf 'token=%s%s\n' 'ghp_' '1234567890abcdef1234567890abcdef' > "$sub_repo/root-leak.txt"
git -C "$sub_repo" add root-leak.txt
git -C "$sub_repo" commit -q -m "add root leak"
sub_out="$(cd "$sub_repo/subdir" && bash "$SCANNER" 2>&1)"
sub_rc=$?
assert_exit_code "subdirectory invocation catches secret at repo root" "1" "$sub_rc"
assert_contains "subdirectory invocation reports root file" "$sub_out" "root-leak.txt"

# Exclusions are anchored at the repository root, wherever the scan is run from
skip_repo="$TMP_BASE/root-skips"
make_fixture_repo "$skip_repo"
mkdir -p "$skip_repo/tests"
printf 'token=%s%s\n' 'ghp_' '1234567890abcdef1234567890abcdef' > "$skip_repo/package-lock.json"
printf 'config=%s/Alice/project/config.json\n' '/Users' > "$skip_repo/tests/fixture.txt"
git -C "$skip_repo" add -A
git -C "$skip_repo" commit -q -m "add excluded files"
skip_out="$(cd "$skip_repo/subdir" && bash "$SCANNER" 2>&1)"
skip_rc=$?
assert_exit_code "root exclusions hold from a subdirectory" "0" "$skip_rc"

# 4. Mixed-case maintainer home path leaks must be caught
path_repo="$TMP_BASE/path-leak"
make_fixture_repo "$path_repo"
printf 'config=%s/Alice/project/config.json\n' '/Users' > "$path_repo/leaked-path.txt"
git -C "$path_repo" add leaked-path.txt
git -C "$path_repo" commit -q -m "add mixed-case home path"
path_out="$(cd "$path_repo" && bash "$SCANNER" 2>&1)"
path_rc=$?
assert_exit_code "catches mixed-case /Users/<Name>/ path leak" "1" "$path_rc"
assert_contains "reports mixed-case path leak file" "$path_out" "leaked-path.txt"

# 5. Outside a git worktree fails closed
non_git="$TMP_BASE/non-git"
mkdir -p "$non_git"
non_git_out="$(cd "$non_git" && bash "$SCANNER" 2>&1)"
non_git_rc=$?
assert_exit_code "non-git directory fails closed" "1" "$non_git_rc"
assert_contains "non-git error mentions git worktree" "$non_git_out" "git worktree"

# 6. A broken TMPDIR or a umask without owner write must not turn a leak into a pass
no_tmp_out="$(cd "$sub_repo" && TMPDIR="$TMP_BASE/missing" bash "$SCANNER" 2>&1)"
no_tmp_rc=$?
assert_exit_code "unusable TMPDIR still catches the leak" "1" "$no_tmp_rc"
assert_contains "unusable TMPDIR still names the file" "$no_tmp_out" "root-leak.txt"

tight_out="$(cd "$sub_repo" && umask 0277 && bash "$SCANNER" 2>&1)"
tight_rc=$?
assert_exit_code "umask 0277 still catches the leak" "1" "$tight_rc"
assert_contains "umask 0277 still names the file" "$tight_out" "root-leak.txt"

# 7. A tracked file that cannot be read must fail the scan (root can read anything)
if [[ "$(id -u)" -ne 0 ]]; then
    unread_repo="$TMP_BASE/unreadable"
    make_fixture_repo "$unread_repo"
    chmod 000 "$unread_repo/README.md"
    unread_out="$(cd "$unread_repo" && bash "$SCANNER" 2>&1)"
    unread_rc=$?
    assert_exit_code "unreadable tracked file fails closed" "1" "$unread_rc"
    assert_contains "unreadable tracked file is reported" "$unread_out" "git grep failed"
fi

# 8. Git settings that leave the scan reading nothing must not read as clean
env_repo="$TMP_BASE/git-env"
make_fixture_repo "$env_repo"
printf 'token=%s%s\n' 'ghp_' '1234567890abcdef1234567890abcdef' > "$env_repo/subdir/sub-leak.txt"
git -C "$env_repo" add -A
git -C "$env_repo" commit -q -m "add leak under subdir"

work_tree_out="$(cd "$env_repo/subdir" && GIT_WORK_TREE=.. bash "$SCANNER" 2>&1)"
work_tree_rc=$?
assert_exit_code "relative GIT_WORK_TREE from a subdirectory catches the leak" "1" "$work_tree_rc"
assert_contains "relative GIT_WORK_TREE names the file" "$work_tree_out" "sub-leak.txt"

unread_tree="cannot read scripts/secret-scan.sh"
git_dir_out="$(cd "$env_repo/subdir" && GIT_DIR="$env_repo/.git" bash "$SCANNER" 2>&1)"
git_dir_rc=$?
assert_exit_code "GIT_DIR alone from a subdirectory fails" "1" "$git_dir_rc"
assert_contains "GIT_DIR alone says why" "$git_dir_out" "$unread_tree"

literal_out="$(cd "$env_repo" && GIT_LITERAL_PATHSPECS=1 bash "$SCANNER" 2>&1)"
literal_rc=$?
assert_exit_code "literal pathspecs fail" "1" "$literal_rc"
assert_contains "literal pathspecs say why" "$literal_out" "$unread_tree"

no_index_out="$(cd "$clean_repo" && GIT_INDEX_FILE="$TMP_BASE/no-index" bash "$SCANNER" 2>&1)"
no_index_rc=$?
assert_exit_code "an empty index fails" "1" "$no_index_rc"
assert_contains "an empty index says why" "$no_index_out" "$unread_tree"

# The scan must look where the caller's git points: a hook names the files being
# committed with GIT_INDEX_FILE, and GIT_DIR can name a second repository.
hook_repo="$TMP_BASE/hook-index"
make_fixture_repo "$hook_repo"
cp "$hook_repo/.git/index" "$hook_repo/.git/other-index"
printf 'token=%s%s\n' 'ghp_' '1234567890abcdef1234567890abcdef' > "$hook_repo/staged-leak.txt"
GIT_INDEX_FILE="$hook_repo/.git/other-index" git -C "$hook_repo" add staged-leak.txt
hook_out="$(cd "$hook_repo" && GIT_INDEX_FILE="$hook_repo/.git/other-index" bash "$SCANNER" 2>&1)"
hook_rc=$?
assert_exit_code "GIT_INDEX_FILE is honored" "1" "$hook_rc"
assert_contains "GIT_INDEX_FILE leak is named" "$hook_out" "staged-leak.txt"

second_dir="$TMP_BASE/second.git"
git --git-dir="$second_dir" --work-tree="$hook_repo" init -q
git --git-dir="$second_dir" --work-tree="$hook_repo" add staged-leak.txt scripts
second_out="$(cd "$hook_repo" && GIT_DIR="$second_dir" bash "$SCANNER" 2>&1)"
second_rc=$?
assert_exit_code "GIT_DIR naming a second repository is honored" "1" "$second_rc"
assert_contains "second repository leak is named" "$second_out" "staged-leak.txt"

dotgit_out="$(cd "$sub_repo/.git" && bash "$SCANNER" 2>&1)"
dotgit_rc=$?
assert_exit_code "inside .git fails closed" "1" "$dotgit_rc"

# 9. A git grep failure is never "no match"
stub_bin="$TMP_BASE/stub-bin"
mkdir -p "$stub_bin"
printf '#!/bin/sh\ncase " $* " in *" -n "*) exit 2 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$stub_bin/git"
chmod +x "$stub_bin/git"
failed_out="$(cd "$clean_repo" && PATH="$stub_bin:$PATH" bash "$SCANNER" 2>&1)"
failed_rc=$?
assert_exit_code "git grep exit 2 fails the scan" "1" "$failed_rc"
assert_contains "git grep exit 2 is reported" "$failed_out" "git grep failed (exit 2)"

test_summary
