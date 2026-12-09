# Contributing

This tool does one job: start Wine plugin hosts from a folder Wine can name.
Changes that keep it that small are welcome; features beyond that probably
belong in a separate tool.

- Scripts are POSIX `sh` (no bash-only syntax) and must pass `make lint`
  (shellcheck).
- Every behaviour change comes with a test in `tests/run.sh`. Run
  `make check` (lint, tests, README quickstart smoke test). With docker or
  podman, `make containers` runs the same in clean distribution images.
  `WINE_CWD_FIX_TEST_STRICT=1 make test` also requires
  `desktop-file-validate` (CI sets it).
- If you change the README quickstart or undo blocks, the smoke test runs
  them as written on a clean `PATH`, so keep them runnable and under five
  commands.
- Add a line to `CHANGELOG.md` under "Unreleased".
- Bug reports: please include the output of `with-wine-cwd-fix --check`,
  your distribution, Wine and yabridge versions, the DAW and how you start it.

Releases: bump `VERSION` and `VERSION=` in `bin/with-wine-cwd-fix`, move the
"Unreleased" entries to the new version in `CHANGELOG.md`. Before the first
public release fill in the two placeholders (the article link `ARTICLE_URL`
in `README.md` and the copyright holder `COPYRIGHT_HOLDER` in `LICENSE`, one
place each) with
`make release-values ARTICLE_URL=https://... COPYRIGHT_HOLDER='Name'`;
`make release-check` fails while either is left. Then tag `vX.Y.Z`.
