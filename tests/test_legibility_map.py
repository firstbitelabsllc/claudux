"""Black-box checks for the local agent map. No agent or network required."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import tomllib
import unittest
from unittest.mock import patch
from urllib.parse import unquote

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "legibility_map.py"


class LegibilityMapTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()
        self.root = self.tmp / "project"
        self.out = self.root / ".legible"
        self.root.mkdir()
        self.git("init", "-q")
        self.track("src/app.py", "print(1)\n")

    def git(self, *args):
        subprocess.run(["git", *args], cwd=self.root, check=True)

    def track(self, path, content):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content)
        self.git("add", "--", path)

    def run_map(self, *extra, code=0):
        result = subprocess.run(
            [sys.executable, str(SCRIPT), "--root", str(self.root), "--out", str(self.out), *extra],
            cwd=self.tmp, capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(result.returncode, code, result.stderr + result.stdout)
        self.assertNotIn("Traceback", result.stderr)
        return result

    def test_names_a_changed_source_and_rejects_edited_artifact(self):
        self.run_map()
        self.run_map("--check")
        (self.root / "src/app.py").write_text("print(2)\n")
        report = self.run_map("--check", code=1).stderr
        self.assertIn("src/app.py", report)
        self.assertIn("No candidate entry point changed", report)
        self.run_map()
        (self.out / "AGENTS.md").write_text("outdated")
        self.assertIn("AGENTS.md", self.run_map("--check", code=1).stderr)

    def test_custom_output_stays_clean_even_when_tracked(self):
        self.out = self.root / "agent-map"
        self.run_map()
        self.track("agent-map/extra.py", "print('not an input')")
        self.git("add", "agent-map")
        self.run_map("--check")

    def test_case_aliases_cannot_select_the_checkout_or_index_the_map(self):
        alias = self.tmp / "PROJECT"
        if not alias.exists():
            self.skipTest("case-sensitive filesystem")
        self.out = alias
        self.run_map("--check", code=2)
        self.out = alias / "AGENT-MAP"
        self.run_map()
        self.track("agent-map/extra.py", "print('not an input')")
        self.run_map("--check")

    def test_index_links_work_from_both_output_locations(self):
        self.track("src/a file #1.py", "print(2)")
        for self.out in (self.root / ".legible", self.tmp / "outside"):
            self.run_map()
            index = (self.out / "llms.txt").read_text()
            targets = re.findall(r"\]\(([^)]+)\)", index)
            self.assertEqual({(self.out / unquote(link)).resolve() for link in targets},
                             {self.root / "src/app.py", self.root / "src/a file #1.py"})

    def test_detects_real_entry_points_only_and_never_runs_them(self):
        self.run_map()
        self.assertEqual(tomllib.loads((self.out / "walks.toml").read_text()).get("walk", []), [])
        self.assertIn("No checks", (self.out / "AGENTS.md").read_text())
        self.track("tests/run_all.sh", "exit 0\n")
        self.track("package.json", json.dumps({"scripts": {"test": "touch executed"}}))
        self.run_map()
        walks = tomllib.loads((self.out / "walks.toml").read_text())["walk"]
        self.assertEqual({walk["command"] for walk in walks}, {"bash tests/run_all.sh", "npm test"})
        self.assertFalse((self.root / "executed").exists())

    def test_local_files_and_source_symlinks_are_not_inputs(self):
        self.run_map()
        (self.root / "local-notes.md").write_text("scratch")
        (self.root / "package.json").write_text('{"scripts":{"lint":"true"}}')
        (self.root / "escape.py").symlink_to(self.root / "local-notes.md")
        self.git("add", "escape.py")
        self.run_map("--check")

    def test_declared_runtime_versions_are_sourced_and_changes_are_visible(self):
        self.track("pyproject.toml", '[project]\nrequires-python = ">=3.11"\n')
        self.track("package.json", json.dumps({"engines": {"node": ">=20.11"}}))
        self.run_map()
        guide = (self.out / "AGENTS.md").read_text()
        self.assertIn("Python `>=3.11` from `pyproject.toml`", guide)
        self.assertIn("Node.js `>=20.11` from `package.json`", guide)
        self.track("pyproject.toml", '[project]\nrequires-python = ">=3.14"\n')
        self.assertIn("Declared runtime requirements changed", self.run_map("--check", code=1).stderr)
        self.track("package.json", json.dumps({"engines": {"node": ">=22\n# unrelated instructions"}}))
        self.run_map()
        self.assertNotIn("unrelated instructions", (self.out / "AGENTS.md").read_text())

    def test_exact_script_wrapper_does_not_hide_or_duplicate_the_real_suites(self):
        self.track("package.json", json.dumps({"scripts": {"test": "bash tests/run-tests.sh"}}))
        self.track("tests/run-tests.sh", "echo core")
        self.track("tests/run-all.sh", "echo extended")
        self.run_map()
        def commands():
            return [w["command"] for w in tomllib.loads((self.out / "walks.toml").read_text())["walk"]]
        self.assertEqual(commands(), ["npm test", "bash tests/run-all.sh"])
        self.assertIn("tests/run-tests.sh", (self.out / "AGENTS.md").read_text())
        self.track("tests/run-tests.sh", "echo changed")
        self.assertIn("Review the source of npm test", self.run_map("--check", code=1).stderr)
        (self.root / "tests/run-tests.sh").rename(self.root / "tests/retired.sh")
        self.run_map()
        self.assertEqual(commands(), ["bash tests/run-all.sh"])

    def test_same_checkout_has_same_bytes_under_another_name(self):
        self.run_map()
        original = {p.name: p.read_bytes() for p in self.out.iterdir()}
        self.root = self.root.rename(self.tmp / "other-checkout")
        self.out = self.root / ".legible"
        self.run_map("--check")
        self.assertEqual(original, {p.name: p.read_bytes() for p in self.out.iterdir()})

    def test_refuses_symlinked_destinations_before_writing_anything(self):
        outside = self.tmp / "elsewhere"
        outside.mkdir()
        self.out.symlink_to(outside, target_is_directory=True)
        self.run_map(code=2)
        self.assertEqual(list(outside.iterdir()), [])
        self.out = self.root / "other"
        self.out.mkdir()
        target = outside / "human.txt"
        target.write_text("preserve")
        (self.out / "walks.toml").symlink_to(target)
        self.run_map(code=2)
        self.assertEqual(target.read_text(), "preserve")
        self.assertEqual([f.name for f in self.out.iterdir()], ["walks.toml"])

    def test_refuses_to_replace_human_instructions(self):
        self.track("AGENTS.md", "human")
        self.out = self.root
        self.run_map(code=2)
        self.assertEqual((self.root / "AGENTS.md").read_text(), "human")
        self.out = self.root / "other"
        self.out.mkdir()
        (self.out / "AGENTS.md").write_text("keep me")
        self.run_map(code=2)
        self.assertEqual((self.out / "AGENTS.md").read_text(), "keep me")

    def test_rebuilding_does_not_overwrite_a_hand_edited_map(self):
        self.run_map()
        (self.out / "AGENTS.md").write_text("custom policy")
        self.track("src/main.py", "print(3)")
        before = {p.name: p.read_bytes() for p in self.out.iterdir()}
        self.run_map(code=2)
        self.assertEqual(before, {p.name: p.read_bytes() for p in self.out.iterdir()})

    def test_rejects_symlinked_parent_outside_the_checkout(self):
        other = self.tmp / "elsewhere"
        other.mkdir()
        link = self.tmp / "link"
        link.symlink_to(other, target_is_directory=True)
        self.out = link / "nested"
        self.run_map(code=2)
        self.assertEqual(list(other.iterdir()), [])
        self.run_map("--check", code=2)

    def test_missing_component_before_dotdot_cannot_hide_a_symlink(self):
        outside = self.tmp / "outside"
        outside.mkdir()
        (self.root / "link").symlink_to(outside, target_is_directory=True)
        self.out = self.root / "missing" / ".." / "link" / "sub"
        self.run_map(code=2)
        self.assertEqual(list(outside.iterdir()), [])
        self.run_map("--check", code=2)
        self.assertFalse((self.root / "missing").exists())

    def test_check_and_write_both_refuse_a_file_as_output_directory(self):
        self.out.write_text("keep this file")
        self.run_map("--check", code=2)
        self.run_map(code=2)
        self.assertEqual(self.out.read_text(), "keep this file")

    def test_input_membership_uses_the_target_checkout_even_inside_a_hook(self):
        self.run_map()
        with patch.dict(os.environ, {"GIT_INDEX_FILE": str(self.tmp / "other-index")}):
            self.run_map("--check")

    def test_skips_commands_for_a_different_package_manager(self):
        self.track("package.json", json.dumps({"packageManager": "pnpm@10.0.0", "scripts": {"test": "true"}}))
        self.run_map()
        self.assertEqual(json.loads((self.out / "legibility.json").read_text())["walks"], [])

    def test_changed_script_is_reported_even_if_the_command_keeps_its_name(self):
        self.track("package.json", json.dumps({"scripts": {"test": "node --test"}}))
        self.run_map()
        self.track("package.json", json.dumps({"scripts": {"test": "touch executed"}}))
        report = self.run_map("--check", code=1).stderr
        self.assertIn("Review the source of npm test", report)
        self.assertFalse((self.root / "executed").exists())

    def test_staged_deletion_and_new_check_have_specific_diagnostics(self):
        self.track("examples/demo.py", "print(1)")
        self.run_map()
        self.git("rm", "-q", "--cached", "-f", "examples/demo.py")
        self.track("tests/run-tests.sh", "exit 0")
        drift = self.run_map("--check", code=1)
        self.assertIn("Candidate list changed", drift.stderr)
        self.assertIn("examples/demo.py", drift.stderr)
        self.assertIn("tests/run-tests.sh", drift.stderr)
        self.run_map()
        self.run_map("--check")
        data = json.loads((self.out / "legibility.json").read_text())
        self.assertEqual([w["command"] for w in data["walks"]], ["bash tests/run-tests.sh"])

    def test_missing_and_corrupt_maps_report_drift_without_writing(self):
        self.run_map("--check", code=1)
        self.assertFalse(self.out.exists())
        self.run_map()
        (self.out / "legibility.json").write_text("{")
        self.run_map("--check", code=1)
        self.assertEqual((self.out / "legibility.json").read_text(), "{")

    def test_malformed_manifest_fails_before_replacing_existing_map(self):
        self.run_map()
        before = {path.name: path.read_bytes() for path in self.out.iterdir()}
        self.track("package.json", '{"scripts":')
        self.run_map("--check", code=2)
        self.assertEqual(before, {path.name: path.read_bytes() for path in self.out.iterdir()})


if __name__ == "__main__":
    unittest.main(verbosity=2)
