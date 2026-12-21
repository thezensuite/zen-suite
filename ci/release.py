"""Ship only the verified Zen Suite host and Sparkle feed."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess as sp
import sys
import tempfile

REPO = "thezensuite/zen-suite"
ROOT = Path(__file__).resolve().parents[1]
TMP = Path(os.environ.get("RUNNER_TEMP", tempfile.gettempdir()))
FINAL = TMP / "final"
IMAGE = TMP / "image"
APP = IMAGE / "Zen Suite.app"
PLAN = TMP / "plan.json"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def output(*args):
    return sp.check_output(args, text=True).strip()


def gh(*args):
    return output("gh", *args)


def api(route, repo=REPO):
    return json.loads(gh("api", f"repos/{repo}/{route}"))


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def semver(version):
    require(re.fullmatch(r"(?:0|[1-9]\d{0,2})(?:\.(?:0|[1-9]\d{0,2})){2}", version, re.ASCII), "Bad version")
    return tuple(map(int, version.split(".")))


def build_number(version):
    major, minor, patch = semver(version)
    return 1000000 * major + 1000 * minor + patch


def download(tag, name, dest):
    gh("release", "download", tag, "-R", REPO, "--pattern", name, "--dir", str(dest))


def published():
    releases = api("releases?per_page=100")
    require(not any(r["draft"] for r in releases), "Resolve pending drafts before publishing")
    stable = next((r for r in releases if not r["prerelease"]), None)
    if not stable and len(releases) >= 100:
        raise ValueError("Missing latest stable release")
    return stable


def current():
    require(os.environ["GITHUB_REPOSITORY"] == REPO and os.environ["GITHUB_REF"] == "refs/heads/main",
            "Only main can release")
    sha = os.environ["GITHUB_SHA"]
    require(api("commits/main")["sha"] == sha == output("git", "rev-parse", "HEAD"), "Main moved")
    return sha


def sdk_only(commit):
    # A reviewed SDK maintenance merge must not publish a new desktop host.
    allowed = {".github/workflows/build.yml", "Tools/Plugins/plugins.json",
               "Tools/Plugins/build.py", "Sources/Plugins/PluginCheck.swift",
               "ci/README.md", "ci/plugin.py", "ci/sign.sh", "ci/test_release.py",
               "ci/release.py"}
    files = commit.get("files", [])
    message = commit["commit"]["message"]
    if message.startswith("[delivery only] "):
        allowed = {"ci/release.py", "ci/test_release.py", "ci/README.md"}
    elif not message.startswith("[sdk only] "):
        return False
    return (0 < len(files) < 300 and all(f["filename"] in allowed and
            f.get("previous_filename", f["filename"]) in allowed for f in files))


def plan():
    sha = current()
    stable = published()
    previous = stable["tag_name"] if stable else None
    host = not stable or stable["target_commitish"] != sha
    if host and stable and os.environ.get("GITHUB_EVENT_NAME") == "workflow_run":
        if sdk_only(api("commits/" + sha)):
            print("Verified maintenance commit. Skipping automatic host release.")
            host = False
    version = plistlib.loads((ROOT / "Info.plist").read_bytes())["CFBundleShortVersionString"]
    if previous:
        major, minor, patch = semver(previous[1:])
        version = previous[1:]
        if host:
            version = f"{major}.{minor}.{patch + 1}"
    build_number(version)
    result = dict(sha=sha, previous=previous, host=host, version=version)
    PLAN.write_text(json.dumps(result))
    print(result)
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        print("needed=" + ("true" if host else "false"), file=out)
        print("plan=" + json.dumps(result, separators=(",", ":")), file=out)


def prepare(plan):
    require(plan["host"] and plan["sha"] == current(), "Wrong host commit")
    path = APP / "Contents/Info.plist"
    info = plistlib.loads((ROOT / "Info.plist").read_bytes())
    require(not (APP / "Contents/Resources/PreviewCatalog.json").exists(), "Unexpected preview catalog")
    info.update(ZenPluginTeam=os.environ["APPLE_TEAM_ID"], CFBundleShortVersionString=plan["version"],
                CFBundleVersion=str(build_number(plan["version"])))
    path.write_bytes(plistlib.dumps(info))


def filename(plan):
    return "ZenSuite-" + plan["version"] + "-arm64.dmg"


def verify_uploads(tag, files):
    with tempfile.TemporaryDirectory() as directory:
        for path in files:
            download(tag, path.name, directory)
            require(digest(Path(directory) / path.name) == digest(path), "Uploaded asset mismatch")


def asset_identity(assets):
    # Download counters can change while we compare the actual bytes.
    return sorted((a["id"], a["name"], a["state"], a["digest"]) for a in assets)


def verify_draft(draft, tag, sha, files):
    require(draft["draft"] and not draft["prerelease"] and draft["tag_name"] == tag
            and draft["target_commitish"] == sha, "Unexpected release draft")
    expected = {path.name: digest(path) for path in files}
    assets = draft["assets"]
    require(len(assets) == len(expected) and {item["name"] for item in assets} == set(expected),
            "Unexpected draft assets")
    for item in assets:
        require(item["state"] == "uploaded" and item["digest"] == "sha256:" + expected[item["name"]],
                "Draft digest mismatch")
        data = sp.check_output(["gh", "api", f"repos/{REPO}/releases/assets/{int(item['id'])}",
                                "-H", "Accept: application/octet-stream"])
        require(hashlib.sha256(data).hexdigest() == expected[item["name"]], "Draft bytes changed")


def promote(tag, sha, assets, prior):
    releases = api("releases?per_page=100")
    drafts = [r for r in releases if r["draft"]]
    require(len(drafts) == 1, "Expected exactly one draft")
    draft = drafts[0]
    verify_draft(draft, tag, sha, assets)
    route = "releases/" + str(int(draft["id"]))
    require(current() == sha and not api("git/matching-refs/tags/" + tag), "Main or tag changed")
    if prior:
        require(api("releases/latest")["id"] == prior["id"], "Latest release changed")
    else:
        require(not any(not r["draft"] and not r["prerelease"] for r in releases), "First release changed")
    fresh = api(route)
    require(fresh["draft"] and not fresh["prerelease"] and fresh["tag_name"] == tag
            and fresh["target_commitish"] == sha and asset_identity(fresh["assets"]) == asset_identity(draft["assets"]),
            "Draft changed before promotion")
    gh("api", "-X", "PATCH", f"repos/{REPO}/{route}", "-F", "draft=false", "-f", "make_latest=true")
    verify_uploads(tag, assets)
    require(api("releases/latest")["id"] == draft["id"] and api("commits/" + tag)["sha"] == sha,
            "Published host or tag mismatch")


def publish(plan):
    sha = current()
    require(sha == plan["sha"], "Stale release")
    prior = published()
    require((prior and prior["tag_name"]) == plan["previous"], "Host release changed")
    if plan["host"]:
        current()
        tag = "v" + plan["version"]
        notes = ("For Apple Silicon on macOS 14 or later. BarZen requires macOS 15 or 26. "
                 "Open Discover and add only the utilities you need.\n\n"
                 f"[Source archive](https://github.com/{REPO}/archive/refs/tags/{tag}.zip) · "
                 f"[Build instructions](https://github.com/{REPO}/tree/{tag}#build-a-local-preview)")
        assets = [FINAL / name for name in (filename(plan), filename(plan) + ".sha256", "appcast.xml")]
        require(all(p.is_file() for p in assets), "Incomplete host release")
        require(not api("git/matching-refs/tags/" + tag), "Unexpected existing tag")
        gh("release", "create", tag, "-R", REPO, "--target", sha, "--draft", "--title",
           "Zen Suite " + plan["version"], "--notes", notes, *assets)
        promote(tag, sha, assets, prior)


if __name__ == "__main__":
    operation = sys.argv[1]
    if operation == "plan":
        plan()
    else:
        data = json.loads(PLAN.read_text())
        if operation == "filename":
            print(filename(data))
        else:
            {"prepare": prepare, "publish": publish}[operation](data)
