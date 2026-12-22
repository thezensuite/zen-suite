"""Run only in a standalone utility's repository. Never replace an existing asset."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess as sp
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SPECS = json.loads((ROOT / "Tools/Plugins/plugins.json").read_text())
REPO = os.environ["GITHUB_REPOSITORY"]
PRODUCT, = [n for n, v in SPECS.items() if "thezensuite/" + v["repo"] == REPO]
TMP = Path(os.environ["RUNNER_TEMP"])


def require(value, message):
    if not value:
        raise ValueError(message)


def api(route):
    return json.loads(sp.check_output(["gh", "api", f"repos/{REPO}/{route}"]))


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def candidate():
    require(os.environ["GITHUB_REF"] == "refs/heads/main", "Only main may deliver")
    data = api("releases/latest")
    tag = data["tag_name"]
    # ShelfZen's first signed DMG predates generated release notes. Bind the
    # exception to the exact release, source commit and verified image digest.
    first_shelf = (PRODUCT == "ShelfZen" and tag == "v0.1.0" and data["id"] == 488260492 and
                   data["target_commitish"] == "18688a228499242a03eb485b986c033bd9550ed6" and
                   [a.get("digest") for a in data["assets"]
                    if a["name"] == "ShelfZen-0.1.0-arm64.dmg" and a["state"] == "uploaded"] ==
                   ["sha256:b046faeff1558e700d1208ef2c6dea0ea4c1d147ffed630d9ad0d336bd7fe228"])
    signed = (first_shelf if PRODUCT == "ShelfZen" and tag == "v0.1.0" else
              (data["body"] or "").startswith("Developer ID signed and notarized."))
    require(re.fullmatch(r"v[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}", tag) and
            not data["draft"] and not data["prerelease"] and not data.get("immutable") and
            signed, "Expected a stable signed release")
    sha = data["target_commitish"]
    require(re.fullmatch("[a-f0-9]{40}", sha) and api("commits/" + tag)["sha"] == sha, "Invalid tag target")
    require(api(f"compare/{sha}...main")["status"] in ["identical", "ahead"], "Release outside main")
    name = f"{PRODUCT}-{tag[1:]}-plugin-v1-arm64.dylib"
    return dict(product=PRODUCT, version=tag[1:], sha=sha, asset=name, release=str(data["id"])), data["assets"]


def rehearsal(run_id):
    """Only sign the current protected source after a standalone rehearsal."""
    sha = os.environ["GITHUB_SHA"]
    require(os.environ["GITHUB_EVENT_NAME"] == "workflow_dispatch" and
            os.environ["GITHUB_REF"] == "refs/heads/main" and
            os.environ["GITHUB_REF_PROTECTED"] == "true" and
            re.fullmatch(r"[1-9][0-9]{0,18}", run_id), "Expected a protected rehearsal")
    require(api("commits/main")["sha"] == sha, "Main moved")
    route = "actions/runs/" + run_id
    run = api(route)
    layout = PRODUCT == "LayoutZen"
    workflow = "release.yml" if layout else "build.yml"
    require(run["event"] == "workflow_dispatch" and run["head_repository"]["full_name"] == REPO and
            run["path"] == ".github/workflows/" + workflow and run["head_branch"] == "main" and
            run["head_sha"] == sha and run["conclusion"] == "success" and
            run["display_title"] == "rehearse · " + sha, "Wrong standalone run")
    attempt = int(run["run_attempt"])
    jobs = api(f"{route}/attempts/{attempt}/jobs?per_page=100")["jobs"]
    passed = {j["name"] for j in jobs if j["conclusion"] == "success"}
    prefix = "" if layout else "deliver / "
    require(prefix + "sign" in passed and prefix + "publish" not in passed, "Missing standalone signature")
    artifacts = api(route + "/artifacts?per_page=100")["artifacts"]
    require(len([a for a in artifacts if not a["expired"] and
                 re.fullmatch(f"verified-{attempt}-[a-f0-9]{{64}}", a["name"])]) == 1,
            "Expected one live verified artifact")
    # Reserve a non-release version for this isolated load test. No release ID
    # is returned, so this plan cannot authorize an attachment.
    return dict(product=PRODUCT, version="0.0.0", sha=sha, asset=f"{PRODUCT}-0.0.0-plugin-v1-arm64.dylib")


def output(item):
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        for key, value in item.items():
            print(f"{key}={value}", file=out)


def plan():
    if os.environ.get("ZEN_PLUGIN_OPERATION") == "rehearse":
        return output(rehearsal(os.environ["ZEN_STANDALONE_RUN"]))
    if os.environ.get("GITHUB_EVENT_NAME") == "workflow_run":
        event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())["workflow_run"]
        require(event["head_repository"]["full_name"] == REPO and event["conclusion"] == "success",
                "Unexpected source")
        if PRODUCT == "LayoutZen":
            # LayoutZen publishes directly to GitHub Releases. The unprivileged
            # release listener can trigger a check but cannot select build inputs.
            require(event["path"] == ".github/workflows/published.yml" and event["event"] == "release",
                    "Unexpected release listener")
        else:
            require(event["path"] == ".github/workflows/build.yml" and event["head_branch"] == "main"
                    and event["event"] == "workflow_dispatch", "Unexpected run")
            jobs = api(f"actions/runs/{event['id']}/jobs?per_page=100")["jobs"]
            if not any(j["name"] == "deliver / publish" and j["conclusion"] == "success" for j in jobs):
                return
    item, assets = candidate()
    if os.environ.get("GITHUB_EVENT_NAME") == "workflow_run" and event["head_sha"] != item["sha"]:
        return
    if any(a["name"] == item["asset"] for a in assets):
        print("Plugin already exists. No assets changed.")
        return
    output(item)


def stage():
    version = os.environ["ZEN_VERSION"]
    path = ROOT / "dist/PluginFeed"
    entry, = json.loads((path / "catalog.json").read_text())["plugins"]
    file, = path.glob("*.dylib")
    require(entry == dict(name=PRODUCT, version=version, api=1, sha256=digest(file)), "Unexpected artifact")
    (TMP / "candidate.dylib").write_bytes(file.read_bytes())


def smoke():
    version = os.environ["ZEN_VERSION"]
    binary = TMP / os.environ["ZEN_ASSET"]
    sha = digest(binary)
    # Match the byte-for-byte preview catalog pinned by Tools/Plugins/build.py.
    entry = dict(name=PRODUCT, version=version, api=1, sha256=sha)
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        (folder / "catalog.json").write_text(json.dumps(dict(plugins=[entry])) + "\n")
        (folder / f"{PRODUCT}-{version}-{sha[:16]}.dylib").write_bytes(binary.read_bytes())
        sp.run([ROOT / "dist/Zen Suite.app/Contents/MacOS/ZenSuite", "--check-plugins", folder], check=True)


def publish():
    item, assets = candidate()
    require(item["asset"] == os.environ["ZEN_ASSET"] and item["release"] == os.environ["ZEN_RELEASE"] and
            item["sha"] == os.environ["ZEN_SHA"], "Release moved")
    require(not any(a["name"] == item["asset"] for a in assets), "Existing asset is immutable")
    binary = TMP / item["asset"]
    sha = os.environ["ZEN_DIGEST"]
    require(digest(binary) == sha, "Artifact changed")
    # No --clobber and no release or tag creation.
    sp.run(["gh", "release", "upload", "v" + item["version"], binary, "-R", REPO], check=True)
    after = api("releases/" + item["release"])["assets"]
    response, = [a for a in after if a["name"] == binary.name]
    require(response["digest"] == "sha256:" + sha and response["state"] == "uploaded", "Upload mismatch")
    require({a["id"]: a["digest"] for a in assets}.items() <=
            {a["id"]: a["digest"] for a in after}.items(), "Standalone asset changed")


if __name__ == "__main__":
    dict(plan=plan, stage=stage, smoke=smoke, publish=publish)[sys.argv[1]]()
