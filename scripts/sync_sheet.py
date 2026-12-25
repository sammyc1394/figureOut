"""Fetch the release asset before Flutter assembles its asset bundle."""
import json
import math
import os
import re
import tempfile
from datetime import datetime
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

ASSETS = Path(__file__).resolve().parents[1] / "assets"
OUTPUT = ASSETS / "figureout_sheet.json"
VERSION = "FigureOutVersion"


def read_sheet():
    env = {}
    for line in (ASSETS / ".env").read_text(encoding="utf-8-sig").splitlines():
        key, _, value = line.partition("=")
        env[key.strip()] = value.strip().strip("'\"")
    base = "https://sheets.googleapis.com/v4/spreadsheets/" + env["GOOGLESHEETID"]

    def get(path):
        request = Request(base + path, headers={
            "X-Goog-Api-Key": env["GOOGLESHEETAPIKEY"],
            "Cache-Control": "no-cache",
        })
        with urlopen(request, timeout=30) as response:
            return json.load(response)

    def revision(rows):
        headers = [cell.strip() for cell in rows[0]]
        if headers.count("UpdatedAtUtc") != 1 or len(rows) != 2:
            raise ValueError("Invalid FigureOutVersion")
        value = rows[1][headers.index("UpdatedAtUtc")]
        if not value.endswith("Z"):
            raise ValueError("Expected a UTC revision")
        datetime.fromisoformat(value[:-1] + "+00:00")
        return value

    before = revision(get("/values/FigureOutVersion")["values"])
    tabs = get("?fields=sheets(properties(title))")["sheets"]
    stages = [s["properties"]["title"] for s in tabs
              if "stage" in s["properties"]["title"].lower()]
    if not stages:
        raise ValueError("Missing stage sheets")
    names = [VERSION, "Translations", *stages]
    def data_range(name):
        suffix = {VERSION: "", "Translations": "!A:H"}.get(name, "!A:I")
        return "'" + name.replace("'", "''") + "'" + suffix

    query = urlencode([("ranges", data_range(name)) for name in names])
    result = get("/values:batchGet?" + query)["valueRanges"]
    if len(result) != len(names):
        raise ValueError("Incomplete sheet response")
    tables = {name: item["values"] for name, item in zip(names, result)}
    if before != revision(tables.pop(VERSION)):
        raise ValueError("Sheet changed during download. Restart the build.")
    for name, rows in tables.items():
        labels = [str(c).strip().split("\n")[0].strip() for c in rows[0]]
        if name == "Translations":
            required = ["Key", "한국어", "English", "日本語", "简体中文", "繁體中文", "Français", "Español"]
        else:
            required = ["Missions", "도형 (Shapes)", "공격 (Attack)", "이동 (Move)",
                        "최초 위치 (Initial X, Initial Y)", "타임"]
            if sum(bool(re.fullmatch(r"Stage \d+", h)) for h in labels) != 1:
                raise ValueError(f"Invalid stage header in {name}")
        if len(rows) < 2 or any(labels.count(h) != 1 for h in required):
            raise ValueError(f"Missing data or ambiguous headers in {name}")

        def cell(label):
            index = labels.index(label)
            return row[index].strip() if index < len(row) else ""

        seen = set()
        special = "special" in name.lower()
        has_shapes = False
        for row in rows[1:]:
            if name == "Translations":
                key = cell("Key")
                if not key:
                    continue
                if key in seen:
                    raise ValueError(f"Duplicate translation key {key}")
                seen.add(key)
                continue
            marker = cell("Missions")
            shape = cell("도형 (Shapes)")
            if marker:
                match = re.match(r"^[mM](\d+)", marker)
                number = max(seen, default=0) + 1 if marker.lower().startswith("b") else (
                    int(match[1]) if match else 0
                )
                if number < 1 or number in seen:
                    raise ValueError(f"Invalid mission in {name}")
                if not special:
                    duration = float(cell("타임"))
                    if not math.isfinite(duration) or duration <= 0:
                        raise ValueError(f"Invalid duration in {name}")
                seen.add(number)
            elif shape:
                if not seen or not re.match(
                    r"^(wait|circle|rectangle|triangle|pentagon|hexagon|[crtph]\d)",
                    shape, re.I
                ):
                    raise ValueError(f"Invalid shape in {name}")
                has_shapes = True
        if not seen or (name != "Translations" and not special and not has_shapes):
            raise ValueError(f"Incomplete content in {name}")
    return {"updatedAtUtc": before, "tables": tables}


def main():
    snapshot = read_sheet()
    payload = json.dumps(snapshot, ensure_ascii=False, separators=(",", ":")).encode()
    if not OUTPUT.exists() or OUTPUT.read_bytes() != payload:
        with tempfile.NamedTemporaryFile(dir=ASSETS.parent, delete=False) as tmp:
            tmp.write(payload)
        os.replace(tmp.name, OUTPUT)
    print("Figure Out sheet", snapshot["updatedAtUtc"], len(snapshot["tables"]), "tables")


if __name__ == "__main__":
    main()
