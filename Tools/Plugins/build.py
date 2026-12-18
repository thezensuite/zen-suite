"""Build the shared Swift runtime, host and independent plugin artifacts."""
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
PLUGINS = json.loads(Path(__file__).with_name("plugins.json").read_text())
PINS = {p["identity"]: p["state"]["revision"] for p in json.loads((ROOT / "Package.resolved").read_text())["pins"]}
CHECKOUTS = ROOT / ".build/checkouts"
IDENTITY = os.environ.get("SIGN_IDENTITY", "-")
RELEASE = os.environ.get("ZEN_DISTRIBUTION") == "1"


def run(*args):
    subprocess.run(args, check=True)


def sign(path, *options):
    args = ["--force", "--sign", IDENTITY, *options]
    if IDENTITY != "-":
        args.extend(["--options", "runtime", "--timestamp" if RELEASE else "--timestamp=none"])
    run("codesign", *args, path)
    run("codesign", "--verify", "--strict", path)


def swift_sources(directory):
    files = sorted(directory.glob("*.swift"))
    if not files or any(p.is_symlink() or not p.is_file() for p in files):
        raise ValueError(f"Invalid Swift sources in {directory}")
    return files


class Build:
    def __init__(self, stage):
        self.stage = stage
        self.app = stage / "image/Zen Suite.app"
        self.fw = self.app / "Contents/Frameworks"
        self.feed = stage / "PluginFeed"
        self.mod = stage / "Modules"
        self.mod.mkdir()
        self.feed.mkdir()
        self.target = ["-target", platform.machine() + "-apple-macosx14.0"]
        self.flags = [*self.target, "-I", self.mod, "-L", self.fw, "-F", self.fw]
        self.libs = ["-framework", "AppKit"]

    def runtime(self):
        if RELEASE and (IDENTITY == "-" or platform.machine() != "arm64"):
            raise ValueError("Distribution requires a Developer ID identity on Apple Silicon")
        sparkle = self.fw / "Sparkle.framework"
        if IDENTITY != "-":
            version = sparkle / "Versions/Current"
            sign(version / "XPCServices/Installer.xpc")
            sign(version / "XPCServices/Downloader.xpc", "--preserve-metadata=entitlements")
            sign(version / "Autoupdate")
            sign(version / "Updater.app")
            sign(sparkle)
        for name in ("ZenCompatibility", "ZenSystem", "ZenUI", "ZenModule"):
            lib = self.fw / f"lib{name}.dylib"
            run("swiftc", *self.flags, *self.libs, "-O", "-emit-library", "-emit-module",
                "-module-name", name, "-emit-module-path", self.mod / f"{name}.swiftmodule",
                "-Xlinker", "-install_name", "-Xlinker", f"@rpath/{lib.name}",
                *swift_sources(CHECKOUTS / "zen-kit/Sources" / name), "-o", lib)
            sign(lib)
            self.libs.append("-l" + name)

    def plugin(self, name, checkout, version):
        spec = PLUGINS[name]
        if not re.fullmatch(r"(?:0|[1-9][0-9]{0,5})(?:\.(?:0|[1-9][0-9]{0,5})){2}", version):
            raise ValueError("Invalid plugin version")
        if PINS["zen-kit"] not in (checkout / "Package.swift").read_text():
            raise ValueError(f"{name} requires a different ZenKit SDK")
        src = checkout / "Sources"
        work = self.stage / name
        work.mkdir()
        core = spec["core"]
        module = spec["module"]
        run("swiftc", *self.target, "-O", "-parse-as-library", "-whole-module-optimization",
            "-emit-object", "-module-name", core, "-emit-module", "-emit-module-path",
            work / f"{core}.swiftmodule", *swift_sources(src / "Core"), "-o", work / "core.o")
        preview = {
            "AltTabZen": "Controller(preview: services).settingsView()",
            "BarZen": "BarSettings(model: Manager(preview: services))",
            "CmdVZen": "Settings(model: Model(defaults: nil, demo: true), services: services)"
        }[name]
        entry = work / "Entry.swift"
        entry.write_text(f'''import ZenModule
import SwiftUI
import ZenSystem
import ZenUI
@_cdecl("zen_preview_v1")
@MainActor public func checkPreview() -> Int32 {{
    let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable)
    let view = {preview}
    let size = NSHostingView(rootView: view.zenEmbeddedSettings()).fittingSize
    return size.width > 0 && size.height > 0 ? 1 : 0
}}

@_cdecl("zen_module_v1")
@MainActor public func makePlugin() -> UnsafeMutableRawPointer {{
    Unmanaged<AnyObject>.passRetained({module}() as AnyObject).toOpaque()
}}
''')
        binary = work / f"{name}.dylib"
        sources = [p for folder in ["App", "Features", "Platform"] for p in swift_sources(src / folder)]
        run("swiftc", *self.flags, *self.libs, "-I", work, "-O", "-emit-library", "-module-name", module,
            work / "core.o", *sources, entry, "-Xlinker", "-install_name", "-Xlinker",
            f"@rpath/{binary.name}", "-o", binary)
        sign(binary, "--identifier", f"com.thezensuite.ZenSuite.plugin.{name}.api1.v{version}")
        sha = hashlib.sha256(binary.read_bytes()).hexdigest()
        binary.rename(self.feed / f"{name}-{version}-{sha[:16]}.dylib")
        return dict(name=name, version=version, api=1, sha256=sha)

    def host(self):
        info = self.app / "Contents/Info.plist"
        plist = plistlib.loads(info.read_bytes())
        catalog = self.feed / "catalog.json"
        if IDENTITY != "-":
            sig = subprocess.check_output(["codesign", "-dv", self.fw / "libZenModule.dylib"],
                                          stderr=subprocess.STDOUT, text=True)
            plist["ZenPluginTeam"] = re.search(r"TeamIdentifier=([A-Z0-9]{10})", sig)[1]
        if not RELEASE:
            plist.update(SUPublicEDKey="", SUAutomaticallyUpdate=False, SUEnableAutomaticChecks=False)
            (self.app / "Contents/Resources/PreviewCatalog.json").write_bytes(catalog.read_bytes())
            plist["ZenPreviewCatalog"] = hashlib.sha256(catalog.read_bytes()).hexdigest()
        info.write_bytes(plistlib.dumps(plist))
        src = ROOT / "Sources"
        sources = [p for folder in ["App", "Features", "Plugins"] for p in swift_sources(src / folder)]
        run("swiftc", *self.flags, *self.libs, "-O", "-D", "DYNAMIC_HOST", "-module-name", "ZenSuiteModule",
            *sources, src / "Launcher/main.swift", "-Xlinker", "-rpath", "-Xlinker",
            "@executable_path/../Frameworks", "-o", self.app / "Contents/MacOS/ZenSuite")
        sign(self.app)


if __name__ == "__main__":
    build = Build(Path(sys.argv[1]).resolve())
    build.runtime()
    plugins = [build.plugin(name, CHECKOUTS / spec["repo"], spec["version"]) for name, spec in PLUGINS.items()]
    (build.feed / "catalog.json").write_text(json.dumps(dict(plugins=plugins), indent=2) + "\n")
    build.host()
