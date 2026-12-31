"""Run Swift test files from one target locally on Mac Catalyst."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import contextlib
import ctypes
from difflib import SequenceMatcher
import errno
import fcntl
import functools
import hashlib
import inspect
import json
import os
from pathlib import Path
import plistlib
import re
import resource
import shutil
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
import time

HERE = Path(__file__).resolve().parent
CACHE = Path.home() / "Library/Caches/woo-local-tests"
KEEP = 4
# Change this number when the way to build a module changes.
STEPS = "21"
APP, APP_TESTS = "WooCommerce", "WooCommerceTests"
IMPORT = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public |internal |private |fileprivate |package )?import (?:(?:class|struct|enum|protocol|func|var|let|typealias) )?(\w+)", re.M)
C_LIKE = (".m", ".mm", ".c", ".h")
FIXTURES = "NetworkingTestsResponsesFixtures"
# A test without a stub must not send a request to a real server. Local servers stay open.
OFFLINE = ["/usr/bin/sandbox-exec", "-p", '(version 1)(allow default)(deny network-outbound)(allow network-outbound (remote ip "localhost:*"))']
ICON = "WooCommerce/Resources/Assets.xcassets/AppIcon-Default.appiconset/Icon-1024.png"
CATALOGS = ["WooCommerce/Resources/Assets.xcassets", "WooCommerce/Resources/Images.xcassets"]

CATALOG = ["--platform", "macosx", "--ui-framework-family", "uikit", "--minimum-deployment-target", "15.0"]


COPIES = {}


def relative(path):
    """The same name in every checkout."""
    path = str(path)
    here = str(Path.cwd()) + "/"
    return path[len(here):] if path.startswith(here) else path


def copy_of(target, path):
    """Where the compiler reads this file, seen from its build folder. A module has no two files with one name, so a moved file stays at its place."""
    copy = Path("source") / target / path.name
    COPIES[str(copy)] = relative(path)
    return copy


def readable(text):
    """Name the repo file instead of the copy that the compiler saw."""
    text = re.sub(r"(?:/[^\n:]*?/builds/\w+/)?(\bsource/\w+/[^\n:/]+\.swift)", lambda m: COPIES.get(m[1], m[0]), text)
    return text.replace(str(Path.cwd()) + "/", "")


def write(path, text):
    """Write only a changed file, so the compiler can trust its date."""
    if not path.exists() or path.read_text() != text:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    return path


def link(source, path):
    if not path.is_symlink() or os.readlink(path) != str(source):
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.is_symlink():
            path.unlink()
        os.symlink(source, path)
    return path


class Unsupported(Exception):
    pass


class CompileError(Unsupported):
    pass


def call(*args, **kw):
    r = execute(args, **kw)
    if r.returncode:
        lines = r.stdout.splitlines()
        errors = [line for line in lines if "error:" in line and "`- error" not in line and "|- error" not in line]
        errors = list(dict.fromkeys(errors)) or lines[-5:]
        if "due to signal" in r.stdout:
            # The compiler crashed. Only its stack names the source that it was at.
            errors += [f"The compiler crashed: {l}" for l in r.stdout.splitlines() if re.match(r"\d+\.\s+While ", l)][-3:]
        failure = CompileError if args[0] == "swiftc" and "error:" in r.stdout else Unsupported
        raise failure("\n".join(readable(e) for e in errors[:10]))
    return r.stdout


def digest(*parts):
    h = hashlib.sha1()
    for p in parts:
        h.update(p if isinstance(p, bytes) else repr(p).encode())
    return h.hexdigest()[:16]


def stamp(paths):
    """Content for repo files. The date is enough for the package copies, because they never change."""
    result = []
    for path in paths:
        name = relative(path)
        if name == str(path):
            stat = path.stat()
            value = (stat.st_size, stat.st_mtime_ns)
        else:
            value = hashlib.sha1(path.read_bytes()).hexdigest()
        result.append((name, value))
    return result


def last_use(path):
    try:
        return path.stat().st_mtime
    except OSError:
        return 0


def hold(folder, mode=fcntl.LOCK_SH):
    """Lock a compiled module. No other checkout can delete it while this run uses it."""
    try:
        file = open(folder / "deps.json")
    except FileNotFoundError:
        return None
    try:
        fcntl.flock(file, mode)
        # The folder can be deleted and built again while this waits.
        if os.fstat(file.fileno()).st_ino == os.stat(folder / "deps.json").st_ino:
            return file
    except (FileNotFoundError, BlockingIOError):
        pass
    file.close()
    return None


def publish(source, destination):
    # Another checkout can finish the same build first. Do not mask other failures.
    try:
        os.rename(source, destination)
    except OSError as error:
        marker = "deps.json" if destination.parent.name == "modules" else "checkouts"
        if error.errno not in (errno.ENOTEMPTY, errno.EEXIST) or not (destination / marker).exists():
            raise


def discard(folder):
    """Delete a compiled module from this cache, unless a run uses it."""
    use = hold(folder, fcntl.LOCK_EX | fcntl.LOCK_NB)
    if use:
        # A stopped delete must not leave half a module under a valid name.
        place = folder.with_name(f"tmp{os.getpid()}_{time.time_ns()}")
        with contextlib.suppress(OSError):
            os.rename(folder, place)
        use.close()
        shutil.rmtree(place, ignore_errors=True)


def forget():
    """Delete what stopped runs left."""
    folder = CACHE / "modules"
    for p in folder.glob("tmp*"):
        if time.time() - last_use(p) > 3600:
            shutil.rmtree(p, ignore_errors=True)


@contextlib.contextmanager
def turn(name):
    """One build of a module at a time. All builds use the same folder, because the compiler stores its path."""
    folder = CACHE / "builds"
    folder.mkdir(parents=True, exist_ok=True)
    with open(folder / f"{name}.lock", "w") as file:
        fcntl.flock(file, fcntl.LOCK_EX)
        yield


def room(*steps):
    """Leave at least 1 GB for the rest of the Mac before each compile or link."""
    free = lambda: shutil.disk_usage(CACHE).free >= 10 ** 9
    for step in steps:
        if not free():
            step()
    if not free():
        raise Unsupported("Less than 1 GB of disk space is free. Report the tests as not run. Do not delete files of others to make room")


def prune(latest):
    """Keep a few versions, such as the old and the edited source."""
    name = latest.name.rpartition("-")[0]
    versions = sorted(((last_use(p), p) for p in latest.parent.glob(f"{name}-*") if len(p.name) == len(latest.name)), reverse=True)
    for _, p in versions[KEEP:]:
        discard(p)


def clone(source, place):
    """Copy without using disk space until one side changes."""
    if ctypes.CDLL(None).clonefile(os.fsencode(source), os.fsencode(place), 0):
        call("cp", "-cRp", source, place)


def unchanged(folder, key, make):
    """Make this folder again only if something that it is made of changed. A build continues with the folders of an earlier version."""
    mark = folder.with_name(folder.name + ".key")
    if not folder.exists() or not mark.exists() or mark.read_text() != key:
        shutil.rmtree(folder, ignore_errors=True)
        make(folder)
        write(mark, key)
    return folder


def nearest(name, content):
    """The compiled version of this module that differs least from this content, with a lock on it."""
    found = []
    for folder in (CACHE / "modules").glob(f"{name}-*"):
        with contextlib.suppress(OSError):
            other = json.loads((folder / "content.json").read_text())
            if other.get("steps") == content["steps"]:
                # Another version of a used module affects many files. Only the name of a file has a slash.
                found.append((sum(1 if "/" in n else 100 for n in content.keys() | other.keys() if content.get(n) != other.get(n)), folder))
    for _, folder in sorted(found):
        use = hold(folder)
        if use:
            return folder, use
    return None, None


def packages_root():
    """A copy of the pinned package sources, taken from any checkout of this repo that has them."""
    pins = {p["identity"]: p["state"]["revision"] for p in json.loads(Path("Modules/Package.resolved").read_text())["pins"]}
    root = CACHE / "packages" / digest(sorted(pins.items()))
    if root.exists():
        return root
    listed = subprocess.run(["git", "worktree", "list", "--porcelain"], stdout=subprocess.PIPE, text=True).stdout
    checkouts = [Path.cwd()] + [Path(l[9:]) for l in listed.splitlines() if l.startswith("worktree ")]
    for checkout in checkouts:
        source = checkout / "DerivedData/SourcePackages"
        state = source / "workspace-state.json"
        if not all(p.exists() for p in (state, source / "checkouts", source / "artifacts")):
            continue
        found = {d["packageRef"]["identity"]: d["state"].get("checkoutState", {}).get("revision") for d in json.loads(state.read_text())["object"]["dependencies"]}
        if any(found.get(n) != r for n, r in pins.items()):
            continue
        root.parent.mkdir(parents=True, exist_ok=True)
        room()
        with TemporaryDirectory(dir=root.parent) as tmp:
            tmp = Path(tmp) / "out"
            tmp.mkdir()
            for part in ("checkouts", "artifacts"):
                clone(source.resolve() / part, tmp / part)
            publish(tmp, root)
        return root
    raise Unsupported("No checkout of this repo has the pinned Swift packages. Run: xcodebuild -resolvePackageDependencies -workspace WooCommerce.xcworkspace -scheme WooCommerce -derivedDataPath \"$PWD/DerivedData\"")


class Target:
    def __init__(self, name, root, manifest, kind):
        self.name, self.root, self.kind, self.shared = name, root, kind, []
        self.deps = [d for e in manifest.get("dependencies", []) for v in e.values() for d in v[:1] if v]
        self.sources, self.exclude = manifest.get("sources"), manifest.get("exclude", [])
        self.headers = manifest.get("publicHeadersPath") or ("." if manifest.get("type") == "system" else "include")
        self.settings = manifest.get("settings", [])
        self.test_inputs = None
        self.resources = [root / r["path"] for r in manifest.get("resources", [])]
        # SwiftPM also takes these without a rule.
        for kind in ("xcassets", "xcdatamodeld", "xcmappingmodel"):
            self.resources += [p for p in sorted(root.rglob("*." + kind)) if not any(r == p or r in p.parents for r in self.resources)]

    def files(self):
        roots = [self.root / s for s in self.sources] if self.sources else [self.root]
        skip = [self.root / e for e in self.exclude]
        found = self.shared + [p for r in roots for p in ([r] if r.is_file() else sorted(r.rglob("*")))]
        if self.name == APP:
            # The committed template has no secrets. The runner supplies its own entry point.
            found = [p for p in found if p.name != "main.swift"] + [Path("WooCommerce/Credentials/Templates/ApiCredentials-Template.swift").resolve()]
        return [p for p in found if p.suffix in (".swift", *C_LIKE) and not any(s == p or s in p.parents for s in skip)]


class Graph:
    """Targets of the Modules package, its checked out dependencies and the app."""
    def __init__(self):
        self.root = packages_root()
        folders = [Path("Modules").resolve(), *sorted(p for p in (self.root / "checkouts").iterdir() if (p / "Package.swift").exists())]
        with ThreadPoolExecutor(8) as pool:
            manifests = list(pool.map(self.manifest, folders))
        self.targets, self.products = {}, {}
        for folder, m in zip(folders, manifests):
            for t in m["targets"]:
                if t["type"] in ("binary", "plugin", "macro") or (t["type"] == "test" and folder != folders[0]):
                    continue
                base = "Tests" if t["type"] == "test" else "Sources"
                root = folder / (t.get("path") or f"{base}/{t['name']}")
                if root.is_dir():
                    self.targets.setdefault(self.module(t["name"]), Target(self.module(t["name"]), root, t, "local" if folder == folders[0] else "package"))
            for p in m["products"]:
                self.products.setdefault(p["name"], [self.module(t) for t in p["targets"]])
        for name, path in ((APP, "WooCommerce/Classes"), ("WordPressAuthenticator", "WooCommerce/WordPressAuthenticator"), (APP_TESTS, "WooCommerce/WooCommerceTests")):
            self.targets[name] = Target(name, Path(path).resolve(), {}, "local")
        # Files of another target's folder that Xcode also compiles into this target.
        project = json.loads(call("plutil", "-convert", "json", "-o", "-", "WooCommerce/WooCommerce.xcodeproj/project.pbxproj"))["objects"]
        for group in project.values():
            if group["isa"] == "PBXFileSystemSynchronizedRootGroup":
                for e in (project[x] for x in group.get("exceptions", [])):
                    target = self.targets.get(project[e["target"]]["name"]) if "target" in e else None
                    folder = Path("WooCommerce", group.get("path", "")).resolve()
                    if target and target.root != folder:
                        target.shared += [folder / m for m in e.get("membershipExceptions", []) if m.endswith(".swift")]
        self.binaries = {}
        for x in sorted(p for d in ("artifacts", "checkouts") for p in (self.root / d).rglob("*.xcframework")):
            for slice in sorted(x.iterdir(), key=lambda s: ("maccatalyst" not in s.name, "simulator" not in s.name)):
                for f in slice.glob("*.framework") if slice.is_dir() else ():
                    self.binaries.setdefault(f.stem, f)
                for f in slice.glob("Headers/module.modulemap") if slice.is_dir() else ():
                    self.binaries.setdefault(re.search(r"module (\w+)", f.read_text())[1], slice)

    def manifest(self, folder):
        key = digest("manifest", (folder / "Package.swift").read_bytes())
        path = CACHE / "manifests" / f"{key}.json"
        if not path.exists():
            path.parent.mkdir(parents=True, exist_ok=True)
            r = subprocess.run(["swift", "package", "dump-package", "--package-path", str(folder)], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            if r.returncode:
                return {"targets": [], "products": []}
            with TemporaryDirectory(dir=path.parent) as tmp:
                write(Path(tmp) / "manifest", r.stdout).replace(path)
        return json.loads(path.read_text())

    def expand(self, names):
        return dict.fromkeys(t for n in names for t in ([self.module(n)] if self.module(n) in self.targets else self.products.get(n, [n])))

    def borrowed(self, name):
        """A vendor framework that ships no Catalyst build and cannot run without one."""
        return name in self.binaries and name not in self.targets and "maccatalyst" not in str(self.binaries[name]) and not self.portable(name)

    @functools.lru_cache(None)
    def portable(self, name):
        """An iOS library that uses only Foundation and Swift also runs here when a copy says that it is for Catalyst."""
        binary = self.binaries[name] / name
        if "maccatalyst" in str(binary) or not binary.is_file():
            return False
        uses = re.findall(r"^\t(\S+)", execute(["otool", "-arch", "arm64", "-L", binary]).stdout, re.M)
        return bool(uses) and all(re.match(rf"@rpath/{name}\.framework/|/usr/lib/|/System/Library/Frameworks/(?:Core)?Foundation\.framework/", u) for u in uses)

    def own(self, symbol):
        """Does this missing symbol belong to our code or its packages? Only a vendor framework may be absent."""
        swift = re.match(r"_\$s(\d+)(.*)", symbol)
        if swift:
            return not self.borrowed(swift[2][:int(swift[1])])
        name = re.match(r"_OBJC_(?:META)?CLASS_\$_(\w+)$", symbol)
        return bool(name) and any(p.suffix in (".m", ".mm") and p.stem == name[1] for t in self.targets.values() if t.kind == "local" for p in t.files())

    def module(self, name):
        return re.sub(r"\W", "_", name)


class Builder:
    def __init__(self, graph, tests, old):
        self.tests = {t.resolve(): text for t, text in tests.items()}
        self.graph, self.overrides = graph, {**old, **self.tests}
        self.uses = contextlib.ExitStack()
        resource.setrlimit(resource.RLIMIT_NOFILE, (4096, resource.getrlimit(resource.RLIMIT_NOFILE)[1]))
        self.built = {}
        developer = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip())
        self.sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
        platform = developer / "Platforms/MacOSX.platform/Developer"
        self.fw, self.lib = platform / "Library/Frameworks", platform / "usr/lib"
        self.triple = os.uname().machine + "-apple-ios18.0-macabi"
        self.flags = ["-target", self.triple, "-sdk", self.sdk, "-F", f"{self.sdk}/System/iOSSupport/System/Library/Frameworks", "-F", self.fw, "-I", self.lib,
                      "-plugin-path", developer / "Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing", "-suppress-warnings", "-Onone", "-D", "DEBUG"]
        self.toolchain = digest(subprocess.check_output(["swiftc", "--version"], stderr=subprocess.DEVNULL), [str(f) for f in self.flags])

    def held(self, name):
        while name not in self.built:
            out = self.build(name)
            use = hold(out)
            if use:
                self.uses.enter_context(use)
                self.built[name] = out
        return self.built[name]

    def closure(self, names):
        """Built folders for the modules and everything they use, dependents first."""
        seen, order = {}, []

        def visit(n):
            if n not in seen:
                seen[n] = self.held(n)
                for d in json.loads((seen[n] / "deps.json").read_text()):
                    visit(d)
                order.append(n)
        for n in names:
            visit(n)
        return [(n, seen[n]) for n in reversed(order)]

    def build(self, name):
        if name not in self.graph.targets:
            return self.framework(name)
        target = self.graph.targets[name]
        files = target.files()
        swift = [p for p in files if p.suffix == ".swift"]
        if target.kind == "local":
            swift = [p for p in swift if self.overrides.get(p, "") is not None]
            swift += [p for p, text in self.overrides.items() if text is not None and not p.exists() and target.root in p.parents]
        if name == APP:
            swift.append(HERE / "CatalystShims.swift")
        # A file can change while we build dependencies or wait for the module lock.
        texts = {p: self.overrides[p] if p in self.overrides else p.read_text() for p in swift}

        def known(n):
            return n in self.graph.targets or n in self.graph.binaries

        wanted = set()
        for text in texts.values():
            wanted.update(IMPORT.findall(text))
        if target.kind == "package" or not swift:
            wanted.update(self.graph.expand(target.deps))
        deps = sorted(n for n in wanted if known(n) and n != name)
        built = self.closure(deps)
        faces = [(n, (f / "face").read_text()) for n, f in built]
        content = [(relative(p), hashlib.sha1(text.encode()).hexdigest()) for p, text in texts.items()]
        content += stamp(p for p in files if p.suffix != ".swift")
        resources_before = resource_versions(target.resources)
        bundle_key = digest("bundle 2", RECIPE, stamp(resources_before)) if resources_before else None
        selected = sorted(relative(t) for t in self.tests) if name.endswith("Tests") else []
        if self.tests and (selected or name == FIXTURES or name in TEST_HELPERS):
            # Generated fakes follow the production models being compared. All other test inputs must stay fixed.
            inputs = [(p, version) for p, version in content if not (p.startswith(TEST_SUPPORT) and p.endswith(".generated.swift"))]
            identity = digest(inputs, bundle_key)
            if target.test_inputs not in (None, identity):
                raise Unsupported(f"{name} changed between runs")
            target.test_inputs = identity
        extra = []
        if name == APP:
            extra = stamp(sorted(q for c in CATALOGS for q in Path(c).resolve().rglob("*.json")))
        key = digest(self.toolchain, STEPS, selected, content, faces, target.settings, bundle_key or [], extra)
        out = CACHE / "modules" / f"{name}-{key}"
        if (out / "deps.json").exists():
            with contextlib.suppress(FileNotFoundError):
                os.utime(out)
            return out
        out.parent.mkdir(parents=True, exist_ok=True)
        with turn(name), TemporaryDirectory(dir=out.parent) as tmp:
            if (out / "deps.json").exists():
                # Another checkout with the same content built it in the meantime.
                return out
            # Check when the build starts, not when it starts to wait. Other builds use the disk in between.
            room(forget, lambda: [discard(p) for p in out.parent.glob("*-*")])
            start, tmp = time.time(), Path(tmp) / "out"
            tmp.mkdir()
            if swift:
                inputs = {"steps": digest(self.toolchain, STEPS), **{n: digest(c) for n, c in content + faces}}
                self.swift(target, tmp, texts, built, bundle_key, out, inputs)
                face = digest((tmp / f"{name}.swiftmodule").read_bytes(), stamp(f for f in files if f.suffix == ".h"))
            else:
                self.clang(target, tmp, files, built, out)
                face = key
            if resource_versions(target.resources) != resources_before:
                raise Unsupported(f"{name} resources changed during the build")
            (tmp / "face").write_text(face)
            (tmp / "deps.json").write_text(json.dumps(deps))
            if time.time() - start > 2:
                print(f"Built {name} in {time.time() - start:.1f} s", file=sys.stderr, flush=True)
            publish(tmp, out)
        prune(out)
        return out

    def search(self, built, links=None):
        flags = []
        for n, f in built:
            place = links / n if links else f
            if (f / f"{n}.swiftmodule").exists():
                flags += ["-I", place]
            if (f / "module.modulemap").exists():
                flags += ["-Xcc", f"-fmodule-map-file={place / 'module.modulemap'}", "-Xcc", "-I" + (f / "include").read_text()]
            if (f / "frameworks").exists():
                flags += ["-F", place / "frameworks"]
        return flags

    def swift(self, target, out, texts, built, bundle_key, final, content):
        """Continue from the nearest compiled version, so an edit or a base run compiles only the files it affects. Other checkouts keep their own versions."""
        work = CACHE / "builds" / target.name
        shutil.rmtree(work, ignore_errors=True)
        version, use = nearest(target.name, content)
        if version:
            with use:
                clone(version / "build", work)
        work.mkdir(parents=True, exist_ok=True)
        try:
            self.incremental(target, out, texts, built, bundle_key, final, work)
            write(out / "content.json", json.dumps(content))
            os.rename(work, out / "build")
        finally:
            shutil.rmtree(work, ignore_errors=True)

    def incremental(self, target, out, texts, built, bundle_key, final, work):
        name, paths = target.name, []
        for p, text in texts.items():
            # Some tests find files of the repo from their own path. The tests start in the root of the repo.
            paths.append(write(work / copy_of(name, p), re.sub(r"\bfileURLWithPath: #file(?:Path)?\b", lambda m: f"fileURLWithPath: {json.dumps(relative(p))}", text)))
        if name == APP:
            catalogs = [Path(c).resolve() for c in CATALOGS]

            def compile_catalogs(folder):
                (folder / "assets").mkdir(parents=True)
                call("xcrun", "actool", *catalogs, "--compile", folder / "assets", *CATALOG, "--bundle-identifier", "test.app", "--generate-swift-asset-symbols", folder / "symbols",
                     "--generate-swift-asset-symbol-extensions", "NO", "--generate-asset-symbol-index", folder / "index.plist")
            made = unchanged(work / "catalogs", digest(CATALOG, stamp(sorted(p for c in catalogs for p in c.rglob("*") if p.is_file()))), compile_catalogs)
            paths.append(write(work / "AssetSymbols.swift", (made / "symbols").read_text()))
        if bundle_key:
            clone(unchanged(work / "bundle", bundle_key, lambda folder: resources(name, target.resources, folder)), out / "bundle")
            paths.append(write(work / "ResourceBundle.swift", "import Foundation\nextension Foundation.Bundle { static let module = Bundle(path: "
                               + json.dumps(str(final / "bundle")) + ")! }\n"))
        modules = {n: f / f"{n}.swiftmodule" for n, f in built if not name.endswith("Tests") and (f / f"{n}.swiftmodule").exists()}
        for n, module in modules.items():
            if (work / "uses" / n).resolve() != module.parent.resolve():
                # The compiler compares dates, and a cached module can be older than the last build of this one.
                os.utime(module)
        for n, f in built:
            link(f, work / "uses" / n)
        # The compiler runs in the build folder and gets only relative paths, so that its state is still valid in a copy of the folder.
        # Without the last option, a module stores the paths in "uses". The tests then see two copies of a module.
        options = ["-swift-version", "5", "-Xfrontend", "-no-serialize-debugging-options"]
        if name not in (APP, APP_TESTS, "WordPressAuthenticator"):
            options += ["-D", "SWIFT_PACKAGE"]
        for setting in target.settings:
            for kind, value in setting["kind"].items():
                value = value.get("_0") if isinstance(value, dict) else value
                if setting["tool"] == "swift" and kind == "define":
                    options += ["-D", value]
                elif target.kind == "local" and kind == "swiftLanguageMode":
                    options[1] = str(value)
                elif target.kind == "local" and kind in ("enableUpcomingFeature", "enableExperimentalFeature"):
                    options += [re.sub("([A-Z])", lambda m: "-" + m[1].lower(), "-" + kind), value]
        bridge = next(target.root.rglob(f"{name}-Bridging-Header.h"), None) if target.kind == "local" else None
        if bridge:
            write(work / bridge.name, bridge.read_text())
            options += ["-import-objc-header", bridge.name]
        objc = [p for p in target.files() if p.suffix == ".m"]
        headers = work / "headers" / name
        if objc:
            for p in [*target.root.rglob("*.h"), *objc]:
                write(headers / p.name, p.read_text())
            objc = [headers / p.name for p in objc]
            for folder, place in ((work, "headers"), (out, final / "headers")):
                write(folder / "module.modulemap", f'module {name} {{ umbrella header "{place}/{name}/{name}.h" export * }}\n')
            write(out / "include", str(final / "headers"))
            options += ["-import-underlying-module", "-Xcc", "-fmodule-map-file=module.modulemap", "-Xcc", "-Iheaders", "-Xcc", f"-Iheaders/{name}"]
        elif not name.endswith("Tests"):
            write(out / "objc.modulemap", f'module {name} {{ header "{final}/headers/{name}/{name}-Swift.h" export * }}\n')
        headers.mkdir(parents=True, exist_ok=True)
        objects, listing = work / "objects", work / "files"
        objects.mkdir(exist_ok=True)
        if not name.endswith("Tests"):
            options += ["-emit-objc-header", "-emit-objc-header-path", f"headers/{name}/{name}-Swift.h"]
        command = ["swiftc", *self.flags, *options, "-module-name", name, "-enable-testing", "-parse-as-library", "-incremental", "-enable-batch-mode", "-j", "8", *self.search(built, Path("uses")),
                   "-output-file-map", "map.json", "-emit-module", "-emit-module-path", f"{name}.swiftmodule", "-emit-object", "@files"]
        # The compiler finds the files that a changed Swift module affects. It does not notice a changed header or vendor framework, so that starts from zero.
        state = digest(self.toolchain, [str(c) for c in command],
                       [(n, stamp(p for p in self.graph.targets[n].files() if p.suffix == ".h") if n in modules else (f / "face").read_text()) for n, f in built])
        if not (work / "state").exists() or (work / "state").read_text() != state:
            for p in [*objects.glob("*.swiftdeps"), *work.glob("*.priors")]:
                p.unlink()
        write(work / "state", state)
        if listing.exists() and not name.endswith("Tests"):
            # When a file of the last build is gone, the compiler starts from zero. Keep it as an empty file.
            now = set(paths)
            paths += [write(p, "") for p in (work / line.strip("'") for line in listing.read_text().splitlines()) if p not in now]
        if name.endswith("Tests"):
            # Swift Testing loads every compiled test at launch. An unavailable SDK can stop even unrelated tests.
            tests = {work / copy_of(name, p) for p in self.tests}
            imports = {p: set(IMPORT.findall(p.read_text(errors="replace"))) for p in paths}
            vendor = {p for p, names in imports.items() if any(self.graph.borrowed(m) for m in names)}
            if vendor & tests:
                raise Unsupported("These tests import an SDK without a Catalyst build. Run them with Xcode.")
            paths = [p for p in paths if p not in vendor]
            # Swift sees imports from other files even when their tests are not selected.
            direct = set().union(*(imports[p] for p in paths)) & {n for n, _ in built}
            paths.append(write(work / "Imports.swift", "".join(f"import {m}\n" for m in sorted(direct) if not self.graph.borrowed(m))))
            spare = set(paths) - shared_by(tests, paths)
        else:
            spare = set()
        while True:
            used = [str(p.relative_to(work)) for p in paths if p not in spare]
            outputs = {p: {"object": f"objects/{digest(p)}.o", "swift-dependencies": f"objects/{digest(p)}.swiftdeps"} for p in used}
            write(work / "map.json", json.dumps({"": {"swift-dependencies": "module.priors"}, **outputs}))
            write(listing, "".join(f"'{p}'\n" for p in used))
            try:
                call(*command, timeout=900, cwd=work)
                break
            except CompileError as error:
                needed = declaring(str(error), spare)
                if not needed:
                    raise
                spare -= needed
        clone(work / "headers", out / "headers")
        for p in work.glob(f"{name}.swift*"):
            shutil.copy(p, out / p.name)
        # A clone takes no space until the next compile replaces the object.
        (out / "objects").mkdir()
        call("cp", "-c", *[work / o["object"] for o in outputs.values()], out / "objects")
        if objc:
            self.objects(target, out, objc, built, [headers, work / "headers"], final)

    def clang(self, target, out, files, built, final):
        root = target.root
        if target.kind == "local":
            # Other modules read these headers later, when this checkout may be gone.
            clone(root, out / "headers")
            files, root = [out / "headers" / p.relative_to(root) for p in files], final / "headers"
        public, shown = (out / "headers" if target.kind == "local" else root) / target.headers, root / target.headers
        own = public / "module.modulemap"
        umbrella = next((h for h in (public / f"{target.name}.h", public / target.name / f"{target.name}.h") if h.exists()), public)
        (out / "include").write_text(str(shown))
        if own.exists():
            (out / "module.modulemap").write_text(re.sub(r'(header|umbrella) "([^"]+)"', lambda m: f'{m[1]} "{shown / m[2]}"', own.read_text()))
        else:
            what = f'umbrella header "{shown / umbrella.relative_to(public)}"' if umbrella != public else f'umbrella "{shown}"'
            (out / "module.modulemap").write_text(f"module {target.name} {{ {what} export * }}\n")
        folders = {p.parent for p in files if p.suffix == ".h"} | {public}
        if any(r.exists() for r in target.resources):
            resources(target.name, target.resources, out / "bundle")
        self.objects(target, out, [p for p in files if p.suffix != ".h"], built, sorted(folders), final)

    def objects(self, target, out, sources, built, folders, final):
        folders = set(folders)
        for n, f in built:
            if n in self.graph.targets:
                folders |= {p.parent for p in (f / "headers" if (f / "headers").exists() else self.graph.targets[n].root).rglob("*.h")}
        flags = ["-target", self.triple, "-isysroot", self.sdk, "-iframework", f"{self.sdk}/System/iOSSupport/System/Library/Frameworks",
                 "-DSWIFT_PACKAGE", "-DDEBUG", f'-DSWIFTPM_MODULE_BUNDLE=[NSBundle bundleWithPath:@"{final / "bundle"}"]', "-w"]
        flags += [f"-I{d}" for d in sorted(folders)]
        flags += [f"-F{f / 'frameworks'}" for _, f in built if (f / "frameworks").exists()]
        flags += [f"-fmodule-map-file={f / m}" for _, f in built for m in ("module.modulemap", "objc.modulemap") if (f / m).exists()]
        (out / "objects").mkdir(exist_ok=True)

        def compile_source(i, p):
            options = [] if p.suffix == ".c" else ["-fobjc-arc", "-fmodules"]
            call("xcrun", "clang", "-c", *options, *flags, p, "-o", out / "objects" / f"c{i}.o")

        with ThreadPoolExecutor(8) as pool:
            list(pool.map(compile_source, range(len(sources)), sources))

    def framework(self, name):
        source = self.graph.binaries[name]
        native = "maccatalyst" in str(source)
        # The package path includes the pinned revisions and the selected slice.
        key = digest(self.toolchain, "framework4", str(source))
        out = CACHE / "modules" / f"{name}-{key}"
        if (out / "deps.json").exists():
            return out
        out.parent.mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(dir=out.parent) as tmp:
            room()
            tmp = Path(tmp) / "out"
            place = tmp / "frameworks" / source.name
            (place.parent if source.suffix else tmp).mkdir(parents=True)
            if not source.suffix:
                public = source / "Headers"
                (tmp / "module.modulemap").write_text(re.sub(r'(header|umbrella) "([^"]+)"', lambda m: f'{m[1]} "{public / m[2]}"', (public / "module.modulemap").read_text()))
                (tmp / "include").write_text(str(public))
                os.symlink(next(source.glob("*.a")), tmp / f"lib{name}.a")
            elif native:
                os.symlink(source, place)
            else:
                # This vendor ships no Catalyst build. Compile against its interface. Calls into it stop the test, unless a copy of the library runs here.
                place.mkdir()
                if self.graph.portable(name):
                    call("lipo", source / name, "-thin", "arm64", "-output", tmp.parent / "thin")
                    call("xcrun", "vtool", "-set-build-version", "maccatalyst", "18.0", "18.0", "-replace", "-output", place / name, tmp.parent / "thin")
                    call("codesign", "-f", "-s", "-", place / name)
                for part in ("Headers", "PrivateHeaders"):
                    if (source / part).exists():
                        os.symlink(source / part, place / part)
                (place / "Modules").mkdir()
                for p in (source / "Modules").glob("*.modulemap"):
                    os.symlink(p, place / "Modules" / p.name)
                for p in (source / "Modules").glob("*.swiftmodule/arm64-apple-ios-simulator.swiftinterface"):
                    folder = place / "Modules" / p.parent.name
                    folder.mkdir(exist_ok=True)
                    (folder / "arm64-apple-ios-macabi.swiftinterface").write_text(re.sub(r"-target \S+", f"-target {self.triple}", p.read_text()))
            (tmp / "face").write_text(key)
            (tmp / "deps.json").write_text("[]")
            publish(tmp, out)
        return out


OPEN = r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:public|open|internal|final|indirect|nonisolated)\s+)*"
SHARED = re.compile(OPEN + r"(?:class|struct|enum|actor|protocol|typealias|func|let|var) (\w+)", re.M)
EXTENSION = re.compile(OPEN + r"extension ([\w.]+)([^{]*)\{(.*?)(?:^|(?<=\{))\}", re.M | re.S)
MEMBER = re.compile(r"^    (?!private|fileprivate)(?:@\w+ )*(?:(?:static|class|convenience|mutating|public|internal|final|override|nonisolated) )*"
                    r"(?:(?:func|var|let|case|struct|enum|class|typealias) (\w+)|(init)\b)", re.M)


def shared_by(tests, paths):
    """The selected test files, all helper files, and other test files that declare something these use."""
    texts = {p: p.read_text(errors="replace") for p in paths}
    words = {p: set(re.findall(r"\w+", t)) for p, t in texts.items()}
    names = {p: set(SHARED.findall(t)) for p, t in texts.items()}
    members = {p: [(n.split(".")[-1], {a or b for a, b in MEMBER.findall(body)} | ({"init"} if ":" in head else set())) for n, head, body in EXTENSION.findall(t)] for p, t in texts.items()}
    used = new = {p for p in paths if p in tests or not re.search(r"Tests?\.swift$", p.name)}
    while new:
        seen = set().union(*(words[p] for p in new))
        new = {p for p in set(paths) - used if names[p] & seen or any(n in seen and any(m == "init" or m in seen for m in ms) for n, ms in members[p])}
        used = used | new
    return used


def declaring(log, files):
    """Files that declare a name from the compiler errors."""
    names = set(re.findall(r"'(\w+)", "\n".join(l.partition(" error: ")[2] for l in log.splitlines())))
    if not names:
        return set()
    declared = re.compile(r"\b(?:class|struct|enum|actor|protocol|typealias|func|var|let|case) `?(?:" + "|".join(names) + r")\b")
    return {p for p in files if declared.search(p.read_text(errors="replace"))}


SCREENS = {".xib": ".nib", ".storyboard": ".storyboardc"}


def resources(name, paths, out):
    out.mkdir()
    catalogs, screens, copies = [], [], {}

    def place(p):
        if p.suffix == ".xcdatamodeld":
            call("xcrun", "momc", "--macosx-deployment-target", "14.0", p, out / (p.stem + ".momd"))
        elif p.suffix == ".xcmappingmodel":
            call("xcrun", "mapc", "--macosx-deployment-target", "14.0", p, out / (p.stem + ".cdm"))
        elif p.suffix == ".xcassets":
            catalogs.append(p)
        elif p.suffix in SCREENS:
            screens.append(p)
        elif p.is_dir() and p.suffix not in (".lproj", ".bundle", ".framework"):
            for q in sorted(p.iterdir()):
                place(q)
        elif p.suffix != ".swift":
            copies.setdefault(p.name, p)
    for r in paths:
        if r.exists():
            place(r)
    if copies:
        call("cp", "-cRp", *copies.values(), out)
    if catalogs:
        call("xcrun", "actool", *catalogs, "--compile", out, *CATALOG)
    # ibtool rejects an iOS file for a Mac. Mac Catalyst loads the iPad version.
    with ThreadPoolExecutor(8) as pool:
        list(pool.map(lambda p: call("xcrun", "ibtool", "--target-device", "ipad", "--minimum-deployment-target", "17.0", "--module", next((m for m in ("WordPressAuthenticator", APP_TESTS) if m in p.parts), name), "--compile",
                                     out / (p.stem + SCREENS[p.suffix]), p), screens))
    # UIKit reads named colors only from a bundle with an identifier.
    if not (out / "Info.plist").exists():
        (out / "Info.plist").write_text(f'<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.{name}</string></dict></plist>')


# Read once, because an edit of this file must not change the keys of a run.
RECIPE = inspect.getsource(resources)


def resource_versions(roots):
    # A file can change for the copy and change back before publication. Keep the change times out of the shared key.
    return {p: p.stat().st_ctime_ns for r in roots for p in ([r] if r.is_file() else sorted(r.rglob("*"))) if p.is_file()}


def app_info():
    """The Info.plist of the app with local values. Without the URL types, macOS cannot open links with it."""
    info = plistlib.loads(re.sub(r"\$\((\w+)\)", lambda m: "Debug" if m[1] == "CONFIGURATION" else "local", Path("WooCommerce/Resources/Info.plist").read_text()).encode())
    for key in ("CFBundleURLTypes", "UIApplicationSceneManifest", "UILaunchStoryboardName", "LSRequiresIPhoneOS", "UIRequiredDeviceCapabilities"):
        info.pop(key, None)
    info.update(CFBundleIdentifier="com.automattic.woocommerce.localtests", CFBundleExecutable=APP, CFBundleShortVersionString="1.0", CFBundleVersion="1.0",
                CFBundleDevelopmentRegion="en", LSBackgroundOnly=True)
    return plistlib.dumps(info)


def app_resources():
    roots = [Path("WooCommerce/Resources").resolve(), Path("WooCommerce/WooCommerceTests").resolve()]
    found = [p for p in sorted(roots[0].iterdir()) if p.suffix not in (".plist", ".entitlements", ".pot", ".txt")]
    screens = [p for d in ("Classes", "WordPressAuthenticator", APP_TESTS) for p in sorted((Path(APP) / d).resolve().rglob("*")) if p.suffix in SCREENS]
    found += screens
    found += [p for p in sorted(roots[1].rglob("*")) if p.suffix in (".json", ".xcassets", ".html", ".txt", ".jpg", ".png") and ".xcassets/" not in str(p)]
    resources_before = resource_versions(found)
    key = digest("app resources 6", stamp(resources_before), RECIPE)
    out = CACHE / "modules" / f"AppResources-{key}"
    while True:
        if not (out / "deps.json").exists():
            room()
            with TemporaryDirectory(dir=out.parent) as tmp:
                resources(APP, found, Path(tmp) / "out")
                # Xcode also adds the icon as a file, and the app loads it by that name.
                call("sips", "-z", "120", "120", ICON, "--out", Path(tmp) / "out/AppIcon-Default60x60@2x.png")
                if resource_versions(found) != resources_before:
                    raise Unsupported("App resources changed during the build")
                (Path(tmp) / "out/deps.json").write_text("[]")
                publish(Path(tmp) / "out", out)
            prune(out)
        use = hold(out)
        if use:
            with contextlib.suppress(FileNotFoundError):
                os.utime(out)
            return out, use


PRODUCTION = ("Modules/Sources/", "WooCommerce/Classes/", "WooCommerce/WordPressAuthenticator/", "WooCommerce/StoreWidgets/", "WooCommerce/NotificationExtension/")
TEST_HELPERS = ("APIMocks", "Fakes", "TestKit", "YosemiteTestHelpers")
TEST_SUPPORT = tuple(f"Modules/Sources/{n}/" for n in TEST_HELPERS)


def changed(base, *patterns):
    """Production files that differ from the base. Tests and their helpers stay at the working version."""
    git = lambda *a: subprocess.check_output(["git", *a], text=True).splitlines()
    paths = {*git("diff", "--name-only", "--no-renames", base, "--", *patterns), *git("ls-files", "--others", "--exclude-standard", "--", *patterns)}
    # Generated fakes must match the models, so they go back together.
    return sorted(p for p in paths if p.startswith(PRODUCTION) and (not p.startswith(TEST_SUPPORT) or p.endswith(".generated.swift")))


def old_sources(base):
    old = {}
    for p in changed(base, "*.swift"):
        r = subprocess.run(["git", "show", f"{base}:{p}"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        old[Path(p).resolve()] = r.stdout.decode() if r.returncode == 0 else None
    return old


SUITE = re.compile(r"^(?:@\w+(?:\([^\n]*\))?\s+)*(?:(?:public|open|internal|final|private|fileprivate)\s+)*(?:struct|class|enum|actor|extension) (\w+)", re.M)
FREE = re.compile(r"^@Test\b[\s\S]*?func (\w+)", re.M)


SWIFT_EVENT = re.compile(r'\b(Suite|Test) (?!run |Case |Suite |case )(".*"|\S.*?) (?:with \d+ test cases? )?'
                         r"(started(?=\.?\s*$)|skipped(?=[:.]|$)|passed(?= after)|failed(?= after))", re.M)


def events(log):
    yield from re.findall(r"Test Case '-\[(.+?)\]' (started|skipped|passed(?= \()|failed(?= \())", log)
    # With --no-parallel, the enclosing suites identify a Swift Testing function.
    suites = []
    for kind, name, event in SWIFT_EVENT.findall(log):
        if kind == "Test":
            yield ".".join([*suites, name]), event
        elif event == "started":
            suites.append(name)
        elif event != "skipped" and suites:
            if suites.pop() != name:
                raise Unsupported(f"Cannot identify the tests in suite {name}")


def results(log, status):
    """Every finished test by name. A test that stopped the process counts as failed."""
    latest = {}
    for name, event in events(log):
        if name in latest and (latest[name] != "started" or event == "started"):
            raise Unsupported(f"Ambiguous test name: {name}")
        latest[name] = event
    tests = {name: event == "passed" for name, event in latest.items() if event in ("passed", "failed")}
    lost = [name for name, event in latest.items() if event == "started"]
    if status < 0:
        tests.update({name: False for name in lost})
    elif lost:
        raise Unsupported(f"The run ended before its tests did (exit {status}). No result: {', '.join(sorted(lost)[:5])}\n" + log[-1500:])
    if not tests and status == 0:
        raise Unsupported("No tests ran. Check the selection and skipped tests.")
    if not tests or (status == 0) != all(tests.values()):
        raise Unsupported(f"The run has no complete result (exit {status})\n" + log[-1500:])
    return tests


def program(builder, module, built, tmp, application):
    """Link the built modules with an entry point. Returns the program and the environment for it."""
    # The code runs as this user. Keep its files and defaults out of the real home folder.
    home = tmp / "home"
    for folder in ("Documents", "Library/Preferences", "Library/Caches", "Library/Application Support"):
        (home / folder).mkdir(parents=True)
    binary = tmp / "tests"
    if application:
        contents = tmp / "WooCommerce.app/Contents"
        binary = contents / "MacOS/WooCommerce"
        binary.parent.mkdir(parents=True)
        folder, use = app_resources()
        builder.uses.enter_context(use)
        os.symlink(folder, contents / "Resources")
        (contents / "Info.plist").write_bytes(app_info())

    libraries, objects = [], []
    for name, folder in built:
        objects += sorted((folder / "objects").glob("*.o")) if (folder / "objects").exists() else []
        if (folder / f"lib{name}.a").exists():
            libraries.append(folder / f"lib{name}.a")
        for x in (folder / "frameworks").glob("*") if (folder / "frameworks").exists() else ():
            if x.is_symlink() or (x / x.stem).is_file():
                libraries += ["-F", folder / "frameworks", "-framework", x.stem, "-Xlinker", "-rpath", "-Xlinker", x.resolve().parent]
    (tmp / "objects").write_text("".join(f"{o}\n" for o in objects))
    clang = ["xcrun", "clang", "-target", builder.triple, "-isysroot", builder.sdk]
    call(*clang, "-fobjc-arc", "-c", HERE / "TestKeychain.m", "-o", tmp / "keychain.o")
    call(*clang, "-fobjc-arc", "-c", HERE / "Exceptions.m", "-o", tmp / "exceptions.o")
    libraries += [tmp / "keychain.o", tmp / "exceptions.o", "-Xlinker", "-filelist", "-Xlinker", tmp / "objects"]
    if module == APP_TESTS:
        libraries += ["-D", "APP_TESTS"]
    command = ["swiftc", *builder.flags, "-swift-version", "5", "-module-name", "Runner", "-parse-as-library", HERE / "Runner.swift", *builder.search(built), "-L", builder.lib, *libraries,
               *[x for f in (builder.fw, builder.lib) for x in ("-Xlinker", "-rpath", "-Xlinker", f)],
               "-Xlinker", "-ObjC", "-Xlinker", "--no-demangle", "-Xlinker", "-S", "-lc++", "-lz", "-lsqlite3", "-o", binary]
    # A failed link takes much longer than a good one, so start with the symbols that were missing last time.
    notes = CACHE / "builds" / f"{module}.missing"
    missing = {x for x in notes.read_text().splitlines() if not builder.graph.own(x)} if notes.exists() else set()
    room()
    while True:
        linked = execute([*command, traps(builder, missing, tmp)] if missing else command)
        more = set(re.findall(r'^  "(_[^"]+)", referenced from', linked.stdout, re.M)) - missing if linked.returncode else set()
        if not more:
            break
        # Without one of our own symbols, a crash would look like a failed test.
        if any(builder.graph.own(x) for x in more):
            raise Unsupported("link: " + linked.stdout[:900])
        missing |= more
        write(notes, "\n".join(sorted(missing)))
    if linked.returncode:
        raise Unsupported("link: " + linked.stdout[:900])
    return binary, {**os.environ, "CFFIXED_USER_HOME": str(home), "HOME": str(home)}


def run(graph, tests, old=None, confirm=False):
    target = next(iter(tests)).parts
    module = APP_TESTS if target[0] == APP else target[2]
    if confirm and any(t.read_text() != source for t, source in tests.items()):
        raise Unsupported("The selected tests changed between runs")
    builder = Builder(graph, tests, old or {})
    text = "\n".join(tests.values())
    names = list(dict.fromkeys(SUITE.findall(text) + FREE.findall(text)))
    if not names:
        raise Unsupported("No test suites or functions found")
    application = module == APP_TESTS or bool(re.search(r"\bUI(?:Window|Application|HostingController|\w*ViewController|\w*NavigationController)\b", text))
    with builder.uses, TemporaryDirectory() as tmp:
        built = builder.closure([module, FIXTURES])
        room()
        binary, env = program(builder, module, built, Path(tmp), application)
        env.update(TEST_CLASSES="\n".join(f"{module}.{name}" for name in names),
                   FIXTURES=str(dict(built)[FIXTURES] / "bundle"), APPLICATION=str(int(application)))
        # Tests expect the simulator locale. Star's printer SDK has no Catalyst build.
        command = [*OFFLINE, binary, "-AppleLocale", "en_US", "-AppleLanguages", "(en-US)"]
        if module == APP_TESTS:
            command += ["-fake-receipt-printer", "no-printers"]
        runs = []
        if re.search(r"\bXCTestCase\b", text):
            runs.append(command)
        if re.search(r"\bimport Testing\b", text):
            # One at a time so a crash identifies the test that stopped.
            runs.append([*command, "--filter", rf"^{module}\.({'|'.join(names)})\b", "--no-parallel"])
        found, log = {}, ""
        for args in runs:
            output, status = finish(args, env)
            ended = results(output, status)
            log += stop(output, status, ended) + output
            if confirm and status and status != -signal.SIGKILL:
                # A failure that cannot be reproduced is no evidence for a fix.
                second, status = finish(args, env)
                again = results(second, status)
                ended = {n: passed or again.get(n, True) for n, passed in ended.items()}
                if status == -signal.SIGKILL:
                    log += second
            found.update(ended)
        if not found:
            raise Unsupported("No tests ran")
        return found, log


def execute(command, **options):
    return subprocess.run([str(c) for c in command], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", **options)


def traps(builder, missing, tmp):
    """Stand-ins for vendor frameworks without a Catalyst build. A call into one stops the test."""
    classes = sorted({m[1] for s in missing for m in [re.match(r"_OBJC_(?:META)?CLASS_\$_(\w+)$", s)] if m})
    (tmp / "traps.m").write_text("#import <Foundation/Foundation.h>\n" + "".join(f"@interface {c} : NSObject\n@end\n@implementation {c}\n@end\n" for c in classes))
    (tmp / "traps.s").write_text(".data\n.p2align 4\n" + "".join(f'.globl "{s}"\n"{s}":\n' for s in sorted(missing) if not s.startswith(("_OBJC_CLASS", "_OBJC_METACLASS"))) + ".space 4096\n")
    call("xcrun", "clang", "-target", builder.triple, "-isysroot", builder.sdk, "-framework", "Foundation", "-dynamiclib", tmp / "traps.m", tmp / "traps.s", "-o", tmp / "traps.dylib")
    return tmp / "traps.dylib"


def stop(output, status, tests):
    """Why a run ended early, and how many tests that hides."""
    if status >= 0:
        return ""
    selected = re.search(r"^Selected (\d+) tests$", output, re.M)
    lost = int(selected[1]) - len(tests) if selected else 0
    # Frames of the app and its tests, nearest first.
    frames = re.findall(r"^\d+ +\S+ +0x\w+ (\$s\S+) \+ \d+$", output, re.M)
    names = execute(["xcrun", "swift-demangle", "-compact", *frames[:40]]).stdout.splitlines() if frames else []
    names = [n for n in dict.fromkeys(names) if not re.search(r"^(?:@objc )?(?:closure #\d+ .*)?(?:static )?Runner\.|^@objc |thunk|partial apply|async continuation|Swift\._assertionFailure|MainActor\.assumeIsolated", n)]
    cause = "The time limit" if re.search("^Fatal error: no result after", output, re.M) else signal.Signals(-status).name
    thrown = re.findall(r"^Thrown: (.*)", output, re.M) if -status in (signal.SIGABRT, signal.SIGTRAP) else []
    return (f"Fatal error: {cause} stopped the run. " + (f"{lost} later tests did not run." if lost > 0 else "") + "\n"
            + "".join(f"Fatal error: The last exception was {t}\n" for t in thrown[-1:])
            + "".join(f"Fatal error: at {n[:300]}\n" for n in names[:8]))


def finish(command, environment, limit=120):
    """Keep the partial log so the report can name the test that timed out."""
    try:
        result = execute(command, env=environment, timeout=limit)
        return result.stdout, result.returncode
    except subprocess.TimeoutExpired as error:
        output = (error.stdout or b"").decode(errors="replace")
        return output + f"\nFatal error: no result after {limit} seconds\n", -signal.SIGKILL


def problems(log):
    """Each failure with its details, such as the compared values and the message of the test."""
    lines, details, quoted = [], 0, False
    for line in log.splitlines():
        if quoted:
            # Nimble quotes the reason over several lines.
            lines.append("  " + line)
            quoted = not line.startswith("It occurred at")
        elif re.search(r"\berror: |recorded an issue|Fatal error", line):
            quoted = line.endswith("while no test case was running. The failure was:")
            lines.append(line.replace("Attempted to report a test failure to XCTest while no test case was running. The failure was:", "failed"))
            details = 25
        elif details and re.match(r"\s+\S|[↳\U00100135]", line):
            lines.append("  " + line)
            details -= 1
        elif line:
            details = 0
    return lines


def report(title, tests, log):
    failed = [n for n, passed in tests.items() if not passed]
    print(f"{title}: {len(tests) - len(failed)} passed, {len(failed)} failed", flush=True)
    for name in failed:
        print("  failed:", name)
    for line in problems(log)[:80]:
        print("   ", readable(line)[:400])
    return failed


# Undo calls, assignments and single-line guards. Skip logging alone.
STATEMENT = re.compile(r"(?!DDLog|print\()(?:guard .+\}|(?:(?:try|await|_ =|self\.|\w+[.?!]*\.)\s*)*[\w.?!\[\]]+(?:\(.*\)| [-+*]?= .+))")


def parts(old):
    """Every changed part of the edit: its place and the working file with only that part undone."""
    found, edits = [], []
    for path, before in old.items():
        if before is not None and path.exists() and not path.name.endswith(".generated.swift"):
            a, b = before.splitlines(True), path.read_text().splitlines(True)
            edits += [(path, a, b, *o) for o in SequenceMatcher(None, a, b, autojunk=False).get_opcodes() if o[0] != "equal"]
    removed = {line.strip() for _, a, _, _, i, j, _, _ in edits for line in a[i:j]}
    for path, a, b, kind, i, j, k, end in edits:
        # Removing just the destination of a moved statement would invent a failure.
        if any(line.strip() in removed for line in b[k:end] if STATEMENT.fullmatch(line.strip())):
            continue
        if any(re.match(r"\s*(?!//|import\b)\S", line) for line in a[i:j] + b[k:end]):
            found.append((f"{relative(path)}:{k + 1}", {path: "".join(b[:k] + a[i:j] + b[end:])}))
        # A test may need a new function to compile, but still detect a missing call inside it.
        if kind == "insert" and end - k > 1:
            for n in range(k, end):
                if STATEMENT.fullmatch(b[n].strip()):
                    found.append((f"{relative(path)}:{n + 1}", {path: "".join(b[:n] + b[n + 1:])}))
    return found


def undo_parts(graph, old, tests, after):
    """If the old API cannot compile the tests, try reverting one change in memory."""
    # Prefer changes to the target under test. Rebuilding its dependencies can use the entire time budget.
    target = next(iter(tests)).parts
    if target[0] == "Modules":
        module = Path("Modules/Sources", target[2][:-len("Tests")]).resolve()
        old = {p: text for p, text in old.items() if module in p.parents} or old
    deadline = time.monotonic() + 90
    for place, text in parts(old):
        if time.monotonic() > deadline:
            break
        try:
            result, log = run(graph, tests, text, confirm=True)
        except CompileError:
            continue
        failed = [n for n, passed in result.items() if not passed and after.get(n)]
        if failed and "Fatal error: no result after" not in log:
            print(f"With only {place} undone, these fail: {', '.join(failed)}")
            return True
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("test", type=Path, nargs="+", help="Test files of one target")
    parser.add_argument("--base", help="Also run the tests on the production code of this revision")
    args = parser.parse_args()
    tests = [t.resolve().relative_to(Path.cwd()) for t in args.test]
    targets = {t.parts[:2] if t.parts[0] == APP else t.parts[:3] for t in tests}
    if len(targets) != 1 or not (tests[0].parts[:2] == ("Modules", "Tests") or tests[0].parts[:2] == (APP, APP_TESTS)):
        parser.error("Pass test files of one target under Modules/Tests or WooCommerce/WooCommerceTests")
    if tests[0].parts[0] == "Modules" and (len(tests[0].parts) < 4 or not tests[0].parts[2].endswith("Tests")):
        parser.error("Choose a test target")
    if any(not t.is_file() or t.suffix != ".swift" for t in tests):
        parser.error("Pass existing Swift test files")
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(2))
    tests = {t: t.read_text() for t in tests}
    graph = Graph()
    after, log = run(graph, tests)
    if report("Working files", after, log):
        return 1
    if not args.base:
        return 0
    base = call("git", "rev-parse", "--verify", "--end-of-options", args.base + "^{commit}").strip()
    fixed = changed(base, "*.xib", "*.storyboard", "*.m", "*.h", "*.xcdatamodeld/*")
    if fixed:
        print("Cannot undo these changes: " + ", ".join(fixed))
        return 1
    old = old_sources(base)
    if not old:
        print("No production Swift changes to compare")
        return 1
    try:
        before, log = run(graph, tests, old, confirm=True)
    except CompileError as error:
        if not undo_parts(graph, old, tests, after):
            raise
        print(f"Old source did not compile: {error}")
        return 0
    failed = report(f"Before ({base[:10]})", before, log)
    if not before.keys() <= after.keys():
        raise Unsupported("The test names changed between runs")
    if not failed or "Fatal error: no result after" in log:
        print("No test shows the fix")
        return 1
    print("Failed before and passed after: " + ", ".join(failed))
    return 0


if __name__ == "__main__":
    try:
        code = main()
    except Exception as error:
        # Exit 1 means that a test failed, so no other problem may use it.
        print(f"Invalid test run: {error if isinstance(error, (Unsupported, OSError, subprocess.SubprocessError)) else repr(error)}", file=sys.stderr)
        code = 2
    sys.exit(code)
