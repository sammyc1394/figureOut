#!/usr/bin/env python3
"""TestFlight toolchain and artifact gate. Python 3.9+, no dependencies."""
import argparse
import datetime as dt
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time
import shutil
import zipfile

ROOT = Path(__file__).resolve().parent.parent
CUTOFF = dt.datetime(2027, 4, 1, tzinfo=dt.timezone.utc)
MINIMUM = 27


def check_major(value, pattern, name):
    match = re.fullmatch(pattern, str(value))
    if not match:
        raise ValueError(f"{name} missing or invalid")
    major = int(match.group(1))
    if major < MINIMUM:
        raise ValueError(f"{name} {value} < required major {MINIMUM}")


def metadata(info):
    sdk, xcode = info.get("DTSDKName"), info.get("DTXcode")
    check_major(sdk, r"iphoneos([1-9]\d)(?:\.\d+){0,2}", "DTSDKName")
    check_major(xcode, r"([1-9]\d)\d{2}", "DTXcode")
    print(f"[SDK] DTSDKName={sdk} DTXcode={xcode}")


def one(items):
    items = list(items)
    if len(items) != 1:
        raise ValueError(f"expected exactly one artifact or app plist, found {len(items)}")
    return items[0]


def warn(label):
    print("[TestFlight] WARNING:", label, file=sys.stderr)


def review_file(data, kind, parent=None):
    try:
        info = data if isinstance(data, dict) else plistlib.loads(data)
        if not isinstance(info, dict):
            raise ValueError()
    except Exception:
        warn(kind + ": invalid property list")
        return {}
    if kind == "privacy":
        for key in ("NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes", "NSPrivacyAccessedAPITypes"):
            if not isinstance(info.get(key, []), list):
                warn("privacy: invalid array " + key)
                return
        if not isinstance(info.get("NSPrivacyTracking", False), bool):
            warn("privacy: invalid NSPrivacyTracking")
        if info.get("NSPrivacyTrackingDomains") and info.get("NSPrivacyTracking") is not True:
            warn("privacy: review tracking domains against tracking declaration")
        for row in info.get("NSPrivacyAccessedAPITypes", []):
            if not isinstance(row, dict) or not isinstance(row.get("NSPrivacyAccessedAPIType"), str) or not row["NSPrivacyAccessedAPIType"].strip():
                warn("privacy: missing API category")
                continue
            reasons = row.get("NSPrivacyAccessedAPITypeReasons")
            if not isinstance(reasons, list) or not reasons or not all(isinstance(v, str) and v.strip() for v in reasons):
                warn("privacy: missing API reason")
        return
    if kind == "extension":
        for key in ("CFBundleVersion", "CFBundleShortVersionString"):
            if not info.get(key) or info[key] != parent.get(key):
                warn("extension: check " + key + " against containing app")
        if not str(info.get("CFBundleIdentifier", "")).startswith(str(parent.get("CFBundleIdentifier", "")) + "."):
            warn("extension: review bundle identifier prefix")
    for key, value in info.items():
        if key.startswith("NS") and key.endswith("UsageDescription") and (
                not isinstance(value, str) or not value.strip()):
            warn(kind + ": empty purpose string " + key)
    ats = info.get("NSAppTransportSecurity")
    if isinstance(ats, dict) and ats.get("NSAllowsArbitraryLoads") is True:
        warn(kind + ": review broad ATS exception")
    if kind == "app":
        for key in ("CFBundleIdentifier", "CFBundleExecutable", "CFBundleShortVersionString", "CFBundleVersion"):
            value = info.get(key)
            if not isinstance(value, str) or not value.strip() or "$" in value:
                warn("app: missing or unresolved " + key)
        if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", str(info.get("CFBundleShortVersionString"))):
            warn("app: review marketing version format")
        if info.get("DTPlatformName") == "iphonesimulator" or "iPhoneSimulator" in str(info.get("CFBundleSupportedPlatforms")):
            warn("app: simulator platform detected")
    return info


def review_log(path):
    # Print fixed categories only. Xcode logs can contain secrets and local paths.
    rules = (
        ("Swift switch coverage", "switch must be exhaustive"),
        ("possibly uninitialized value", "uninitialized"),
        ("deprecated API", "deprecated"),
        ("deployment target", "deployment target"),
        ("symbols", "dsym"),
        ("privacy manifest", "xcprivacy"),
        ("build phase inputs/outputs", "run script build phase"),
        ("linker", "ld: warning"),
    )
    counts = {}
    with path.open("rb") as stream:
        encoding = "utf-16" if stream.read(2) in (b'\xff\xfe', b'\xfe\xff') else "utf-8"
        stream.seek(0)
        import io
        with io.TextIOWrapper(stream, encoding=encoding, errors="replace") as lines:
            for line in lines:
                row = line.lower()
                if "warning:" not in row:
                    continue
                category = next((label for label, token in rules if token in row), "other")
                counts[category] = counts.get(category, 0) + 1
    for label, count in counts.items():
        warn(f"historical Xcode log: {label} x {count}; confirm build and owner")
    if not counts:
        print("[TestFlight] No warning lines recognized; current build unverified.", file=sys.stderr)


def review_sources(log=None):
    try:
        if log is None:
            logs = (p for pattern in ("artifacts/*xcode-warnings.txt", "artifacts/*/xcode-warnings.txt",
                                       "ios/build/xcodebuild.log") for p in ROOT.glob(pattern)
                    if p.is_file() and ROOT in p.resolve().parents)
            log = max(logs, key=lambda p: p.stat().st_mtime_ns, default=None)
        if log is not None:
            review_log(log)
    except OSError:
        warn("UNVERIFIED Xcode log")
    found = False
    config = ROOT / "app.json"
    if config.is_file():
        try:
            ios = json.loads(config.read_text(encoding="utf-8-sig")).get("expo", {}).get("ios", {})
            for key, kind in (("infoPlist", "Expo source"), ("privacyManifests", "privacy")):
                if key in ios:
                    review_file(ios[key] if isinstance(ios[key], dict) else b"", kind)
        except (AttributeError, TypeError, ValueError, OSError, OverflowError):
            warn("UNVERIFIED static Expo iOS settings")
    for folder in (ROOT / "ios").glob("*"):
        if not folder.is_dir() or folder.name in ("Pods", "build", ".symlinks") or folder.is_symlink():
            continue
        for name, kind in (("Info.plist", "source"), ("PrivacyInfo.xcprivacy", "privacy")):
            path = folder / name
            if not path.is_file() or path.is_symlink():
                continue
            found |= kind == "source"
            try:
                review_file(path.read_bytes(), kind)
            except OSError:
                warn("UNVERIFIED source plist")
    if not found:
        warn("UNVERIFIED source plist: check generated iOS targets on runner")


def review_package(data, entries):
    # Advisory findings are separate from the date-based SDK gate.
    try:
        app = review_file(data, "app")
        privacy = 0
        for name, size, read in entries:
            if name.endswith(".xcprivacy"):
                kind = "privacy"
                privacy += 1
                if name.split("/")[-1] != "PrivacyInfo.xcprivacy":
                    warn("privacy: review manifest filename")
            elif re.fullmatch(r"PlugIns/[^/]+\.appex/Info\.plist", name):
                kind = "extension"
            else:
                continue
            if size > 8 * 1024 * 1024:
                warn("UNVERIFIED oversized " + kind + " plist")
                continue
            review_file(read(), kind, app)
        if not privacy:
            warn("UNVERIFIED: no packaged privacy manifest; check applicable APIs and SDKs")
    except Exception as exc:
        warn("UNVERIFIED package review: " + type(exc).__name__)


def archive_entries(root):
    # Traverse all resource bundles, but stat only manifests and direct extensions.
    def failed(error):
        raise error
    for base, _, files in os.walk(root, onerror=failed):
        for name in files:
            if not name.endswith(".xcprivacy") and name != "Info.plist":
                continue
            path = Path(base) / name
            rel = path.relative_to(root).as_posix()
            if name == "Info.plist" and not re.fullmatch(r"PlugIns/[^/]+\.appex/Info\.plist", rel):
                continue
            if not path.is_symlink() and path.is_file():
                yield rel, path.stat().st_size, path.read_bytes


def artifact(target):
    if target.suffix == ".xcarchive":
        plist = one((target / "Products/Applications").glob("*.app/Info.plist"))
        data = plistlib.loads(plist.read_bytes())
        review_package(data, archive_entries(plist.parent))
        if not any((target / "dSYMs").glob("*.dSYM")):
            warn("UNVERIFIED archive dSYMs; verify matching UUIDs before delivery")
        metadata(data)
        return
    if target.is_dir():
        target = one(target.glob("*.ipa"))
    if target.suffix.lower() != ".ipa":
        raise ValueError("expected IPA or xcarchive")
    with zipfile.ZipFile(target) as ipa:
        entry = one(item for item in ipa.infolist()
                    if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", item.filename))
        if entry.file_size > 8 * 1024 * 1024:
            raise ValueError("oversized app plist")
        data = plistlib.loads(ipa.read(entry))
        prefix = entry.filename[:-len("Info.plist")]
        review_package(data, ((item.filename[len(prefix):], item.file_size, lambda item=item: ipa.read(item))
                              for item in ipa.infolist() if item.filename.endswith((".xcprivacy", "/Info.plist"))
                              and item.filename.startswith(prefix)))
        metadata(data)


def runner():
    def output(*args):
        return subprocess.check_output(args, text=True, timeout=30).strip()
    xcode = output("xcodebuild", "-version").splitlines()[0]
    sdk = output("xcrun", "--sdk", "iphoneos", "--show-sdk-version")
    print(f"[SDK] {xcode}, iPhoneOS SDK {sdk}")
    check_major(xcode, r"Xcode ([1-9]\d)(?:\.\d+){0,2}", "Xcode")
    check_major(sdk, r"([1-9]\d)(?:\.\d+){0,2}", "iOS SDK")
    if "SDK_NAME" in os.environ:
        check_major(os.environ["SDK_NAME"], r"iphoneos([1-9]\d)(?:\.\d+){0,2}", "SDK_NAME")
    if "XCODE_VERSION_ACTUAL" in os.environ:
        check_major(os.environ["XCODE_VERSION_ACTUAL"], r"([1-9]\d)\d{2}", "XCODE_VERSION_ACTUAL")


def profile(name):
    profiles = json.loads((ROOT / "eas.json").read_text(encoding="utf-8-sig"))["build"]
    seen, settings = set(), {}
    while name:
        if name in seen:
            raise ValueError("circular EAS profile")
        seen.add(name)
        item = profiles[name]
        settings = {**item.get("ios", {}), **settings}
        name = item.get("extends")
    return settings


def inspect_target(mode, target):
    if mode in ("image", "runner"):
        review_sources()
    if mode == "runner":
        runner()
    elif mode == "image":
        image = profile(target).get("image", "")
        check_major(image, r".*-xcode-([1-9]\d)(?:\.\d+){0,2}", "EAS image Xcode")
        print(f"[SDK] {image} selected. Verify the actual SDK on the runner.")
    elif mode in ("eas-runner", "eas-ipa"):
        platform = os.getenv("EAS_BUILD_PLATFORM")
        if platform == "android":
            return
        if platform != "ios":
            raise ValueError("missing EAS_BUILD_PLATFORM")
        settings = profile(os.environ["EAS_BUILD_PROFILE"])
        if settings.get("simulator") is True:
            return
        if mode == "eas-runner":
            review_sources()
            runner()
        else:
            artifact(one(ROOT.glob(settings.get("applicationArchivePath", "ios/build/*.ipa"))))
    else:
        artifact(Path(target))


def gate(mode, target=None):
    if os.getenv("EAS_BUILD_ID") or os.getenv("GITHUB_RUN_ID"):
        sys.dont_write_bytecode = True
        from release_flow import cloud_stage
        cloud_stage(mode)
    elif mode in ("runner", "eas-runner"):
        # Direct local archives do not enter the cloud ledger. Keep this
        # outside the date-dependent SDK warning handler.
        sys.dont_write_bytecode = True
        from release_flow import campaign_check
        campaign_check()
    started = time.monotonic()
    try:
        inspect_target(mode, target)
    except Exception as exc:
        stop = dt.datetime.now(dt.timezone.utc) >= CUTOFF
        action = "중단" if stop else "2027-04-01 UTC부터 중단"
        print(f"[SDK] 경고: Xcode 27+ / iOS·iPadOS SDK 27+ 미충족 또는 미확인 "
              f"({mode}, {action}): {exc}", file=sys.stderr)
        return 1 if stop else 0
    finally:
        print("[TestFlight] inspection (ms):", mode, round((time.monotonic() - started) * 1000),
              file=sys.stderr)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="mode", required=True)
    commands.add_parser("source-warnings").add_argument("--log", type=Path)
    for name in ("runner", "eas-runner", "eas-ipa"):
        commands.add_parser(name)
    for name in ("image", "artifact", "submit"):
        cmd = commands.add_parser(name)
        cmd.add_argument("target")
        if name == "submit":
            cmd.add_argument("--profile", required=True)
    args = parser.parse_args()
    if args.mode == "source-warnings":
        if args.log is not None and not args.log.is_file():
            parser.error("Missing Xcode log")
        return review_sources(args.log)
    if args.mode != "submit":
        return gate(args.mode, getattr(args, "target", None))
    ipa = Path(args.target).resolve(strict=True)
    if not ipa.is_file() or ipa.suffix.lower() != ".ipa" or not re.fullmatch(r"[\w.-]+", args.profile):
        parser.error("expected an existing IPA and EAS submit profile")
    ledger = [sys.executable, "-B", str(ROOT / "scripts/release_flow.py")]
    subprocess.run([*ledger, "check-upload", str(ipa)], cwd=ROOT, check=True)
    if gate("artifact", ipa):
        return 1
    # Use the selected, installed CLI. Never submit by latest build or change credentials.
    cli = shutil.which("eas")
    if not cli:
        parser.error("EAS CLI unavailable")
    if os.name == "nt" and re.search(r'[%!^&|<>"]', str(ipa)):
        parser.error("unsupported Windows IPA path for EAS command")
    subprocess.run([*ledger, "upload", str(ipa)], cwd=ROOT, check=True)
    result = subprocess.call([cli, "submit", "--platform", "ios", "--profile", args.profile,
                              "--path", str(ipa), "--non-interactive", "--no-auto-testflight-setup",
                              "--no-wait"], cwd=ROOT)
    if result == 0:
        print("[TestFlight] Submission dispatched only. Track the EAS ID and exact Apple build; registration is pending.")
    return result


if __name__ == "__main__":
    sys.exit(main())
