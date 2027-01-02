#!/bin/bash
# Lightweight tracked-file secret scan for CI and release checks.
set -uo pipefail

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "ERROR: secret scan must run inside a git worktree" >&2
    exit 1
fi

patterns=(
    'sk-(proj|ant|live|test)-[A-Za-z0-9_-]{20,}'
    'gh[pousr]_[A-Za-z0-9_]{30,}'
    'github_pat_[A-Za-z0-9_]{40,}'
    'AKIA[0-9A-Z]{16}'
    'xox[baprs]-[A-Za-z0-9-]{20,}'
    'npm_[A-Za-z0-9]{30,}'
    '-----BEGIN ((RSA |OPENSSH |EC |DSA |ENCRYPTED )?PRIVATE KEY|PGP PRIVATE KEY BLOCK)-----'
    '(sk|pk|rk)_(live|test)_[A-Za-z0-9]{20,}'
    'AIza[0-9A-Za-z_-]{35}'
    'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'
    'hooks\.slack\.com/services/[A-Za-z0-9/]{20,}'
    'glpat-[A-Za-z0-9_-]{20,}'
)

# Paths that leak the maintainer's machine layout into a shipped package.
# Non-shipping local artifacts (e.g. .cursor/ planner notes outside files[])
# are excluded below since they never reach the published tarball.
path_patterns=(
    '/Users/[A-Za-z][A-Za-z0-9._-]+/'
    '/home/[A-Za-z][A-Za-z0-9._-]+/'
)

run_grep_scan() {
    local label="$1"
    local pattern="$2"
    shift 2
    local output rc unread_re=$'(^|\n)(error|fatal):'
    output="$(LC_ALL=C git grep --full-name -n -I -E -e "$pattern" -- ':(top)' "$@" 2>&1)"
    rc=$?
    if [[ $rc -eq 0 ]]; then
        echo "$label: $pattern" >&2
        printf '%s\n' "$output" >&2
        return 1
    fi
    # git grep still exits 1, "no match", when it could not read a file.
    if [[ $rc -eq 1 && ! "$output" =~ $unread_re ]]; then
        return 0
    fi
    echo "ERROR: git grep failed (exit $rc) for pattern: $pattern" >&2
    printf '%s\n' "$output" >&2
    return 1
}

# git grep also says "no match" when it read nothing. Trust it only when it can
# read this script at the top of the tree it is about to search.
if ! git grep -q -I -e . -- ':(top)scripts/secret-scan.sh'; then
    echo "ERROR: secret scan cannot read scripts/secret-scan.sh in the tree it would search" >&2
    exit 1
fi

status=0
for pattern in "${patterns[@]}"; do
    if ! run_grep_scan "Potential secret pattern matched" "$pattern" \
        ':(top,exclude)package-lock.json' \
        ':(top,exclude)docs/package-lock.json' \
        ':(top,exclude)*.svg' \
        ':(top,exclude)assets/*.svg' \
        ':(top,exclude).cursor/*'; then
        status=1
    fi
done

for pattern in "${path_patterns[@]}"; do
    if ! run_grep_scan "Maintainer home path leaked into tracked files" "$pattern" \
        ':(top,exclude)package-lock.json' \
        ':(top,exclude)docs/package-lock.json' \
        ':(top,exclude)*.svg' \
        ':(top,exclude)assets/*.svg' \
        ':(top,exclude)tests/*' \
        ':(top,exclude).cursor/*' \
        ':(top,exclude)scripts/secret-scan.sh'; then
        status=1
    fi
done

if [[ $status -eq 0 ]]; then
    echo "Secret scan passed."
fi

exit "$status"
