#!/bin/sh
# Check of the mechanism with a real Wine (CI, or any machine with Wine).
# Recreates the situation behind the plugin crashes: a prefix without the
# z: drive and a process started from a folder no drive letter covers. Then
# asks Wine's own cmd.exe for its current folder, without the wrapper
# (control: must NOT be C:\) and with it (must be C:\).
# This is not a yabridge or plugin test: no yabridge, no plugin, no display.
#
#   REQUIRE_WINE=1          fail instead of skip when Wine is missing (CI)
#   WINE_CWD_FIX_LOG_DIR=D  keep the Wine logs in D (default: shown on failure)
set -eu

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
if ! command -v wine >/dev/null 2>&1; then
    if [ "${REQUIRE_WINE:-0}" = 1 ]; then echo "FAIL: wine is not installed (REQUIRE_WINE=1)"; exit 1; fi
    echo "SKIP: wine not installed"; exit 0
fi

work=$(mktemp -d)
trap 'wineserver -k >/dev/null 2>&1 || true; rm -rf -- "$work"' EXIT
logs=${WINE_CWD_FIX_LOG_DIR:-$work/logs}
mkdir -p "$logs" "$work/daw-folder"
export WINEPREFIX="$work/prefix" WINEDEBUG="${WINEDEBUG:-err+all,fixme-all}" WINEDLLOVERRIDES="mscoree,mshtml="
unset DISPLAY WAYLAND_DISPLAY WINELOADER

fail() { # message log; to stderr, so it also shows from inside $(...)
    {
        printf 'FAIL: %s\n' "$1"
        if [ -s "$2" ]; then echo "--- last lines of $2"; tail -n 60 "$2"; fi
    } >&2
    exit 1
}

echo "wine: $(wine --version)"
# timeout: a hung wineboot should fail the job, not stall it for hours.
rc=0
timeout 300 wine wineboot -i >"$logs/wineboot.log" 2>&1 || rc=$?
[ "$rc" = 0 ] || fail "wineboot exited with $rc (124 = timed out after 300 s)" "$logs/wineboot.log"
rc=0
timeout 120 wineserver -w >>"$logs/wineboot.log" 2>&1 || rc=$?
[ "$rc" = 0 ] || fail "wineserver -w exited with $rc" "$logs/wineboot.log"
# Remove the drive that maps the whole Linux file system, as many hardened
# plugin prefixes do. Then $work/daw-folder has no drive letter.
rm -f -- "$WINEPREFIX/dosdevices/z:"

# Run "cmd /c cd" from the DAW-like folder; check Wine's exit status first,
# then normalise the output (CRLF).
cwd_of() { # name command...
    name=$1; shift
    rc=0
    (cd "$work/daw-folder" && timeout 120 "$@" cmd /c cd) >"$work/$name.out" 2>"$logs/$name.log" || rc=$?
    [ "$rc" = 0 ] || fail "'cmd /c cd' $name exited with $rc (124 = timed out)" "$logs/$name.log"
    tr -d '\r' <"$work/$name.out"
}

without=$(cwd_of without-fix wine)
# shellcheck disable=SC2016 # $WINELOADER must expand in the inner shell
with=$(cwd_of with-fix "$repo/bin/with-wine-cwd-fix" sh -c 'exec "$WINELOADER" "$@"' sh)
# printf, not echo: dash's echo would rewrite the backslashes in \\?\unix.
printf 'without fix: %s\n' "$without"
printf 'with fix:    %s\n' "$with"

# Wine versions differ in what they report without the fix: Wine 9.0
# (Ubuntu 24.04) falls back to C:\windows, newer ones give \\?\unix\...,
# which is what trips the plugins. So only require that it is not the
# drive_c root. With the fix it must be exactly C:\.
[ -n "$without" ] || fail "cmd.exe printed nothing without the fix (Wine did not run)" "$logs/without-fix.log"
# shellcheck disable=SC1003 # 'C:\' is a literal backslash, not an escape
case $without in 'C:\'|'c:\') fail "without the fix Wine already reports C:\\ (test setup broken)" "$logs/without-fix.log" ;; esac
# shellcheck disable=SC1003
case $with in 'C:\'|'c:\') echo "ok: Wine reports C:\\ with the fix" ;; *) fail "expected C:\\ with the fix" "$logs/with-fix.log" ;; esac
