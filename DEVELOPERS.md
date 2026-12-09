# Developing debtui

User docs are in [README.md](README.md); version history is in [CHANGELOG.md](CHANGELOG.md).

## Layout

| File | Purpose |
|------|---------|
| `src/main.odin` | App state, drawing, key handling, `main` and CLI flags |
| `src/debget.odin` | deb-get/dpkg/sudo calls, output parsing, on-disk details cache |
| `src/refresh.odin` | `--refresh-cache` helper: lock, pacing, GitHub rate budget |
| `src/term.odin` | Raw terminal mode, key decoding, ANSI helpers |
| `src/debget_test.odin` | Unit tests (parsers, refresh scheduling) |
| `build.sh` | Release-style build with `-vet` |

## Dependencies

There are no third-party dependencies and no package manager: the code imports only Odin's `core:` and `base:` libraries, plus the system libc (`foreign import "system:c"`). Nothing is fetched at build time, and there is nothing to vendor or lock.

Runtime tools are called from `$PATH` through `libc.system`; their versions are not pinned:

- `deb-get` (list, show, install, remove)
- `dpkg --compare-versions`
- `sudo` (only when not root)

## Toolchain (pinned)

| | |
|---|---|
| Odin | `dev-2026-08` (`odin version` reports `dev-2026-08-nightly:902106f`) |
| Archive | `odin-linux-amd64-dev-2026-08.tar.gz` (69,216,431 bytes) |
| URL | https://github.com/odin-lang/Odin/releases/download/dev-2026-08/odin-linux-amd64-dev-2026-08.tar.gz |
| SHA-256 | `d858c0a182bb28d7b04b04dbb8aed592a9c96c84e4400ee917c74b45848a4d87` |

This is the newest Odin release not after the last source change (2026-08-24). The author's own compiler version was not recorded, so it is the version verified to build and pass the tests, not necessarily the one used in development. The SHA-256 matches the digest GitHub shows for the release asset; Odin publishes no separate checksum file.

Odin links with `clang`, which must be on `$PATH`. Verified builds of this pinned release:

- Debian 13 (box): `gcc` standing in as `clang` (a symlink), because that machine had no clang.
- Linux Mint 22.3 (super2), 2026-12-08: real clang 18.1.3. Clean build with `-vet`, 5/5 unit tests, `--version`, the offline rebuild, and pty smoke runs against both a stub and the real `deb-get` (list, details and `--refresh-cache` only).

`deb-get` itself runs `sudo true` when it starts, to see whether it can elevate. With a `sudo` on `$PATH` that always fails, the `--refresh-cache` helper wrote no details on Mint 22.3.

Keep a local copy of the archive. Before moving to a newer Odin, wait a week or two after its release, then rebuild, run the tests and smoke test below, and update this table in the same change.

## Build

```bash
./build.sh        # odin build src -out:debtui -o:speed -microarch:native -vet -vet-style -vet-semicolon
```

`-microarch:native` ties the binary to the build machine's CPU. Do not copy it to older machines.

### Offline rebuild

With the archive already downloaded, no network is needed:

```bash
echo "d858c0a182bb28d7b04b04dbb8aed592a9c96c84e4400ee917c74b45848a4d87  odin-linux-amd64-dev-2026-08.tar.gz" | sha256sum -c -
mkdir -p ~/apps/odin && tar xzf odin-linux-amd64-dev-2026-08.tar.gz -C ~/apps/odin
PATH="$HOME/apps/odin/odin-linux-amd64-nightly+2026-08-06:$PATH" ./build.sh
```

## Tests

```bash
odin test src -out:/tmp/debtui-test
```

This runs the unit tests in `src/debget_test.odin` (5 tests). They need neither deb-get nor a terminal.

Before a release, also smoke test the binary:

- `./debtui --version` prints `debtui <version>` and exits 0.
- Run it in a pty (for example with `script`) with a stub `deb-get` earlier on `$PATH`, and `HOME` and `XDG_CACHE_HOME` pointed at a scratch directory so the real cache is untouched. Confirm the list and details render, `q` exits 0, and `--refresh-cache` exits 0.
- Run it with no `deb-get` on `$PATH` and confirm it shows `Failed to query deb-get` and still exits cleanly.

Send keys one at a time; keys pasted in one burst can be read as a single input.

## Release

1. Update `DEBTUI_VERSION` in `src/main.odin`.
2. Move the `Unreleased` entries in `CHANGELOG.md` under a new `X.Y.Z (YYYY-MM-DD)` heading.
3. Build with the pinned Odin, run the tests and the smoke test above, from a clean clone.
4. Commit with a subject starting `vX.Y.Z:` and tag it if you want a tagged release. No binaries are published.

## Design notes

- `deb-get` output is captured through a private `0600` temp file, not a fixed path in `/tmp`.
- The sudo password is written to a private temp file and redirected into `sudo -S`, never placed on a command line.
- The TUI never blocks on `deb-get show` for the whole catalog. A short-lived `--refresh-cache` child process does it, paced by `refresh-state.json` in the cache directory.
