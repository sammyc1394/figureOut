"""Check the Runner archive identity. No build, credential or upload action."""
import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

import release_flow as flow


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--reserve-archive", type=Path)
    archive = parser.parse_args().reserve_archive
    flow.campaign_check()
    if archive:
        archive = archive.resolve(strict=True)
        flow.require(archive.suffix == ".xcarchive", "Expected an Xcode archive")
        files = list((archive / "Products/Applications").glob("*.app/Info.plist"))
        flow.require(len(files) == 1, "Expected one archived app")
        info = plistlib.loads(files[0].read_bytes())
        identity = [str(info[k]) for k in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion")]
    else:
        identity = [os.environ[k] for k in ("PRODUCT_BUNDLE_IDENTIFIER", "FLUTTER_BUILD_NAME", "FLUTTER_BUILD_NUMBER")]
    flow.require(all(re.fullmatch(r"[\w.-]+", value) for value in identity), "Missing or invalid Runner identity")
    key = flow.digest(flow.encode(identity))
    state = flow.storage()
    record = state / ("upload-" + key + ".json")
    if record.exists():
        flow.duplicate(record, "upload")
    if archive:
        subprocess.run([sys.executable, "-B", str(flow.ROOT / "scripts/verify-apple-sdk.py"),
                        "artifact", str(archive)], check=True)
        state.mkdir(parents=True, exist_ok=True)
        flow.reserve(state, "upload", key, {"source": "organizer", "plistSha256": flow.file_hash(files[0])})


if __name__ == "__main__":
    main()
