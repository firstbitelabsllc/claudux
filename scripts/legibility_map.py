#!/usr/bin/env python3
"""Deterministic agent-legibility map. No model call, no network."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

SKIP_DIRS = {
    ".git",
    "node_modules",
    "docs",
    ".vitepress",
    "dist",
    "coverage",
    "__pycache__",
    ".legible",
}
SKIP_FILES = {".git", ".DS_Store"}
MAP_NAMES = ("AGENTS.md", "llms.txt", "walks.toml", "legibility.json")
WALK_CANDIDATES = (
    ("unit", "python3 scripts/legibility_map.py --help"),
    ("shell-tests", "bash tests/run-tests.sh"),
    ("python-demo", "python3 examples/demo.py"),
)


def iter_source_files(root: Path) -> list[Path]:
    files: list[Path] = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(name for name in dirnames if name not in SKIP_DIRS)
        for name in sorted(filenames):
            if name in SKIP_FILES:
                continue
            path = Path(dirpath) / name
            if path.is_file():
                files.append(path.relative_to(root))
    return files


def file_digest(root: Path, relative: Path) -> str:
    digest = hashlib.sha256()
    digest.update(relative.as_posix().encode())
    digest.update(b"\0")
    digest.update((root / relative).read_bytes())
    return digest.hexdigest()


def tree_digest(root: Path, files: list[Path]) -> str:
    digest = hashlib.sha256()
    for relative in files:
        digest.update(file_digest(root, relative).encode())
        digest.update(b"\n")
    return digest.hexdigest()


def detect_test_commands(root: Path) -> list[tuple[str, str]]:
    walks: list[tuple[str, str]] = []
    package = root / "package.json"
    if package.is_file():
        try:
            data = json.loads(package.read_text(encoding="utf-8"))
        except json.JSONDecodeError:
            data = {}
        scripts = data.get("scripts") or {}
        if "test" in scripts:
            walks.append(("npm-test", "npm test"))
        if "lint" in scripts:
            walks.append(("npm-lint", "npm run lint"))
    if (root / "tests" / "run-tests.sh").is_file():
        walks.append(("shell-tests", "bash tests/run-tests.sh"))
    if (root / "examples" / "demo.py").is_file():
        walks.append(("python-demo", "python3 examples/demo.py"))
    if not walks:
        walks.extend(WALK_CANDIDATES[:1])
    # Preserve order, drop duplicate commands.
    seen: set[str] = set()
    unique: list[tuple[str, str]] = []
    for name, command in walks:
        if command in seen:
            continue
        seen.add(command)
        unique.append((name, command))
    return unique


def render_agents(root: Path, files: list[Path], digest: str, walks: list[tuple[str, str]]) -> str:
    top = sorted({path.parts[0] for path in files if path.parts})
    lines = [
        f"# {root.name}",
        "",
        "Generated agent map. Do not edit by hand; regenerate with",
        "`python3 scripts/legibility_map.py`.",
        "",
        f"Source digest: `{digest}`",
        "",
        "## Top-level entries",
        "",
    ]
    for name in top:
        lines.append(f"- `{name}`")
    lines.extend(["", "## Walks", ""])
    for name, command in walks:
        lines.append(f"- `{name}`: `{command}`")
    lines.extend(
        [
            "",
            "## Drift",
            "",
            "Run `python3 scripts/legibility_map.py --check` after source changes.",
            "A stale map is a failed check, not a warning.",
            "",
        ]
    )
    return "\n".join(lines)


def render_llms(root: Path, files: list[Path]) -> str:
    lines = [
        f"# {root.name}",
        "",
        "> Deterministic file index for coding agents.",
        "",
        "## Files",
        "",
    ]
    for relative in files[:200]:
        lines.append(f"- [{relative.as_posix()}]({relative.as_posix()})")
    if len(files) > 200:
        lines.append(f"- … {len(files) - 200} more files omitted")
    lines.append("")
    return "\n".join(lines)


def render_walks(walks: list[tuple[str, str]]) -> str:
    lines = ["# Generated walks. Each command is meant to be executed.", ""]
    for name, command in walks:
        lines.extend(
            [
                "[[walk]]",
                f'name = "{name}"',
                f'command = "{command}"',
                "expect_exit = 0",
                "",
            ]
        )
    return "\n".join(lines)


def build(root: Path) -> dict[str, str]:
    files = iter_source_files(root)
    digest = tree_digest(root, files)
    walks = detect_test_commands(root)
    payload = {
        "schema": "claudux.legibility/1",
        "root": root.name,
        "source_digest": digest,
        "file_count": len(files),
        "walks": [{"name": name, "command": command} for name, command in walks],
    }
    return {
        "AGENTS.md": render_agents(root, files, digest, walks),
        "llms.txt": render_llms(root, files),
        "walks.toml": render_walks(walks),
        "legibility.json": json.dumps(payload, indent=2) + "\n",
        "_digest": digest,
    }


def write_map(out: Path, artifacts: dict[str, str]) -> None:
    out.mkdir(parents=True, exist_ok=True)
    for name in MAP_NAMES:
        (out / name).write_text(artifacts[name], encoding="utf-8")


def check_map(out: Path, artifacts: dict[str, str]) -> int:
    missing = [name for name in MAP_NAMES if not (out / name).is_file()]
    if missing:
        print(f"stale or missing map files: {', '.join(missing)}", file=sys.stderr)
        return 1
    current = json.loads((out / "legibility.json").read_text(encoding="utf-8"))
    if current.get("source_digest") != artifacts["_digest"]:
        print(
            "legibility drift: source digest "
            f"{artifacts['_digest']} != mapped {current.get('source_digest')}",
            file=sys.stderr,
        )
        return 1
    for name in MAP_NAMES:
        if (out / name).read_text(encoding="utf-8") != artifacts[name]:
            print(f"legibility drift: {name} does not match a fresh map", file=sys.stderr)
            return 1
    print(f"legibility clean: {artifacts['_digest']}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default=".", type=Path)
    parser.add_argument("--out", default=".legible", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    root = args.root.resolve()
    artifacts = build(root)
    if args.check:
        return check_map(args.out, artifacts)
    write_map(args.out, artifacts)
    print(f"wrote {args.out} digest={artifacts['_digest']} files={json.loads(artifacts['legibility.json'])['file_count']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
