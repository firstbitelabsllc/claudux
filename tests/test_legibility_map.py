#!/usr/bin/env python3
"""Planted-fault checks for the deterministic legibility mapper."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "legibility_map.py"


class LegibilityMapTests(unittest.TestCase):
    def run_map(self, root: Path, out: Path, *extra: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--root", str(root), "--out", str(out), *extra],
            capture_output=True,
            text=True,
        )

    def test_map_and_planted_drift(self) -> None:
        with tempfile.TemporaryDirectory(prefix="legibility-") as tmp:
            root = Path(tmp) / "repo"
            out = root / ".legible"
            (root / "src").mkdir(parents=True)
            (root / "src" / "app.py").write_text("print(1)\n", encoding="utf-8")
            (root / ".git").write_text("gitdir: /tmp/not-a-real-gitdir\n", encoding="utf-8")

            written = self.run_map(root, out)
            self.assertEqual(written.returncode, 0, written.stderr)
            agents = (out / "AGENTS.md").read_text(encoding="utf-8")
            self.assertNotIn("`.git`", agents)
            self.assertIn("`src`", agents)
            payload = json.loads((out / "legibility.json").read_text(encoding="utf-8"))
            self.assertEqual(payload["schema"], "claudux.legibility/1")
            self.assertTrue((out / "llms.txt").is_file())
            self.assertTrue((out / "walks.toml").is_file())

            clean = self.run_map(root, out, "--check")
            self.assertEqual(clean.returncode, 0, clean.stderr)

            (root / "src" / "app.py").write_text("print(2)\n", encoding="utf-8")
            drifted = self.run_map(root, out, "--check")
            self.assertNotEqual(drifted.returncode, 0)
            self.assertIn("legibility drift", drifted.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
