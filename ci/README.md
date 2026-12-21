import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import release as r


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
    def run_plan(self, previous=None, sha="c"*40):
        plan = self.tmp / "plan.json"
        with patch.multiple(r, PLAN=plan, current=lambda: sha, published=lambda: previous,
                            api=lambda _: []), \
                patch.dict(r.os.environ, GITHUB_OUTPUT=str(self.tmp / "output")):
            r.plan()
            return json.loads(plan.read_text())

    def test_sdk_only_requires_explicit_scope(self):
        files = [{"filename": "Tools/Plugins/plugins.json"}]
        data = {"commit": {"message": "[sdk only] Add a plugin"}, "files": files}
        self.assertTrue(r.sdk_only(data))
        with patch.dict(data["commit"], message="Update app"):
            self.assertFalse(r.sdk_only(data))
        with patch.dict(files[0], previous_filename="Info.plist"):
            self.assertFalse(r.sdk_only(data))
        files.append({"filename": "Sources/Launcher/main.swift"})
        self.assertFalse(r.sdk_only(data))

    def test_initial(self):
        result = self.run_plan()
        self.assertTrue(result["host"])
        self.assertEqual(r.filename(result), "ZenSuite-0.1.0-arm64.dmg")

    def test_same_host_is_a_noop(self):
        result = self.run_plan(dict(tag_name="v0.1.0", target_commitish="c"*40))
        self.assertFalse(result["host"])

    def test_main_change(self):
        result = self.run_plan(dict(tag_name="v0.1.0", target_commitish="b"*40))
        self.assertTrue(result["host"])
        self.assertEqual(result["version"], "0.1.1")

    def test_invalid_paths_and_versions(self):
        for value in ("../1.0.0", "1.0.0-rc", "01.0.0", "1.1000.0"):
            with self.assertRaises(ValueError):
                r.semver(value)
if __name__ == "__main__":
    unittest.main()

## SDK maintenance

Pin all four plugin workflows to the same reviewed main commit. LayoutZen is
a plugin build target and a smoke fixture, not a built-in discovery entry.
Its separate release workflow still requires a manual plugin dispatch after
publication. Sign on the utility's protected release runner.

Use the explicit `[sdk only] ` commit title prefix only for SDK maintenance
changes on the allowlist in ci/release.py. Main checks still run. The automatic
host release skips just that maintenance commit. Manual host dispatch and
ordinary product releases retain their usual behavior.
