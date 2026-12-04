#!/usr/bin/env python3
# Download high-res cover (portrait) and banner (landscape) art for game catalog folders (Switch via titledb + SteamGridDB, PS4 via SteamGridDB)
"""
Walks one or more platform folders. Each game folder must contain a README.md with
`- Title:` and optionally `- Title ID:` / `- Platform:` lines. Writes `cover.png`
(portrait box art) and `banner.png` (landscape art) next to the README.

Sources:
  - Switch banners: blawar/titledb `bannerUrl` (official eShop art, 1920x1080), matched by Title ID.
  - Covers (all platforms) and non-Switch banners: SteamGridDB API v2 (needs a free API key).

API key: env SGDB_API_KEY or a file (default ~/.config/steamgriddb/key). Without a key,
only titledb banners are fetched.

Usage:
  dl-game-art.py <platform_dir> [more dirs] [--only cover|banner|both] [--workers 4] [--min-cover-width 600]
                 [--min-banner-width 1280] [--force] [--dry-run] [--limit N] [--report out.csv]
                 [--alt-names] [--relaxed] [--eshop-by-name] [--alias-map aliases.csv]

Gap-pass flags (use after a normal run + retry, on the games the report lists):
  --alt-names       also search cleaned variants of the title (edition/disc noise stripped).
  --relaxed         accept any static portrait grid / hero at least --min-cover-width /
                    --min-banner-width wide instead of only 600x900 / 660x930 grids.
  --eshop-by-name   for non-Switch games, borrow the official Switch eShop banner from titledb,
                    matched on the normalized game name.
  --alias-map CSV   rows `title,sgdb_id_or_search_term` (header optional); a number forces that
                    SteamGridDB game ID, text replaces the search term. Matched on normalized title.
"""

import argparse
import csv
import io
import json
import os
import re
import sys
import time
import threading
import unicodedata
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen

try:
    from PIL import Image
except ImportError:
    sys.exit("Pillow is required: python3 -m pip install pillow")

UA = "agentscripts-game-art/1.0"
SGDB = "https://www.steamgriddb.com/api/v2"
TITLEDB_URL = "https://raw.githubusercontent.com/blawar/titledb/master/US.en.json"
CACHE = Path(os.environ.get("GAME_ART_CACHE", Path.home() / ".cache" / "game-art"))


def http(url, headers=None, retries=4):
    req = Request(url, headers={"User-Agent": UA, **(headers or {})})
    for attempt in range(retries + 1):
        try:
            with urlopen(req, timeout=40) as r:
                return r.read()
        except HTTPError as e:
            if e.code in (404, 401, 403) or attempt == retries:
                raise
        except (URLError, OSError):  # includes RemoteDisconnected, resets, timeouts
            if attempt == retries:
                raise
        time.sleep(2 * (attempt + 1))


def norm(t):
    t = t.replace("™", "").replace("®", "").replace("’", "'")
    t = unicodedata.normalize("NFKD", t).encode("ascii", "ignore").decode().lower()
    t = re.sub(r"^(.*?), (the|a)\b", r"\2 \1", t)
    t = re.sub(r"['`]", "", t).replace("&", " and ")
    t = re.sub(r"[^a-z0-9+]+", " ", t)
    roman = {"ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6"}
    return " ".join(roman.get(w, w) for w in t.split() if w not in ("the", "a"))


NOISE = re.compile(
    r"\b(goty|game of the year|ultimate|definitive|complete|deluxe|remastered|hd|special edition|"
    r"platinum|greatest hits|disc \d|dvd ?\d)\b", re.I)


def alt_names(title):
    """Cleaned variants of a title to try when the exact one finds nothing."""
    out = []
    t = re.sub(r"\s*[\[(][^\])]*[\])]", "", title)  # [DVD2], (EU) ...
    for v in (t, NOISE.sub("", t), re.sub(r"\s*[-:]\s+.*$", "", t), t.replace(" - ", ": ")):
        v = re.sub(r"\s+", " ", v).strip(" -:")
        if v and v != title and v not in out:
            out.append(v)
    return out


def load_aliases(path):
    aliases = {}
    with open(path, newline="", encoding="utf-8") as fh:
        for row in csv.reader(fh):
            if len(row) >= 2 and row[0].strip().lower() != "title":
                aliases[norm(row[0])] = row[1].strip()
    return aliases


def readme_fields(folder):
    text = (folder / "README.md").read_text(encoding="utf-8", errors="replace")
    def field(name):
        m = re.search(rf"^- {name}: (.+)$", text, re.M)
        v = m.group(1).strip() if m else ""
        return "" if v.lower().startswith("not specified") else v
    title = field("Title") or re.sub(r"( \[[^\]]*\])+$", "", folder.name)
    return title, field("Title ID").split()[0] if field("Title ID") else "", field("Platform")


def image_width(path):
    try:
        with Image.open(path) as im:
            return im.width
    except Exception:
        return 0


def save_png(data, dest, dry, max_width=0):
    with Image.open(io.BytesIO(data)) as im:
        im = im.convert("RGBA" if im.mode in ("RGBA", "LA", "P") else "RGB")
        if max_width and im.width > max_width:
            im = im.resize((max_width, round(im.height * max_width / im.width)), Image.LANCZOS)
        if not dry:
            im.save(dest, "PNG", optimize=True)
        return im.size


class TitleDB:
    def __init__(self):
        self.by_id = {}
        self.by_name = {}
        path = CACHE / "titledb-US.en.json"
        if not path.exists() or time.time() - path.stat().st_mtime > 7 * 86400:
            CACHE.mkdir(parents=True, exist_ok=True)
            print("Downloading titledb (US.en.json)...", flush=True)
            path.write_bytes(http(TITLEDB_URL))
        for rec in json.loads(path.read_text(encoding="utf-8")).values():
            tid = (rec.get("id") or "").upper()
            if tid and rec.get("bannerUrl"):
                self.by_id.setdefault(tid, rec)
                if rec.get("name"):
                    self.by_name.setdefault(norm(rec["name"]), rec["bannerUrl"])

    def banner_by_name(self, title):
        return self.by_name.get(norm(title))

    def banner(self, title_id):
        tid = (title_id or "").upper()
        if not re.fullmatch(r"[0-9A-F]{16}", tid):
            return None
        base = tid[:-3] + "000"  # update/DLC IDs map to the base game
        rec = self.by_id.get(tid) or self.by_id.get(base)
        return rec.get("bannerUrl") if rec else None


class SteamGridDB:
    def __init__(self, key):
        self.h = {"Authorization": f"Bearer {key}"}
        self.cache = {}

    def get(self, path):
        try:
            return json.loads(http(f"{SGDB}{path}", self.h)).get("data") or []
        except ValueError:  # empty or non-JSON body
            return []

    def game_id(self, title, alt=False, alias=None):
        n = norm(title)
        ck = (n, alt, alias)
        if ck in self.cache:
            return self.cache[ck]
        if alias and alias.isdigit():
            self.cache[ck] = int(alias)
            return int(alias)
        gid = None
        terms = [alias] if alias else [title, re.sub(r"\s+-\s+.*$", "", title)]
        if alt and not alias:
            terms += alt_names(title)
        for term in terms:
            try:
                results = self.get(f"/search/autocomplete/{quote(term)}")
            except (HTTPError, URLError, OSError):
                results = []
            exact = [g for g in results if norm(g.get("name", "")) == n]
            pick = exact[0] if exact else (results[0] if results and norm(results[0]["name"]).startswith(n.split()[0]) else None)
            if pick:
                gid = pick["id"]
                break
        self.cache[ck] = gid
        return gid

    def best(self, kind, gid, params, min_width=0, portrait=None):
        try:
            items = self.get(f"/{kind}/game/{gid}?{params}")
        except (HTTPError, URLError, OSError):
            return None
        items = [i for i in items if not i.get("nsfw") and not i.get("humor")]
        if min_width:
            items = [i for i in items if i.get("width", 0) >= min_width]
        if portrait is not None:
            items = [i for i in items if (i.get("height", 0) > i.get("width", 0)) == portrait]
        items.sort(key=lambda i: (i.get("score", 0), i.get("width", 0)), reverse=True)
        return items[0]["url"] if items else None


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[1] if __doc__ else "")
    ap.add_argument("dirs", nargs="+", help="Platform folders containing game folders")
    ap.add_argument("--only", choices=["cover", "banner", "both"], default="both")
    ap.add_argument("--min-cover-width", type=int, default=600, help="Replace existing covers narrower than this")
    ap.add_argument("--min-banner-width", type=int, default=1280, help="Replace existing banners narrower than this")
    ap.add_argument("--force", action="store_true", help="Replace existing images regardless of size")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--report", help="CSV path for games without art")
    ap.add_argument("--key-file", default=str(Path.home() / ".config" / "steamgriddb" / "key"))
    ap.add_argument("--max-cover-width", type=int, default=660, help="Downscale covers wider than this (0 = keep original)")
    ap.add_argument("--max-banner-width", type=int, default=1920, help="Downscale banners wider than this (0 = keep original)")
    ap.add_argument("--workers", type=int, default=1, help="Games processed in parallel (default 1)")
    ap.add_argument("--alt-names", action="store_true", help="Gap pass: also search cleaned title variants")
    ap.add_argument("--relaxed", action="store_true", help="Gap pass: accept any static portrait grid / hero >= the min widths")
    ap.add_argument("--eshop-by-name", action="store_true", help="Gap pass: use the Switch eShop banner matched by game name for non-Switch games")
    ap.add_argument("--alias-map", help="CSV `title,sgdb_id_or_search_term` overriding the search per title")
    ap.add_argument("--delay", type=float, default=0.3, help="Seconds between API calls")
    a = ap.parse_args()

    key = os.environ.get("SGDB_API_KEY") or (Path(a.key_file).read_text().strip() if Path(a.key_file).exists() else "")
    sgdb = SteamGridDB(key) if key else None
    if not sgdb:
        print("No SteamGridDB key found: covers and non-Switch banners will be skipped.", flush=True)
    aliases = load_aliases(a.alias_map) if a.alias_map else {}
    missing, stats = [], {"cover": 0, "banner": 0, "skipped": 0}

    folders = []
    for d in a.dirs:
        p = Path(d).expanduser()
        if not p.is_dir():
            sys.exit(f"Not a folder: {p}")
        folders += sorted(f for f in p.iterdir() if (f / "README.md").is_file())
    if a.limit:
        folders = folders[: a.limit]

    needs_titledb = a.only in ("both", "banner") and (a.eshop_by_name or any(
        "SWITCH" in f.parent.name.upper() for f in folders))
    tdb = TitleDB() if needs_titledb else None
    lock = threading.Lock()

    def process(i, f):
        title, tid, platform = readme_fields(f)
        is_switch = "switch" in platform.lower() or "SWITCH" in f.parent.name.upper()
        status, miss, done, skipped = [], [], {"cover": 0, "banner": 0}, 0
        for kind in (["cover", "banner"] if a.only == "both" else [a.only]):
            dest = f / f"{kind}.png"
            minw = a.min_cover_width if kind == "cover" else a.min_banner_width
            if dest.exists() and not a.force and image_width(dest) >= minw:
                skipped += 1
                continue
            url = None
            if kind == "banner" and is_switch and tdb:
                url = tdb.banner(tid)
            if not url and sgdb:
                gid = sgdb.game_id(title, a.alt_names, aliases.get(norm(title)))
                time.sleep(a.delay)
                if gid:
                    mime = "types=static&mimes=image/png,image/jpeg"
                    if kind == "cover":
                        if a.relaxed:
                            url = sgdb.best("grids", gid, mime, a.min_cover_width, portrait=True)
                        else:
                            url = sgdb.best("grids", gid, "dimensions=600x900,660x930&" + mime)
                    else:
                        url = sgdb.best("heroes", gid, mime, a.min_banner_width if a.relaxed else 0)
                    time.sleep(a.delay)
            if not url and kind == "banner" and a.eshop_by_name and tdb and not is_switch:
                url = tdb.banner_by_name(title)
            if not url:
                miss.append((f.parent.name, f.name, kind, title, tid))
                status.append(f"{kind}: not found")
                continue
            try:
                w, h = save_png(http(url), dest, a.dry_run,
                                a.max_cover_width if kind == "cover" else a.max_banner_width)
                done[kind] += 1
                status.append(f"{kind}: {w}x{h}")
            except Exception as e:  # noqa: BLE001
                miss.append((f.parent.name, f.name, kind, title, f"error: {e}"))
                status.append(f"{kind}: error")
        with lock:
            missing.extend(miss)
            stats["skipped"] += skipped
            stats["cover"] += done["cover"]
            stats["banner"] += done["banner"]
            if status:
                print(f"[{i}/{len(folders)}] {f.name[:60]} -> {', '.join(status)}", flush=True)

    with ThreadPoolExecutor(max_workers=max(1, a.workers)) as pool:
        futures = [pool.submit(process, i, f) for i, f in enumerate(folders, 1)]
        for fut in as_completed(futures):
            fut.result()

    print(f"\nDone. covers={stats['cover']} banners={stats['banner']} already-ok={stats['skipped']} missing={len(missing)}")
    if a.report and missing:
        with open(a.report, "w", newline="", encoding="utf-8") as fh:
            w = csv.writer(fh)
            w.writerow(["platform_folder", "game_folder", "kind", "title", "title_id_or_error"])
            w.writerows(missing)
        print(f"Missing list: {a.report}")


if __name__ == "__main__":
    main()
