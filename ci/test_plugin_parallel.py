"""Offline tests for the optional, serialized plugin handoff."""
import hashlib
import importlib.util
import json
import subprocess
import tempfile
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SHA = "a" * 40
DIGEST = "b" * 64
REPO = "thezensuite/switch-zen"


class Handoff(unittest.TestCase):
    def setUp(self):
        env = dict(GITHUB_REPOSITORY=REPO, GITHUB_SHA=SHA, GITHUB_REF="refs/heads/main",
                   GITHUB_REF_PROTECTED="true", GITHUB_RUN_ID="5", GITHUB_EVENT_NAME="workflow_run",
                   RUNNER_TEMP="/tmp")
        context = patch.dict(os.environ, env)
        context.start()
        self.addCleanup(context.stop)
        sys.path.insert(0, str(ROOT / "ci"))
        self.addCleanup(sys.path.pop, 0)
        spec = importlib.util.spec_from_file_location("parallel", ROOT / "Tools/Plugins/parallel.py")
        self.m = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.m)
        self.app = dict(id=1, head_repository=dict(full_name=REPO), head_sha=SHA, head_branch="main",
                        run_attempt=1, path=self.m.APP, event="workflow_dispatch", conclusion="success",
                        display_title="rehearse · " + SHA)
        self.producer = dict(self.app, id=2, path=self.m.PLUGIN, event="workflow_run", status="completed")
        self.live = dict(sha=SHA, product="SwitchZen", version="1.1.0", release="34",
                         asset="SwitchZen-1.1.0-plugin-v1-arm64.dylib")
        self.request = dict(action="completed", workflow_run=self.app)
        self.publish = dict(action="completed", workflow_run=dict(self.app, id=3, conclusion="success",
                            display_title="publish · " + SHA))
        spec = importlib.util.spec_from_file_location("paired", ROOT / "Tools/Plugins/paired.py")
        self.pair = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.pair)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.folder = self.tmp / "final"
        self.folder.mkdir()
        (self.folder / "app.dmg").write_bytes(b"app")
        (self.tmp / "accepted-plugin.dylib").write_bytes(b"plugin")
        self.files = {"app.dmg": "sha256:" + hashlib.sha256(b"app").hexdigest()}
        self.full = self.pair.include(self.tmp, "SwitchZen", "1.1.0", self.files)
        self.manifest = hashlib.sha256(json.dumps(self.full, sort_keys=True).encode()).hexdigest()
        self.marker = dict(id=8, name="verified-1-" + self.manifest, expired=False)
        self.sign_checks = {"deliver / sign"}
        self.signed = dict(id=9, name=f"plugin-v1-{SHA}-1.1.0-1-{DIGEST}", expired=False)
        self.release = dict(tag_name="v1.0.1", target_commitish="c"*40, draft=False, prerelease=False)
        self.runs = []
        self.assets = []
        self.checks = set(self.m.VERIFIED)
        self.publish_checks = {"deliver / publish"}
        for name, func in dict(api=self.api, candidate=lambda: (self.live, self.assets)).items():
            mock = patch.object(self.m, name, func)
            mock.start()
            self.addCleanup(mock.stop)

    def api(self, path):
        if path == "commits/main":
            return dict(sha=SHA)
        if path == "releases/latest":
            return self.release
        key, values = {
            "actions/runs/1/attempts/1/jobs?per_page=100": ("jobs", self.sign_checks),
            "actions/workflows/build.yml/runs?event=workflow_dispatch&head_sha=" + SHA + "&per_page=100":
                ("workflow_runs", [self.app, self.publish["workflow_run"]]),
            "actions/runs/1/artifacts?per_page=100": ("artifacts", [self.marker]),
            "actions/runs/2/artifacts?per_page=100": ("artifacts", [self.signed]),
            "actions/runs/2/attempts/1/jobs?per_page=100": ("jobs", self.checks),
            "actions/runs/3/attempts/1/jobs?per_page=100": ("jobs", self.publish_checks),
            "actions/workflows/plugin.yml/runs?head_sha=" + SHA + "&per_page=100": ("workflow_runs", self.runs),
        }[path]
        if key == "jobs":
            values = [dict(name=j, conclusion="success") for j in values]
        return {key: values, "total_count": len(values)}

    def unpack(self):
        result = self.m.decide(self.request, "", SHA)
        self.assertEqual(result, dict(bundle="8", manifest=self.manifest))
        return self.m.unpack(self.folder, result["manifest"], SHA)

    def test_plugin_first_then_promotion_and_duplicate_events(self):
        item = self.unpack()
        self.assertEqual(item.pop("digest"), hashlib.sha256(b"plugin").hexdigest())
        self.assertEqual({**item, "release": "34"}, self.live)
        self.runs.append(self.producer)
        self.assertIsNone(self.unpack())
        result = self.m.decide(self.publish, "", SHA)
        self.assertEqual(result, dict(self.live, source="2", digest=DIGEST, artifact="9"))
        self.assets.append({"name": self.live["asset"]})
        self.assertIsNone(self.m.decide(self.publish, "", SHA))

    def test_app_first_does_not_start_another_signer(self):
        self.assertIsNone(self.m.decide(self.publish, "", SHA))
        self.release.update(tag_name="v1.1.0", target_commitish=SHA)
        self.assertEqual(self.unpack()["version"], "1.1.0")
        self.assets.append({"name": self.live["asset"]})
        self.assertIsNone(self.unpack())

    def test_no_automatic_retry_for_partial_or_expired_evidence(self):
        self.runs.append(self.producer)
        for job in self.m.VERIFIED:
            self.checks.remove(job)
            with self.assertRaises(ValueError):
                self.m.decide(self.publish, "", SHA)
            self.checks.add(job)
        self.signed["expired"] = True
        with self.assertRaises(ValueError):
            self.unpack()
        with patch.dict(os.environ, GITHUB_EVENT_NAME="workflow_dispatch"):
            self.assertEqual(self.m.decide({}, "attach", SHA), self.live)

    def test_wrong_version_commit_source_or_tag_is_not_reused(self):
        self.runs.append(self.producer)
        for change in [dict(head_sha="d"*40), dict(path="other.yml"), dict(event="pull_request"),
                       dict(head_branch="side"), dict(head_repository=dict(full_name="other/fork"))]:
            with patch.dict(self.producer, change):
                self.assertIsNone(self.m.decide(self.publish, "", SHA))
        self.live["version"] = "1.2.0"
        self.assertIsNone(self.m.decide(self.publish, "", SHA))
        self.publish_checks.clear()
        with self.assertRaises(ValueError):
            self.m.decide(self.publish, "", SHA)

    def test_untrusted_request_or_missing_signature(self):
        for change in [dict(head_sha="d"*40), dict(event="pull_request"), dict(run_attempt=2),
                       dict(head_branch="tag"), dict(display_title="publish · " + SHA)]:
            with patch.dict(self.app, change), self.assertRaises(ValueError):
                self.m.decide(self.request, "", SHA)
        self.sign_checks.clear()
        with self.assertRaises(ValueError):
            self.m.decide(self.request, "", SHA)

    def test_duplicate_artifacts_and_invalid_requests_fail_closed(self):
        self.runs.extend([self.producer, self.producer])
        with self.assertRaises(ValueError):
            self.m.decide(self.publish, "", SHA)
        for change in (dict(expired=True), dict(name="verified-2-" + DIGEST),
                       dict(name="verified-1-unsafe")):
            with patch.dict(self.marker, change), self.assertRaises(ValueError):
                self.m.proposed(self.app, SHA)
        with patch.dict(os.environ, GITHUB_REF_PROTECTED="false"), self.assertRaises(ValueError):
            self.m.decide(self.request, "", SHA)

    def test_manifest_binds_both_files_but_only_app_is_public(self):
        asset = self.folder / self.live["asset"]
        asset.write_bytes(b"changed")
        with self.assertRaises(ValueError):
            self.unpack()
        asset.write_bytes(b"plugin")
        module = self.pair.separate(self.folder, "SwitchZen", "1.1.0")
        self.assertEqual(self.full, {**self.files, **module})
        self.assertEqual(set(self.files), {p.name for p in self.folder.iterdir()})
        self.assertEqual(self.pair.separate(self.folder, "SwitchZen", "1.1.0"), {})
        standalone = hashlib.sha256(json.dumps(self.files, sort_keys=True).encode()).hexdigest()
        self.assertIsNone(self.m.unpack(self.folder, standalone, SHA))

    def test_no_attachment_during_publication_validation(self):
        self.assertTrue(self.m.publication_complete(SHA))
        with patch.dict(self.publish["workflow_run"], conclusion=None):
            self.assertFalse(self.m.publication_complete(SHA))
        self.publish_checks.clear()
        self.assertFalse(self.m.publication_complete(SHA))

    def test_backfill_requires_separate_build_and_signature(self):
        self.runs.append(self.producer)
        with patch.dict(self.producer, event="workflow_dispatch"):
            with self.assertRaises(ValueError):
                self.m.decide(self.publish, "", SHA)
            self.checks.update({"build", "sign"})
            self.assertEqual(self.m.decide(self.publish, "", SHA)["artifact"], "9")

    def test_partial_retries_and_repeated_rehearsals_never_submit_again(self):
        plugin = self.tmp / "ready-plugin.dylib"
        with patch.dict(os.environ, GITHUB_WORKFLOW_REF=REPO + "/" + self.m.APP + "@refs/heads/main",
                        GITHUB_RUN_ATTEMPT="1", GITHUB_RUN_ID="1"):
            plugin.touch()
            page = dict(total_count=1, workflow_runs=[self.app])
            self.pair.before_sign(self.tmp, lambda path: page)
            self.assertTrue(plugin.exists())
            for change in (dict(GITHUB_RUN_ATTEMPT="2"), dict(GITHUB_RUN_ID="3")):
                plugin.touch()
                with patch.dict(os.environ, change):
                    self.pair.before_sign(self.tmp, lambda path: page)
                    self.assertFalse(plugin.exists())

    def test_plugin_resolves_in_a_private_cache_before_building(self):
        with patch.dict(os.environ, RUNNER_TEMP=str(self.tmp)), \
                patch.object(self.pair.sp, "check_output", return_value=SHA), \
                patch.object(self.pair.sp, "run") as command:
            self.pair.build()
        calls = [args.args[0] for args in command.call_args_list]
        resolve = ("swift", "package", "--cache-path", self.tmp / "swiftpm-cache", "resolve")
        index = calls.index(resolve)
        self.assertEqual(command.call_args_list[index].kwargs["cwd"], self.tmp / "sdk")
        self.assertEqual(calls[index + 1], ("git", "diff", "--exit-code", "--", "Package.resolved"))
        self.assertEqual(calls[index + 2], ("./build.sh",))

    def test_plugin_failure_preserves_app_and_app_failure_propagates(self):
        with patch.dict(os.environ, GITHUB_RUN_ATTEMPT="1", GH_TOKEN="sentinel"), \
                patch.object(self.pair.sp, "Popen") as start:
            def app():
                start.assert_called_once()
                self.assertNotIn("GH_TOKEN", start.call_args.kwargs["env"])
                (self.tmp / "app").touch()
            start.return_value.wait.return_value = 1
            self.pair.prepare(self.tmp, "SwitchZen", "1.1.0", app)
            self.assertTrue((self.tmp / "app").exists())
            with self.assertRaises(FileNotFoundError):
                self.pair.prepare(self.tmp, "SwitchZen", "1.1.0", lambda: (self.tmp / "missing").read_bytes())

    def test_bad_module_never_enters_image_or_signer(self):
        image = self.tmp / "image"
        image.mkdir()
        (image / "SwitchZen.app").mkdir()
        module = image / "plugin-1.1.0.dylib"
        module.symlink_to("SwitchZen.app")
        with self.assertRaises(ValueError):
            self.pair.isolate(self.tmp, "SwitchZen", "1.1.0")
        module.unlink()
        module.touch()
        with patch.object(self.pair.sp, "run", side_effect=subprocess.CalledProcessError(1, "lipo")):
            self.pair.isolate(self.tmp, "SwitchZen", "1.1.0")
        self.assertFalse(module.exists())
        self.assertFalse((self.tmp / "ready-plugin.dylib").exists())

    def test_layout_release_listener(self):
        self.runs.append(self.producer)
        self.publish["workflow_run"].update(event="release", path=".github/workflows/published.yml")
        with patch.object(self.m, "LAYOUT", True):
            self.assertEqual(self.m.decide(self.publish, "", SHA)["digest"], DIGEST)


if __name__ == "__main__":
    # Keep expected failure fixtures from emitting live Actions annotations.
    unittest.main(buffer=True)
