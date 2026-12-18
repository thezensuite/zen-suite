"""Pass approved Apple credentials only to the signing step. No dotenv files or shell evaluation."""
import base64
import json
import os
from pathlib import Path
import re
import subprocess
import sys

FIELDS = ("APPLE_P12_BASE64", "APPLE_P12_PASSWORD", "APPLE_TEAM_ID",
          "ASC_KEY_BASE64", "ASC_KEY_ID", "ASC_ISSUER_ID")
KEY = "ZEN_APPLE_RELEASE_KEY_V1"
BOX = "ZEN_APPLE_ENVELOPE_V1"


def credentials(env, tool):
    # Never mix a partial set of product secrets with an organization identity.
    if any(env.get(k) for k in FIELDS):
        values = {k: env.get(k) for k in FIELDS}
    else:
        values = json.loads(subprocess.check_output([tool], env=env, stderr=subprocess.DEVNULL))
    if (set(values) != set(FIELDS) or any(not isinstance(v, str) or not v or
            any(c in v for c in "\r\n\0") for v in values.values()) or
            values["APPLE_TEAM_ID"] != "QV4XXX873U" or
            not re.fullmatch("[A-Z0-9]{10}", values["ASC_KEY_ID"]) or
            not re.fullmatch("[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}", values["ASC_ISSUER_ID"])):
        raise ValueError("Invalid Apple fields")
    for field in ("APPLE_P12_BASE64", "ASC_KEY_BASE64"):
        base64.b64decode(values[field], validate=True)
    return values


def signing_args(env):
    repo = env.get("GITHUB_REPOSITORY")
    identity = env.get("GITHUB_REPOSITORY_ID")
    if (env.get("GITHUB_REF") != "refs/heads/main" or env.get("RUNNER_ENVIRONMENT") != "github-hosted"
            or env.get("GITHUB_REF_PROTECTED") != "true"):
        raise ValueError("Untrusted release context")
    if (repo, identity) == ("thezensuite/zen-suite", "1500789997") and not env.get("ZEN_PRODUCT"):
        return ["ci/sign.sh"]
    if ((repo, identity) == ("thezensuite/layout-zen", "1500855103")
            and env.get("ZEN_PRODUCT") == "LayoutZen"
            and env.get("GITHUB_WORKFLOW_REF") == repo + "/.github/workflows/plugin.yml@refs/heads/main"):
        return ["ci/sign.sh", "plugin"]
    raise ValueError("Unexpected signing target")


def main():
    env = dict(os.environ)
    args = signing_args(env)
    values = credentials(env, Path(env["RUNNER_TEMP"]) / "open-apple")
    env.pop(KEY, None)
    env.pop(BOX, None)
    for value in values.values():
        print("::add-mask::" + value.replace("%", "%25"), flush=True)
    env.update(values)
    os.execve(args[0], args, env)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.exit("The Apple signing identity was unavailable or invalid. Check release enrollment.")
