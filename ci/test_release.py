import json
import importlib.util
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
    def run_plan(self, previous=None, sha="c"*40, files=()):
        plan = self.tmp / "plan.json"
        with patch.multiple(r, PLAN=plan, current=lambda: sha, published=lambda: previous,
                            api=lambda _: dict(commit=dict(message="Merge"), files=files)), \
                patch.dict(r.os.environ, GITHUB_OUTPUT=str(self.tmp / "output")):
            r.plan()
            return json.loads(plan.read_text())

    def test_usage_destination_is_optional_and_scoped(self):
        spec = importlib.util.spec_from_file_location("builder", r.ROOT / "Tools/Plugins/build.py")
        builder = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(builder)
        endpoint = "https://metrics.example.org/v1/count"
        env = {"ZEN_USAGE_ENDPOINT": endpoint}
        self.assertIsNone(builder.usage_source(self.tmp, {}))
        self.assertIsNone(builder.usage_source(self.tmp, {"ZEN_USAGE": "1"}))
        self.assertIsNone(builder.usage_source(self.tmp, dict(env, ZEN_PLUGIN_SOURCE="preview")))
        for invalid in ["http://example.org/count", "https://user@example.org/count",
                        endpoint + "?token=x", endpoint + "#fragment", endpoint + '"',
                        "https://example.org:99999/count", endpoint + chr(10)]:
            with self.assertRaises(ValueError):
                builder.usage_source(self.tmp, {"ZEN_USAGE_ENDPOINT": invalid})
        first = builder.usage_source(self.tmp, env).read_text()
        self.assertIn(endpoint, first)
        second = builder.usage_source(self.tmp, {"ZEN_USAGE_ENDPOINT": endpoint + "/two"}).read_text()
        self.assertNotEqual(first.split("filename = ")[1], second.split("filename = ")[1])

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

    def test_manual_promotion_needs_exact_signed_smoke_run(self):
        plan = dict(host=True, sha="a"*40, version="0.1.6", previous="v0.1.5")
        run = dict(head_repository=dict(full_name=r.REPO, id=1500789997), head_branch="main",
                   path=".github/workflows/release.yml", head_sha=plan["sha"], conclusion="success",
                   event="workflow_run", run_attempt=2)
        jobs = [dict(name=n, conclusion="success") for n in ("sign", "smoke")]
        item = dict(id=17, expired=False, name="verified-2-" + "f"*64 + "-" + r.binding(plan))
        def verify(source=run, checks=jobs, artifacts=None, target=plan):
            with patch.object(r, "api", side_effect=[source, dict(jobs=checks),
                              dict(artifacts=[item] if artifacts is None else artifacts)]):
                return r.approved_artifact(target, "72")
        self.assertEqual(verify(), (17, "f"*64))
        for bad in [dict(source=dict(run, head_sha="b"*40)), dict(checks=jobs[:1]),
                    dict(artifacts=[dict(item, expired=True)]), dict(artifacts=[item, item]),
                    dict(source=dict(run, run_attempt=3)), dict(target=dict(plan, version="0.1.7"))]:
            with self.assertRaises(ValueError):
                verify(**bad)
        workflow = (r.ROOT / ".github/workflows/release.yml").read_text()
        before, publish = workflow.split("\n  publish:\n")
        self.assertNotIn("contents: write", before)
        self.assertIn("github.event_name == 'workflow_dispatch' && inputs.operation == 'publish'", publish)
        self.assertNotIn("secrets.", publish)
        self.assertIn("run-id: ${{ inputs.rehearsal }}", publish)

    def test_promote_compares_draft_and_public_assets(self):
        path = self.tmp / "host.dmg"
        path.write_bytes(b"checked")
        asset = dict(id=2, name=path.name, digest="sha256:" + r.digest(path), state="uploaded")
        draft = dict(id=4, draft=True, prerelease=False, tag_name="v1.0.0",
                     target_commitish="a"*40, assets=[asset])
        args = ("v1.0.0", "a"*40, [path], dict(id=3))
        for bad in [dict(draft=False), dict(assets=[]), dict(assets=[asset, asset]),
                    dict(assets=[dict(asset, digest="bad")]), dict(target_commitish="b"*40)]:
            with patch.object(r, "api", return_value=[dict(draft, **bad)]), patch.object(r, "gh") as gh:
                with self.assertRaises(ValueError):
                    r.promote(*args)
                gh.assert_not_called()
        for content, fresh, ok in [(b"changed", draft, False), (b"checked", dict(draft, assets=[]), False),
                                   (b"checked", draft, True)]:
            replies = [[draft], [], dict(id=3), fresh, dict(id=4), dict(sha="a"*40)]
            with patch.object(r, "api", side_effect=replies), patch.object(r, "current", return_value=args[1]), \
                    patch.object(r.sp, "check_output", return_value=content), patch.object(r, "gh") as gh, \
                    patch.object(r, "verify_uploads") as verify:
                if ok:
                    r.promote(*args)
                    gh.assert_called_once()
                    self.assertIn("draft=false", gh.call_args.args)
                    verify.assert_called_once_with(args[0], args[2])
                else:
                    with self.assertRaises(ValueError):
                        r.promote(*args)
                    gh.assert_not_called()

    def test_infrastructure_auto_skip_does_not_suppress_product_renames(self):
        stable = dict(tag_name="v0.1.5", target_commitish="b"*40)
        changes = [dict(filename=".github/workflows/release.yml"), dict(filename="ci/release.py")]
        with patch.dict(r.os.environ, GITHUB_EVENT_NAME="workflow_run"):
            self.assertFalse(self.run_plan(stable, files=changes)["host"])
            changes[0]["previous_filename"] = "Sources/Launcher/main.swift"
            self.assertTrue(self.run_plan(stable, files=changes)["host"])
        with patch.dict(r.os.environ, GITHUB_EVENT_NAME="workflow_dispatch"):
            self.assertTrue(self.run_plan(stable, files=changes[1:])["host"])

    def test_initial(self):
        result = self.run_plan()
        self.assertTrue(result["host"])
        self.assertEqual(r.filename(result), "ZenSuite-0.1.0.dmg")

    def test_same_host_is_a_noop(self):
        result = self.run_plan(dict(tag_name="v0.1.0", target_commitish="c"*40))
        self.assertFalse(result["host"])

    def test_main_change(self):
        result = self.run_plan(dict(tag_name="v0.1.0", target_commitish="b"*40))
        self.assertTrue(result["host"])
        self.assertEqual(result["version"], "0.1.1")

    def test_plugin_rehearsal_cannot_supply_a_release_id(self):
        import importlib.util
        sha = "a" * 40
        for slug in ["layout-zen", "switch-zen", "clipboard-zen", "bar-zen", "shelf-zen"]:
            repo = "thezensuite/" + slug
            layout = slug == "layout-zen"
            env = dict(GITHUB_REPOSITORY=repo, GITHUB_REF="refs/heads/main", GITHUB_REF_PROTECTED="true",
                       RUNNER_TEMP=str(self.tmp), GITHUB_SHA=sha, GITHUB_EVENT_NAME="workflow_dispatch")
            with patch.dict(r.os.environ, env):
                spec = importlib.util.spec_from_file_location("plugin", r.ROOT / "ci/plugin.py")
                plugin = importlib.util.module_from_spec(spec)
                spec.loader.exec_module(plugin)
                run = dict(head_sha=sha, head_repository=dict(full_name=repo), head_branch="main",
                           event="workflow_dispatch", run_attempt=2, display_title="rehearse · " + sha,
                           path=".github/workflows/" + ("release.yml" if layout else "build.yml"),
                           conclusion="success")
                job = dict(name="sign" if layout else "deliver / sign", conclusion="success")
                artifact = dict(name="verified-2-" + "b"*64, expired=False)
                def check():
                    with patch.object(plugin, "api", side_effect=[dict(sha=sha), run, dict(jobs=[job]),
                                                                  dict(artifacts=[artifact])]):
                        return plugin.rehearsal("431")
                self.assertNotIn("release", check())
                for obj, change in [(run, dict(head_sha="c"*40)), (run, dict(event="pull_request")),
                                    (job, dict(conclusion="skipped")), (artifact, dict(expired=True)),
                                    (run, dict(display_title="publish · " + sha))]:
                    with patch.dict(obj, change), self.assertRaises(ValueError):
                        check()

    def test_initial_shelf_attachment_is_bound_to_the_verified_release(self):
        import importlib.util
        sha = "18688a228499242a03eb485b986c033bd9550ed6"
        image = dict(name="ShelfZen-0.1.0-arm64.dmg", state="uploaded",
                     digest="sha256:b046faeff1558e700d1208ef2c6dea0ea4c1d147ffed630d9ad0d336bd7fe228")
        release = dict(tag_name="v0.1.0", target_commitish=sha, id=488260492, body="## ShelfZen",
                       assets=[image], draft=False, prerelease=False)
        with patch.dict(r.os.environ, GITHUB_REPOSITORY="thezensuite/shelf-zen",
                        GITHUB_REF="refs/heads/main", RUNNER_TEMP=str(self.tmp)):
            spec = importlib.util.spec_from_file_location("plugin", r.ROOT / "ci/plugin.py")
            plugin = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(plugin)

            def plan(**kwargs):
                data = {**release, **kwargs}
                with patch.object(plugin, "api", side_effect=[data, dict(sha=data["target_commitish"]),
                                                               dict(status="ahead")]):
                    return plugin.candidate()[0]

            self.assertEqual(plan()["asset"], "ShelfZen-0.1.0-plugin-v1-arm64.dylib")
            for change in [dict(id=1), dict(tag_name="v0.1.1"), dict(target_commitish="a"*40),
                           dict(assets=[]), dict(assets=[dict(image, digest="bad")]), dict(immutable=True),
                           dict(prerelease=True), dict(draft=True)]:
                with self.subTest(change=change), self.assertRaises(ValueError):
                    plan(**change)

    def test_invalid_paths_and_versions(self):
        for value in ("../1.0.0", "1.0.0-rc", "01.0.0", "1.1000.0"):
            with self.assertRaises(ValueError):
                r.semver(value)
if __name__ == "__main__":
    unittest.main()
