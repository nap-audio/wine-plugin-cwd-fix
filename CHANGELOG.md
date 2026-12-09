# Changelog

All notable changes. Versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed (before 0.1.0 was published)
- The install record and the menu-entry registry are owned like any other
  file: a foreign, symlinked or non-regular file at their path stops
  `install.sh` and `wine-cwd-fix-desktop` with a message before any change,
  and `uninstall.sh` keeps it.
- Every script checks all commands it (and the cleanup it runs) uses before
  changing anything; the launcher starts the DAW without the fix instead.
- The test suite passes with the release placeholders filled in as well.

## [0.1.0] - unreleased

### Added
- `with-wine-cwd-fix`: starts any command (your DAW) with `WINELOADER` set to
  the loader; `--check` explains whether Wine and yabridge are found.
- Loader (`libexec/wine-cwd-fix/wine`): changes into the prefix's `drive_c`
  (or a configured folder) and runs the real Wine. The Wine path is made
  absolute before the change of folder and must be an executable file; the
  loader refuses itself, also through hard links.
- `wine-cwd-fix-desktop`: user copies of DAW menu entries that start through
  the fix (Bitwig Studio, Reaper, Ardour, Mixbus, others by name or file).
  Generated entries are recorded with a checksum and their installation; it
  never overwrites or removes symlinks, edited entries, your own entries or
  another installation's entries. Skips Flatpak, Snap, D-Bus-activated and
  Exec-less entries with a reason.
- `install.sh` / `uninstall.sh` (user-level, `--prefix`, `--dry-run`) with a
  per-prefix install record: only files they installed and that are
  unchanged are replaced or removed; conflicts stop the install before any
  change. `--purge` removes only the config file.
- Tests with a fake Wine and fake DAW, README quickstart smoke test on a
  clean `PATH`, real-Wine check for CI, `make release-check` for the release
  placeholders.
