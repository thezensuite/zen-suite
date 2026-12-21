"""Offline tests for the optional, serialized plugin handoff."""
import importlib.util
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
                        run_attempt=1, path=self.m.APP, event="workflow_dispatch", conclusion=None,
                        display_title="rehearse · " + SHA)
        self.producer = dict(self.app, id=2, path=self.m.PLUGIN, event="workflow_run", status="completed")
        self.live = dict(sha=SHA, product="SwitchZen", version="1.1.0", release="34",
                         asset="SwitchZen-1.1.0-plugin-v1-arm64.dylib")
        self.request = dict(action="requested", workflow_run=self.app)
        self.publish = dict(action="completed", workflow_run=dict(self.app, id=3, conclusion="success",
                            display_title="publish · " + SHA))
        self.marker = dict(name=f"plugin-plan-1-{SHA}-v1.0.1-v1.1.0", expired=False)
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
        if path == "actions/runs/1":
            return self.app
        key, values = {
            "actions/runs/1/artifacts?per_page=100": ("artifacts", [self.marker]),
            "actions/runs/2/artifacts?per_page=100": ("artifacts", [self.signed]),
            "actions/runs/2/attempts/1/jobs?per_page=100": ("jobs", self.checks),
            "actions/runs/3/attempts/1/jobs?per_page=100": ("jobs", self.publish_checks),
            "actions/workflows/plugin.yml/runs?head_sha=" + SHA + "&per_page=100": ("workflow_runs", self.runs),
        }[path]
        if key == "jobs":
            values = [dict(name=j, conclusion="success") for j in values]
        return {key: values, "total_count": len(values)}

    def test_plugin_first_then_promotion_and_duplicate_events(self):
        item = self.m.decide(self.request, "", SHA)
        self.assertEqual({**item, "release": "34"}, self.live)
        self.runs.append(self.producer)
        self.assertIsNone(self.m.decide(self.request, "", SHA))
        result = self.m.decide(self.publish, "", SHA)
        self.assertEqual(result, dict(self.live, source="2", digest=DIGEST, artifact="9"))
        self.assets.append({"name": self.live["asset"]})
        self.assertIsNone(self.m.decide(self.publish, "", SHA))

    def test_app_first_does_not_start_another_signer(self):
        self.assertIsNone(self.m.decide(self.publish, "", SHA))
        self.release.update(tag_name="v1.1.0", target_commitish=SHA)
        self.assertEqual(self.m.decide(self.request, "", SHA)["version"], "1.1.0")
        self.assets.append({"name": self.live["asset"]})
        self.assertIsNone(self.m.decide(self.request, "", SHA))

    def test_no_automatic_retry_for_partial_or_expired_evidence(self):
        self.runs.append(self.producer)
        for job in self.m.VERIFIED:
            self.checks.remove(job)
            with self.assertRaises(ValueError):
                self.m.decide(self.publish, "", SHA)
            self.checks.add(job)
        self.signed["expired"] = True
        with self.assertRaises(ValueError):
            self.m.decide(self.request, "", SHA)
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

    def test_untrusted_request_or_moved_predecessor(self):
        for change in [dict(head_sha="d"*40), dict(event="pull_request"), dict(run_attempt=2),
                       dict(head_branch="tag"), dict(display_title="publish · " + SHA)]:
            with patch.dict(self.app, change), self.assertRaises(ValueError):
                self.m.decide(self.request, "", SHA)
        self.release.update(tag_name="v1.0.2")
        with self.assertRaises(ValueError):
            self.m.decide(self.request, "", SHA)

    def test_duplicate_artifacts_and_invalid_requests_fail_closed(self):
        self.runs.extend([self.producer, self.producer])
        with self.assertRaises(ValueError):
            self.m.decide(self.publish, "", SHA)
        for change in (dict(expired=True), dict(name=f"plugin-plan-1-{SHA}-v1.0.1-v0.0.0"),
                       dict(name="plugin-plan-1-unsafe")):
            with patch.dict(self.marker, change), self.assertRaises(ValueError):
                self.m.proposed(self.app, SHA)
        with patch.dict(os.environ, GITHUB_REF_PROTECTED="false"), self.assertRaises(ValueError):
            self.m.decide(self.request, "", SHA)

    def test_layout_release_listener(self):
        self.runs.append(self.producer)
        self.publish["workflow_run"].update(event="release", path=".github/workflows/published.yml")
        with patch.object(self.m, "LAYOUT", True):
            self.assertEqual(self.m.decide(self.publish, "", SHA)["digest"], DIGEST)


if __name__ == "__main__":
    unittest.main()
