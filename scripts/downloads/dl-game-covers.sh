#!/usr/bin/env bash
# Match placeholder game folders and download Libretro front covers
set -euo pipefail

command -v python3 >/dev/null || { echo "python3 is required" >&2; exit 1; }

exec python3 - "$@" <<'PY'
import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor, as_completed
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import struct
import shutil
import subprocess
from tempfile import NamedTemporaryFile, TemporaryDirectory
import unicodedata
from urllib.error import HTTPError
from urllib.parse import quote, urljoin
from urllib.request import Request, urlopen

CATALOGS = {
    "PS2": ("Sony_-_PlayStation_2",),
    "PS3": ("Sony_-_PlayStation_3", "Sony_-_PlayStation_3_Downloadable"),
    "PS4": ("Sony_-_PlayStation_4",),
    "XBOX": ("Microsoft_-_Xbox",),
    "XBOX 360": ("Microsoft_-_Xbox_360",),
    "SWITCH": (),
}
REGIONS = {
    "eu": "eu", "europe": "eu", "pal": "eu", "ge": "de", "germany": "de",
    "de": "de", "fr": "fr", "france": "fr", "spain": "es", "es": "es",
    "it": "it", "italy": "it", "uk": "uk", "australia": "au", "au": "au",
    "usa": "us", "us": "us", "ntscu": "us", "canada": "ca", "ca": "ca",
    "japan": "jp", "jp": "jp", "ja": "jp", "asia": "as", "as": "as",
    "world": "world", "rf": "world",
}
SERIAL = re.compile(r"\b([A-Z]{4})[-_ ]?(\d{5})\b", re.I)
PNG = b"\x89PNG\r\n\x1a\n"


def fetch(url):
    request = Request(url, headers={"User-Agent": "agentscripts-game-covers"})
    for attempt in range(2):
        try:
            with urlopen(request, timeout=20) as response:
                return response.read()
        except OSError as exc:
            if attempt or (isinstance(exc, HTTPError) and exc.code < 500):
                raise


def normalize(title):
    title = re.sub(r"^(.+), (the|an|a)(?=\s+-|$)", r"\2 \1", title, flags=re.I)
    title = unicodedata.normalize("NFKD", title.casefold())
    title = "".join(char for char in title if not unicodedata.combining(char))
    return re.sub(r"[’']", "", title).replace("&", " and ")


def key(title):
    return tuple(re.findall(r"[^\W_]+", normalize(title)))


def regions(label):
    return {REGIONS[word] for word in re.findall(r"[a-z]+", label.lower()) if word in REGIONS}


def catalog(repos, api, raw):
    by_title = defaultdict(set)
    by_serial = defaultdict(set)
    for repo in repos:
        endpoint = f"{api}/repos/libretro-thumbnails/{repo}/git/trees"
        root = json.loads(fetch(f"{endpoint}/master"))
        boxarts = next((entry for entry in root["tree"] if entry["path"] == "Named_Boxarts"), None)
        if not boxarts:
            continue
        tree = json.loads(fetch(f"{endpoint}/{boxarts['sha']}"))
        revision = root["sha"]
        if tree.get("truncated"):
            raise ValueError(f"Incomplete catalog for {repo}")
        for entry in tree["tree"]:
            path = f"Named_Boxarts/{entry['path']}"
            if (entry["type"] != "blob" or entry.get("mode") == "120000"
                    or not path.endswith(".png")):
                continue
            name = Path(path).stem
            tags = re.findall(r"\(([^()]*)\)", name)
            title = re.sub(r"(?:\s+\([^()]*\))+$", "", name)
            area = frozenset().union(*(regions(tag) for tag in tags))
            url = f"{raw}/libretro-thumbnails/{repo}/{revision}/{quote(path)}"
            candidate = (url, area)
            by_title[key(title)].add(candidate)
            for match in SERIAL.finditer(name):
                by_serial["".join(match.groups()).upper()].add(candidate)
    return by_title, by_serial



def vgs_catalog(platform, sources):
    slug = {"XBOX 360": "x360"}.get(platform, platform.lower())
    by_title = defaultdict(set)
    by_serial = defaultdict(set)
    for source, index in sources:
        for shard in index["shards"]:
            if shard["platform"] != slug:
                continue
            data = fetch(urljoin(source, shard["path"]))
            if hashlib.sha256(data).hexdigest() != shard["sha256"]:
                raise ValueError(f"Catalog checksum mismatch for {slug}")
            for game in json.loads(data)["games"]:
                for release in game["releases"]:
                    if release["edition"] != "std":
                        continue
                    fronts = [
                        rendition
                        for asset in release["assets"]
                        if asset["category"] == "front" and not asset.get("flags")
                        for rendition in asset["renditions"].values()
                        if rendition.get("path")
                    ]
                    if not fronts:
                        continue
                    best = max(fronts, key=lambda image: (image["w"] * image["h"], image["bytes"]))
                    area = regions(release["region"].replace("ntsc-u", "us").replace("ntsc-j", "jp"))
                    candidate = (urljoin(source, quote(best["path"])), frozenset(area))
                    by_title[key(game["title"])].add(candidate)
                    for serial in release["serials"]:
                        match = SERIAL.fullmatch(serial)
                        if match:
                            by_serial["".join(match.groups()).upper()].add(candidate)
    return by_title, by_serial


def choose(fields, by_title, by_serial):
    if re.search(r"\b(?:DLC|update|patch|add-on|theme|demo)\b",
                 fields.get("Content Notes", ""), re.I):
        return "skipped-content", ""
    title = fields.get("Title", "")
    if not title:
        return "missing-title", ""
    serial = SERIAL.search(fields.get("Title ID", ""))
    candidates = by_serial.get("".join(serial.groups()).upper()) if serial else None
    if candidates and len(candidates) == 1:
        return "matched", next(iter(candidates))[0]
    if not candidates:
        candidates = by_title.get(key(title), set())
    # Prefer matching regions, then worldwide or unlabelled covers.
    wanted = regions(fields.get("Region", "")) - {"world"}
    ranked = defaultdict(set)
    for url, area in candidates:
        if wanted & area:
            ranked[0].add(url)
        elif not area or "world" in area:
            ranked[1].add(url)
        elif not wanted:
            ranked[2].add(url)
    if not ranked:
        return ("region-mismatch" if candidates else "missing-cover"), ""
    best = sorted(ranked[min(ranked)])
    return ("matched", best[0]) if len(best) == 1 else ("ambiguous", " | ".join(best))


def pixel_count(data):
    if len(data) < 24 or not data.startswith(PNG) or data[12:16] != b"IHDR":
        return 0
    width, height = struct.unpack(">II", data[16:24])
    return width * height


def read_cover(url):
    data = fetch(url)
    if not data.startswith(PNG):
        converter = shutil.which("sips")
        if not converter:
            raise ValueError("Non-PNG covers require sips")
        with TemporaryDirectory() as directory:
            original = Path(directory) / "source"
            converted = Path(directory) / "cover.png"
            original.write_bytes(data)
            result = subprocess.run([converter, "-s", "format", "png", str(original),
                                     "--out", str(converted)], capture_output=True)
            if result.returncode or not converted.is_file():
                raise ValueError("Source could not be converted to PNG")
            data = converted.read_bytes()
    if not data.startswith(PNG) or not data.endswith(b"IEND\xaeB`\x82"):
        raise ValueError("Source did not return a complete PNG")
    return data


def download(urls, destinations, upgrade, replace):
    best = b""
    first_error = None
    for url in urls:
        try:
            data = read_cover(url)
            if pixel_count(data) > pixel_count(best):
                best, source = data, url
        except (OSError, ValueError) as exc:
            if first_error is None:
                first_error = exc
    if not best:
        raise first_error or ValueError("No valid cover image")
    results = {}
    for path in destinations:
        try:
            if path.is_symlink():
                results[path] = "existing"
                continue
            replacing = (upgrade or replace) and path.is_file()
            if replacing and not replace and pixel_count(path.read_bytes()) >= pixel_count(best):
                results[path] = "existing"
                continue
            with NamedTemporaryFile(dir=path.parent, prefix=".cover-", delete=False) as temp:
                temp_path = Path(temp.name)
                try:
                    temp.write(best)
                    temp.close()
                    if replacing:
                        os.replace(temp_path, path)
                    else:
                        os.link(temp_path, path)
                finally:
                    temp_path.unlink(missing_ok=True)
            results[path] = ("replaced" if replace else "upgraded") if replacing else "downloaded"
        except FileExistsError:
            results[path] = "existing"
        except OSError as error:
            results[path] = f"write-error: {error}"
    return results, source


def main():
    parser = argparse.ArgumentParser(description="Match front covers for game README placeholders.")
    parser.add_argument("root", type=Path, help="Root directory containing game metadata files")
    parser.add_argument("--apply", action="store_true", help="Save matched PNGs beside each README")
    update_options = parser.add_mutually_exclusive_group()
    update_options.add_argument("--replace", action="store_true", help="Use a single manually verified cover per folder from --cover-map regardless of dimensions")
    update_options.add_argument("--upgrade", action="store_true", help="Replace existing covers with larger verified candidates from --cover-map")
    parser.add_argument("--jobs", type=int, default=8, help="Maximum simultaneous downloads")
    parser.add_argument("--report", type=Path, help="Write a CSV report")
    parser.add_argument("--platform", type=str.upper, action="append", help="Filter by the Platform field (repeatable)")
    parser.add_argument("--metadata-file", default="README.md", help="Game metadata filename")
    parser.add_argument("--title-prefix", help="Only process titles starting with these words")
    parser.add_argument("--cover-map", type=Path, help="CSV with folder and cover_url columns")
    parser.add_argument("--vgs-source", action="append", default=[],
                        help="URL of a VideoGameShelf source index (repeatable)")
    parser.add_argument("--vgs-only", action="store_true", help="Use only supplied VideoGameShelf catalogs")
    parser.add_argument("--api-base", default="https://api.github.com")
    parser.add_argument("--raw-base", default="https://raw.githubusercontent.com")
    args = parser.parse_args()
    if args.vgs_only and not args.vgs_source:
        parser.error("--vgs-only requires --vgs-source")
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    if args.replace and not args.cover_map:
        parser.error("--replace requires --cover-map")
    if not args.root.is_dir():
        parser.error(f"Directory not found: {args.root}")
    prefix = key(args.title_prefix or "")
    rows = []
    jobs = defaultdict(list)
    if Path(args.metadata_file).name != args.metadata_file:
        parser.error("--metadata-file expects a filename")
    overrides = defaultdict(list)
    if args.cover_map:
        with args.cover_map.open(encoding="utf-8", newline="") as source:
            reader = csv.DictReader(source)
            if not {"folder", "cover_url"}.issubset(reader.fieldnames or ()):
                parser.error("--cover-map requires folder and cover_url columns")
            for row in reader:
                if row["cover_url"] and row["cover_url"] not in overrides[row["folder"]]:
                    overrides[row["folder"]].append(row["cover_url"])
    if args.replace and any(len(urls) != 1 for urls in overrides.values()):
        parser.error("--replace requires a single cover URL per mapped folder")
    grouped = defaultdict(dict)
    for path in sorted(args.root.rglob(args.metadata_file)):
        if not path.is_file():
            continue
        fields = dict(re.findall(r"^- ([^:\n]+):[ \t]*([^\n]*)",
                                 path.read_text(encoding="utf-8"), re.M))
        platform = fields.get("Platform", "").strip().upper()
        title = fields.get("Title", "")
        if (platform and title and
                (not args.platform or platform in args.platform) and
                key(title)[:len(prefix)] == prefix):
            grouped[platform][path] = fields
    vgs_sources = []
    source_failed = False
    for source in args.vgs_source:
        try:
            index = json.loads(fetch(source))
            if index.get("schema") != "vgs-source/2":
                raise ValueError("Unsupported VideoGameShelf source index")
            vgs_sources.append((source, index))
        except (OSError, ValueError) as exc:
            source_failed = True
            print(f"{source}: {exc}", file=sys.stderr)
    for platform, readmes in grouped.items():
        print(f"{platform}: {len(readmes)} placeholders", file=sys.stderr, flush=True)
        pending = [path for path in readmes
                   if not (path.parent / "cover.png").exists()
                   and str(path.parent.relative_to(args.root)) not in overrides]
        error = "catalog-error" if source_failed else ""
        vgs_title, vgs_serial = {}, {}
        if pending and vgs_sources:
            try:
                vgs_title, vgs_serial = vgs_catalog(platform, vgs_sources)
            except (OSError, ValueError, KeyError) as exc:
                error = "catalog-error"
                print(f"{platform} VideoGameShelf: {exc}", file=sys.stderr)
        by_title, by_serial = {}, {}
        if pending and not args.vgs_only and CATALOGS.get(platform):
            try:
                by_title, by_serial = catalog(CATALOGS[platform], args.api_base, args.raw_base)
            except (OSError, ValueError, KeyError) as exc:
                error = "catalog-error"
                print(f"{platform}: {exc}", file=sys.stderr)
        for readme, fields in readmes.items():
            path = readme.parent / "cover.png"
            folder = str(readme.parent.relative_to(args.root))
            if folder in overrides and not path.is_symlink() and (args.upgrade or args.replace or not path.exists()):
                status, url = "matched", " | ".join(overrides[folder])
            elif path.exists() or path.is_symlink():
                status, url = "existing", ""
            else:
                status, url = choose(fields, vgs_title, vgs_serial)
                if status not in {"matched", "skipped-content"} and not args.vgs_only:
                    fallback, fallback_url = choose(fields, by_title, by_serial)
                    if fallback == "matched" or status == "missing-cover":
                        status, url = fallback, fallback_url
                if error and status == "missing-cover":
                    status = error
            row = [platform, folder, fields.get("Title", ""), status, url]
            rows.append(row)
            if args.apply and status == "matched":
                jobs[tuple(overrides[folder]) if folder in overrides else (url,)].append((path, row))
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        downloads = {
            pool.submit(download, urls, [path for path, _ in items], args.upgrade, args.replace): items
            for urls, items in jobs.items()
        }
        for count, task in enumerate(as_completed(downloads), 1):
            items = downloads[task]
            try:
                results, source = task.result()
                for path, row in items:
                    row[3] = results[path]
                    if row[3] in {"downloaded", "upgraded", "replaced"}:
                        row[4] = source
            except (OSError, ValueError) as exc:
                for _, row in items:
                    row[3] = f"download-error: {exc}"
            if count % 25 == 0 or count == len(jobs):
                print(f"Processed {count}/{len(jobs)} cover requests", file=sys.stderr, flush=True)
    if args.report:
        with args.report.open("w", encoding="utf-8", newline="") as output:
            writer = csv.writer(output)
            writer.writerow(("platform", "folder", "title", "status", "cover_url"))
            writer.writerows(rows)
    counts = Counter(row[3].split(":", 1)[0] for row in rows)
    print(f"{len(rows)} placeholders")
    for status, count in sorted(counts.items()):
        print(f"{status}: {count}")
    return int(any(status.endswith("-error") for status in counts))


if __name__ == "__main__":
    sys.exit(main())
PY
