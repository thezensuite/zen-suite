"""Exercise authenticated decryption using a disposable synthetic identity."""
import base64
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

from apple import BOX, KEY, FIELDS, credentials, signing_args


class TestApple(unittest.TestCase):
    def test_signing_boundary(self):
        env = dict(GITHUB_REF="refs/heads/main", GITHUB_REF_PROTECTED="true", RUNNER_ENVIRONMENT="github-hosted",
                   GITHUB_REPOSITORY="thezensuite/layout-zen", GITHUB_REPOSITORY_ID="1500855103",
                   ZEN_PRODUCT="LayoutZen", GITHUB_WORKFLOW_REF="thezensuite/layout-zen/.github/workflows/plugin.yml@refs/heads/main")
        self.assertEqual(signing_args(env), ["ci/sign.sh", "plugin"])
        for key in env:
            with self.assertRaises(ValueError):
                signing_args({**env, key: "unexpected"})
        del env["ZEN_PRODUCT"]
        env.update(GITHUB_REPOSITORY="thezensuite/zen-suite", GITHUB_REPOSITORY_ID="1500789997")
        self.assertEqual(signing_args(env), ["ci/sign.sh"])

    def test_identity(self):
        fake = dict.fromkeys(FIELDS, "QUJD")
        fake.update(APPLE_TEAM_ID="QV4XXX873U", ASC_ISSUER_ID="00000000-0000-0000-0000-000000000000",
                    ASC_KEY_ID="1234567890")
        with tempfile.TemporaryDirectory() as tmp:
            tool = Path(tmp) / "open-apple"
            subprocess.run(["swiftc", "ci/AppleEnvelope.swift", "-o", tool], check=True)
            seal = """import Foundation
import CryptoKit
let sealed = try AES.GCM.seal(FileHandle.standardInput.readDataToEndOfFile(),
    using: SymmetricKey(data: Data(repeating: 7, count: 32)),
    authenticating: Data("com.thezensuite.release.apple.v1".utf8))
print(sealed.combined!.base64EncodedString())
"""
            source = Path(tmp) / "fixture.swift"
            source.write_text(seal)
            env = {BOX: subprocess.check_output(["swift", source],input=json.dumps(fake).encode()).decode().strip(),
                   KEY: base64.b64encode(bytes([7])*32).decode()}
            self.assertEqual(credentials(env,tool),fake)
            self.assertEqual(credentials(fake,tool),fake)
            for patch in [{BOX:"AAAA"}, {KEY:base64.b64encode(bytes(32)).decode()}, {"APPLE_TEAM_ID":"QV4XXX873U"}]:
                with self.assertRaises((ValueError,subprocess.CalledProcessError)):
                    credentials({**env,**patch},tool)


if __name__ == "__main__":
    unittest.main()
