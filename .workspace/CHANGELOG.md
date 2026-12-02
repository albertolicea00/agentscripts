# Changelog

Repo-level changes only — structure, tooling, Makefiles, AGENTS, docs.
**Notebook changes → `notebooks/CHANGELOG.md`. Script changes → `scripts/CHANGELOG.md`.**

Format: `Added | Changed | Fixed | Removed` under each date.

---

## 2026-11-28

- Added: `docs/doodleshooter-release.md` — document tag-triggered and manual builds for the Windows ZIP, signed Android APK, and universal macOS DMG.

## 2026-11-20

- Changed: `README.md` — documented optional, disabled-by-default `rclone` integration for persistent Google Drive access on Colab SSH (requires explicit user permission and can be disabled anytime).

## 2026-11-15

- Changed: `docs/colab-limits.md` — documented Colab SSH bridge `exit 255` drops, single-collection retry pattern (avoiding skipping unfinished items), and Archive.org per-item throttling vs Colab network speed.
- Added: `docs/colab-limits.md` — documented observed Google Colab account plan (`0.00 compute units`, Free tier), VM lifetime/idle timeout behavior, dynamic reset policies, and `colab-archive-dl.sh` operational notes.

## 2026-11-14

- Changed: `AGENTS.md` — added general rule to schedule 5-minute progress check-ins (progress, speed, ETA) for long-running background tasks.
- Changed: `README.md` — add `albertolicea00/agentsconfig` to Related repos.
- Changed: `README.md` — expanded Colab CLI SSH documentation with installation, Ed25519 key requirement, `drivemount` workflow, single-SSH-session limit, and Archive.org HTTPS vs torrent notes.

## 2026-11-13

- Changed: `README.md` — documented official Colab CLI `ssh` subcommand usage, `ProxyCommand` integration, and `~/.ssh/config` setup.

## 2026-11-11

- Changed: `AGENTS.md` — clarify that co-author attribution is mandatory, while each identity applies only to the assistant that actually contributed.

- Changed: `AGENTS.md` — require English for repository content and commit messages, and require AI-assisted commits to identify the actual contributing assistant with its verified co-author trailer (Codex: `Codex <noreply@openai.com>`); forbid attribution to another assistant or invented or unverified identities.

- Added: root `Makefile` forwarding target `open-archive-torrents`.

## 2026-10-09

- Changed: `AGENTS.md` commit attribution guidelines updated to use `gemini-code-assist-user` and forbid `<antigravity@google.com>`.
- Added: root Makefile forwarding targets for `open-colab-connect`, `setup-colab`, `connect-colab`, and `run-colab`.
- Changed: root `README.md` updated with Colab Connect commands and documentation.

## 2026-10-06

- Changed: migrated to `notebooks/` + `scripts/` two-area structure (`src/` and `sync/` removed)
- Added: hierarchical Makefile system — root delegates to `notebooks/Makefile` and `scripts/Makefile`
- Added: scoped `.gitignore` files per area (`notebooks/`, `scripts/`)
- Added: `scripts/.sync-vps/` — VPS rsync sync tooling
- Added: `AGENTS.md`, `README.md` rewritten for new structure
- Added: three-changelog system (`notebooks/CHANGELOG.md`, `scripts/CHANGELOG.md`, root)
