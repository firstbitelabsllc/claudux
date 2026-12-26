#!/usr/bin/env python3
"""Build or check a local map of tracked source and candidate commands. Never run them."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import quote

try:
    import tomllib
except ImportError:
    print("Claudux maps require Python 3.11 or newer. Check python3 --version.", file=sys.stderr)
    sys.exit(2)

SCHEMA = "claudux.legibility/2"
MAP_NAMES = ("AGENTS.md", "llms.txt", "walks.toml", "legibility.json")
SOURCE_SUFFIXES = {
    ".c", ".cpp", ".go", ".h", ".java", ".js", ".jsx", ".mjs", ".py", ".rb",
    ".rs", ".sh", ".swift", ".ts", ".tsx", ".vue",
}
ENTRY_POINTS = {
    "tests/run-tests.sh": ("shell-tests", "bash tests/run-tests.sh"),
    "tests/run-all.sh": ("shell-all", "bash tests/run-all.sh"),
    "tests/run_all.sh": ("shell-suite", "bash tests/run_all.sh"),
    "examples/demo.py": ("python-demo", "python3 examples/demo.py"),
}


def within(path: Path, directory: Path) -> bool:
    """Compare physical paths, including alternate case on macOS volumes."""
    if path.is_relative_to(directory):
        return True
    if len(path.parts) < len(directory.parts) or not directory.is_dir():
        return False
    return directory.samefile(Path(*path.parts[:len(directory.parts)]))


def inputs(root: Path, out: Path) -> dict[str, str]:
    """Use the Git index for membership, the working tree for content."""
    def git(*args: str) -> bytes:
        return subprocess.check_output(
            ["git", "-C", str(root), *args],
            env={"PATH": os.environ.get("PATH", os.defpath), "GIT_CONFIG_NOSYSTEM": "1",
                 "GIT_CONFIG_GLOBAL": os.devnull, "GIT_OPTIONAL_LOCKS": "0"},
        )

    if git("rev-parse", "--show-prefix").strip():
        raise ValueError("--root must be the top of a Git checkout")
    files = {}
    for entry in git("ls-files", "--stage", "-z").split(b"\0"):
        if not entry:
            continue
        meta, raw = entry.split(b"\t", 1)
        mode, _, stage = meta.split()
        if stage != b"0":
            raise ValueError("resolve Git conflicts before generating a map")
        if mode not in (b"100644", b"100755"):
            continue  # No symlink targets or submodules.
        name = raw.decode("utf-8")
        path = root / name
        parts = Path(name).parts
        if parts[0] in ("docs", "node_modules", "dist", ".legible"):
            continue
        workflow = name.startswith(".github/workflows/") and path.suffix in {".yml", ".yaml"}
        if not workflow and (any(p.startswith(".") for p in parts) or not (
            path.suffix in SOURCE_SUFFIXES or name in {"package.json", "pyproject.toml", "Makefile", "AGENTS.md"}
            or parts[0] == "bin" and not path.suffix
        )):
            continue
        if path.resolve() != path or not path.is_file() or within(path, out):
            continue
        if not name.isprintable() or "`" in name:
            raise ValueError("cannot render a path with control characters or backticks")
        files[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    return dict(sorted(files.items()))


def discover(root: Path, files: dict[str, str]) -> tuple[list[dict], list[dict]]:
    checks = []
    runtimes = []
    wrappers = {command: path for path, (_, command) in ENTRY_POINTS.items()}
    covered = set()

    def runtime(name: str, section: object, key: str, source: str):
        version = section.get(key) if isinstance(section, dict) else None
        # Only render simple version ranges. Manifests can contain arbitrary text.
        if (isinstance(version, str) and re.fullmatch(r"[0-9.xX*<>=~^!,| -]{1,100}", version)
                and re.search(r"[0-9]", version)):
            runtimes.append(dict(name=name, version=version.strip(), source=source))

    def add(name: str, command: str, source: str, **extra: str):
        checks.append(dict(name=name, command=command, source=source, cwd=".", expect_exit=0, **extra))

    if "pyproject.toml" in files:
        with (root / "pyproject.toml").open("rb") as manifest:
            runtime("Python", tomllib.load(manifest).get("project"), "requires-python", "pyproject.toml")

    if "package.json" in files:
        package = json.loads((root / "package.json").read_text(encoding="utf-8"))
        scripts = package.get("scripts", {}) if isinstance(package, dict) else None
        if not isinstance(scripts, dict):
            raise ValueError("expected a scripts object in package.json")
        runtime("Node.js", package.get("engines"), "node", "package.json")
        manager = package.get("packageManager", "npm")
        if isinstance(manager, str) and manager.split("@", 1)[0] == "npm":
            for key, command in (("test", "npm test"), ("lint", "npm run lint")):
                script = scripts.get(key)
                if not isinstance(script, str) or not script.strip():
                    continue
                target = wrappers.get(script.strip())
                if target is None:
                    add("npm-" + key, command, "package.json")
                elif target in files:
                    add("npm-" + key, command, "package.json", entry_point=target)
                    covered.add(target)
    for path, (name, command) in ENTRY_POINTS.items():
        if path in files and path not in covered:
            add(name, command, path)
    return checks, runtimes


def build(root: Path, out: Path) -> dict[str, str]:
    files = inputs(root, out)
    digest = hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()
    checks, runtimes = discover(root, files)
    agents = ["# Repository map", "", f"Tracked inputs: {len(files)}", ""]
    if runtimes:
        agents.extend(["## Declared runtime requirements", ""])
        agents.extend(f"- {r['name']} `{r['version']}` from `{r['source']}`" for r in runtimes)
        agents.append("")
    agents.extend(["## Candidate checks", "",
                   "Review each command before running it from the checkout root. No command has been executed.", ""])
    walks = ["# Candidate checks relative to the repository root. Review before running.", ""]
    for check in checks:
        source = f"`{check['source']}`"
        if "entry_point" in check:
            source += f" via `{check['entry_point']}`"
        agents.append(f"- `{check['command']}` from {source}")
        walks.extend(["[[walk]]", *(f"{k} = {json.dumps(v)}" for k, v in check.items()), ""])
    if not checks:
        agents.append("No checks recognized. Ask the project maintainer for the test command.")
    agents.extend(["", "## Top-level entries", ""])
    agents.extend(f"- `{item}`" for item in sorted({name.split('/')[0] for name in files}))
    index = ["# Repository map", "", "> Local links to tracked inputs.", ""]
    for name in files:
        link = quote(Path(os.path.relpath(root / name, out)).as_posix())
        index.append(f"- [`{name}`]({link})")
    artifacts = {
        "AGENTS.md": "\n".join(agents) + "\n",
        "llms.txt": "\n".join(index) + "\n",
        "walks.toml": "\n".join(walks),
    }
    generated = {name: hashlib.sha256(text.encode()).hexdigest() for name, text in artifacts.items()}
    payload = dict(schema=SCHEMA, source_digest=digest, file_count=len(files),
                   files=files, runtimes=runtimes, walks=checks, generated=generated)
    artifacts["legibility.json"] = json.dumps(payload, indent=2) + "\n"
    return artifacts


def check_map(out: Path, artifacts: dict[str, str]) -> int:
    stale = [name for name, text in artifacts.items()
             if not (out / name).is_file() or (out / name).read_bytes() != text.encode()]
    if not stale:
        print("Map matches the tracked inputs. Candidate checks have not been run.")
        return 0
    print("legibility drift: " + ", ".join(stale), file=sys.stderr)
    try:
        old = json.loads((out / "legibility.json").read_bytes())
    except (OSError, ValueError):
        return 1
    if isinstance(old, dict) and isinstance(old.get("files"), dict):
        before = old["files"]
        current = json.loads(artifacts["legibility.json"])
        after = current["files"]
        changed = {name for name in before.keys() | after.keys() if before.get(name) != after.get(name)}
        for name in sorted(changed):
            print(f"changed input: {name!r}", file=sys.stderr)
        checks = current["walks"]
        affected = [check["command"] for check in checks
                    if check["source"] in changed or check.get("entry_point") in changed]
        runtime_changed = old.get("runtimes", []) != current["runtimes"]
        if runtime_changed:
            print("Declared runtime requirements changed. Check your local versions.", file=sys.stderr)
        list_changed = old.get("walks") != checks
        if list_changed:
            print("Candidate list changed. Review the new entry points.", file=sys.stderr)
        if affected:
            print("Review the source of " + ", ".join(affected) + " before running it.", file=sys.stderr)
        elif changed and not list_changed and not runtime_changed:
            print("No candidate entry point changed. Test results are unknown.", file=sys.stderr)
    return 1


def destination(root: Path, output: Path) -> Path:
    # Check each component before descending. A missing directory followed
    # by ".." can hide a later symlink from checks on the original path.
    absolute = output.absolute()
    out = Path(absolute.anchor)
    for part in absolute.parts[1:]:
        out = out.parent if part == ".." else out / part
        if out.is_symlink():
            raise ValueError("refusing a symlinked output directory. Use the physical path instead.")
        if out.exists() and not out.is_dir():
            raise ValueError("the output path must be a directory")
    if within(root, out) or any(p.casefold() == ".git" for p in out.parts):
        raise ValueError("choose a dedicated map directory outside Git metadata")
    for name in MAP_NAMES:
        file = out / name
        if file.is_symlink() or (file.exists() and not file.is_file()):
            raise ValueError(f"refusing non-regular output: {name}")
    return out


def write_map(out: Path, artifacts: dict[str, str]) -> None:
    out.mkdir(parents=True, exist_ok=True)
    if any(out.iterdir()):
        marker = out / "legibility.json"
        previous = json.loads(marker.read_bytes()) if marker.is_file() else None
        if not isinstance(previous, dict) or previous.get("schema") != SCHEMA:
            raise ValueError("choose an empty directory or an existing Claudux map")
        generated = previous.get("generated")
        if not isinstance(generated, dict):
            raise ValueError("cannot verify the old map. Choose an empty directory.")
        for name in MAP_NAMES[:-1]:
            file = out / name
            if file.exists() and hashlib.sha256(file.read_bytes()).hexdigest() != generated.get(name):
                raise ValueError(f"preserving edited {name}. Generate to an empty directory and compare.")
    # Replace only generated names. Never truncate a linked file in place.
    with tempfile.TemporaryDirectory(dir=out) as staging:
        for name, text in artifacts.items():
            (Path(staging) / name).write_text(text, encoding="utf-8")
        for name in MAP_NAMES:
            os.replace(Path(staging) / name, out / name)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path.cwd(), help="Git checkout to map")
    parser.add_argument("--out", type=Path, help="dedicated directory relative to the current directory (default: ROOT/.legible)")
    parser.add_argument("--check", action="store_true", help="compare only, never write")
    args = parser.parse_args()
    try:
        root = args.root.resolve(strict=True)
        out = destination(root, args.out or root / ".legible")
        artifacts = build(root, out)
        if args.check:
            return check_map(out, artifacts)
        write_map(out, artifacts)
        data = json.loads(artifacts["legibility.json"])
        print(f"Wrote {out} ({data['file_count']} inputs, {len(data['walks'])} candidate checks)")
        return 0
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"Cannot map repository: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
