# debtui

A keyboard-driven terminal front-end for [deb-get](https://github.com/wimpysworld/deb-get). Browse every package deb-get offers, mark installs, updates and removals, then apply them all at once instead of typing one `deb-get` command per package.

## Install

debtui is built from source (Linux only); there are no prebuilt binaries. **Build from source only. Do not run prebuilt binaries from untrusted sources.** debtui runs `deb-get install` and `deb-get remove` (with `sudo` when needed) on your machine, so read the source before you run it.

```bash
git clone https://github.com/scottdd/debtui.git
cd debtui
./build.sh
./debtui
```

You need:

- The [Odin compiler](https://odin-lang.org/docs/install/) (the tested version is pinned in [DEVELOPERS.md](DEVELOPERS.md)) and `clang`, which Odin uses to link.
- [deb-get](https://github.com/wimpysworld/deb-get), `dpkg` and `sudo` on your `$PATH`.
- A terminal with ANSI escape codes and the alternate screen buffer.

No other libraries are used. Without the script, run `odin build src -out:debtui -o:speed`, or `odin run src` to build and start in one step.

## Features

- Browse all packages available through deb-get in a single scrollable list (left pane)
- View detailed information for the currently selected package (right pane)
- Toggle install/remove/update marks with `Space` (context-aware; press again to unmark)
- Scan installed packages for updates with `u` and mark them for upgrade
- Passive notice in Recent Operations when an update is discovered while loading details
- Apply all marked operations at once with `Enter` (installs, updates, removes)
- Clear all marks with `c`; re-fetch package lists with `f` (rate limited)
- **Recent Operations** pane (fixed mid-screen header) shows staging and apply results
- In-app help (`?`) uses the full right column (details + Recent Operations); RO returns when help is closed
- Quit with pending marks prompts to apply them first (timeout defaults to leave pending)

## Usage

Start `./debtui`, move with the arrow keys, mark packages with `Space`, and press `Enter` to apply the marks. `q` quits; with marks pending it asks first (10 s, default is No).

### Command-line flags

| Flag           | Description                                      |
|----------------|--------------------------------------------------|
| `--version`    | Print version and exit                           |
| `--verbose`, `-v` | Enable detailed diagnostic logging (useful when reporting bugs) |
| `--refresh-cache` | Run one background details-refresh chunk and exit (used internally; safe to invoke from cron) |

### Key bindings

#### Navigation
| Key           | Action                                      |
|---------------|---------------------------------------------|
| `↑` / `k`     | Move selection up                           |
| `↓` / `j`     | Move selection down                         |
| `PgUp` / `PgDn` | Scroll by page                            |
| `Home` / `End`  | Jump to first / last item                 |

#### Marking & Actions
| Key     | Action                                           |
|---------|--------------------------------------------------|
| `Space` | **Toggle mark** — not installed: install (press again to unmark); installed: clear update → remove → clear |
| `Enter` | Apply all marked install, update, and remove operations |
| `u`     | Mark known updates from cache (stale details refresh in the background) |
| `c`     | Clear all pending marks                          |

#### Other
| Key       | Action                                   |
|-----------|------------------------------------------|
| `f`       | Reload deb-get’s local package list (30s cooldown; does not run `deb-get update`) |
| `?`       | Toggle full-height help on the right (hides Recent Operations until closed) |
| `q` / `Q` | Quit (if marks are pending, prompt to apply first) |
| `Ctrl+C`  | Quit (same as `q`)                       |
| `Ctrl+R`  | Same as `f` (fetch, rate limited)        |

## Known limits

- Linux only (termios and an ANSI terminal).
- Needs `deb-get`; if it is missing or fails, the list is empty and Recent Operations shows `Failed to query deb-get`.
- It lists deb-get's **local** catalog. New upstream packages appear only after `sudo deb-get update`, then press `f`.
- Update detection covers installed deb-get packages whose `show` output reports a `Published` version; an empty `Published` means unknown, not up to date.
- GitHub-backed `deb-get show` calls from the background helper are capped at about 45 per hour to stay under GitHub's rate limit.
- Unknown command-line flags are ignored, and there is no `--help`.

## Interface

- **Left pane**: Scrollable list of available packages.
  - `[i]` = already installed via deb-get
  - `[↑]` = marked for update (upgrade)
  - `[+]` = marked for installation
  - `[-]` = marked for uninstallation
- **Right pane (top)**: Detailed information about the currently selected package (above the selection row), including Updater, Installed, and Published when known. With **`?`**, help fills the entire right column (details + Recent Operations height).
- **Recent Operations**: Fixed mid-screen header (hidden while help is open; restored when help is dismissed). While staging: `marked for update/installation/removal: pkg` (list rebuilds on unmark). Passive discovery may show `updates are available. Press u to mark all updates`. Background refresh may show `refreshing package details in background`. After **Enter**: optional **sudo password** prompt (masked), then apply progress (`updated:`, `installed:`, `removed:`, failures). Other notes (fetch, cooldown) also appear here.
- **Status bar**: Key hints only (changes during password entry or quit-with-pending prompt).

## How It Works

`debtui` uses `deb-get` under the hood:

- `deb-get list --include-unsupported --raw` — populates the main list from deb-get’s **local** catalog (`/etc/deb-get/*.repo` manifest, `99-local`, builtins). Does not contact the network.
- `deb-get list --include-unsupported --installed` — which packages are already installed
- `deb-get show <pkg list>` — fetches details for the right pane (cached locally for 7 days)
- On **Enter**: runs `deb-get install ...` (new installs and upgrades) and/or `deb-get remove ...` for all marked packages

After the package list loads (startup or **f**), `debtui` rehydrates fresh disk-cache entries into memory. Stale details are refreshed by a short-lived helper (`debtui --refresh-cache`): **installed** packages whose cache is missing or ≥ **24 hours** first, then other packages past the **7-day** TTL, **5** names per chunk. GitHub-backed `show` calls are capped (~45/hour) via `~/.cache/debtui/refresh-state.json` (`next_eligible_unix`, live `pid`). The TUI respawns the next chunk when that file says it is safe. Focusing a package that still has no details may run one on-demand `show` for the right pane. If more than four packages are fetched in one on-demand burst, Recent Operations briefly shows `loading details: n/m`.

**f** reloads that local catalog (30s cooldown; startup counts as a fetch). It does **not** run `deb-get update`. New packages published upstream appear in the list only after `sudo deb-get update` (or `sudo deb-get update --repos-only`) rewrites `/etc/deb-get/01-main.repo`; then restart debtui or press **f**.

### Updates

- Only **installed** packages are considered for updates (deb-get list scope, not full-system apt).
- A package has an update when `show` reports a non-empty **Published** version newer than **Installed** (`dpkg --compare-versions`), typically for `Updater: deb-get`. Empty Published means unknown, not “up to date.”
- While loading details, if an update is discovered, Recent Operations may show a one-time hint: `updates are available. Press u to mark all updates`.
- **`u`** marks every known update from the current cache except packages already marked for removal. Marks show as **`[↑]`** and `marked for update: pkg`. If installed details are still stale, the background helper is started (or already running).
- **`c`** clears all marks (including updates). If updates are still known from the current session cache, the hint can appear again.
- Known-update flags are **in-memory for the session only** (not stored as a separate cache flag).

Package details are cached on disk to avoid repeated network requests. See the **Persistent Cache** section for details.

All package operations are performed only when you explicitly press `Enter` (or confirm apply when quitting with pending marks).

## Persistent Cache

`debtui` maintains an on-disk cache of package details to reduce repeated calls to deb-get and GitHub.

- **Location**: `~/.cache/debtui/` (or `$XDG_CACHE_HOME/debtui` if set)
- **TTL**: Package details are considered fresh for **7 days** during normal browse/preload.
- **Installed refresh**: The helper uses a **24-hour** threshold for installed packages; **u** only marks from cache. Successful `show`s refresh the same cache files (`cached_at`).
- **Scheduler**: `refresh-state.json` and `refresh-state.lock` in the cache directory coordinate helper chunks (`pid`, `next_eligible_unix`, `generation`).
- **Startup / fetch preload**: After listing packages, fresh cache files are loaded into memory. A background helper fills missing/expired details (installed first). Focus still fetches a small on-demand chunk if the right pane is empty.
- **Automatic cleanup**: On startup and every list fetch (`f`), the app removes:
  - Entries older than 7 days
  - Entries for packages that no longer appear in the local catalog
- **Diagnostic logs**: If cache-related errors occur, they are written to daily files named `cache-errors-YYYY-MM-DD.log` inside the cache directory. These files are only created when something noteworthy happens.

This caching makes browsing large lists of packages much faster after the first run as gaps load over time / on focus / via `u`.

## Background

This application is clanker code. I am learning Odin, and plan to build a fleet of TUI apps. I chose this as my first project because deb-get could do the hard work and I could learn some of the tricks of the Odin trade. This tool scratches an itch I had using deb-get, and I hope it helps you, too. 

## License

This project is released into the public domain under the [Unlicense](LICENSE).

## Author

[ScottDD](https://github.com/scottdd)

## Contributing

Bug reports and pull requests are welcome. Please try to keep the interface simple and keyboard-driven.

## More

- [CHANGELOG.md](CHANGELOG.md) for version history.
- [DEVELOPERS.md](DEVELOPERS.md) for layout, build, tests, the pinned Odin toolchain and releases.
