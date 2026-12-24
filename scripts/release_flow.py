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
    require(status in (("registered", "not-received") if data["kind"] == "upload" else ("built", "failed")),
            "Outcome does not match reservation")
    data.update(status=status, evidence=token(args.evidence), elapsed=int(time.time()) - data["started"])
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


def android_warnings(previous, log=None):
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
            counts, complete = scan_android_log(candidate)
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
    return dict(tools=versions, findings=findings)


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
    return dict(identity=identity, native=native.is_dir())


def android(state, args):
    profile = token(args.profile)
    active = state / ("active-" + profile + ".json")
    last = state / ("previous-" + profile + ".json")
    if args.action == "start":
        if shutil.disk_usage(ROOT).free < 10 * 1024**3:
            print("[release] WARNING: workspace free space below 10 GiB", file=sys.stderr)
        previous = load(last) if last.exists() else {}
        review = android_warnings(previous)
        workspace = android_workspace(previous)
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
        entry["workspace"] = workspace
        entry["warningReview"] = review
        put(active, entry)
        print("[release] run", entry["id"], file=sys.stderr)
        return
    entry = load(active)
    if entry.get("workspace"):
        entry["workspace"]["native"] = (ROOT / "android/app/.cxx").is_dir()
    metrics = json.loads(args.metrics or sys.stdin.read())
    entry.update(metrics=metrics, duration=round(time.time() - entry["started"], 2))
    if metrics.get("slowTasks"):
        print("[release] slowest executed tasks (ms):", metrics["slowTasks"], file=sys.stderr)
    if metrics["failedTasks"]:
        print("[release] inspect failed Gradle tasks before incremental retry", file=sys.stderr)
    if last.exists():
        old = load(last)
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
                if growth >= 30 and metrics["executed"] >= 2 * before["executed"]:
                    print("[release] Check changed inputs, output retention and cache misses before retrying.",
                          file=sys.stderr)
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
    commands.add_parser("upload").add_argument("ipa")
    commands.add_parser("status")
    commands.add_parser("workflow")
    args = p.parse_args()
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
    elif args.action == "upload":
        path = Path(args.ipa).resolve(strict=True)
        key = ipa_id(path)
        record = state / ("upload-" + key + ".json")
        if record.exists():
            duplicate(record, "upload")
        # A competing request can still win while hashing. Keep exclusive creation.
        reserve(state, "upload", key, dict(sha256=file_hash(path)))
    elif args.action == "resolve":
        resolve(state, args)
    elif args.action == "status":
        for f in sorted(state.glob("*.json")):
            if f.name.startswith(("cloud-", "upload-", "previous-")):
                row = load(f)
                print(f.name, row.get("ref", row.get("id")), row.get("status", "inspect verification"),
                      row.get("profile", ""), row.get("evidence", ""))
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
