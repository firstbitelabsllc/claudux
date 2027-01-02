#!/bin/sh
set -u

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
INSTALLER="$REPO_ROOT/install.sh"
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/claudux-installer-source.XXXXXX")
INSTALLER_COPY="$TEST_ROOT/install-under-test.sh"

trap 'rm -rf "$TEST_ROOT"' 0 HUP INT TERM

sed '/^main "\$@"[[:space:]]*$/d' "$INSTALLER" > "$INSTALLER_COPY"

tests_run=0
tests_passed=0
tests_failed=0

pass() {
  tests_run=$((tests_run + 1))
  tests_passed=$((tests_passed + 1))
  printf '  PASS %s\n' "$1"
}

fail() {
  tests_run=$((tests_run + 1))
  tests_failed=$((tests_failed + 1))
  printf '  FAIL %s\n' "$1"
  printf '       %s\n' "$2"
}

assert_status() {
  label=$1
  expected=$2
  actual=$3
  if [ "$expected" -eq "$actual" ]; then
    pass "$label"
  else
    fail "$label" "expected exit $expected, got $actual"
  fi
}

assert_contains() {
  label=$1
  haystack=$2
  needle=$3
  if printf '%s' "$haystack" | grep -qF -- "$needle"; then
    pass "$label"
  else
    fail "$label" "expected output containing '$needle', got: $haystack"
  fi
}

assert_eq() {
  label=$1
  expected=$2
  actual=$3
  if [ "$expected" = "$actual" ]; then
    pass "$label"
  else
    fail "$label" "expected '$expected', got '$actual'"
  fi
}

run_validate_ref() {
  label=$1
  ref_arg=$2
  expected_rc=$3
  out=$(
    (
      # shellcheck source=/dev/null
      . "$INSTALLER_COPY"
      validate_ref "$ref_arg"
    ) 2>&1
  )
  rc=$?
  assert_status "$label" "$expected_rc" "$rc"
  if [ "$expected_rc" -ne 0 ]; then
    assert_contains "$label reports invalid ref" "$out" "Invalid CLAUDUX_REF"
  fi
}

printf '=== Installer Source & Ref Validation Tests ===\n'

# 1. validate_ref accepts valid refs
run_validate_ref "accepts main" "main" 0
run_validate_ref "accepts release branch with slash" "release/v2.0" 0
run_validate_ref "accepts semver tag" "v2.0.7-rc.1" 0
run_validate_ref "accepts commit SHA" "ccf6d5baf78745a83f3158aeb1e192c6bb310ba8" 0

# 2. validate_ref rejects injection / traversal / malformed refs
out_empty=$(
  (
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    validate_ref ""
  ) 2>&1
)
assert_status "rejects empty ref" 1 "$?"
assert_contains "empty ref message" "$out_empty" "must not be empty"

run_validate_ref "rejects leading dash option injection" "--upload-pack=evil" 1
run_validate_ref "rejects short flag ref" "-f" 1
run_validate_ref "rejects parent directory traversal" "../evil" 1
run_validate_ref "rejects embedded traversal" "a/../b" 1
run_validate_ref "rejects URL query injection" "main?x=1" 1
run_validate_ref "rejects URL fragment injection" "main#frag" 1
run_validate_ref "rejects whitespace in ref" "main evil" 1
run_validate_ref "rejects reflog syntax" "main@{1}" 1
run_validate_ref "rejects trailing .lock" "main.lock" 1
run_validate_ref "rejects leading slash" "/main" 1
run_validate_ref "rejects double slash" "a//b" 1

# 3. Local file:// git clone, update, SHA pin, and missing-ref rejection (zero network)
REMOTE_REPO="$TEST_ROOT/remote-repo"
mkdir -p "$REMOTE_REPO/bin"
git -C "$REMOTE_REPO" init -q -b main
git -C "$REMOTE_REPO" config user.name "Claudux Test"
git -C "$REMOTE_REPO" config user.email "claudux-test@example.com"
printf '{"version":"2.0.1"}\n' > "$REMOTE_REPO/package.json"
printf '#!/bin/sh\necho claudux 2.0.1\n' > "$REMOTE_REPO/bin/claudux"
chmod +x "$REMOTE_REPO/bin/claudux"
git -C "$REMOTE_REPO" add .
git -C "$REMOTE_REPO" commit -q -m "v2.0.1"
SHA1=$(git -C "$REMOTE_REPO" rev-parse HEAD)
git -C "$REMOTE_REPO" tag v2.0.1

printf '{"version":"2.0.2"}\n' > "$REMOTE_REPO/package.json"
printf '#!/bin/sh\necho claudux 2.0.2\n' > "$REMOTE_REPO/bin/claudux"
git -C "$REMOTE_REPO" add .
git -C "$REMOTE_REPO" commit -q -m "v2.0.2"
SHA2=$(git -C "$REMOTE_REPO" rev-parse HEAD)

# 3a. Fresh clone of main
GIT_INSTALL="$TEST_ROOT/git-install"
out=$(
  (
    HOME="$TEST_ROOT/home-git"
    export HOME
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    GIT_URL="file://$REMOTE_REPO"
    DATA_DIR="$GIT_INSTALL"
    REF="main"
    install_source
  ) 2>&1
)
assert_status "git fresh clone main succeeds" 0 "$?"
assert_eq "git fresh clone lands at SHA2" "$SHA2" "$(git -C "$GIT_INSTALL" rev-parse HEAD)"

# 3b. Updating existing install with invalid ref leaves existing install untouched
out=$(
  (
    HOME="$TEST_ROOT/home-git"
    export HOME
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    GIT_URL="file://$REMOTE_REPO"
    DATA_DIR="$GIT_INSTALL"
    REF="does-not-exist-ref"
    install_source
  ) 2>&1
)
assert_status "git update with invalid ref fails" 1 "$?"
assert_contains "git update invalid ref explains refusal" "$out" "Leaving existing install untouched"

OFFLINE_INSTALL="$TEST_ROOT/offline-install"
cp -R "$GIT_INSTALL" "$OFFLINE_INSTALL"
git -C "$OFFLINE_INSTALL" remote set-url origin "file://$TEST_ROOT/unreachable-remote"
out=$(
  (
    HOME="$TEST_ROOT/home-git"
    export HOME
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    GIT_URL="file://$REMOTE_REPO"
    DATA_DIR="$OFFLINE_INSTALL"
    REF="main"
    install_source
  ) 2>&1
)
assert_status "git update with unreachable origin fails" 1 "$?"
assert_contains "unreachable origin shows git's own reason" "$out" "unreachable-remote"
assert_contains "unreachable origin reports a fetch failure" "$out" "Could not fetch"
assert_eq "existing git install still at SHA2" "$SHA2" "$(git -C "$GIT_INSTALL" rev-parse HEAD)"

# 3c. Updating existing install to pinned SHA1
out=$(
  (
    HOME="$TEST_ROOT/home-git"
    export HOME
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    GIT_URL="file://$REMOTE_REPO"
    DATA_DIR="$GIT_INSTALL"
    REF="$SHA1"
    install_source
  ) 2>&1
)
assert_status "git update to pinned SHA1 succeeds" 0 "$?"
assert_eq "git update moved to SHA1" "$SHA1" "$(git -C "$GIT_INSTALL" rev-parse HEAD)"

# 3d. Fresh clone pinned to exact commit SHA1
SHA_INSTALL="$TEST_ROOT/sha-install"
out=$(
  (
    HOME="$TEST_ROOT/home-sha"
    export HOME
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    GIT_URL="file://$REMOTE_REPO"
    DATA_DIR="$SHA_INSTALL"
    REF="$SHA1"
    install_source
  ) 2>&1
)
assert_status "git fresh clone pinned to SHA1 succeeds" 0 "$?"
assert_eq "git fresh SHA1 clone checked out SHA1" "$SHA1" "$(git -C "$SHA_INSTALL" rev-parse HEAD)"

# 3e. Fresh clone pinned to nonexistent ref fails cleanly without leaving DATA_DIR
BAD_INSTALL="$TEST_ROOT/bad-install"
out=$(
  (
    HOME="$TEST_ROOT/home-bad"
    export HOME
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    GIT_URL="file://$REMOTE_REPO"
    DATA_DIR="$BAD_INSTALL"
    REF="nonexistent-branch-xyz"
    install_source
  ) 2>&1
)
assert_status "git fresh clone invalid ref fails" 1 "$?"
assert_contains "git fresh clone invalid ref refuses main fallback" "$out" "Refusing to silently install main"
if [ ! -e "$BAD_INSTALL" ]; then
  pass "failed invalid-ref clone leaves no leftover DATA_DIR"
else
  fail "failed invalid-ref clone leaves no leftover DATA_DIR" "$BAD_INSTALL still exists"
fi

# 3f. Symlink DATA_DIR is refused
REAL_TARGET="$TEST_ROOT/real-target"
SYMLINK_DATA="$TEST_ROOT/symlink-data"
mkdir -p "$REAL_TARGET"
ln -s "$REAL_TARGET" "$SYMLINK_DATA"
out=$(
  (
    HOME="$TEST_ROOT/home-sym"
    export HOME
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    GIT_URL="file://$REMOTE_REPO"
    DATA_DIR="$SYMLINK_DATA"
    REF="main"
    install_source
  ) 2>&1
)
assert_status "refuses symlink DATA_DIR" 1 "$?"
assert_contains "symlink refusal message" "$out" "Refusing to install into symlink"

# 4. Tarball fallback path (no git, stubbed curl copying local tarball - zero network)
TAR_SRC="$TEST_ROOT/tar-src"
mkdir -p "$TAR_SRC/claudux-2.0.5/bin"
printf '{"version":"2.0.5"}\n' > "$TAR_SRC/claudux-2.0.5/package.json"
printf '#!/bin/sh\necho claudux 2.0.5\n' > "$TAR_SRC/claudux-2.0.5/bin/claudux"
chmod +x "$TAR_SRC/claudux-2.0.5/bin/claudux"
GOOD_TAR="$TEST_ROOT/good.tar.gz"
tar -czf "$GOOD_TAR" -C "$TAR_SRC" claudux-2.0.5

BAD_TAR_SRC="$TEST_ROOT/bad-tar-src"
mkdir -p "$BAD_TAR_SRC/claudux-broken"
printf '{"version":"2.0.6"}\n' > "$BAD_TAR_SRC/claudux-broken/package.json"
BAD_TAR="$TEST_ROOT/bad.tar.gz"
tar -czf "$BAD_TAR" -C "$BAD_TAR_SRC" claudux-broken

# Build a minimal bin dir with tar/find/head/mktemp/cp/mv/rm/mkdir/dirname and stub curl (no git)
NO_GIT_BIN="$TEST_ROOT/no-git-bin"
mkdir -p "$NO_GIT_BIN"
for tool in tar gzip find head mktemp cp mv rm mkdir dirname cat chmod grep sed printf sh; do
  tool_path=$(command -v "$tool" 2>/dev/null || true)
  if [ -n "$tool_path" ]; then
    ln -s "$tool_path" "$NO_GIT_BIN/$tool"
  fi
done
cat > "$NO_GIT_BIN/curl" <<'CURL_EOF'
#!/bin/sh
out=""
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then
    out="$2"
    shift 2
  else
    shift
  fi
done
cp "$CLAUDUX_TEST_TARBALL" "$out"
CURL_EOF
chmod +x "$NO_GIT_BIN/curl"

TAR_INSTALL="$TEST_ROOT/tar-install"
out=$(
  (
    umask 022
    PATH="$NO_GIT_BIN"
    HOME="$TEST_ROOT/home-tar"
    CLAUDUX_TEST_TARBALL="$GOOD_TAR"
    export PATH HOME CLAUDUX_TEST_TARBALL
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    DATA_DIR="$TAR_INSTALL"
    REF="v2.0.5"
    install_source
  ) 2>&1
)
assert_status "tarball fresh install succeeds" 0 "$?"
assert_eq "tarball install wrote expected package.json" '{"version":"2.0.5"}' "$(cat "$TAR_INSTALL/package.json")"
assert_eq "tarball install directory follows the umask" "drwxr-xr-x" "$(ls -ld "$TAR_INSTALL" | cut -c1-10 | tr 'sS' 'x-')"

OPEN_INSTALL="$TEST_ROOT/tar-install-open-umask"
out=$(
  (
    umask 000
    PATH="$NO_GIT_BIN"
    HOME="$TEST_ROOT/home-tar"
    CLAUDUX_TEST_TARBALL="$GOOD_TAR"
    export PATH HOME CLAUDUX_TEST_TARBALL
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    DATA_DIR="$OPEN_INSTALL"
    REF="v2.0.5"
    install_source
  ) 2>&1
)
assert_status "tarball install under umask 000 succeeds" 0 "$?"
assert_eq "tarball install directory is never world-writable" "-" "$(ls -ld "$OPEN_INSTALL" | cut -c9)"

# Broken tarball upgrade must preserve existing install
out=$(
  (
    PATH="$NO_GIT_BIN"
    HOME="$TEST_ROOT/home-tar"
    CLAUDUX_TEST_TARBALL="$BAD_TAR"
    export PATH HOME CLAUDUX_TEST_TARBALL
    # shellcheck source=/dev/null
    . "$INSTALLER_COPY"
    DATA_DIR="$TAR_INSTALL"
    REF="v2.0.6"
    install_source
  ) 2>&1
)
assert_status "broken tarball upgrade fails" 1 "$?"
assert_contains "broken tarball reports missing bin/claudux" "$out" "missing bin/claudux"
assert_eq "existing tarball install preserved after failed upgrade" '{"version":"2.0.5"}' "$(cat "$TAR_INSTALL/package.json")"

printf '\n%d tests: %d passed, %d failed\n' "$tests_run" "$tests_passed" "$tests_failed"
[ "$tests_failed" -eq 0 ]
