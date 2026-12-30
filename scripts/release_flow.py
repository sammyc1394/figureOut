#!/usr/bin/env python3
"""Local release ledger. Never infer acceptance, trigger retries or store command lines."""
import argparse
import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import struct
import sys
import time
import uuid
import zipfile

ROOT = Path(__file__).resolve().parent.parent


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_hash(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def git(*args):
    return subprocess.run(["git", "--no-optional-locks", *args], cwd=ROOT,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)


def storage():
    if os.environ.get("GITHUB_ACTIONS") == "true" and os.getenv("RUNNER_TEMP"):
        return Path(os.environ["RUNNER_TEMP"]) / "sunny-release"
    if os.getenv("EAS_BUILD_ID"):
        return ROOT / ".expo" / "sunny-release" / digest(os.environ["EAS_BUILD_ID"].encode())
    repo = git("rev-parse", "--git-common-dir", "--show-prefix") if shutil.which("git") else None
    if repo and not repo.returncode:
        common, separator, prefix = repo.stdout.partition(b"\n")
        require(common and separator and prefix.endswith(b"\n") and prefix.count(b"\n") == 1,
                "Ambiguous Git release scope")
        path = (ROOT / os.fsdecode(common.rstrip(b"\r"))).resolve()
        require(path.drive.lower() == ROOT.drive.lower(), "Release state must stay on project drive")
        name = digest(prefix)[:12]  # Keep the original bytes, including the trailing newline.
        return path / "sunny-release" / name
    return ROOT / "android/.gradle/sunny-android/release"


def encode(data):
    return json.dumps(data, sort_keys=True, separators=(",", ":")).encode()


def put(path, data):
    tmp = path.with_name(uuid.uuid4().hex + ".tmp")
    tmp.write_bytes(encode(data))
    tmp.replace(path)


def load(path):
    return json.loads(path.read_bytes())


def inputs(profile):
    # Advisory only. Ignored generated code and provider secrets require independent checks.
    groups = {k: hashlib.sha256() for k in ("dependencies", "native", "assets", "code", "context")}
    listing = git("ls-files", "-z", "--others", "--exclude-standard", "--", ".") if shutil.which("git") else None
    if not listing or listing.returncode:
        return {}
    index = git("ls-files", "-sz", "--", ".")
    dirty = git("diff-files", "--relative", "--name-only", "-z", "--", ".")
    if index.returncode or dirty.returncode:
        return {}
    tracked = {}
    modified = set(dirty.stdout.split(b"\0"))
    for item in index.stdout.split(b"\0"):
        if item:
            meta, name = item.split(b"\t", 1)
            mode, oid, stage = meta.split()
            if stage != b"0" or mode not in (b"100644", b"100755"):
                return {}
            tracked[name] = oid
    for raw in sorted((set(listing.stdout.split(b"\0")) | tracked.keys()) - {b""}):
        name = os.fsdecode(raw)
        if name in ("README.md", "CHANGELOG.md") or name.startswith("docs/") and name.endswith(".md"):
            continue
        # diff-files already inspected tracked files. Avoid three extra filesystem
        # probes per unchanged asset, especially on removable drives.
        oid = tracked.get(raw)
        if not oid or raw in modified:
            path = ROOT / name
            if path.is_symlink():
                return {}
            if raw in modified and not path.exists():
                continue
            if not path.is_file():
                return {}
            oid = file_hash(path).encode()
        if os.path.basename(name) in ("package.json", "pubspec.yaml", "package-lock.json", "Podfile") or name.endswith((".lock", "lock.yaml")):
            group = "dependencies"
        elif name.startswith(("scripts/", "plugins/", "android/", "ios/", "modules/")) or name.startswith(("app.", "eas.")):
            group = "native"
        elif os.path.splitext(name)[1].lower() in (".png", ".webp", ".jpg", ".mp3", ".ttf", ".wav", ".otf"):
            group = "assets"
        else:
            group = "code"
        groups[group].update(raw + b"\0" + oid)
    environment = {k: v for k, v in os.environ.items() if k.startswith(("EXPO_PUBLIC_", "ORG_GRADLE_PROJECT_"))
                   or k in ("NODE_ENV", "JAVA_HOME", "FLUTTER_ROOT", "ANDROID_HOME", "SUNNY_RELEASE_CONTEXT")}
    groups["context"].update(encode([profile, environment]))
    return {k: v.hexdigest() for k, v in groups.items()}


def token(name):
    require(re.fullmatch(r"[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,95}", name), "Invalid release key")
    return name


def history(state, event):
    with (state / "history.jsonl").open("ab") as f:
        f.write(encode(dict(event, at=int(time.time()))) + b"\n")


def ipa_id(path):
    with zipfile.ZipFile(path) as z:
        items = [f for f in z.infolist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", f.filename)]
        require(len(items) == 1 and items[0].file_size <= 8388608, "Missing or ambiguous IPA identity")
        info = plistlib.loads(z.read(items[0]))
    keys = [str(info[k]) for k in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion")]
    require(all(re.fullmatch(r"[\w.-]+", k) for k in keys), "Invalid IPA identity")
    return digest(encode(keys))


def duplicate(record, kind):
    old = load(record)
    raise ValueError("Duplicate or unresolved " + kind + ": " + old["ref"] + " / " +
                     old["status"] + ". Inspect provider and Apple status first.")


def reserve(state, kind, key, details):
    record = state / (kind + "-" + key + ".json")
    ref = uuid.uuid4().hex
    data = dict(details, ref=ref, kind=kind, started=int(time.time()), status="uncertain")
    try:
        with record.open("xb") as f:
            f.write(encode(data))
    except FileExistsError:
        duplicate(record, kind)
    print("[release] reserved", kind, ref, file=sys.stderr)
    history(state, data)


def resolve(state, args):
    require(re.fullmatch("[a-f0-9]{32}", args.ref), "Invalid reservation")
    records = [(p, load(p)) for p in state.glob("*.json") if p.name.startswith(("upload-", "cloud-"))]
    matches = [(p, d) for p, d in records if d["ref"] == args.ref]
    require(len(matches) == 1, "Reservation not found")
    path, data = matches[0]
    require(data["status"] == "uncertain", "Finalized reservation")
    status = args.outcome
    if status == "processing":
        require(data["kind"] == "upload", "Processing applies only to an upload")
        # Reconcile observed Apple state without releasing the duplicate guard.
        data.setdefault("processingAt", int(time.time()))
        data["processingEvidence"] = token(args.evidence)
        put(path, data)
        history(state, data)
        print("[release] Processing observed. Check the same Apple build later; do not resubmit.")
        return
    require(not data.get("processingAt") or status == "registered",
            "Processing already observed; reconcile the existing Apple build")
    require(status in (("registered", "not-received") if data["kind"] == "upload" else ("built", "failed")),
            "Outcome does not match reservation")
    data.update(status=status, evidence=token(args.evidence), elapsed=int(time.time()) - data["started"])
    if data.get("processingAt"):
        data["observedProcessingSeconds"] = int(time.time()) - data["processingAt"]
    print("[release] Reservation to confirmation (s), including manual delays:", data["elapsed"],
          "observed processing interval:", data.get("observedProcessingSeconds", "unknown"))
    history(state, data)
    if status in ("failed", "not-received"):
        put(path, data)
        path.rename(state / ("resolved-" + args.ref + ".json"))
    else:
        put(path, data)


def check_budget(remaining, estimate):
    require(0 < estimate <= remaining < float("inf"), "Missing or insufficient free allowance")


def cloud_precheck(state, profile, early=False):
    check_budget(float(os.getenv("SUNNY_FREE_REMAINING", "0")), float(os.getenv("SUNNY_ESTIMATE", "0")))
    require(os.getenv("SUNNY_ASC_CHECKED") == "1", "Check open Apple version and unused build number first")
    configs = [p for p in (ROOT / "eas.json", ROOT / "scripts/eas-ios/eas.json") if p.is_file()]
    require(len(configs) == 1 and profile in load(configs[0])["build"], "Missing or ambiguous EAS profile")
    # Wrappers may set build identity and other public flags after archive checks.
    # A pending job in this profile must be reconciled even if its inputs changed.
    compare = False
    for record in state.glob("cloud-*.json"):
        old = load(record)
        if old["profile"] != profile:
            continue
        if old["status"] == "uncertain":
            raise ValueError("Inspect pending EAS request " + old["ref"] + " before preparing another archive")
        compare = True
    if early and not compare:
        return
    snapshot = inputs(profile)
    require(snapshot, "Cannot verify source inventory")
    require(not (state / ("cloud-" + digest(encode(snapshot)) + ".json")).exists(),
            "Existing EAS build for these inputs. Inspect status before preparing another archive")
    return snapshot


def workflow_guard():
    # Only called inside an authorized GitHub Actions job, before dependency setup.
    repo = os.environ["GITHUB_REPOSITORY"]
    sha = os.environ["GITHUB_SHA"]
    run = os.environ["GITHUB_RUN_ID"]
    require(re.fullmatch(r"[\w.-]+/[\w.-]+", repo) and re.fullmatch("[0-9a-f]{40}", sha)
            and run.isdecimal(), "Invalid Actions identity")
    def query(route):
        return json.loads(subprocess.check_output(["gh", "api", "repos/" + repo + "/actions/" + route],
                                                 timeout=25))
    current = query("runs/" + run)
    runs = query("workflows/{}/runs?head_sha={}&event=workflow_dispatch&per_page=100".format(
        int(current["workflow_id"]), sha))
    require(runs["total_count"] <= 100, "Review previous workflow runs")
    latest_success = None
    for row in sorted(runs["workflow_runs"], key=lambda r: r["id"], reverse=True):
        if row["id"] >= int(run) or row["display_title"] != current["display_title"]:
            continue
        require(row["status"] == "completed",
                "Inspect active run {} before rebuilding".format(row["id"]))
        if row["conclusion"] == "success" and latest_success is None:
            latest_success = row["id"]
    if latest_success is not None:
        require(os.getenv("SUNNY_REVIEWED_RUN") == str(latest_success),
                "Inspect existing run {} before rebuilding".format(latest_success))


def cloud_stage(stage):
    runner = os.getenv("EAS_BUILD_ID") or os.getenv("GITHUB_RUN_ID")
    if not runner:
        return
    state = storage()
    state.mkdir(parents=True, exist_ok=True)
    key = digest(encode([runner, os.getenv("GITHUB_RUN_ATTEMPT")]))
    start = state / ("runner-" + key + ".json")
    if stage in ("runner", "eas-runner"):
        if not start.exists():
            campaign_check()
            put(start, dict(start=time.time()))
    elif stage in ("artifact", "eas-ipa") and start.exists():
        elapsed = round(time.time() - load(start)["start"], 1)
        print("[release] runner check to artifact inspection (seconds):", elapsed, file=sys.stderr)
        history(state, dict(runner=key, stage=stage, elapsed=elapsed))


# Android warning preflight. Keep only fixed diagnostic labels and counts.
WARNING_RULES = [(label, re.compile(pattern, re.I)) for label, pattern in (
    ("R8: inspect resolved dependencies and stack maps", r"warning:\s*R8\b|^warning:.*\bR8:|R8:\s*warning|invalid stack map|expected stack map"),
    ("Compiler: review deprecated APIs and casts", r"^w: |unchecked cast|deprecated API|warning: \[(?:deprecation|unchecked)\]"),
    ("SDK: check tools and repository metadata", r"SDK XML|unexpected element.*(?:abi|extension-level)"),
    ("JDK: check toolchain resolver", r"toolchain.*(?:missing|deprecated|without|not found)|invalid Java installation"),
    ("Gradle: review deprecated DSL", r"properties should be assigned|^deprecated Gradle features|has been deprecated"),
    ("Manifest: inspect merger report", r"AndroidManifest\.xml.*warning|was tagged .*to replace"),
    ("Metro: check cache and environment", r"bundler cache is empty|NO_COLOR.*FORCE_COLOR"),
    ("Native: inspect 16 KB compatibility", r"not (?:16\s*KB|page) aligned|does not support 16\s*KB|unaligned LOAD"),
    ("Native: check unstripped debug symbols", r"unable to strip the following libraries|failed to strip"),
    ("Other: inspect original diagnostic", r"^\s*warn(?:ing)?[: ]|:\s*warning:"),
)]


def scan_android_log(path):
    counts = {}
    complete = False
    with path.open("rb") as stream:
        prefix = stream.read(4)
        stream.seek(0)
        encoding = "utf-16" if prefix.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig"
        with io.TextIOWrapper(stream, encoding=encoding, errors="replace") as lines:
            for raw in lines:
                line = re.sub(r"\x1b\[[0-9;]*m", "", raw).strip()
                if "[sunny-check]" in line or "[release] WARNING:" in line:
                    continue
                if line.startswith("BUILD SUCCESSFUL"):
                    complete = True
                if line.startswith("BUILD FAILED"):
                    complete = False
                if line.startswith("> Task "):
                    if re.search(r":minify\S*WithR8\s+(?:FROM-CACHE|UP-TO-DATE|SKIPPED|NO-SOURCE)\b", line, re.I):
                        key = "UNVERIFIED: cached or skipped R8 task"
                        counts[key] = counts.get(key, 0) + 1
                    continue
                if not line or line.startswith("Downloading "):
                    continue
                for label, rule in WARNING_RULES:
                    if rule.search(line):
                        normalized = line.replace("\\", "/").lower()
                        owner = ("dependency" if "node_modules/" in normalized or "/.gradle/caches/" in normalized
                                 else "generated" if "/generated/" in normalized
                                 else "app/template" if "/app/src/" in normalized else "review")
                        key = owner + " / " + label
                        counts[key] = counts.get(key, 0) + 1
                        break
    return counts, complete


# The Play checks report references, not reachability or a Play verdict.
WINDOW_METHODS = {"getStatusBarColor", "setStatusBarColor", "setNavigationBarColor"}
EDGE = re.compile(r"\b(?:getStatusBarColor|setStatusBarColor|setNavigationBarColor|"
                  r"statusBarColor|navigationBarColor|LAYOUT_IN_DISPLAY_CUTOUT_MODE_(?:DEFAULT|SHORT_EDGES|NEVER))\b"
                  r"|windowLayoutInDisplayCutoutMode[^<\n]{0,50}(?:shortEdges|default|never)")


def edge_files(folder, roots=None):
    # Avoid opening every project file in Python on removable drives.
    if shutil.which("rg"):
        scan = subprocess.run(["rg", "--no-config", "--no-ignore", "--files-with-matches",
                               "--null", "-g", "*.{java,kt,xml,tsx,ts,dart,js,jsx,css}",
                               "-g", "!**/{build,.gradle,.cxx,node_modules,.git}/**",
                               "StatusBar|statusBar|navigationBarColor|NavigationBarColor|CUTOUT_MODE|DisplayCutoutMode|"
                               "EdgeToEdge|edgeToEdge|DecorFitsSystemWindows|SafeArea|Insets|MediaQuery|safe-area|fitsSystemWindows",
                               *(roots or ["."])], cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        if scan.returncode in (0, 1):
            for name in scan.stdout.split(b"\0"):
                if name:
                    yield folder / os.fsdecode(name)
            return
        print("[sunny-check] rg unavailable for source scan; inspecting files directly.", file=sys.stderr)
    for name in roots or ["."]:
        yield from walk_edge_files(folder / name)


def walk_edge_files(folder):
    for base, dirs, names in os.walk(folder):
        dirs[:] = [d for d in dirs if d not in ("build", ".gradle", ".cxx", "node_modules", ".git")]
        for name in names:
            if name.endswith((".java", ".kt", ".xml", ".tsx", ".ts", ".dart", ".js", ".jsx", ".css")):
                yield Path(base) / name


EDGE_DISABLED = re.compile(
    r"""(?:\b(?:react\.)?edgeToEdgeEnabled["']?\s*[:=]\s*false\b|"""
    r"""windowOptOutEdgeToEdgeEnforcement["']?\s*(?:>|=|:)\s*true\b|"""
    r"""setDecorFitsSystemWindows\s*\([^)]{0,140}\btrue\s*\))""")
EDGE_ENABLED = re.compile(
    r"""(?:enableEdgeToEdge|EdgeToEdge\.enable)\s*\(|edgeToEdgeEnabled["']?\s*[:=]\s*true\b|"""
    r"""SystemUiMode\.edgeToEdge|setDecorFitsSystemWindows\s*\([^)]{0,140}\bfalse\s*\)""")
EDGE_INSETS = re.compile(
    r"\bSafeArea\s*\(|useSafeAreaInsets\s*\(|MediaQuery\.(?:paddingOf|viewPaddingOf|of\([^)]*\)\.(?:viewPadding|padding))"
    r"|WindowInsets(?:Compat)?\.(?:Type|systemBars|safeDrawing)|setOnApplyWindowInsetsListener"
    r"|fitsSystemWindows\s*=\s*['\"]true|safe-area-inset-|(?:systemBars|safeDrawing|windowInsets)Padding\s*\(")


def edge_sources(root):
    enabled = insets = False
    # Check the installed Expo plugin, without executing app.config.js or
    # assuming that a version range or a removed option enables native code.
    plugin = root / "node_modules/@expo/prebuild-config/build/plugins/unversioned/edge-to-edge/withEdgeToEdge.js"
    expo_managed = False
    if plugin.is_file():
        try:
            expo_managed = "edgeToEdgeEnabled" in (content := plugin.read_text(encoding="utf-8", errors="replace")) and (
                "customization is no longer available" in content)
        except OSError:
            yield "UNVERIFIED: Expo edge-to-edge defaults unavailable", 1
    config = [root / name for name in ("android/gradle.properties", "app.json", "app.config.ts",
              "app.config.js", "app.config.cjs", "app.config.mjs", "App.tsx", "App.jsx", "App.js", "index.js", "index.tsx")]
    groups = {"app/generated": [root / "android/app/src", root / "modules"],
              "Flutter/JS": [root / name for name in ("lib", "src", "app", "components", "css")] + config,
              "React Native": [root / "node_modules/react-native/ReactAndroid/src/main/java/com/facebook/react/modules/statusbar",
                               root / "node_modules/react-native/ReactAndroid/src/main/java/com/facebook/react/views/view"]}
    for owner, folders in groups.items():
        hits = 0
        dirs = [folder for folder in folders if folder.is_dir()]
        # Keep RN scans relative to their shared parent, outside the node_modules exclusion.
        scans = [[folder for folder in folders if folder.is_file()]]
        if dirs:
            base = Path(os.path.commonpath(dirs))
            scans.append(edge_files(base, [str(d.relative_to(base)) for d in dirs]))
        for candidates in scans:
            for path in candidates:
                if path.is_symlink():
                    continue
                try:
                    text = path.read_text(encoding="utf-8", errors="replace")
                except OSError:
                    yield "UNVERIFIED: unavailable " + owner + " source", 1
                    continue
                if owner != "React Native":
                    source = re.sub(r"<!--.*?-->|/\*.*?\*/|(?m:^\s*(?://|#)[^\n]*)", "", text, flags=re.S)
                    where = path.relative_to(root).as_posix()
                    if EDGE_DISABLED.search(source):
                        yield "Review edge-to-edge opt-out / decor fitting in " + where, 1
                    if expo_managed and path.parent == root and path.name.startswith("app.") and "edgeToEdgeEnabled" in source:
                        yield "Review obsolete Expo edgeToEdgeEnabled option in " + where, 1
                    enabled |= bool(EDGE_ENABLED.search(source))
                    insets |= bool(EDGE_INSETS.search(source) or
                                   ("react-native-safe-area-context" in source and "<SafeAreaView" in source))
                    if re.search(r"""import\s*\{[^}]*\bSafeAreaView\b[^}]*\}\s*from\s*['"]react-native['"]""", source):
                        yield "Review iOS-only core SafeAreaView in " + where, 1
                hits += sum(1 for line in text.splitlines() if not line.lstrip().startswith(("//", "*", "<!--"))
                            and EDGE.search(line))
                if owner == "Flutter/JS":
                    hits += len(re.findall(r"<StatusBar\b[^>]{0,500}\b(?:backgroundColor|translucent)\s*=|"
                                           r"\bStatusBar\.set(?:BackgroundColor|Translucent)\s*\(|"
                                           r"\bsystemNavigationBarColor\s*:", text))
        if hits:
            yield owner + ": inspect edge-to-edge / cutout references", hits
    if not enabled and expo_managed:
        yield "UNVERIFIED: Expo manages edge-to-edge; inspect generated Android project", 1
    elif not enabled:
        yield "UNVERIFIED: check framework edge-to-edge defaults, target SDK and older Android behavior", 1
    if not insets:
        yield "UNVERIFIED: no app inset handling detected; check controls, dialogs and keyboard", 1


def play_settings(flag, versions):
    agp = versions.split("/")[1] if versions else ""
    if agp and int(agp.split(".")[0]) < 9:
        flag("Play R8: AGP below 9; review compatible upgrade")
    values = os.getenv("SUNNY_ANDROID_R8", "")
    if not values:
        flag("UNVERIFIED: release variant R8 settings unavailable")
        return
    for row in values.split(","):
        if not re.fullmatch(r"[\w-]+:(true|false):(true|false)", row):
            flag("UNVERIFIED: unknown release variant R8 settings")
            continue
        variant, code, resources = row.split(":")
        if code != "true":
            flag(variant + ": release minification disabled")
        if resources != "true":
            flag(variant + ": release resource shrinking disabled")
    if os.getenv("SUNNY_R8_FULL") == "false":
        flag("R8 full mode explicitly disabled")
    if agp.startswith(("8.12.", "8.13.")) and os.getenv("SUNNY_R8_INTEGRATED") != "true":
        flag("AGP 8.12/8.13: optimized resource shrinking not enabled")


INSET_METHODS = {"setDecorFitsSystemWindows", "getRootWindowInsets", "setOnApplyWindowInsetsListener",
                 "getInsets", "getDisplayCutout"}


def dex_window_refs(data):
    # Read DEX method/field identifiers and their declaring types, not arbitrary strings.
    require(len(data) >= 112 and data[:4] == b"dex\n" and data[4:7] in
            (b"035", b"037", b"038", b"039", b"040"), "Unsupported DEX header")
    def table(offset, width):
        size, start = struct.unpack_from("<II", data, offset)
        require(start + size * width <= len(data), "Invalid DEX table")
        return size, start
    strings, s = table(56, 4)
    types, t = table(64, 4)
    def string(idx):
        require(idx < strings, "Invalid string index")
        pos = struct.unpack_from("<I", data, s + idx * 4)[0]
        for _ in range(5):
            pos += 1
            if data[pos-1] < 128:
                break
        end = data.find(b"\0", pos, pos+128)
        return data[pos:end].decode("ascii", "ignore") if end >= pos else ""
    hits = set()
    targets = {
        "Landroid/view/Window;": (88, WINDOW_METHODS | {"setDecorFitsSystemWindows"}),
        "Landroid/view/View;": (88, {"getRootWindowInsets", "setOnApplyWindowInsetsListener"}),
        "Landroid/view/WindowInsets;": (88, {"getInsets", "getDisplayCutout"}),
        "Landroid/view/WindowManager$LayoutParams;": (80, {
            "layoutInDisplayCutoutMode", "LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT",
            "LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES", "LAYOUT_IN_DISPLAY_CUTOUT_MODE_NEVER"}),
    }
    if b"Landroid/view/" not in data:
        return hits
    owners = {80: {}, 88: {}}
    view = memoryview(data)
    for i, (idx,) in enumerate(struct.iter_unpack("<I", view[t:t+4*types])):
        target = targets.get(string(idx))
        if target:
            offset, names = target
            owners[offset][i] = names
    for offset, classes in owners.items():
        if not classes:
            continue
        count, start = table(offset, 8)
        for cls, _, name in struct.iter_unpack("<HHI", view[start:start+count*8]):
            if cls in classes:
                symbol = string(name)
                if symbol in classes[cls]:
                    hits.add(symbol)
    return hits


def elf_alignment(stream, machine):
    # Read just the ELF64 header and program table, including compressed entries.
    header = stream.read(64)
    if (len(header) != 64 or header[:6] != b"\x7fELF\x02\x01" or
            struct.unpack_from("<H", header, 18)[0] != machine):
        return "UNVERIFIED ELF64 header or ABI"
    offset = struct.unpack_from("<Q", header, 32)[0]
    size, count = struct.unpack_from("<HH", header, 54)
    if size != 56 or not count or offset < 64 or offset + count * size > 1024 * 1024:
        return "UNVERIFIED ELF program table"
    stream.read(offset - 64)
    table = stream.read(size * count)
    if len(table) != size * count:
        return "UNVERIFIED truncated ELF"
    loads = [row for row in struct.iter_unpack("<IIQQQQQQ", table) if row[0] == 1]
    if not loads:
        return "UNVERIFIED missing ELF LOAD"
    if any(r[7] < 16384 or r[7] & (r[7] - 1) or (r[2] - r[3]) % 16384 for r in loads):
        return "ELF LOAD not aligned for 16 KB"


def native_review(archive, apk):
    issues, total = [], 0
    for item in archive.infolist():
        match = re.fullmatch(r"(?:[^/]+/)?lib/(arm64-v8a|x86_64)/[^/]+\.so", item.filename)
        if not match:
            continue
        total += 1
        name = re.sub(r"[^\w./+-]", "_", item.filename)[:180]
        with archive.open(item) as stream:
            problem = elf_alignment(stream, 183 if match[1] == "arm64-v8a" else 62)
        if problem:
            issues.append(problem + ": " + name)
        if apk and item.compress_type == zipfile.ZIP_STORED:
            archive.fp.seek(item.header_offset)
            header = archive.fp.read(30)
            if len(header) != 30 or header[:4] != b"PK\x03\x04":
                issues.append("UNVERIFIED ZIP header: " + name)
            elif (item.header_offset + 30 + sum(struct.unpack_from("<HH", header, 26))) % 16384:
                issues.append("APK ZIP not aligned for 16 KB: " + name)
    return total, issues


def manifest_review(android, flag):
    import xml.etree.ElementTree as ET
    ns = "{http://schemas.android.com/apk/res/android}"
    for source in ("main", "release"):
        path = android / "app/src" / source / "AndroidManifest.xml"
        if not path.is_file():
            if source == "main":
                flag("UNVERIFIED: missing source manifest")
            continue
        try:
            root = ET.parse(path).getroot()
        except (OSError, ET.ParseError):
            flag("UNVERIFIED: cannot inspect " + source + " manifest")
            continue
        prefix = source + " manifest: "
        features = {n.get(ns+"name"): n.get(ns+"required") for n in root.findall("uses-feature")}
        for name in ("wifi", "screen.portrait", "screen.landscape", "camera", "camera.autofocus", "microphone"):
            key = "android.hardware." + name
            if key in features and features[key] != "false":
                flag(prefix + "review hardware restriction " + key)
        perms = {n.get(ns+"name") for n in root.findall("uses-permission")}
        if "android.hardware.wifi" not in features and perms & {
                "android.permission.ACCESS_WIFI_STATE", "android.permission.CHANGE_WIFI_STATE"}:
            flag(prefix + "check implied Wi-Fi requirement in merged manifest")
        app = root.find("application")
        if app is not None:
            for attr in ("debuggable", "testOnly", "usesCleartextTraffic"):
                if app.get(ns+attr) == "true":
                    flag(prefix + "review " + attr + " enabled for release")
            for node in app:
                if node.tag in ("activity", "activity-alias", "service", "receiver") and (
                        node.find("intent-filter") is not None and ns+"exported" not in node.attrib):
                    flag(prefix + "verify exported attribute for intent filters after merge")
    for folder in ("main", "release"):
        for abi, machine in (("arm64-v8a", 183), ("x86_64", 62)):
            for path in (android / "app/src" / folder / "jniLibs" / abi).glob("*.so"):
                try:
                    with path.open("rb") as stream:
                        problem = elf_alignment(stream, machine)
                except OSError:
                    problem = "UNVERIFIED native library"
                if problem:
                    flag(problem + ": " + path.relative_to(android).as_posix())


def inspect_android_artifact(path):
    require(path.is_file() and path.suffix.lower() in (".apk", ".aab"), "Expected APK or AAB")
    versions, refs = set(), set()
    count = 0
    with zipfile.ZipFile(path) as archive:
        native_count, issues = native_review(archive, path.suffix.lower() == ".apk")
        for info in archive.infolist():
            name = info.filename
            if (name.endswith("/com/android/build/gradle/app-metadata.properties") or name == "BUNDLE-METADATA/com.android.tools.build.gradle/app-metadata.properties") and info.file_size < 65536:
                versions.update(re.findall(r"(?m)^androidGradlePluginVersion=([\w.+-]+)",
                                           archive.read(info).decode(errors="replace")))
            if re.fullmatch(r"(?:[^/]+/dex/)?classes\d*\.dex", name):
                require(info.file_size <= 256 * 1024**2, "DEX too large for local check")
                refs.update(dex_window_refs(archive.read(info)))
                count += 1
        mapping = "BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map"
        mapped = mapping in archive.namelist() and archive.getinfo(mapping).file_size > 0
    require(count, "No DEX inspected")
    agp = next(iter(versions)) if len(versions) == 1 else "unknown"
    if not re.match(r"^\d+\.", agp):
        issues.append("UNVERIFIED AGP")
    elif int(agp.split(".")[0]) < 9:
        issues.append("AGP below 9")
    if path.suffix.lower() == ".aab" and not mapped:
        issues.append("UNVERIFIED embedded mapping")
    if "layoutInDisplayCutoutMode" in refs:
        issues.append("cutout field present; actual mode unverified")
    inset_refs = refs & INSET_METHODS
    symbols = refs - {"layoutInDisplayCutoutMode"} - inset_refs
    if symbols:
        issues.append("review Window/cutout references: " + ", ".join(sorted(symbols)))
    print("[sunny-check]", path.suffix, "AGP", agp, "DEX", count, "64-bit libraries", native_count,
          "WARNING: " + "; ".join(issues) if issues else "no targeted references found", file=sys.stderr)
    print("[sunny-check] Edge-to-edge DEX signals:", ", ".join(sorted(inset_refs)) or "none detected",
          "- UNVERIFIED layout: check Android 14/15/16+, gesture and 3-button navigation, cutout, IME and dialogs.",
          file=sys.stderr)
    return dict(agp=agp, dex=count, references=sorted(refs - inset_refs), embeddedMapping=mapped, issues=issues,
                native64Count=native_count,
                edgeToEdge=dict(platformMethods=sorted(inset_refs), layout="unverified"))


def inspect_outputs(metrics, prior=None):
    checks = []
    root = os.getenv("SUNNY_ANDROID_OUTPUT")
    if not root or metrics.get("failedTasks"):
        print("[sunny-check] UNVERIFIED: missing output root or failed tasks", file=sys.stderr)
        return checks
    for kind, variant in sorted(set(tuple(x.split(":")) for x in metrics.get("outputs", [])
                                    if re.fullmatch(r"(?:apk|bundle):[a-zA-Z0-9_-]+", x))):
        folder = Path(root) / "outputs" / kind
        path = folder / variant
        if kind == "apk" and not path.is_dir():
            match = re.fullmatch(r"(.+)(Release|Debug)", variant)
            if match:
                path = folder / match[1] / match[2].lower()
        try:
            if kind == "apk":
                meta = load(path / "output-metadata.json")
                targets = [path / e["outputFile"] for e in meta["elements"]]
                require(targets and all(p.resolve().parent == path.resolve() for p in targets), "Invalid APK paths")
            else:
                targets = list(path.glob("*.aab"))
                require(len(targets) == 1, "Ambiguous bundle output")
            for target in targets:
                # Reuse only diagnostic findings, never signing or release approval.
                kind_key = target.suffix.lower()
                key = digest(encode([kind_key, file_hash(target), file_hash(Path(__file__)),
                                     list(sys.version_info[:3])]))
                previous = next((r for r in prior or [] if r.get("scanKey") == key
                                 and not r.get("unverified") and "issues" in r), None)
                if previous is not None:
                    print("[sunny-check] Identical diagnostic scan; layout still unverified.",
                          previous["issues"], previous["edgeToEdge"], file=sys.stderr)
                    checks.append(dict(previous, reused=True))
                else:
                    checks.append(dict(inspect_android_artifact(target), scanKey=key, reused=False))
        except (OSError, ValueError, IndexError, KeyError, TypeError, zipfile.BadZipFile, RuntimeError) as exc:
            print("[sunny-check] WARNING: UNVERIFIED output", type(exc).__name__, file=sys.stderr)
            checks.append(dict(unverified=True))
    if not checks:
        print("[sunny-check] UNVERIFIED: no completed APK/AAB output reported", file=sys.stderr)
    return checks


def previous_log(path):
    # Wrappers and Gradle can review the same large log. Retain only counts.
    cache = ROOT / "android/.gradle/sunny-android/last-complete-log.json"
    log_hash = file_hash(path)
    key = digest(encode([log_hash, file_hash(Path(__file__))]))
    try:
        row = load(cache)
        if row["key"] == key and isinstance(row["counts"], dict) and all(
                isinstance(n, int) and n > 0 for n in row["counts"].values()):
            return row["counts"], True
    except (OSError, KeyError, TypeError, ValueError):
        pass
    counts, complete = scan_android_log(path)
    if complete and file_hash(path) == log_hash:
        try:
            cache.parent.mkdir(parents=True, exist_ok=True)
            put(cache, dict(key=key, counts=counts))
        except OSError:
            print("[sunny-check] Log memo unavailable; next review will rescan.", file=sys.stderr)
    return counts, complete


def android_resource_layers(src, profile):
    # Explicit Gradle targets select the usual build type and flavor overlays.
    variants = re.findall(r"(?:assemble|bundle|package|install)([A-Z]\w*?)(?=-|$)", profile)
    layers = [src / "main"]
    for suffix in ("Debug", "Profile", "Release"):
        if not variants and suffix != "Release":
            continue
        if variants and not any(v.endswith(suffix) for v in variants):
            continue
        for v in variants:
            if v.endswith(suffix) and v != suffix:
                flavor = v[:-len(suffix)]
                layers.append(src / (flavor[:1].lower() + flavor[1:]))
        layers.append(src / suffix.lower())
    layers.extend(src / (v[:1].lower() + v[1:]) for v in variants)
    layers = list(dict.fromkeys(p for p in layers if p.is_dir()))
    return layers


def splash_dimensions(path):
    """Read encoded dimensions without loading pixels or running project code."""
    with path.open("rb") as f:
        b = f.read(32)
    if b.startswith(b"\x89PNG\r\n\x1a\n") and b[12:16] == b"IHDR" and len(b) >= 24:
        return struct.unpack(">II", b[16:24])
    if len(b) >= 30 and b[:4] == b"RIFF" and b[8:12] == b"WEBP":
        if b[12:16] == b"VP8X":
            return tuple(1 + int.from_bytes(b[n:n+3], "little") for n in (24, 27))
        if b[12:16] == b"VP8L" and b[20] == 47:
            bits = int.from_bytes(b[21:25], "little")
            return (bits & 16383) + 1, ((bits >> 14) & 16383) + 1
        if b[12:16] == b"VP8 " and b[23:26] == b"\x9d\x01\x2a":
            return tuple(v & 16383 for v in struct.unpack("<HH", b[26:30]))
    return None


def splash_review(android, profile=""):
    import xml.etree.ElementTree as ET
    root = android.parent
    ns = "{http://schemas.android.com/apk/res/android}"
    errors, notes = set(), set()
    ratios = {"ldpi": .75, "mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
    expected_vectors = set()

    def local(value):
        return (isinstance(value, str) and not value.startswith(("https:", "http:", "$"))
                and not Path(value).anchor and ".." not in Path(value).parts)

    def parse(path):
        try:
            return ET.parse(path).getroot()
        except ET.ParseError:
            errors.add("invalid splash XML: " + path.relative_to(root).as_posix())
            return None

    def size(path):
        label = path.relative_to(root).as_posix()
        if not path.is_file() or not path.stat().st_size:
            errors.add("missing or empty " + label)
            return
        dims = splash_dimensions(path)
        if not dims or not min(dims):
            target = errors if path.suffix.lower() in (".png", ".webp") else notes
            target.add("unreadable or unsupported dimensions: " + label)
            return
        return dims

    def expo_source(options):
        android_options = {**options, **(options.get("android") or {})}
        drawable = android_options.get("drawable") or {}
        if drawable.get("icon"):
            for key in ("icon", "darkIcon"):
                if drawable.get(key):
                    if not local(drawable[key]):
                        notes.add("verify resolved Expo drawable")
                        continue
                    path = root / drawable[key]
                    if not path.is_file():
                        errors.add("missing Expo drawable " + drawable[key])
                    else:
                        xml = parse(path)
                        if xml is not None and xml.tag in ("vector", "animated-vector"):
                            expected_vectors.add(path.read_bytes().replace(b"\r\n", b"\n"))
            return
        for layer in (android_options, android_options.get("dark") or {}):
            width = layer.get("imageWidth", android_options.get("imageWidth"))
            for key in ("image", *ratios):
                value = layer.get(key)
                if not value or not isinstance(value, str):
                    continue
                if not local(value):
                    notes.add("verify resolved splash input")
                    continue
                dims = size(root / value)
                if dims and width and width > 1:
                    # Contain fits the longest edge in a square. Do not count canvas padding as detail.
                    target = round(width * ratios.get(key, max(
                        (ratio for density, ratio in ratios.items() if not layer.get(density)), default=0)))
                    if max(dims) < target:
                        notes.add(f"{value} {dims[0]}x{dims[1]}px may upscale at {width}dp ({target}px); use matching master")
                if layer.get("resizeMode", android_options.get("resizeMode")) == "cover":
                    notes.add("verify tablet crop for " + value)

    config = root / "app.json"
    if config.exists():
        expo = json.loads(config.read_text("utf-8-sig")).get("expo") or {}
        for plugin in expo.get("plugins", []):
            if isinstance(plugin, list) and len(plugin) > 1 and plugin[0] in (
                    "expo-splash-screen", "./plugins/withAndroidSplashRetention"):
                expo_source(plugin[1])
    # Inspect simple literals in dynamic Expo projects without evaluating JS or loading secrets.
    for cfg in root.glob("app.config.*"):
        if cfg.suffix not in (".js", ".ts", ".cjs", ".mjs"):
            continue
        source = cfg.read_text("utf-8-sig")
        for block in re.findall(r"""\[\s*['"]expo-splash-screen['"]\s*,\s*(\{[^\]]+\})\s*\]""", source):
            section = re.search(r"\bandroid\s*:\s*\{([^{}]*)\}", block)
            image = re.search(r"""\bimage\s*:\s*['"](\./[^'"]+)['"]""", section[1] if section else block)
            width = re.search(r"\bimageWidth\s*:\s*(\d+)", block)
            if image and width:
                expo_source(dict(image=image[1], imageWidth=int(width[1])))
    src = android / "app/src"
    if not (src / "main/AndroidManifest.xml").exists():
        notes.add("native resources not generated; repeat after generation")
        return sorted(errors), sorted(notes)
    if not any((android / "app" / name).is_file() for name in ("build.gradle", "build.gradle.kts")):
        notes.add("Android app module missing; recheck after native setup")
    layers = android_resource_layers(src, profile)
    resources, starts = {}, set()
    for layer in layers:
        for folder in (layer / "res").glob("*"):
            kind = folder.name.split("-")[0]
            if kind in ("drawable", "mipmap"):
                for p in folder.glob("*.*"):
                    resources.setdefault("@" + kind + "/" + p.name.split(".")[0], {})[folder.name] = p
            elif kind == "values":
                for p in folder.glob("*.xml"):
                    content = p.read_bytes()
                    if b"plash" not in content and b"windowBackground" not in content:
                        continue
                    for style in ET.fromstring(content).iter("style"):
                        for item in style.findall("item"):
                            key = item.get("name", "").split(":")[-1]
                            value = (item.text or "").strip()
                            if key == "windowSplashScreenAnimatedIcon":
                                starts.add((value, "icon"))
                            elif key in ("windowBackground", "background") and (
                                    re.search("splash|launch|startup", style.get("name", ""), re.I)
                                    or re.search("splash|launch|startup", value, re.I)):
                                starts.add((value, "background"))

    visited = set()

    def visit(ref, role):
        if not ref.startswith(("@drawable/", "@mipmap/")) or (ref, role) in visited:
            return
        visited.add((ref, role))
        files = resources.get(ref, {})
        if not files:
            notes.add("unresolved " + ref + "; check merged resources and aliases")
            return
        densities = set()
        for folder, p in files.items():
            if p.suffix == ".xml":
                tree = parse(p)
                if tree is None:
                    continue
                for elem in tree.iter():
                    for attr in ("src", "drawable"):
                        child = elem.get(ns + attr, "")
                        if elem.get(ns + "gravity") == "fill" and child:
                            parents = [node for node in tree.iter() if elem in node.iter()]
                            box = next((node for node in reversed(parents)
                                        if node.get(ns + "width") and node.get(ns + "height")), None)
                            if box is None:
                                notes.add("verify aspect ratio of fill layer " + child)
                            elif all(re.fullmatch(r"[0-9]+(?:\.[0-9]+)?dp", box.get(ns + k)) for k in ("width","height")):
                                w, h = (float(box.get(ns + k)[:-2]) for k in ("width","height"))
                                for asset in resources.get(child, {}).values():
                                    if asset.suffix != ".xml":
                                        dims = size(asset)
                                        if dims and abs(dims[0]*h - dims[1]*w) > max(w,h):
                                            notes.add("non-proportional fill: " + child)
                        visit(child, "layer")
                continue
            if folder == "drawable-mdpi" and p.name == "splashscreen_logo.png" and file_hash(p) == "f84b9b17a4a1c7d7dd840cd272c07a6c3fd66d5a9826b64bb53facb6f176bc24":
                errors.add("Expo template grid still active; regenerate native splash resources")
            dims = size(p)
            if not dims:
                continue
            dpi = next((d for d in folder.split("-") if d in ratios), None)
            if dpi:
                densities.add(dpi)
            if role == "background" and not p.name.endswith(".9.png"):
                if not any(re.search(r"-sw\d+dp\b", name) for name in files):
                    notes.add("check full-window scaling of " + ref + " on phone and tablet")
            if role == "icon" and ref.startswith("@drawable/") and dpi:
                if min(dims) < 240 * ratios[dpi]:
                    notes.add("check density and transparent padding of " + ref)
                if dims[0] != dims[1]:
                    notes.add("check non-square system icon " + ref)
        if densities and max(ratios[d] for d in densities) < 4:
            notes.add("check high-density coverage of " + ref)
    for ref, role in starts:
        visit(ref, role)
    if expected_vectors:
        actual = resources.get("@drawable/splashscreen_logo", {})
        if any(p.suffix != ".xml" for p in actual.values()) or not expected_vectors.issubset(
                {p.read_bytes().replace(b"\r\n", b"\n") for p in actual.values() if p.suffix == ".xml"}):
            notes.add("verify regenerated Expo vector and obsolete density overrides")
    if not starts:
        notes.add("no explicit splash artwork found; verify platform default or app-owned screen")
    return sorted(errors), sorted(notes)


def splash_findings(android, profile=""):
    try:
        return splash_review(android, profile)
    except (OSError, ValueError, TypeError, AttributeError, SyntaxError) as exc:
        return [], ["UNVERIFIED splash inspection: " + type(exc).__name__]


# Android launcher source checks. No SDK, network or image library required.
def blank_launcher_png(path):
    """Fully transparent 8-bit GA/RGBA has zero alpha residuals under every PNG row filter."""
    import zlib
    with path.open("rb") as stream:
        header = stream.read(33)
        if header[:8] != b"\x89PNG\r\n\x1a\n" or len(header) != 33:
            raise ValueError("invalid icon PNG")
        width, height, depth, color, _, _, interlaced = struct.unpack(">IIBBBBB", header[16:29])
        channels = {4: 2, 6: 4}.get(color)
        if not channels or depth != 8 or interlaced or width * height > 2048**2:
            return False
        stride = 1 + channels * width
        decoder = zlib.decompressobj()
        data = bytearray()
        while not decoder.eof:
            chunk = stream.read(8)
            if len(chunk) != 8 or chunk[4:] == b"IEND":
                raise ValueError("incomplete icon PNG")
            size = int.from_bytes(chunk[:4], "big")
            if chunk[4:] == b"IDAT":
                if size > 20 * 1024**2:
                    raise ValueError("invalid icon chunk")
                data.extend(decoder.decompress(stream.read(size), stride * height + 1 - len(data)))
                if len(data) > stride * height:
                    raise ValueError("invalid icon dimensions")
            else:
                stream.seek(size, 1)
            stream.seek(4, 1)
    if len(data) != stride * height:
        raise ValueError("incomplete icon rows")
    return not any(any(data[y+channels:y+stride:channels]) for y in range(0, len(data), stride))


def launcher_review(android, profile=""):
    import xml.etree.ElementTree as ET
    ns = "{http://schemas.android.com/apk/res/android}"
    src = android / "app/src"
    errors, notes = set(), set()
    config = android.parent / "app.json"
    if config.is_file() and not any(android.parent.glob("app.config.*")):
        expo = json.loads(config.read_text(encoding="utf-8-sig")).get("expo")
        if isinstance(expo, dict) and (android.parent / "plugins/withSunnyAndroidOptimizer.cjs").is_file():
            settings = expo.get("android") or {}
            adaptive = settings.get("adaptiveIcon") or {}
            if not adaptive.get("foregroundImage"):
                errors.add("missing Expo Android adaptive foreground")
            for path in (settings.get("icon") or expo.get("icon"), adaptive.get("foregroundImage"),
                         adaptive.get("backgroundImage"), adaptive.get("monochromeImage")):
                if path and not path.startswith(("https:", "http:", "$")) and not (android.parent / path).is_file():
                    errors.add("missing Expo launcher image")
    layers = android_resource_layers(src, profile)
    if not (src / "main/AndroidManifest.xml").is_file():
        errors.add("missing Android app manifest (generate native project first)")
        return sorted(errors), []
    refs, colors, resources, aliases = {}, {}, {}, {}
    for layer in layers:
        mf = layer / "AndroidManifest.xml"
        if mf.is_file():
            app = ET.parse(mf).find("application")
            if app is not None:
                for node in [app, *app.findall("activity"), *app.findall("activity-alias")]:
                    if node is not app and not any(
                            c.get(ns + "name") == "android.intent.category.LAUNCHER"
                            for c in node.findall("intent-filter/category")):
                        continue
                    for attr in ("icon", "roundIcon"):
                        if node.get(ns + attr):
                            refs[node.get(ns + "name", "") if node is not app else "", attr] = node.get(ns + attr)
        for folder in (layer / "res").glob("*"):
            if not folder.is_dir():
                continue
            kind = folder.name.split("-")[0]
            if folder.name == "values":
                for f in folder.glob("*.xml"):
                    data = f.read_bytes()
                    if b"<color" not in data and b"<item" not in data:
                        continue
                    for item in ET.fromstring(data):
                        if item.tag == "color" and item.text:
                            colors["@color/" + item.get("name", "")] = item.text.strip()
                        if item.tag == "item" and item.get("type") in ("mipmap", "drawable") and item.text:
                            aliases["@" + item.get("type") + "/" + item.get("name", "")] = item.text.strip()
            if kind in ("drawable", "mipmap"):
                for f in folder.glob("*.*"):
                    if f.suffix.lower() in (".xml", ".png", ".webp", ".jpg", ".jpeg"):
                        resources.setdefault("@" + kind + "/" + f.stem, {})[folder.name] = f
    if ("", "icon") not in refs:
        errors.add("missing application icon")

    def api(f):
        match = re.search(r"-v(\d+)(?:-|$)", f.parent.name)
        return int(match[1]) if match else 0

    def check(ref, role, seen=(), inset=False):
        if ref in seen or len(seen) >= 16:
            errors.add("cyclic launcher layer reference")
            return
        if ref in colors:
            return check(colors[ref], role, seen + (ref,), inset)
        if ref in aliases:
            return check(aliases[ref], role, seen + (ref,), inset)
        if ref.startswith("#") or ref.startswith("@android:color/"):
            if ref.endswith("/transparent") or re.match(r"^#(?:0...|00......)$", ref):
                errors.add("transparent " + role)
            elif role == "background" and re.match(r"^#(?:[^fF]...|(?![fF]{2})........)$", ref):
                errors.add("translucent background")
            elif role == "foreground":
                errors.add("solid color used as foreground")
            return
        paths = resources.get(ref, {})
        if not paths:
            errors.add("unresolved " + role + " " + ref)
            return
        for f in paths.values():
            if f.suffix != ".xml":
                if not f.stat().st_size:
                    errors.add("empty " + role + " " + ref)
                elif f.suffix == ".png" and blank_launcher_png(f):
                    errors.add("transparent PNG " + role + " " + ref)
                continue
            data = f.read_bytes()
            if role == "background" and b"#3DDC84" in data and b"#33FFFFFF" in data:
                notes.add("possible Android Studio grid background " + ref)
            walk(ET.fromstring(data), role, seen + (ref,), inset)

    def walk(node, role, seen=(), inset=False):
        if node.tag == "inset":
            if inset:
                notes.add("nested inset: check combined " + role + " padding")
            inset = True
            for key, value in node.attrib.items():
                if key.startswith(ns + "inset") and value.endswith("%") and float(value[:-1]) >= 25:
                    notes.add("large " + role + " inset: inspect masked artwork")
        if node.tag == "adaptive-icon":
            errors.add("nested adaptive icon in " + role)
            return
        for name in ("drawable", "src", "color", "startColor", "endColor", "centerColor"):
            value = node.get(ns + name)
            if value:
                check(value, role, seen, inset)
        if not len(node) and node.tag in ("foreground", "background", "monochrome", "inset", "bitmap") and not (
                node.get(ns + "drawable") or node.get(ns + "src")):
            errors.add("empty " + role + " layer")
        for child in node:
            walk(child, role, seen, inset)

    for ref in set(refs.values()):
        icons = list(resources.get(ref, {}).values())
        legacy = [f for f in icons if not api(f)]
        if not legacy and ref in aliases:
            target = aliases[ref]
            if target == ref or not any(not api(f) for f in resources.get(target, {}).values()):
                errors.add("invalid legacy alias " + ref)
        elif not legacy:
            errors.add("missing legacy/default resource " + ref)
        for f in legacy:
            if f.parent.name.endswith("-mdpi") and file_hash(f) == (
                    "c7c0c0189145e4e32a401c61c9bdc615754b0264e7afae24e834bb81049eaf81"):
                errors.add("Flutter template launcher " + ref)
            if f.suffix == ".xml":
                walk(ET.parse(f).getroot(), "legacy", (ref,))
        if not any(f.parent.name.endswith("-anydpi-v26") for f in icons):
            errors.add("missing anydpi-v26 adaptive XML " + ref)
        for f in icons:
            if api(f) < 26:
                continue
            if f.suffix != ".xml":
                errors.add("bitmap overrides adaptive icon " + ref)
                continue
            root = ET.parse(f).getroot()
            if root.tag != "adaptive-icon":
                errors.add("invalid adaptive XML " + ref)
                continue
            for role in ("background", "foreground", "monochrome"):
                nodes = root.findall(role)
                if not nodes and role == "monochrome":
                    continue
                if len(nodes) != 1:
                    errors.add("missing or duplicate " + role + " " + ref)
                    continue
                walk(nodes[0], role, (ref,))
            bg = root.find("background")
            fg = root.find("foreground")
            if bg is not None and fg is not None and bg.get(ns+"drawable") and (
                    bg.get(ns+"drawable") == fg.get(ns+"drawable")):
                errors.add("identical foreground and background " + ref)
    return sorted(errors), sorted(notes)


def launcher_findings(android, profile=""):
    import xml.etree.ElementTree as ET
    import zlib
    try:
        return launcher_review(android, profile)
    except (ET.ParseError, OSError, ValueError, TypeError, AttributeError, zlib.error) as exc:
        return ["cannot inspect launcher resources: " + type(exc).__name__], []



def android_warnings(previous, log=None, profile=""):
    findings = {}

    def flag(label, count=1):
        findings[label] = count

    android = ROOT / "android"
    modules = list((android / "app").glob("build.gradle*"))
    modules = [f for f in modules if f.name in ("build.gradle", "build.gradle.kts")]
    if len(modules) != 1:
        flag("UNVERIFIED: missing or ambiguous Android app module")
    for folder in (android, android / "app"):
        for name in ("build.gradle", "settings.gradle"):
            script = folder / name
            if script.is_file():
                text = script.read_text(encoding="utf-8-sig", errors="replace")
                setters = re.findall(r"""(?m)^\s*(?:namespace|applicationId|versionName|url|useLegacyPackaging|crunchPngs)\s+["'a-zA-Z0-9_]""", text)
                if setters:
                    flag("Review possible legacy Groovy assignments in " + script.relative_to(ROOT).as_posix(), len(setters))
    props = android / "gradle.properties"
    if props.is_file() and re.search(r"(?m)^\s*org\.gradle\.warning\.mode\s*=\s*none\b",
                                     props.read_text(errors="replace")):
        flag("Gradle warnings disabled in project properties")
    for rules in (android / "app").glob("*.pro"):
        if re.search(r"(?m)^\s*-dont(?:optimize|shrink)\b", rules.read_text(errors="replace")):
            flag("Review explicit R8 optimization/shrinking opt-out in app rules")
        if re.search(r"(?m)^\s*-(?:ignorewarnings|dontwarn(?:\s+\*+)?)\s*(?:#.*)?$",
                     rules.read_text(errors="replace")):
            flag("Review broad R8 suppression in app rules")
    sdk_paths = [Path(os.environ[k]).resolve() for k in
                 ("SUNNY_GRADLE_SDK", "ANDROID_HOME", "ANDROID_SDK_ROOT") if os.getenv(k)]
    local = android / "local.properties"
    if local.is_file():
        match = re.search(r"(?m)^\s*sdk\.dir\s*=\s*(.+)$", local.read_text(errors="replace"))
        if match:
            sdk_paths.append((android / re.sub(r"\\([\\: ])", r"\1", match[1].strip())).resolve())
    if len(set(sdk_paths)) > 1:
        flag("Conflicting SDK locations: check Gradle, sdk.dir and Android environment")
    if not sdk_paths or not any((sdk_paths[0] / "platforms").glob("android-*/android.jar")):
        flag("UNVERIFIED: Android SDK platforms unavailable")
    versions = os.getenv("SUNNY_ANDROID_TOOLS", "")
    if not re.fullmatch(r"[0-9][\w.+-]*/[0-9][\w.+-]*/[\d.]+", versions):
        versions = ""
        flag("UNVERIFIED: effective Gradle/AGP/JDK pending Gradle preBuild")
    elif previous.get("warningReview", {}).get("tools") and versions != previous["warningReview"]["tools"]:
        flag("Toolchain changed since this profile last ran: recheck compatibility")
    metrics = previous.get("metrics", {})
    play_settings(flag, versions)
    manifest_review(android, flag)
    splash_errors, splash_notes = splash_findings(android, profile)
    for item in splash_errors + splash_notes:
        flag("Splash: " + item)
    print("[splash] source errors:", len(splash_errors), "advisories:", len(splash_notes), file=sys.stderr)
    icon_errors, icon_notes = launcher_findings(android, profile)
    for item in icon_errors + icon_notes:
        flag("Launcher: " + item)
    print("[launcher] source errors:", len(icon_errors), "advisories:", len(icon_notes), file=sys.stderr)
    for message, count in edge_sources(ROOT):
        flag(message, count)
    if metrics.get("failedTasks"):
        flag("Previous profile had failed tasks")
    if metrics and not metrics.get("observed", {}).get("compile"):
        flag("UNVERIFIED: no freshly executed compile task recorded last time")
    pending_r8 = "UNVERIFIED: prior R8 warning without a fresh R8 execution"
    prior = previous.get("warningReview", {}).get("findings", {})
    if not metrics.get("observed", {}).get("r8") and any("R8:" in k or k == pending_r8 for k in prior):
        flag(pending_r8)
    automatic = log is None
    if automatic:
        # Inspect only a bounded set of project-owned delivery locations.
        candidates = []
        for pattern in ("dist/*/gradle.log", "artifacts/android-*/gradle-release.log",
                        "release/android-deliveries/*/gradle.log", "android/gradle.log",
                        "dist/gradle-diagnostic-*/trace.log"):
            for item in ROOT.glob(pattern):
                try:
                    stat = item.stat()
                    if stat.st_size and item.is_file() and ROOT in item.resolve().parents:
                        candidates.append((stat.st_mtime_ns, item))
                except OSError:
                    flag("UNVERIFIED: unavailable log candidate")
        # A wrapper may already have opened this invocation's log at preBuild.
        logs = [p for _, p in sorted(candidates, reverse=True)[:2]]
    else:
        logs = [log]
    for candidate in logs:
        try:
            counts, complete = previous_log(candidate) if automatic else scan_android_log(candidate)
        except OSError:
            if not automatic:
                raise
            counts, complete = {}, False
            flag("UNVERIFIED: cannot read Gradle log")
        if not complete:
            flag("UNVERIFIED: log incomplete or failed")
        for label, count in counts.items():
            key = "Log evidence (confirm variant): " + label
            flag(key, findings.get(key, 0) + count)
        if complete:
            break
    if not logs:
        flag("UNVERIFIED: no prior Gradle log available")
    print("[sunny-check] Android warning review; cached or unobserved tasks remain unverified.", file=sys.stderr)
    for label, count in findings.items():
        print("[sunny-check] WARNING:", label, "x", count, file=sys.stderr)
    return dict(tools=versions, findings=findings, launcherErrors=icon_errors, splashErrors=splash_errors)


def android_workspace(previous):
    # The Gradle module supplies the effective directory, including Flutter overrides.
    output = os.getenv("SUNNY_ANDROID_OUTPUT")
    if not output:
        return {}
    folder = Path(output).resolve()
    identity = digest(encode([os.path.normcase(str(p)) for p in (ROOT, folder)]))
    old = previous.get("workspace", {})
    native = ROOT / "android/app/.cxx"
    reasons = []
    if old.get("identity") and old["identity"] != identity:
        reasons.append("workspace or Gradle output changed")
    if not (folder / "intermediates").is_dir():
        reasons.append("no local Gradle intermediates")
    if old.get("native") and not native.is_dir():
        reasons.append("previous C++ build tree missing")
    if reasons:
        print("[release] WARNING:", "; ".join(reasons),
              "- a full rebuild may be needed. Prefer the existing compatible workspace.",
              file=sys.stderr)
    return dict(identity=identity, native=native.is_dir(), warnings=reasons)


def qa_completion(entry):
    findings = list(entry["warningReview"]["findings"])
    findings.extend(entry["workspace"].get("warnings", []))
    if not entry["inputs"]:
        findings.append("UNVERIFIED source inventory")
    if not entry["playChecks"]:
        findings.append("UNVERIFIED APK output")
    for output in entry["playChecks"]:
        findings.extend(output.get("issues", []))
        if output.get("unverified"):
            findings.append("UNVERIFIED output inspection")
        if output.get("edgeToEdge", {}).get("layout") == "unverified":
            findings.append("UNVERIFIED device layout")
    if (ROOT / "scripts/verify-shop-currency.cjs").is_file():
        report = ROOT / "android/.gradle/sunny-android/qa-shop.json"
        try:
            status = load(report)["result"] if report.stat().st_mtime >= entry["started"] else None
        except (OSError, KeyError, TypeError, ValueError):
            status = None
        if status not in ("passed", "not-applicable"):
            findings.append("Shop currency failed or unverified (see Shop log)")
    entry["qaFollowUp"] = list(dict.fromkeys(findings))
    print("[QA APK] Follow-up items:", len(entry["qaFollowUp"]), file=sys.stderr)
    for item in entry["qaFollowUp"]:
        print("[QA APK]", item, file=sys.stderr)


def preparation(changed, comparable):
    if not comparable:
        return "No comparable input record; verify installed dependencies and native outputs first"
    if "dependencies" in changed or "context" in changed:
        return "Recheck lockfile, SDK and dependency receipt before native preparation"
    if "native" in changed or "assets" in changed:
        return "Check native/plugin inputs and generated outputs; retain verified dependencies"
    return "Prefer incremental tasks; reuse preparation only with valid project receipts"


def compare_run(before, entry):
    metrics, old = entry["metrics"], before["metrics"]
    phases = {"gradle": metrics["elapsedMs"] - old["elapsedMs"]}
    for name in ("scanMs", "warningScanMs", "artifactScanMs"):
        if name in before and name in entry:
            phases[name] = entry[name] - before[name]
    growth = metrics.get("executed", 0) - old.get("executed", 0)
    flags = []
    if growth >= 30 and growth >= old.get("executed", 0):
        flags.append("task expansion: inspect clean, workspace, generated inputs and toolchain")
    if phases["gradle"] >= max(30000, old["elapsedMs"] * .25):
        flags.append("Gradle slowdown: compare slow tasks and cache hits")
    for stage in ("scanMs", "warningScanMs", "artifactScanMs"):
        if phases.get(stage, 0) >= max(5000, before.get(stage, 0) * .5):
            flags.append("inspect " + stage)
    report = dict(deltaMs=phases, executedDelta=growth, review=flags,
                  changed=entry.get("changedGroups", []))
    print("[release] Same-profile comparison (overlapping intervals):", report, file=sys.stderr)
    return report


def campaign_check(qa=False):
    result = subprocess.run([sys.executable, "-I", "-B", str(ROOT / "scripts/verify_utm.py")])
    if qa and result.returncode == 1:
        return ["UTM campaign link findings (see UTM log)"]
    require(result.returncode == 0, "UTM campaign check failed or unavailable")
    return []


def android(state, args):
    profile = token(args.profile)
    active = state / ("active-" + profile + ".json")
    last = state / ("previous-" + profile + ".json")
    if args.action == "start":
        if shutil.disk_usage(ROOT).free < 10 * 1024**3:
            print("[release] WARNING: workspace free space below 10 GiB", file=sys.stderr)
        previous = load(last) if last.exists() else {}
        warning_start = time.monotonic()
        review = android_warnings(previous, profile=profile)
        # Other tasks such as Gradle lint may also depend on preBuild.
        inspection = re.fullmatch(r"gradle-(?:lint|test|check)\w*", profile, re.I)
        if not inspection:
            for warning in campaign_check(profile.startswith("gradle-qa-apk-")):
                review["findings"][warning] = 1
        if not inspection and not profile.startswith("gradle-qa-apk-"):
            require(not review["splashErrors"], "Android splash preflight failed; inspect Splash findings")
            require(not review["launcherErrors"], "Android launcher preflight failed; inspect Launcher findings")
        warning_ms = round((time.monotonic() - warning_start) * 1000)
        workspace = android_workspace(previous)
        if profile.startswith("gradle-qa-apk-"):
            if shutil.disk_usage(ROOT).free < 10 * 1024**3:
                workspace.setdefault("warnings", []).append("Workspace below 10 GiB")
        scan_start = time.monotonic()
        current = inputs(profile)
        scan_ms = round((time.monotonic() - scan_start) * 1000)
        print("[release] input scan (ms):", scan_ms, file=sys.stderr)
        old = previous.get("inputs", {})
        changed = [k for k in current if old.get(k) != current[k]]
        if not current:
            reason = "unverified source inventory"
        elif not old:
            reason = "no comparable baseline"
        elif not changed:
            reason = "same tracked inputs; check verified outputs before recompiling"
        elif {"dependencies", "native"} & set(changed):
            reason = "recheck native preparation: " + ",".join(changed)
        else:
            reason = "incremental candidate; validate profile and generated inputs: " + ",".join(changed)
        print("[release]", profile, reason, file=sys.stderr)
        print("[release]", preparation(changed, bool(old and current)), file=sys.stderr)
        if current and current == old and previous.get("verified"):
            print("[release] Previous verified output. Check resume", previous["id"], file=sys.stderr)
            expected = ({".apk"} if "assemble" in profile.lower() else set()) | (
                {".aab"} if "bundle" in profile.lower() else set())
            if expected and expected.issubset(previous["verified"]) and os.getenv("SUNNY_RELEASE_CONTEXT") and all(
                    Path(name).is_file() and file_hash(Path(name)) == sha
                    for name, sha, proof in previous["verified"].values()):
                require(os.getenv("SUNNY_REBUILD_RUN") == previous["id"],
                        "Matching retained output. Review receipt before intentional rebuild")
        entry = dict(id=uuid.uuid4().hex, profile=profile, inputs=current, scanMs=scan_ms, started=time.time())
        entry["changedGroups"] = changed if old and current else ["unknown"]
        entry["workspace"] = workspace
        entry["warningReview"] = review
        entry["warningScanMs"] = warning_ms
        put(active, entry)
        print("[release] run", entry["id"], file=sys.stderr)
        return
    entry = load(active)
    if entry.get("workspace"):
        entry["workspace"]["native"] = (ROOT / "android/app/.cxx").is_dir()
    metrics = json.loads(args.metrics or sys.stdin.read())
    entry.update(metrics=metrics, duration=round(time.time() - entry["started"], 2))
    check_start = time.monotonic()
    old = load(last) if last.exists() else {}
    entry["playChecks"] = inspect_outputs(metrics, old.get("playChecks"))
    if not metrics["failedTasks"] and any(
            re.fullmatch(r"bundle:[a-zA-Z0-9_-]*release", output, re.I)
            for output in metrics.get("outputs", [])):
        entry["playApkVerification"] = "pending"
        print("[release] Play APK verification pending. After device QA and AAB checks, "
              "the user uploads the AAB manually. Download the signed universal APK "
              "for that versionCode and verify the Play signer and device behavior "
              "before review.", file=sys.stderr)
    if profile.startswith("gradle-qa-apk-"):
        qa_completion(entry)
    entry["artifactScanMs"] = round((time.monotonic() - check_start) * 1000)
    print("[release] warning / artifact scan (ms):", entry.get("warningScanMs", "unknown"),
          entry["artifactScanMs"], file=sys.stderr)
    if metrics.get("slowTasks"):
        print("[release] slowest executed tasks (ms):", metrics["slowTasks"], file=sys.stderr)
    if metrics["failedTasks"]:
        print("[release] inspect failed Gradle tasks before incremental retry", file=sys.stderr)
    if old:
        before = old["metrics"]
        if not before["failedTasks"] and not metrics["failedTasks"] and old["inputs"] and entry["inputs"]:
            delta = metrics["elapsedMs"] - before["elapsedMs"]
            groups = metrics["taskMs"]
            top = max(groups, key=lambda k: groups[k] - before["taskMs"].get(k, 0), default=None)
            print("[release] previous profile delta (ms)", delta, "largest task delta group", top,
                  "cache hit delta", metrics["fromCache"] - before["fromCache"], file=sys.stderr)
            if "executed" in metrics and "executed" in before:
                growth = metrics["executed"] - before["executed"]
                print("[release] executed task delta", growth, "up-to-date delta",
                      metrics["upToDate"] - before["upToDate"], file=sys.stderr)
            entry["comparison"] = compare_run(old, entry)
    put(state / (entry["id"] + ".json"), entry)
    put(last, entry)
    history(state, entry)


def verified(state, args):
    require(re.fullmatch("[0-9a-f]{32}", args.ref), "Invalid run")
    path = state / (args.ref + ".json")
    entry = load(path)
    require(not entry["metrics"]["failedTasks"], "Failed tasks cannot be marked verified")
    require(os.getenv("SUNNY_RELEASE_CONTEXT"), "Set the reviewed non-secret signing/toolchain/profile context before build")
    require(entry["inputs"] and entry["inputs"] == inputs(entry["profile"]), "Inputs changed or unverified")
    if args.action == "record":
        seen = set()
        for artifact, sha, proof in [(args.artifact, args.sha256, args.evidence)] + args.also:
            file = Path(artifact).resolve(strict=True)
            ext = file.suffix.lower()
            require(ext in (".apk", ".aab") and ext not in seen and re.fullmatch("[a-f0-9]{64}", sha),
                    "Expected one verified file per artifact type")
            seen.add(ext)
            if ROOT.drive.lower() == "g:":
                require(file.drive.lower() == "g:", "Keep output on G:")
            entry.setdefault("verified", {})[ext] = [str(file), sha, token(proof)]
    require(entry.get("verified"), "No verification receipt")
    # Validate the entire set once before publishing any new evidence.
    for name, sha, proof in entry["verified"].values():
        require(file_hash(Path(name)) == sha, "Artifact changed")
    if args.action == "record":
        put(path, entry)
        last = state / ("previous-" + entry["profile"] + ".json")
        if load(last)["id"] == entry["id"]:
            put(last, entry)
    for name, sha, proof in entry["verified"].values():
        print("[release] recheck before handoff:", name, sha, proof)


def main():
    p = argparse.ArgumentParser()
    commands = p.add_subparsers(dest="action", required=True)
    commands.add_parser("android-warnings").add_argument("--log", type=Path)
    commands.add_parser("android-splash")
    commands.add_parser("android-icons")
    commands.add_parser("android-artifact").add_argument("file", type=Path)
    for name in ("start", "finish", "precheck", "reserve", "eas"):
        sub = commands.add_parser(name)
        sub.add_argument("profile")
        if name == "finish":
            sub.add_argument("metrics", nargs="?")
    for name in ("resolve", "record", "resume"):
        sub = commands.add_parser(name)
        sub.add_argument("ref")
        if name == "resolve":
            sub.add_argument("outcome")
        if name == "record":
            sub.add_argument("artifact")
            sub.add_argument("sha256")
            sub.add_argument("--also", nargs=3, action="append", default=[], metavar=("FILE", "SHA256", "EVIDENCE"))
        if name != "resume":
            sub.add_argument("evidence")
    for name in ("upload", "check-upload"):
        upload = commands.add_parser(name)
        upload.add_argument("ipa")
        if name == "upload":
            upload.add_argument("--expected-sha256")
    commands.add_parser("status")
    commands.add_parser("workflow")
    args = p.parse_args()
    if args.action in ("precheck", "reserve", "eas", "workflow", "upload", "check-upload"):
        campaign_check()
    if args.action in ("android-icons", "android-splash"):
        inspect = splash_findings if args.action == "android-splash" else launcher_findings
        errors, notes = inspect(ROOT / "android")
        print(json.dumps(dict(errors=errors, advisories=notes)))
        return int(bool(errors))
    if args.action == "android-artifact":
        print(json.dumps(inspect_android_artifact(args.file)))
        return
    if args.action == "android-warnings":
        if args.log:
            require(args.log.is_file(), "Missing Android warning log")
        with contextlib.redirect_stderr(sys.stdout):
            android_warnings({}, args.log)
        return
    if args.action == "workflow":
        return workflow_guard()
    state = storage()
    state.mkdir(parents=True, exist_ok=True)
    if args.action in ("start", "finish"):
        android(state, args)
    elif args.action in ("record", "resume"):
        verified(state, args)
    elif args.action in ("upload", "check-upload"):
        path = Path(args.ipa).resolve(strict=True)
        key = ipa_id(path)
        record = state / ("upload-" + key + ".json")
        if record.exists():
            duplicate(record, "upload")
        if args.action == "check-upload":
            return
        # A competing request can still win while hashing. Keep exclusive creation.
        fingerprint = file_hash(path)
        if args.expected_sha256 is not None:
            require(fingerprint == args.expected_sha256.lower(), "IPA differs from verification record")
        reserve(state, "upload", key, dict(sha256=fingerprint))
        print("[release] Track the submission ID separately. Wait for Apple registration before version updates.",
              file=sys.stderr)
    elif args.action == "resolve":
        resolve(state, args)
    elif args.action == "status":
        for f in sorted(state.glob("*.json")):
            if f.name.startswith(("cloud-", "upload-", "previous-")):
                row = load(f)
                status = row.get("status", "inspect verification")
                if status == "uncertain" and row.get("processingAt"):
                    status = "processing (observed); check Apple, do not retry"
                print(f.name, row.get("ref", row.get("id")), status,
                      row.get("profile", ""), row.get("evidence", ""))
                if row.get("comparison"):
                    print(row["comparison"])
    else:
        profile = token(args.profile)
        if args.action == "precheck":
            cloud_precheck(state, profile, early=True)
            return
        snapshot = cloud_precheck(state, profile)
        if args.action == "eas":
            cli = shutil.which("eas")
            require(cli, "EAS CLI unavailable")
            gate = [sys.executable, "-B", str(ROOT / "scripts/verify-apple-sdk.py"), "image", profile]
            subprocess.run(gate, cwd=ROOT, check=True)
            shop = ROOT / "scripts/verify-shop-currency.cjs"
            if shop.exists():
                subprocess.run(["node", str(shop)], cwd=ROOT, check=True)
            require(cloud_precheck(state, profile) == snapshot, "Inputs changed during EAS checks")
        reserve(state, "cloud", digest(encode(snapshot)), dict(profile=profile, inputs=snapshot))
        if args.action == "eas":
            return subprocess.call([cli, "build", "--platform", "ios", "--profile", profile,
                                    "--non-interactive", "--freeze-credentials", "--no-wait"], cwd=ROOT)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print("[release] STOP:", exc, file=sys.stderr)
        sys.exit(1)
