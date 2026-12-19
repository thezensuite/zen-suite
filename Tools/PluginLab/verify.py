#!/usr/bin/env python3
"""Drive the signed app via Launch Services against a loopback-only fixture catalog."""
import argparse
import base64
import hashlib
import http.server
import json
from pathlib import Path
import subprocess
import tempfile
import threading


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def snapshot(app):
    return {str(path.relative_to(app)): digest(path)
            for path in app.rglob("*") if path.is_file()}


class Catalog(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        build, fault = self.server.fixture
        if self.path == "/catalog.json":
            data = (self.server.feed / f"{build}.json").read_bytes()
            if fault == "signature":
                envelope = json.loads(data)
                envelope["signature"] = base64.b64encode(bytes(64)).decode()
                data = json.dumps(envelope).encode()
        elif self.path == f"/{build}.dylib" and build in (1, 2, 4):
            data = (self.server.feed / f"{build}.dylib").read_bytes()
            if fault == "digest":
                data += b"!"
        else:
            self.send_error(404)
            return
        self.server.requests.append(self.path)
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def run(root, require_ax):
    app = root / "Zen Plugin Lab.app"
    binary = app / "Contents/MacOS/PluginLab"
    installed = root / "Installed"
    current = installed / "current"
    pending = installed / "pending"
    require(not installed.exists() or not any(installed.iterdir()), "Use a fresh lab output directory.")
    before = snapshot(app)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    deps = subprocess.check_output(["otool", "-L", binary], text=True)
    require("SwitchZen.dylib" not in deps, "The app must not link the plugin at build time.")
    print("Host SHA256", digest(binary), flush=True)

    def launch(build=None, error=None):
        with tempfile.TemporaryDirectory() as tmp:
            out, err = Path(tmp) / "out", Path(tmp) / "err"
            subprocess.run(["/usr/bin/open", "-n", "-g", "-j", "-W", "--stdout", out,
                            "--stderr", err, app, "--args", "launch"], check=True, timeout=25)
            line = out.read_text().strip()
            print("LaunchServices", line, flush=True)
            if error:
                require(line == "error=" + error, f"Expected {error}")
                return
            fields = dict(token.split("=", 1) for token in line.split())
            require(fields["pid"] == fields["pluginPID"], "Plugin is out of process")
            require(fields["build"] == str(build) and fields["settings"] == "ok", "Wrong module")
            require(fields["slots"] == ("7" if build == 2 else "0"), "Wrong selection behavior")
            checks = {fields[k] for k in ["hostAX", "pluginAX", "hostRead", "pluginRead"]}
            require(checks in ({"true"}, {"false"}), "AX mismatch")
            if require_ax:
                require(checks == {"true"}, "The lab app does not have Accessibility access")
            return fields

    launch(error="missing")
    with http.server.HTTPServer(("127.0.0.1", 0), Catalog) as server:
        server.feed = root / "feed"
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()

        def download(build, fault="", rejection=None):
            server.fixture = build, fault
            server.requests = []
            result = subprocess.run([binary, "download", str(server.server_port)], timeout=25,
                                    stdout=subprocess.PIPE, text=True)
            line = result.stdout.strip()
            print("GET", *server.requests, line, flush=True)
            if rejection:
                require(result.returncode != 0 and line == "error=" + rejection, "Expected " + rejection)
                require(not pending.exists(), "Rejected download left a pending update")
                if rejection not in ("digest", "codeSignature"):
                    require(server.requests == ["/catalog.json"], "Invalid catalog fetched executable code")
            else:
                require(result.returncode == 0 and pending.is_file(), "No verified payload")
                require(server.requests == ["/catalog.json", f"/{build}.dylib"], "Unexpected requests")
                require(digest(installed / f"SwitchZen-{build}.dylib") == digest(server.feed / f"{build}.dylib"),
                        "Installed bytes differ from the signed build")

        try:
            download(1, "signature", "signature")
            download(3, rejection="incompatible")
            download(4, rejection="codeSignature")
            download(1)
            first = launch(1)
            old = current.read_bytes()
            download(2, "digest", "digest")
            download(2)
            require(current.read_bytes() == old, "Download replaced active build too early")
            # A staged file was modified between download and restart. It must not be loaded.
            candidate = installed / "SwitchZen-2.dylib"
            with candidate.open("ab") as f:
                f.write(b"!")
            launch(error="digest")
            require(not pending.exists() and current.read_bytes() == old, "Missing rollback")
            launch(1)
            download(2)
            second = launch(2)
            require(first["pid"] != second["pid"], "Expected a fresh process")
            download(1, rejection="downgrade")
        finally:
            server.shutdown()
            thread.join()
    launch(2)  # Offline restart.
    require(before == snapshot(app), "The signed host changed")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    print("PASS unchanged host, independent update, recovery, offline restart. AX granted:",
          first["hostAX"], second["hostAX"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    parser.add_argument("--require-ax", action="store_true", help="Fail unless both real AX reads succeed.")
    args = parser.parse_args()
    run(args.directory.resolve(), args.require_ax)
