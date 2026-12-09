# wine-plugin-cwd-fix

[![CI](https://github.com/nap-audio/wine-plugin-cwd-fix/actions/workflows/ci.yml/badge.svg)](https://github.com/nap-audio/wine-plugin-cwd-fix/actions/workflows/ci.yml)

<!-- REPO_SLUG: nap-audio/wine-plugin-cwd-fix (also in the REPO_SLUG file). To move the repo: make rename-repo NEW=owner/name -->

**Some Windows plugins crash the moment you load them in a Linux DAW through yabridge because Wine started them from a folder it cannot give a drive letter; this starts them from the Wine prefix's `C:\` instead.**

You run Bitwig, Reaper, Ardour, Mixbus or another Linux DAW, you load Windows
plugins with [yabridge](https://github.com/robbert-vdh/yabridge), and some
plugins crash on load with `stack overflow` (exception `c00000fd`) in
yabridge's log, while others from the same installer work fine. A stack
overflow can have many causes; this fixes one of them (see "Is this my
problem?" below). On the one machine this was built on, 67 of 232 plugins
from one vendor failed that way, and after the fix all 232 passed the DAW's
plugin re-scan (a clean scan, not an audio test of each plugin).

## Quickstart

<!-- quickstart:start -->
```sh
git clone https://github.com/nap-audio/wine-plugin-cwd-fix.git && cd wine-plugin-cwd-fix
./install.sh
"$HOME/.local/bin/with-wine-cwd-fix" --check
"$HOME/.local/bin/wine-cwd-fix-desktop"
```
<!-- quickstart:end -->

That's it. Close your DAW and open it again **from the app menu**, then load a
plugin that crashed before.

What each step does:

- `./install.sh` copies three small shell scripts into `~/.local` (no sudo,
  nothing else on your system changes). Try `./install.sh --dry-run` first if
  you want to see the list. It never replaces a file it did not install
  itself; if something is in the way it says so and changes nothing.
- `with-wine-cwd-fix --check` tells you in plain words whether Wine and
  yabridge are found. It does not load a plugin.
- `wine-cwd-fix-desktop` finds the menu entries of Bitwig, Reaper, Ardour and
  Mixbus and makes a personal copy of each that starts through the fix. Other
  programs: `wine-cwd-fix-desktop renoise` (any part of the `.desktop` file
  name) or `--file /path/to/app.desktop`.

The commands are written with their full path because `~/.local/bin` is not
on every system's `PATH`. If it is on yours (`install.sh` tells you), plain
`with-wine-cwd-fix` works too.

If you start your DAW from a terminal, a script or a keyboard shortcut, put
the launcher in front of the command:

```sh
"$HOME/.local/bin/with-wine-cwd-fix" bitwig-studio
"$HOME/.local/bin/with-wine-cwd-fix" reaper
```

## How do I know it works?

Load a plugin that crashed before. It should open. In Ardour or Mixbus you can
also re-scan the failed plugins in the plugin manager.

## Undo

<!-- undo:start -->
```sh
cd wine-plugin-cwd-fix && ./uninstall.sh
```
<!-- undo:end -->

This removes the scripts and the menu entries it created (your system's own
menu entries were never touched, so they take over again). It only removes
files that are still exactly as it installed or generated them: a menu entry
you edited, or a script you replaced, is listed and kept. Your settings file,
if you made one, stays unless you add `--purge` (which deletes only that
file). Use `--dry-run` to see what would be removed. If you installed with
`--prefix DIR`, pass the same `--prefix DIR` here.

## Is this my problem?

Likely, if all of this is true: the plugin is loaded through yabridge, it
crashes with a stack overflow while loading, and its Wine prefix has no `Z:`
drive (or the DAW is started from a folder no drive letter covers). If
plugins crash for other reasons (licensing/copy protection, graphics, missing
Windows components), this does not help.

## What it does

yabridge starts its Windows plugin host through Wine. When the environment
variable `WINELOADER` is set, it uses that program instead of `wine`. The
plugin host inherits the DAW's current folder, which is often somewhere in
your home folder. If the Wine prefix has no drive letter for that folder
(many plugin prefixes remove the `Z:` drive that maps your whole file
system), Wine reports the folder as `\\?\unix\home\...`. Some plugins can't
handle that form, keep asking for the folder again, and recurse until the
stack overflows.

`with-wine-cwd-fix` sets `WINELOADER` to a small wrapper script and then starts
your DAW unchanged (it replaces itself with the DAW, same process). The
wrapper changes into `$WINEPREFIX/drive_c` (yabridge sets `WINEPREFIX` to the
prefix the plugin lives in) and then replaces itself with the real `wine`,
same arguments. Now the plugin sees `C:\`. Nothing else changes: no package,
no prefix, no Wine setting.

Why not just add a `Z:` drive back? That works too, but it makes your whole
file system visible to every Windows plugin. This fix needs no new drive.

## Settings (optional)

Defaults work for most setups. To change them, use options, environment
variables or a config file at `~/.config/wine-cwd-fix/config`
(`$XDG_CONFIG_HOME` is respected; `key=value` lines, Windows line endings are
fine). Options beat the environment, which beats the file.

| what | option | environment | config line | default |
|---|---|---|---|---|
| the real wine to run | `--wine PATH` | `WINE_CWD_FIX_WINE` | `wine=/opt/wine-staging/bin/wine` | `wine` on your `PATH`, or your existing `WINELOADER` |
| folder to start Wine in (relative = inside the prefix) | `--dir DIR` | `WINE_CWD_FIX_DIR` | `dir=drive_c` | `drive_c` |
| hide the one-line notes in yabridge's log | | `WINE_CWD_FIX_QUIET=1` | | notes shown |

The Wine program must be an executable file. A relative path or name is
turned into an absolute path when the launcher starts, so it keeps working
after the DAW or Wine change folder. If you already set `WINELOADER` yourself
(for a custom Wine build), `with-wine-cwd-fix` keeps using that Wine.

## Requirements

- Linux with a POSIX `sh` (dash, bash or busybox ash).
- `readlink -f`, `mktemp`, `cksum`, `stat -c` (GNU coreutils or busybox),
  `grep`, `sed`, `awk`. The scripts check for these first and name what is
  missing.
- `git` to clone the repo; Wine and yabridge for the fix to matter.
- For the tests: `make`, `git`; `shellcheck` for `make lint`;
  `desktop-file-validate` (desktop-file-utils) to validate generated menu
  entries.

## Supported setups

- Verified in practice on one machine only: Arch Linux, wine-staging 11.17,
  yabridge built from a development branch (package `yabridge-wine10-git`,
  branch `new-wine10-embedding`), Bitwig Studio and Harrison Mixbus. Other
  Wine and yabridge versions, including yabridge releases, are not verified.
- Tested automatically with a fake Wine and a fake DAW on Arch Linux, Fedora,
  Ubuntu and Debian. A separate CI check runs real Wine (Ubuntu, x86_64) and
  compares the folder `cmd.exe` reports with and without the wrapper; it does
  not run yabridge or a plugin.
- Any DAW that loads plugins through yabridge and is started through
  `with-wine-cwd-fix` (menu entry or command). Menu entries are found for
  Bitwig Studio, Reaper, Ardour and Mixbus; others by name or `--file`.
- Not supported or not tested: Steam/Proton, Bottles, Lutris and other tools
  that manage Wine for you; DAWs installed as Flatpak or Snap (the sandbox
  can't see the wrapper in your home folder; `wine-cwd-fix-desktop` skips
  them); menu entries that start through D-Bus (`DBusActivatable=true`) or
  have no `Exec=` line (skipped). A normal Wine prefix used by such a tool
  can still be fixed by pointing `--wine` at an absolute Wine path.

## Known limits

- It fixes plugins that fail **because of the folder Wine starts in**. It
  does not fix crashes with other causes.
- It only works when the DAW was started through `with-wine-cwd-fix`.
  Starting the DAW another way (a keyboard shortcut or a script that calls
  the DAW directly) skips it; put `with-wine-cwd-fix` in front there too.
- Scope of `WINELOADER`: everything the DAW starts inherits it, and Wine
  itself also uses `WINELOADER` to start new Windows processes. So every Wine
  process started from the DAW (plugin hosts and anything they launch) starts
  in `C:\` and uses the Wine you configured. A plugin that expected the DAW's
  own folder as its current folder would see `C:\` instead (none known).
- `with-wine-cwd-fix --check` only checks that Wine and yabridge are found;
  it does not load a plugin.
- The tools keep their own bookkeeping in two files:
  `<prefix>/libexec/wine-cwd-fix/install-record` and
  `~/.local/state/wine-cwd-fix/desktop-entries`. If something else sits at
  either path (a file of yours, a folder, a symlink), `install.sh` and
  `wine-cwd-fix-desktop` stop with a message and change nothing until you
  move it away; `uninstall.sh` keeps a foreign install record, and stops
  before removing anything if the registry path is not its own.
- Install paths containing `%` or control characters (tab, newline) cannot be
  used for menu entries; `wine-cwd-fix-desktop` refuses them with a message.
- After a DAW update that changes its menu entry, run `wine-cwd-fix-desktop`
  again; it refreshes the copies it made and leaves your own and edited
  copies alone.

## Contributing and bugs

See [CONTRIBUTING.md](CONTRIBUTING.md). Bug reports:
[issues](https://github.com/nap-audio/wine-plugin-cwd-fix/issues). Changes per
version: [CHANGELOG.md](CHANGELOG.md).

## Licence

MIT, see [LICENSE](LICENSE).
