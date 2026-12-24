"""Build the shared Swift runtime, host and independent plugin artifacts."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[2]
PLUGINS = json.loads(Path(__file__).with_name("plugins.json").read_text())
PINS = {p["identity"]: p["state"]["revision"] for p in json.loads((ROOT / "Package.resolved").read_text())["pins"]}
CHECKOUTS = ROOT / ".build/checkouts"


def run(*args):
    subprocess.run(args, check=True)


def sign(path, *options):
    run("codesign", "--force", "--sign", "-", *options, path)
    run("codesign", "--verify", "--all-architectures", "--strict", path)


def usage_source(stage, env):
    endpoint = env.get("ZEN_USAGE_ENDPOINT", "")
    if not endpoint or env.get("ZEN_PLUGIN_SOURCE"):
        return None
    # Only insert URL-safe ASCII into the generated Swift string.
    if not re.fullmatch(r"https://[a-zA-Z0-9.-]+(?::[0-9]{1,5})?/[a-zA-Z0-9._~/-]+", endpoint):
        raise ValueError("Expected an HTTPS count endpoint without credentials, query or fragment")
    url = urlsplit(endpoint)
    if not url.hostname or url.port == 0:
        raise ValueError("Invalid count endpoint")
    scope = hashlib.sha256(endpoint.encode()).hexdigest()
    source = stage / "UsageDestination.swift"
    source.write_text(
        "enum UsageDestination {\n"
        f'    static let endpoint = "{endpoint}"\n'
        f'    static let filename = "counts-v1-{scope}.json"\n'
        "}\n"
    )
    return source


def swift_sources(directory):
    files = sorted(directory.glob("*.swift"))
    if not files or any(p.is_symlink() or not p.is_file() for p in files):
        raise ValueError(f"Invalid Swift sources in {directory}")
    return files


class Build:
    def __init__(self, stage, arch):
        self.stage = stage / arch
        self.stage.mkdir()
        self.app = stage / "image/Zen Suite.app"
        self.fw = self.stage / "Frameworks"
        self.fw.mkdir()
        self.feed = stage / "PluginFeed"
        self.mod = self.stage / "Modules"
        self.mod.mkdir()
        self.feed.mkdir(exist_ok=True)
        self.target = ["-target", arch + "-apple-macosx14.0"]
        self.flags = [*self.target, "-I", self.mod, "-L", self.fw, "-F", self.app / "Contents/Frameworks"]
        self.libs = ["-framework", "AppKit"]

    def runtime(self):
        for name in ("ZenCompatibility", "ZenSystem", "ZenUI", "ZenModule"):
            lib = self.fw / f"lib{name}.dylib"
            run("swiftc", *self.flags, *self.libs, "-O", "-emit-library", "-emit-module",
                "-module-name", name, "-emit-module-path", self.mod / f"{name}.swiftmodule",
                "-Xlinker", "-install_name", "-Xlinker", f"@rpath/{lib.name}",
                *swift_sources(CHECKOUTS / "zen-kit/Sources" / name), "-o", lib)
            self.libs.append("-l" + name)

        # Statically link event producers. Older hosts have no analytics dylib.
        events = self.stage / "ZenProductEvents.o"
        run("swiftc", *self.target, "-O", "-parse-as-library", "-whole-module-optimization",
            "-emit-object", "-module-name", "ZenProductEvents", "-emit-module",
            "-emit-module-path", self.mod / "ZenProductEvents.swiftmodule",
            *swift_sources(CHECKOUTS / "zen-kit/Sources/ZenProductEvents"), "-o", events)
        self.libs.append(events)

    def plugin(self, name, checkout, version):
        spec = PLUGINS[name]
        if not re.fullmatch(r"(?:0|[1-9][0-9]{0,5})(?:\.(?:0|[1-9][0-9]{0,5})){2}", version):
            raise ValueError("Invalid plugin version")
        # Older API 1 plug-ins still use the existing shared runtime.
        pins = {PINS["zen-kit"]}
        if PINS["zen-kit"] == "8a6a9ab3c3611e989d92949f479e41ad4513beb4":
            pins.add("4eb95e10f4e1dd7498ae991f3deb5f611bd3ff14")
            pins.add("1666a1c50b35fabacd91a7dcedcf944971f43e83")
            pins.add("cb1e3490914f5174939da0c586ea0eb300760db6")
            pins.add("73570d4e04088d7bbfec53b340a60b8d7061d52c")
            pins.add("ecd4b0d5fe8db76eda55b4eb88c61ca8e301ee9b")
            pins.add("fd52792a31838da902a72d7221cbe4215254e839")
        lock = json.loads((checkout / "Package.resolved").read_text())
        sdk, = [p for p in lock["pins"] if p["identity"] == "zen-kit"]
        revision = sdk["state"]["revision"]
        if (revision not in pins or sdk["location"] != "https://github.com/thezensuite/zen-kit.git"
                or f'revision: "{revision}"' not in (checkout / "Package.swift").read_text()):
            raise ValueError(f"{name} requires a different ZenKit SDK")
        src = checkout / "Sources"
        work = self.stage / name
        work.mkdir()
        core = spec["core"]
        module = json.loads((checkout / "ZenApp.json").read_text())["module"]
        if module != spec["module"]:
            raise ValueError("Unknown plugin module")
        run("swiftc", *self.target, "-O", "-parse-as-library", "-whole-module-optimization",
            "-emit-object", "-module-name", core, "-emit-module", "-emit-module-path",
            work / f"{core}.swiftmodule", *swift_sources(src / "Core"), "-o", work / "core.o")
        preview = {
            "SwitchZen": "Controller(preview: services).settingsView()",
            "BarZen": "BarSettings(model: Manager(preview: services))",
            "ClipboardZen": "Settings(model: Model(defaults: nil, demo: true), services: services)",
            "ShelfZen": "ProductSettings(model: Model(), services: services)",
            "LayoutZen": "ProductSettings(model: Model(), services: services)"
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
        return binary

    def host(self):
        src = ROOT / "Sources"
        sources = [p for folder in ["App", "Features", "Plugins"] for p in swift_sources(src / folder)]
        destination = usage_source(self.stage, os.environ)
        usage = ["-D", "ZEN_USAGE", destination] if destination else []
        run("swiftc", *self.flags, *self.libs, "-O", "-D", "DYNAMIC_HOST", *usage, "-module-name", "ZenSuiteModule",
            *sources, src / "Launcher/main.swift", "-Xlinker", "-rpath", "-Xlinker",
            "@executable_path/../Frameworks", "-o", self.stage / "ZenSuite")


def combine(inputs, output):
    run("lipo", "-create", *inputs, "-output", output)
    for arch in ("arm64", "x86_64"):
        run("lipo", output, "-verify_arch", arch)


def assemble(stage):
    builds = [Build(stage, arch) for arch in ("arm64", "x86_64")]
    app = builds[0].app
    for build in builds:
        build.runtime()
        build.host()
    for lib in builds[0].fw.glob("libZen*.dylib"):
        path = app / "Contents/Frameworks" / lib.name
        combine([b.fw / lib.name for b in builds], path)
        sign(path)
    combine([b.stage / "ZenSuite" for b in builds], app / "Contents/MacOS/ZenSuite")

    info = app / "Contents/Info.plist"
    plist = plistlib.loads(info.read_bytes())
    plist.update(SUPublicEDKey="", SUAutomaticallyUpdate=False, SUEnableAutomaticChecks=False)
    if os.environ.get("ZEN_PLUGIN_SOURCE"):
        name, version = os.environ["ZEN_PRODUCT"], os.environ["ZEN_VERSION"]
        checkout = Path(os.environ["ZEN_PLUGIN_SOURCE"]).resolve()
        binary = stage / "plugin.dylib"
        combine([b.plugin(name, checkout, version) for b in builds], binary)
        sign(binary, "--identifier", f"com.thezensuite.ZenSuite.plugin.{name}.api1.v{version}")
        sha = hashlib.sha256(binary.read_bytes()).hexdigest()
        feed = builds[0].feed
        binary.rename(feed / f"{name}-{version}-{sha[:16]}.dylib")
        entry = dict(name=name, version=version, api=1, sha256=sha)
        catalog = (json.dumps(dict(plugins=[entry])) + "\n").encode()
        (feed / "catalog.json").write_bytes(catalog)
        (app / "Contents/Resources/PreviewCatalog.json").write_bytes(catalog)
        plist["ZenPreviewCatalog"] = hashlib.sha256(catalog).hexdigest()
    else:
        plist["ZenPluginTeam"] = "QV4XXX873U"
    info.write_bytes(plistlib.dumps(plist))
    sign(app)


if __name__ == "__main__":
    assemble(Path(sys.argv[1]).resolve())
