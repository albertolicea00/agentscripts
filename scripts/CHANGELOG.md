# Scripts Changelog

Tracks every script added, changed, or fixed under `scripts/`.
**Do not put repo-level or notebooks changes here.**

Format: `Added | Changed | Fixed | Removed` under each date.

---

## 2026-12-04

- Added: `scripts/windows/optimize-headless-minipc.ps1` — PowerShell tuning for a headless Windows mini PC used over RDP: High performance power plan, Fast Startup off, Ethernet NIC power saving off (EEE, ULP, K1, reduce-speed, OS power-off; Intel I219-V tested) with Wake-on-LAN on, RDP hardware GPU/AVC444/~60 fps policies, and disconnected RDP sessions kept alive. Non-overwriting backups and a `-Revert` switch.
- Changed: `scripts/README.md` — documented the new `windows/` category (PowerShell, run directly from an elevated shell; not covered by `make run-*` auto-discovery).
- Added: `scripts/downloads/dl-game-art.py` — gap-pass flags `--alt-names` (cleaned title variants), `--relaxed` (any static portrait grid / hero at least the min widths), `--eshop-by-name` (Switch eShop banner by normalized name for non-Switch games) and `--alias-map CSV` (`title,sgdb_id_or_search_term` overrides).
- Changed: `scripts/README.md` — documented the `dl-game-art.py` gap-pass flags.

## 2026-12-03

- Changed: `scripts/downloads/dl-game-art.py` — `--workers N` processes games in parallel threads (shared stats and missing report under a lock).
- Fixed: `scripts/downloads/dl-game-art.py` — treat empty or non-JSON SteamGridDB responses as "not found" instead of crashing the batch.
- Fixed: `scripts/downloads/dl-game-art.py` — retry dropped connections (`RemoteDisconnected`, resets, timeouts) up to 4 times with backoff and treat search/listing network failures as "not found" so one bad request no longer aborts a long batch.
- Added: `scripts/downloads/dl-game-art.py` — download high-res `cover.png` (SteamGridDB grids) and `banner.png` (Switch eShop art via blawar/titledb, SteamGridDB heroes otherwise) for game catalog folders; skips images already large enough, downscales oversized art, reports games without art.
- Changed: `scripts/README.md` — documented `scripts/downloads/dl-game-art.py` (`make run-dl-game-art`).

## 2026-12-01

- Changed: `scripts/downloads/dl-game-covers.sh` — fetch smaller pinned box-art indexes download independent covers in parallel, and accept VideoGameShelf front-cover catalogs.

- Added: `scripts/downloads/dl-game-covers.sh` — match Libretro box art against game placeholders, preview matches in CSV, and download covers in batches with platform and title-prefix filters and optional CSV cover overrides and resolution-based upgrades and manually verified replacements.

## 2026-11-25

- Changed: `scripts/utils/colab-gh-release-upload.sh` — added persistent per-chunk checkpointing to a hidden temporary GitHub Draft Release (auto-cleaned on completion), automatic Colab staging directory re-initialization after VM resets, and reduced `rsync --timeout` to 60s.
- Added: `scripts/utils/colab-gh-release-upload.sh` — resumable GitHub Release uploader via Google Colab CLI SSH (chunked `rsync --partial --inplace`, per-part and full SHA-256 verification, and fast datacenter upload to GitHub Releases).
- Changed: `scripts/README.md` — documented `scripts/utils/colab-gh-release-upload.sh` (`make run-colab-gh-release-upload`).

## 2026-11-24

- Fixed: `scripts/utils/gh-release-upload-resilient.sh` — handle transient `api.github.com` disconnects gracefully inside the retry loop instead of aborting on `gh api` errors during pre-upload asset inspection/cleanup.

## 2026-11-23

- Fixed: `scripts/utils/gh-release-upload-resilient.sh` — read piped `gh api` JSON via `python3 -c` instead of `python3 - <<'PY'` so stdin is not consumed by the heredoc.
- Added: `scripts/utils/gh-release-upload-resilient.sh` — sequential GitHub Release asset uploader hardened for slow/unstable connections (`curl --http1.1`, keepalive, stall detection, partial `starter` asset cleanup, retries with backoff, status file output, and post-upload size verification).
- Changed: `scripts/README.md` — documented `scripts/utils/gh-release-upload-resilient.sh` (`make run-gh-release-upload-resilient`).

## 2026-11-21

- Added: `scripts/utils/colab-godot-build.sh` — clone any Godot Git repository on Google Colab via CLI SSH, export debug/release Android (`.apk`), Windows (`.exe`), or Linux builds, verify SHA-256 checksums, copy outputs to Google Drive, flush FUSE (`drive.flush_and_unmount()`), and stop the session.
- Changed: `scripts/README.md` — documented `scripts/utils/colab-godot-build.sh` (`make run-colab-godot-build`).

## 2026-11-20

- Fixed: `scripts/utils/colab-rclone.sh` — restored executable file mode (`100755`) in Git for macOS/Linux direct execution.
- Added: `scripts/utils/colab-rclone.sh` — optional, disabled-by-default helper to configure (`--enable`) or remove (`--disable`) `rclone` Google Drive access on an active Colab SSH VM with explicit user permission (`ENABLE_COLAB_RCLONE=1` / `--enable` + interactive `YES` confirmation).
- Changed: `scripts/README.md` — documented `scripts/utils/colab-rclone.sh` (`make run-colab-rclone`).

## 2026-11-14

- Fixed: `scripts/downloads/colab-archive-dl.sh` — added 3x aria2c retry with backoff for transient Archive.org HTTP 500 errors and per-file failure isolation so one bad file does not abort the batch.
- Fixed: `scripts/downloads/colab-archive-dl.sh` — added SSH `ServerAliveInterval=30` keepalives and chunked Drive copy progress output to prevent WebSocket/SSH timeouts during multi-GiB Drive copies.
- Fixed: `scripts/downloads/colab-archive-dl.sh` — use `RawConfigParser` when reading `~/.config/internetarchive/ia.ini` so URL-encoded `%` characters in Archive.org cookies do not trigger interpolation errors.
- Changed: `scripts/downloads/colab-archive-dl.sh` — added multi-format support (`.iso`, `.zip`, `.pkg`, `.7z`, `.chd`, `.rar`), `--filter`/`--exclude`/`--max-gb`/`--list` flags, Archive.org login cookie support (`--cookie`, `ARCHIVE_COOKIE`, or `~/.config/internetarchive/ia.ini`), automatic local `/content/` cleanup after Drive SHA-1 verification, and direct-to-Drive fallback for files larger than Colab local storage.
- Added: `scripts/downloads/colab-archive-dl.sh` — download Archive.org `.iso` files to Google Drive via Colab CLI SSH (`aria2c` HTTPS `--split=8` + SHA-1 verification).

## 2026-10-09

- Added: `scripts/downloads/dl-romsfun-batch.sh` — download retro/PSP ROMs from romsfun.com in batch with Cloudflare bypass, dynamic CDN token resolution & resume.
- Added: `scripts/.colab-connect/` — Google Colab SSH bridge and remote execution tooling (`setup.sh`, `connect.sh`, `run.sh` via Cloudflare Tunnel).
- Changed: `scripts/Makefile` — added `setup-colab`, `connect-colab`, and `run-colab` targets.
- Changed: `scripts/.gitignore` — ignore `.colab-connect/.env`.

## 2026-10-06

- Added: `scripts/downloads/dl-tubi.sh` — downloads Tubi progressive MP4 from M3U8 Detector JSON export. Dedupes repeated segment URLs (single file, not real HLS).
- Added: `scripts/downloads/hls-local.sh` — downloads HLS or direct-video streams from M3U8 Detector JSON locally. Requires `curl` and `ffmpeg`.
- Added: `scripts/.sync-vps/` — VPS ↔ local rsync sync scripts (pull.sh / push.sh over SSH).
