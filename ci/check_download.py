"""Serve the preview over loopback and exercise the packaged URLSession loader."""
import functools
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import threading

dist = Path(__file__).resolve().parents[1] / "dist"
handler = functools.partial(SimpleHTTPRequestHandler, directory=str(dist / "PluginFeed"))
with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        subprocess.run([dist / "Zen Suite.app/Contents/MacOS/ZenSuite", "--check-plugins",
                        f"http://127.0.0.1:{server.server_port}/"], timeout=120, check=True)
    finally:
        server.shutdown()
        thread.join()
