# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

### Added

- `DEVELOPERS.md`: layout, build, tests, release steps, the pinned Odin toolchain with its SHA-256, and the offline rebuild command.

### Changed

- README: install and the trust warning now come first, plus a known-limits section; developer material moved to `DEVELOPERS.md`.
- `DEVELOPERS.md`: records the verified build on Linux Mint 22.3 with real clang 18.1.3, and that a failing `sudo` shim breaks `deb-get`.

## 0.4.0 (2026-08-24)

### Added

- Background details refresh: short-lived `debtui --refresh-cache` helper
  paced via `~/.cache/debtui/refresh-state.json`. Installed packages (24h)
  go first; other packages (7-day) follow under a GitHub-show budget.
- `--refresh-cache` runs one helper chunk and exits (also used internally).

### Changed

- Startup and **f** no longer block on `deb-get show` for the catalog; the TUI
  rehydrates JSON when the helper finishes a chunk.
- **u** marks updates already known from cache and kicks the helper if
  installed details are still stale (no blocking scan).
- Version **0.4.0**.

## 0.3.3 (2026-08-16)

### Fixed

- Do not treat deb-get `WARNING! Cached file /var/cache/deb-get/...` lines as
  packages in the left list (only Debian-style names are kept).
- Avoid the slow `deb-get list` path when `/var/cache/deb-get/supported.list`
  is missing: use `--include-unsupported` so startup does not `validate_deb`
  every package (~10s × list + installed).
- Always list with `--include-unsupported` so a stale `supported_apps.list`
  cannot hide packages already in the local manifest. Upstream additions
  still require `deb-get update` first; then startup or **f** reloads them.

### Changed

- Version **0.3.3**.

## 0.3.2 (2026-08-05)

### Fixed

- Surface initial deb-get failure in Recent Operations (not only on exit).
- Close help during apply / update scan so sudo prompt and progress stay visible.
- Keep pending marks for packages that fail install/remove/update (retry-friendly).
- Free deb-get command output, package-name lists, and details-cache string fields.
- Reset temp allocator each main-loop iteration; password mask uses a stack buffer.

### Changed

- UTF-8 throughout: multi-byte keyboard input, rune-aware wrap/truncate for details and RO,
  and Unicode passwords (mask counts runes, backspace deletes one scalar).
- Panel headers underlined; app title **debtui** is bold.
- Version **0.3.2**.

## 0.3.1 (2026-08-04)

### Added

- Full-height help (`?`): uses the entire right column (package details + Recent Operations); RO is restored when help is closed.

### Changed

- Documentation and help aligned with 0.3.x behavior (keys, dpkg prerequisite, quit-with-pending, Updater field).
- Exit summary reports pending work as `install/update` and `remove`.
- Removed unused full-screen process-result helper (output lives in Recent Operations).
- Version **0.3.1**.

## 0.3.0 (2026-08-04)

### Added

- Package **update** detection for installed deb-get packages (`Installed` vs `Published`, via `dpkg --compare-versions`).
- Session-only `update_available` flags; passive Recent Operations hint: `updates are available. Press u to mark all updates`.
- **`u`**: scan installed packages (cache missing or ≥ 24 hours old), progress `scanning n of m for updates`, mark updates as **`[↑]`** / `marked for update:`.
- **Esc** during update scan cancels remaining fetches and keeps partial marks.
- Space on installed packages: clear update mark first, then toggle remove (remove wins over update).
- Apply path reports **`updated:`** for upgrades vs **`installed:`** for new installs.
- Chunked package-details loading (startup and on scroll): at most **5** network `deb-get show` calls per burst; disk cache rehydrate for warm entries.
- Multi-package `deb-get show` parse/batch helpers for efficient detail fetch.

### Changed

- Browse still uses a **7-day** details cache TTL; **`u`** uses a **24-hour** refresh threshold for installed packages only.
- Recent Operations staging order: updates, then installs, then removes.
- README documents updates workflow, markers, and cache behavior; version **0.3.0**.

## 0.2.0 (2026-08-04)

### Added

- Fixed mid-screen **Recent Operations** pane for mark staging and apply progress.
- **Space** / **c** / **f** keybindings; fetch cooldown (30s; startup counts as a fetch).
- Mark staging for install/remove; **Enter** applies all marks.
- Sudo password collection in Recent Operations (masked) when elevation is required.
- Exit summary after terminal restore; reliable terminal restore and atexit cleanup.
- Private temp files for deb-get output capture (avoid fixed world-writable paths).
- List viewport fill down to the status bar; `.gitignore` (drop tracked binary).

### Changed

- UX polish and safer operations around apply and terminal handling.
- Version **0.2.0**.

## 0.1.0 (earlier)

### Added

- Initial TUI for deb-get: available package list, package details pane, install/remove via deb-get.
- On-disk package details cache under `~/.cache/debtui/` with cleanup of stale/unknown packages.
- Basic keyboard navigation and marking workflow (evolved through early commits).
