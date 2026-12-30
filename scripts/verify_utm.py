#!/usr/bin/env python3
"""Offline campaign checks for source trees and outgoing Git commits."""
import argparse
import html
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import parse_qsl, unquote, urlsplit

EXCLUDE = re.compile(r"world[\W_]*movie[\W_]*trailer|(?:^|[/\\])wmt(?:[./\\_-]|$)", re.I)
URL = re.compile(r"""https?://[^\s"'<>\x60]+""", re.I)
CODE = re.compile(r"\.(?:[cm]?[jt]sx?|html?|dart|vue|svelte|astro|swift|kt|java|json)$", re.I)
SKIP = re.compile(r"(^|/)(?:node_modules|exports|web-build|\.npm-cache|\.metro-cache|\.cache|\.git|\.expo|\.dart_tool|\.gradle|\.next|\.wrangler|Pods|build|dist|coverage|__tests__|tests?|artifacts|apk-output|android-deliveries)(/|$)|(?:\.min|\.test|\.spec)\.\w+$|(?:package-lock|tsconfig)\.json$")
GA = re.compile(r"firebase[_/-]analytics|firebase\.analytics|gtag\s*\(|app_launched|googletagmanager\.com/gtag|@react-native-firebase/analytics", re.I)
AUTO = re.compile(r"af_.*|pid|pcampaignid|gclid|dclid|gbraid|wbraid|msclkid|fbclid|signature|sig|x-amz-.*|x-goog-.*", re.I)
PRIVATE = re.compile(r"\d{7}|(?:^|_)(?:email|phone|token|password|user_id|device_id)(?:_|$)")
CONFIG = "scripts/utm.json"
SCRIPT = "scripts/verify_utm.py"


def eligible(name):
    return not EXCLUDE.search(name) and not SKIP.search(name) and CODE.search(name)


def git(root, *args, data=None):
    return subprocess.check_output(["git", *args], cwd=root, input=data)


def sources(root, rev):
    if rev:
        blobs = []
        for entry in git(root, "ls-tree", "-rz", rev).split(b"\0"):
            if not entry:
                continue
            meta, raw = entry.split(b"\t", 1)
            name = raw.decode()
            if eligible(name) and meta.startswith(b"100"):
                blobs.append((name, meta.split()[-1]))
        # No checkout and no execution of code from outgoing commits.
        for start in range(0, len(blobs), 64):
            group = blobs[start:start + 64]
            data = git(root, "cat-file", "--batch", data=b"".join(oid + b"\n" for _, oid in group))
            pos = 0
            for name, oid in group:
                end = data.index(b"\n", pos)
                actual, kind, size = data[pos:end].split()
                if actual != oid or kind != b"blob":
                    raise ValueError("Unexpected Git object")
                pos = end + 1
                yield name, data[pos:pos + int(size)].decode("utf-8-sig")
                pos += int(size) + 1
        return

    def fail(error):
        raise error
    for folder, dirs, files in os.walk(root, onerror=fail):
        base = Path(folder)
        rel = base.relative_to(root)
        dirs[:] = [d for d in dirs if not SKIP.search((rel / d).as_posix())
                   and not EXCLUDE.search(d) and not (base / d).is_symlink()
                   and not getattr(base / d, "is_junction", lambda: False)()]
        for file in files:
            name = (rel / file).as_posix()
            if eligible(name) and not (base / file).is_symlink():
                yield name, (base / file).read_text(encoding="utf-8-sig")


def check_url(raw, hosts):
    if EXCLUDE.search(unquote(raw)):
        return False
    u = urlsplit(html.unescape(raw))
    play = u.hostname == "play.google.com" and u.path == "/store/apps/details"
    pairs = parse_qsl(u.query, keep_blank_values=True)
    keys = [k.lower() for k, _ in pairs]
    tags = any(k.startswith("utm_") for k in keys)
    if not (play or (u.hostname or "").endswith(".onelink.me") or
            (u.hostname in hosts and u.path in ("", "/")) or tags):
        return False
    if re.search(r"(?:^|[?&])utm_", u.fragment, re.I):
        raise ValueError("campaign in fragment")
    if any(PRIVATE.search(k) for k in keys):
        raise ValueError("sensitive query field")
    if u.scheme != "https" or u.username is not None or u.password is not None:
        raise ValueError("invalid campaign destination")
    if any(AUTO.fullmatch(key) for key in keys):
        if tags or "referrer" in keys:
            raise ValueError("mixed campaign attribution")
        return False
    if play:
        ids = [v for k, v in pairs if k == "id"]
        if len(ids) != 1 or not re.fullmatch(r"[A-Za-z]\w*(?:\.\w+)+", ids[0]):
            raise ValueError("invalid Play package")
        refs = [v for k, v in pairs if k == "referrer"]
        if tags or len(refs) != 1 or keys.count("referrer") != 1:
            raise ValueError("expected one nested Play referrer")
        if not re.search(r"(?:^|&)referrer=utm_\w+%3d", u.query, re.I):
            raise ValueError("encode Play referrer exactly once")
        pairs = parse_qsl(refs[0], keep_blank_values=True)
    seen = set()
    for key, value in pairs:
        if not key.lower().startswith("utm_"):
            if play or PRIVATE.search(key.lower()):
                raise ValueError("unexpected campaign field")
            continue
        if key in seen or key not in ("utm_source", "utm_medium", "utm_campaign", "utm_content", "utm_term"):
            raise ValueError("duplicate or unknown UTM key")
        if not re.fullmatch(r"[a-z][a-z0-9_-]{0,49}", value) or PRIVATE.search(value):
            raise ValueError("invalid or sensitive campaign label")
        seen.add(key)
    if not {"utm_source", "utm_medium", "utm_campaign"} <= seen:
        raise ValueError("missing source, medium or campaign")
    return True


def inspect(root, rev=None, managed=False):
    config, candidates, counts, errors = {}, {}, {}, []
    detected = False
    for name, text in sources(root, rev):
        if name == CONFIG:
            config = json.loads(text)
            continue
        detected = detected or bool(GA.search(text))
        if "http" in text or "referrer=" in text:
            candidates[name] = text
    if managed and not config.get("minimum"):
        return ["Missing managed campaign inventory: " + CONFIG]
    if not detected and not config:
        print("[UTM] No GA4 integration detected", file=sys.stderr)
        return []
    hosts = {"sunnyinnolab.com", "worldbookranking.sunnyinnolab.com", "ssongyc.github.io"}
    hosts.update(config.get("hosts", []))
    for name, text in candidates.items():
        if name.endswith(".html"):
            text = re.sub(r"<script\b[^>]*application/ld\+json.*?</script>", lambda m: "\n"*m[0].count("\n"), text, flags=re.S | re.I)
        for no, line in enumerate(text.splitlines(), 1):
            if line.strip().startswith(("//", "*", "<!--")):
                continue
            if name.endswith(".html") and re.search(r"<(?:meta|link)\b", line, re.I) and "<a " not in line:
                if "utm_" in line.lower():
                    errors.append(f"{name}:{no}: campaign on metadata URL")
                continue
            for raw in URL.findall(line):
                if raw in config.get("nonCampaign", {}).get(name, []):
                    continue
                if raw.startswith("https://sunnyinnolab.com/#") and "utm_" not in raw:
                    continue
                values = [raw]
                token = "$" + "{campaignSource}"
                if token in raw and "const campaignSource = Platform.OS === 'web' ? 'subway_master_web' : 'subway_master';" in text:
                    values = [raw.replace(token, x) for x in ("subway_master", "subway_master_web")]
                try:
                    if all(check_url(v, hosts) for v in values):
                        counts[name] = counts.get(name, 0) + 1
                except ValueError as exc:
                    errors.append(f"{name}:{no}: {exc}")
    for item in config.get("playShare", []):
        name = item["path"]
        match = re.search(r"ShareAppStoreLinks\.android\s*\+\s*['\"](&referrer=[^'\"]+)['\"]", candidates.get(name, ""))
        try:
            if item["base"] not in candidates.get(item["baseFile"], "") or not match or not check_url(item["base"] + match[1], hosts):
                raise ValueError("missing Play share referrer")
            counts[name] = counts.get(name, 0) + 1
        except ValueError as exc:
            errors.append(f"{name}: {exc}")
    for name, minimum in config.get("minimum", {}).items():
        if counts.get(name, 0) < minimum:
            errors.append(f"{name}: expected at least {minimum} promotional links")
    print(f"[UTM] {sum(counts.values())} tagged links, {len(errors)} findings", file=sys.stderr)
    return errors


HOOK = """#!/bin/sh
# Sunny UTM check of outgoing commits
if command -v python3 >/dev/null 2>&1 && python3 -V >/dev/null 2>&1; then
  exec python3 -I -B scripts/verify_utm.py --pre-push
fi
exec python -I -B scripts/verify_utm.py --pre-push
"""


def install_web(root):
    if Path(git(root, "rev-parse", "--show-toplevel").decode().strip()).resolve() != root:
        raise ValueError("Select the web repository root")
    hook = (root / git(root, "rev-parse", "--git-path", "hooks/pre-push").decode().strip()).resolve()
    allowed = [root / ".githooks", root / ".git/hooks"]
    if hook.parent not in allowed or (root / "scripts").is_symlink():
        raise ValueError("Review custom hooks or linked paths")
    targets = [(root / SCRIPT, Path(__file__).read_text(encoding="utf8"))]
    # A trusted template hook uses the installed checker outside the clone.
    # Never replace it with a command that executes a checkout's Python code.
    trusted = (hook.is_file() and not hook.is_symlink() and
               hook.read_text(encoding="utf8").startswith("#!/bin/sh\n# Sunny UTM trusted pre-push\n"))
    if not trusted:
        targets.append((hook, HOOK))
    for target, content in targets:
        if target.is_symlink() or (target.exists() and target.read_text(encoding="utf8") != content):
            raise ValueError("Preserve existing checker or hook and integrate manually")
    for target, content in targets:
        if not target.exists():
            target.parent.mkdir(parents=True, exist_ok=True)
            with target.open("x", encoding="utf8", newline="\n") as output:
                output.write(content)
    hook.chmod(hook.stat().st_mode | 0o100)


def main():
    parser = argparse.ArgumentParser()
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--install-web", type=Path)
    modes.add_argument("--pre-push", action="store_true")
    modes.add_argument("--root", type=Path)
    parser.add_argument("--managed", action="store_true")
    args = parser.parse_args()
    root = (Path.cwd() if args.pre_push else
            args.install_web or args.root or Path(__file__).parent.parent).resolve()
    if EXCLUDE.search(str(root)) or EXCLUDE.search(str(args.install_web or args.root or "")):
        raise ValueError("Excluded project")
    if args.install_web:
        install_web(root)
        return 0
    revisions = [None]
    if args.pre_push:
        revisions = []
        for line in sys.stdin:
            _, rev, _, _ = line.split()
            if not re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", rev):
                raise ValueError("Invalid outgoing revision")
            if int(rev, 16) and rev not in revisions:
                revisions.append(rev)
    for rev in revisions:
        errors = inspect(root, rev, args.managed or (rev and (root / CONFIG).is_file()))
        if errors:
            for error in errors[:30]:
                print("[UTM]", error, file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print("[UTM] Inspection incomplete:", type(error).__name__, file=sys.stderr)
        sys.exit(2)
