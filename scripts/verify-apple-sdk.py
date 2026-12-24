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


def artifact(target):
    if target.suffix == ".xcarchive":
        plist = one((target / "Products/Applications").glob("*.app/Info.plist"))
        metadata(plistlib.loads(plist.read_bytes()))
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
        metadata(plistlib.loads(ipa.read(entry)))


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
    try:
        inspect_target(mode, target)
    except Exception as exc:
        stop = dt.datetime.now(dt.timezone.utc) >= CUTOFF
        action = "중단" if stop else "2027-04-01 UTC부터 중단"
        print(f"[SDK] 경고: Xcode 27+ / iOS·iPadOS SDK 27+ 미충족 또는 미확인 "
              f"({mode}, {action}): {exc}", file=sys.stderr)
        return 1 if stop else 0
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="mode", required=True)
    for name in ("runner", "eas-runner", "eas-ipa"):
        commands.add_parser(name)
    for name in ("image", "artifact", "submit"):
        cmd = commands.add_parser(name)
        cmd.add_argument("target")
        if name == "submit":
            cmd.add_argument("--profile", required=True)
    args = parser.parse_args()
    if args.mode != "submit":
        return gate(args.mode, getattr(args, "target", None))
    ipa = Path(args.target).resolve(strict=True)
    if not ipa.is_file() or ipa.suffix.lower() != ".ipa" or not re.fullmatch(r"[\w.-]+", args.profile):
        parser.error("expected an existing IPA and EAS submit profile")
    if gate("artifact", ipa):
        return 1
    # Use the selected, installed CLI. Never submit by latest build or change credentials.
    cli = shutil.which("eas")
    if not cli:
        parser.error("EAS CLI unavailable")
    if os.name == "nt" and re.search(r'[%!^&|<>"]', str(ipa)):
        parser.error("unsupported Windows IPA path for EAS command")
    subprocess.run([sys.executable, "-B", str(ROOT / "scripts/release_flow.py"), "upload", str(ipa)],
                   cwd=ROOT, check=True)
    return subprocess.call([cli, "submit", "--platform", "ios", "--profile", args.profile,
                            "--path", str(ipa), "--non-interactive", "--no-auto-testflight-setup"],
                           cwd=ROOT)


if __name__ == "__main__":
    sys.exit(main())
