#!/usr/bin/env python3
"""Claudux public-ready content gate (vidux-parity subset).

Default-on scan of tracked files for employer/private identity leaks that must
not ship in a public OSS repo. Self + hermetic test fixtures are denylisted.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

EXCLUDED_RELATIVE_PATHS = {
    Path("scripts/claudux-public-ready-grep-gate.py"),
    Path("tests/test-public-ready-gate.sh"),
}

GMAIL_LABEL = "gmail address other than the maintainer's public commit identity"
SNAP_TLD_LABEL = "employer internal .snap TLD"

PRIVACY_PATTERNS: list[tuple[str, re.Pattern[str]]] = [
    ("employer email or domain", re.compile(r"\bsnapchat\.com\b", re.IGNORECASE)),
    ("employer internal hostname", re.compile(r"\bsc-corp\.net\b", re.IGNORECASE)),
    (SNAP_TLD_LABEL, re.compile(r"\.snap\b", re.IGNORECASE)),
    ("employer source path", re.compile(r"\b(?:lkwan|Snapchat/Dev)\b")),
    (
        GMAIL_LABEL,
        re.compile(r"\b(?!leojkwan@gmail\.com\b)[\w.+-]+@gmail\.com\b", re.IGNORECASE),
    ),
    ("private Leo Flow lane", re.compile(r"\bLeo[ -]Flow\b", re.IGNORECASE)),
    ("private vidux overlay name", re.compile(r"/vidux-leo\b")),
    ("private skills repo path", re.compile(r"\bDevelopment/ai(?:-leo)?/(?:hooks|skills)\b")),
]

ALLOWLIST_AUTHOR_EMAILS = {
    "leojkwan@gmail.com",
    "noreply@github.com",
    "codesmith-bot@users.noreply.github.com",
    "cursoragent@cursor.com",
    "41898282+github-actions[bot]@users.noreply.github.com",
}

AI_IDENTITY_PATTERN = re.compile(
    r"\b(?:chatgpt|openai|codex|claude(?:\s+code)?|anthropic|"
    r"cursor(?:\s*agent)?|(?:github\s+)?copilot|gemini|codesmith|"
    r"ai\s+assistant)\b",
    re.IGNORECASE,
)

CREDIT_TRAILER_PATTERN = re.compile(
    r"^(?:[a-z]+(?:-[a-z]+)*-by|cc|author):", re.IGNORECASE
)
CREDIT_GMAIL_PATTERN = re.compile(r"<[^<>\s]+@gmail\.com>", re.IGNORECASE)
ADDRESS_NAME_PATTERN = re.compile(r"[\w.+-]+@")

AI_GENERATION_FOOTER_PATTERN = re.compile(
    r"^\s*(?:generated|created|written|assisted)[ -]+(?:by|with):?\s+.+$",
    re.IGNORECASE,
)


def tracked_files() -> list[Path]:
    out = subprocess.check_output(
        ["git", "-C", str(ROOT), "ls-files", "-z"],
        text=True,
    )
    files: list[Path] = []
    for raw in out.split("\0"):
        if not raw:
            continue
        rel = Path(raw)
        if rel in EXCLUDED_RELATIVE_PATHS:
            continue
        if any(part in {".git", "node_modules", "__pycache__"} for part in rel.parts):
            continue
        files.append(rel)
    return files


def scan_file(rel: Path) -> list[str]:
    path = ROOT / rel
    try:
        if path.is_symlink():
            text = os.readlink(path)
        else:
            text = path.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        return [f"{rel}: unreadable ({exc})"]
    hits: list[str] = []
    for lineno, line in enumerate(text.splitlines(), 1):
        for label, pattern in PRIVACY_PATTERNS:
            if pattern.search(line):
                hits.append(f"{rel}:{lineno}: {label}: {line.strip()[:160]}")
    return hits


def scan_commit_metadata(range_spec: str | None) -> list[str]:
    """Scan author/committer emails, subjects, and bodies for the given range or HEAD."""
    if range_spec is not None:
        if not range_spec or range_spec.startswith("-"):
            return [f"commit metadata: invalid --range {range_spec!r}"]
        revisions = ["--end-of-options", range_spec]
    else:
        revisions = ["-1"]

    def log(fmt: str) -> str:
        args = ["git", "-C", str(ROOT), "log", f"--format={fmt}", *revisions]
        return subprocess.check_output(args, text=True, errors="replace")

    try:
        identities = log("%ae%n%ce")
        subjects = log("%s")
        bodies = log("%b")
    except subprocess.CalledProcessError as exc:
        return [f"git log failed: {exc}"]
    blob = "\n".join((identities, subjects, bodies))
    hits: list[str] = []
    coauthor = re.compile(
        r"^Co-authored-by:\s*(.*?)\s*<([^>]+)>",
        re.IGNORECASE | re.MULTILINE,
    )
    emails: set[str] = set()
    lines = blob.splitlines()
    for match in coauthor.finditer(blob):
        name = match.group(1).strip()
        email = match.group(2).lower()
        emails.add(email)
        if AI_IDENTITY_PATTERN.search(f"{name} {email}"):
            hits.append(f"commit metadata: AI co-author trailer {name} <{email}>")
    for line in lines:
        if AI_GENERATION_FOOTER_PATTERN.match(line) and AI_IDENTITY_PATTERN.search(line):
            hits.append(f"commit metadata: AI generation footer {line.strip()[:160]}")

    def scan(line: str, gmail_text: str | None = None) -> None:
        for label, pattern in PRIVACY_PATTERNS:
            text = line
            if label == SNAP_TLD_LABEL:
                text = ADDRESS_NAME_PATTERN.sub("@", line)
            elif label == GMAIL_LABEL and gmail_text is not None:
                text = gmail_text
            if pattern.search(text):
                hits.append(f"commit metadata: {label}: {line.strip()[:160]}")

    for line in identities.splitlines():
        scan(line, gmail_text="")
    for line in subjects.splitlines():
        scan(line)
    for line in bodies.splitlines():
        if CREDIT_TRAILER_PATTERN.match(line):
            scan(line, gmail_text=CREDIT_GMAIL_PATTERN.sub("", line))
        else:
            scan(line)

    # Collect every bare email-looking line plus coauthor trailer addresses.
    for line in lines:
        stripped = line.strip()
        if re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", stripped):
            emails.add(stripped.lower())
    allow = {e.lower() for e in ALLOWLIST_AUTHOR_EMAILS}
    for email in sorted(emails):
        if email in allow:
            continue
        if re.search(r"snapchat\.com|sc-corp\.net|(?:^|@)[^@]*\.snap$", email, re.I):
            hits.append(f"commit metadata: employer email {email}")
        elif email == "test@test.com" or email.endswith("@test.com"):
            hits.append(f"commit metadata: non-production test email {email}")
    return hits


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--metadata",
        action="store_true",
        help="Also scan commit author/committer emails (HEAD or --range)",
    )
    parser.add_argument(
        "--range",
        default=None,
        help="git log range for --metadata (default: HEAD only)",
    )
    args = parser.parse_args()

    hits: list[str] = []
    for rel in tracked_files():
        hits.extend(scan_file(rel))
    if args.metadata or args.range is not None:
        hits.extend(scan_commit_metadata(args.range))

    if hits:
        print("Claudux public-ready gate FAILED:", file=sys.stderr)
        for hit in hits:
            print(f"  {hit}", file=sys.stderr)
        return 1
    print("Claudux public-ready gate passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
