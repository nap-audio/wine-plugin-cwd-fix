#!/bin/sh
# Test suite. Plain POSIX sh, no dependencies beyond coreutils/grep/sed/awk.
# Uses a fake wine and a fake DAW (tests/fixtures); never starts real Wine.
# Run: sh tests/run.sh        (exit 0 = all passed)
set -u

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
fixtures="$repo/tests/fixtures"
sys_path=$PATH
pass=0
fail=0
skip=0
failed_names=""

# --- tiny assert helpers -------------------------------------------------
_fail() { printf '    %s\n' "$*"; return 1; }
assert_eq() { [ "$1" = "$2" ] || _fail "expected [$2], got [$1] ${3:-}"; }
assert_contains() { case $1 in *"$2"*) ;; *) _fail "output does not contain [$2]:"; printf '%s\n' "$1" | sed 's/^/      | /'; return 1 ;; esac; }
assert_not_contains() { case $1 in *"$2"*) _fail "output unexpectedly contains [$2]"; return 1 ;; esac; }
assert_file() { [ -f "$1" ] || _fail "missing file $1"; }
assert_no_file() { [ ! -e "$1" ] || _fail "file should not exist: $1"; }

# Every test runs in its own empty HOME with only the fake wine on PATH.
setup() {
    T=$(mktemp -d)
    T=$(cd "$T" && pwd -P)
    export HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" XDG_DATA_HOME="$T/home/.local/share" XDG_STATE_HOME="$T/home/.local/state"
    export XDG_DATA_DIRS="$T/sys/share"
    mkdir -p "$HOME" "$T/sys/share/applications" "$T/fakebin"
    cp "$fixtures/wine" "$fixtures/fake-daw" "$T/fakebin/"
    chmod +x "$T/fakebin/"*
    export PATH="$T/fakebin:$repo/bin:$sys_path"
    unset WINEPREFIX WINELOADER WINE_CWD_FIX_WINE WINE_CWD_FIX_DIR WINE_CWD_FIX_QUIET PASSTHRU FAKE_WINE_EXIT FAKE_DAW_EXIT FAKE_DAW_CWD
    mkdir -p "$T/prefix/drive_c"
}

run_test() {
    name=$1
    if out=$( (setup && "$name") 2>&1 ); then
        case $out in
            SKIP:*) skip=$((skip + 1)); printf 'skip  %s (%s)\n' "$name" "${out#SKIP:}" ;;
            *) pass=$((pass + 1)); printf 'ok    %s\n' "$name" ;;
        esac
    else
        fail=$((fail + 1)); failed_names="$failed_names $name"
        printf 'FAIL  %s\n%s\n' "$name" "$out"
    fi
}

loader="$repo/libexec/wine-cwd-fix/wine"

# --- loader --------------------------------------------------------------
t_loader_changes_into_drive_c() {
    out=$(cd / && WINEPREFIX="$T/prefix" "$loader" a "b c")
    assert_contains "$out" "fake-wine pwd=$T/prefix/drive_c" &&
    assert_contains "$out" "fake-wine arg=[a]" &&
    assert_contains "$out" "fake-wine arg=[b c]"
}
t_loader_default_prefix_is_home_wine() {
    mkdir -p "$HOME/.wine/drive_c"
    out=$(cd / && "$loader")
    assert_contains "$out" "fake-wine pwd=$HOME/.wine/drive_c"
}
t_loader_missing_drive_c_still_runs() {
    out=$(cd / && WINEPREFIX="$T/nope" "$loader" x 2>&1)
    assert_contains "$out" "does not exist" && assert_contains "$out" "fake-wine pwd=/"
}
t_loader_quiet_hides_note() {
    out=$(cd / && WINE_CWD_FIX_QUIET=1 WINEPREFIX="$T/nope" "$loader" 2>&1)
    assert_not_contains "$out" "does not exist"
}
t_loader_relative_and_absolute_dir() {
    mkdir -p "$T/prefix/drive_c/users" "$T/elsewhere"
    out=$(cd / && WINEPREFIX="$T/prefix" WINE_CWD_FIX_DIR=drive_c/users "$loader")
    assert_contains "$out" "pwd=$T/prefix/drive_c/users" || return 1
    out=$(cd / && WINEPREFIX="$T/prefix" WINE_CWD_FIX_DIR="$T/elsewhere" "$loader")
    assert_contains "$out" "pwd=$T/elsewhere"
}
t_loader_config_file_and_env_precedence() {
    mkdir -p "$XDG_CONFIG_HOME/wine-cwd-fix" "$T/prefix/cfgdir" "$T/prefix/envdir" "$T/other"
    cp "$fixtures/wine" "$T/other/my-wine"; chmod +x "$T/other/my-wine"
    printf '# comment\ndir = cfgdir\nwine=%s\n' "$T/other/my-wine" >"$XDG_CONFIG_HOME/wine-cwd-fix/config"
    out=$(cd / && WINEPREFIX="$T/prefix" WINE_CWD_FIX_PRINT=1 "$loader")
    assert_contains "$out" "wine=$T/other/my-wine" && assert_contains "$out" "dir=$T/prefix/cfgdir" || return 1
    out=$(cd / && WINEPREFIX="$T/prefix" WINE_CWD_FIX_DIR=envdir "$loader")
    assert_contains "$out" "pwd=$T/prefix/envdir"
}
t_loader_config_tilde_expands() {
    mkdir -p "$XDG_CONFIG_HOME/wine-cwd-fix" "$HOME/somewhere"
    printf 'dir=~/somewhere\n' >"$XDG_CONFIG_HOME/wine-cwd-fix/config"
    out=$(cd / && "$loader")
    assert_contains "$out" "pwd=$HOME/somewhere"
}
t_loader_config_is_not_executed() {
    mkdir -p "$XDG_CONFIG_HOME/wine-cwd-fix"
    # shellcheck disable=SC2016 # the $(...) must reach the config file unexpanded
    printf 'dir=$(touch %s/pwned)\n' "$T" >"$XDG_CONFIG_HOME/wine-cwd-fix/config"
    (cd / && WINEPREFIX="$T/prefix" "$loader" >/dev/null 2>&1)
    assert_no_file "$T/pwned"
}
t_loader_exit_code_passthrough() {
    (cd / && WINEPREFIX="$T/prefix" FAKE_WINE_EXIT=42 "$loader" >/dev/null)
    assert_eq "$?" 42
}
t_loader_env_passthrough() {
    out=$(cd / && WINEPREFIX="$T/prefix" PASSTHRU="x y" "$loader")
    assert_contains "$out" "PASSTHRU=x y" && assert_contains "$out" "WINEPREFIX=$T/prefix"
}
t_loader_no_wine_explains() {
    rm "$T/fakebin/wine"
    if PATH="$repo/bin:$sys_path" command -v wine >/dev/null 2>&1; then echo "SKIP:real wine on PATH"; return 0; fi
    out=$(PATH="$repo/bin:$sys_path" "$loader" 2>&1); rc=$?
    assert_eq "$rc" 127 && assert_contains "$out" "cannot find Wine"
}
t_loader_refuses_to_call_itself() {
    out=$(WINE_CWD_FIX_WINE="$loader" "$loader" 2>&1); rc=$?
    assert_eq "$rc" 127 && assert_contains "$out" "points at this wrapper itself"
}
t_loader_skips_itself_on_path() {
    # Even with the loader's folder first on PATH it must find the real wine.
    out=$(PATH="$repo/libexec/wine-cwd-fix:$PATH" WINE_CWD_FIX_PRINT=1 "$loader")
    assert_contains "$out" "wine=$T/fakebin/wine"
}
t_loader_bad_wine_setting_explains() {
    out=$(WINE_CWD_FIX_WINE="$T/does-not-exist" "$loader" 2>&1); rc=$?
    assert_eq "$rc" 127 && assert_contains "$out" "is not a program I can run"
}
# Review #3: the Wine path must be anchored before the loader changes folder.
runner_bin() { # a wine in a relative folder with a space: "$T/runner bin/wine"
    mkdir -p "$T/runner bin"; cp "$fixtures/wine" "$T/runner bin/wine"; chmod +x "$T/runner bin/wine"
    printf '#!/bin/sh\n' >"$T/fakebin/yabridgectl"; chmod +x "$T/fakebin/yabridgectl"
    rm -f "$T/fakebin/wine"
}
t_relative_wine_option_works_after_cd() {
    runner_bin
    out=$(cd "$T" && WINEPREFIX="$T/prefix" with-wine-cwd-fix --wine './runner bin/wine' --check); rc=$?
    assert_eq "$rc" 0 "(--check)" && assert_contains "$out" "Wine found: $T/runner bin/wine" || return 1
    out=$(cd "$T" && WINEPREFIX="$T/prefix" with-wine-cwd-fix --wine './runner bin/wine' fake-daw 2>&1)
    assert_contains "$out" "fake-wine pwd=$T/prefix/drive_c" && assert_contains "$out" "host-exit=0"
}
t_relative_wine_env_works_in_loader() {
    runner_bin
    out=$(cd "$T" && WINEPREFIX="$T/prefix" WINE_CWD_FIX_WINE='./runner bin/wine' "$loader" a 2>&1); rc=$?
    assert_eq "$rc" 0 && assert_contains "$out" "fake-wine pwd=$T/prefix/drive_c" && assert_contains "$out" "arg=[a]"
}
t_relative_path_entry_works_in_loader() {
    runner_bin
    out=$(cd "$T" && PATH="runner bin:$sys_path" WINEPREFIX="$T/prefix" "$loader" a 2>&1); rc=$?
    assert_eq "$rc" 0 && assert_contains "$out" "fake-wine pwd=$T/prefix/drive_c" && assert_contains "$out" "arg=[a]"
}
t_wine_must_be_a_regular_file() {
    runner_bin
    out=$(WINEPREFIX="$T/prefix" with-wine-cwd-fix --wine "$T/runner bin" --check); rc=$?
    assert_eq "$rc" 1 "(--check on a folder)" && assert_contains "$out" "FAIL" || return 1
    out=$(WINE_CWD_FIX_WINE="$T/runner bin" "$loader" 2>&1); rc=$?
    assert_eq "$rc" 127 "(loader on a folder)" && assert_contains "$out" "is not a program I can run"
}
t_loader_hardlink_to_itself_is_refused() {
    mkdir -p "$T/l" "$T/l2"; cp "$loader" "$T/l/wine"
    ln "$T/l/wine" "$T/l2/wine" 2>/dev/null || { echo "SKIP:no hard links here"; return 0; }
    out=$(WINE_CWD_FIX_WINE="$T/l2/wine" "$T/l/wine" 2>&1); rc=$?
    assert_eq "$rc" 127 && assert_contains "$out" "points at this wrapper itself" || return 1
    # On PATH a hard-linked copy of the loader is skipped like the loader itself.
    out=$(PATH="$T/l2:$PATH" WINE_CWD_FIX_PRINT=1 "$T/l/wine")
    assert_contains "$out" "wine=$T/fakebin/wine"
}
t_loader_config_crlf() {
    mkdir -p "$XDG_CONFIG_HOME/wine-cwd-fix" "$T/prefix/cfg"
    printf 'dir=cfg\r\n' >"$XDG_CONFIG_HOME/wine-cwd-fix/config"
    out=$(cd / && WINEPREFIX="$T/prefix" "$loader" 2>&1)
    assert_contains "$out" "fake-wine pwd=$T/prefix/cfg"
}
# Review #11: the loader and the launcher replace themselves (exec), so the
# process yabridge started and waits for is Wine itself.
pid_wine() { mkdir -p "$T/pid"; printf '#!/bin/sh\necho "child-pid=$$"\n' >"$T/pid/wine"; chmod +x "$T/pid/wine"; }
t_loader_keeps_pid() {
    pid_wine
    # shellcheck disable=SC2016 # $$ belongs to the inner shell
    out=$(WINE_CWD_FIX_WINE="$T/pid/wine" WINEPREFIX="$T/prefix" sh -c 'echo "start-pid=$$"; exec "$1"' sh "$loader")
    a=$(printf '%s\n' "$out" | sed -n 's/^start-pid=//p'); b=$(printf '%s\n' "$out" | sed -n 's/^child-pid=//p')
    [ -n "$a" ] && assert_eq "$b" "$a" "(loader PID vs wine PID)"
}
t_launcher_keeps_pid() {
    pid_wine
    # shellcheck disable=SC2016 # $$ belongs to the inner shells
    out=$(WINEPREFIX="$T/prefix" sh -c 'echo "start-pid=$$"; exec "$@"' sh with-wine-cwd-fix sh -c 'echo "child-pid=$$"')
    a=$(printf '%s\n' "$out" | sed -n 's/^start-pid=//p'); b=$(printf '%s\n' "$out" | sed -n 's/^child-pid=//p')
    [ -n "$a" ] && assert_eq "$b" "$a" "(launcher PID vs DAW PID)"
}

# --- launcher ------------------------------------------------------------
t_launcher_fake_daw_end_to_end() {
    out=$(WINEPREFIX="$T/prefix" FAKE_DAW_CWD=/ with-wine-cwd-fix fake-daw --project "my song")
    assert_contains "$out" "fake-daw WINELOADER=$loader" &&
    assert_contains "$out" "fake-daw args=--project my song" &&
    assert_contains "$out" "fake-wine pwd=$T/prefix/drive_c" &&
    assert_contains "$out" "fake-wine arg=[plugin with spaces.vst3]"
}
t_without_fix_cwd_is_daw_cwd() {
    # Control: the same fake DAW without the launcher shows the bug's setup.
    out=$(WINEPREFIX="$T/prefix" FAKE_DAW_CWD=/ fake-daw)
    assert_contains "$out" "fake-wine pwd=/"
}
t_launcher_exit_codes() {
    WINEPREFIX="$T/prefix" FAKE_DAW_EXIT=7 with-wine-cwd-fix fake-daw >/dev/null; rc=$?
    assert_eq "$rc" 7 "(DAW exit)" || return 1
    out=$(WINEPREFIX="$T/prefix" FAKE_WINE_EXIT=3 with-wine-cwd-fix fake-daw)
    assert_contains "$out" "host-exit=3" || return 1
    with-wine-cwd-fix >/dev/null 2>&1; assert_eq "$?" 2 "(no command)" || return 1
    with-wine-cwd-fix --bogus true >/dev/null 2>&1; assert_eq "$?" 2 "(bad option)" || return 1
    with-wine-cwd-fix does-not-exist-xyz >/dev/null 2>&1; assert_eq "$?" 127 "(missing command)"
}
t_launcher_env_passthrough() {
    out=$(PASSTHRU=kept WINEPREFIX="$T/prefix" with-wine-cwd-fix fake-daw)
    assert_contains "$out" "PASSTHRU=kept"
}
t_launcher_flags() {
    mkdir -p "$T/prefix/x" "$T/alt"; cp "$fixtures/wine" "$T/alt/wine-custom"; chmod +x "$T/alt/wine-custom"
    out=$(WINEPREFIX="$T/prefix" with-wine-cwd-fix --dir x --wine "$T/alt/wine-custom" -- fake-daw)
    assert_contains "$out" "pwd=$T/prefix/x" || return 1
    out=$(WINEPREFIX="$T/prefix" with-wine-cwd-fix --dir=x --check)
    assert_contains "$out" "start folder exists: $T/prefix/x"
}
t_launcher_keeps_existing_wineloader() {
    mkdir -p "$T/alt"; cp "$fixtures/wine" "$T/alt/custom-wine"; chmod +x "$T/alt/custom-wine"
    out=$(WINELOADER="$T/alt/custom-wine" with-wine-cwd-fix --check)
    assert_contains "$out" "Wine found: $T/alt/custom-wine"
}
t_launcher_no_wine_still_starts_daw() {
    rm "$T/fakebin/wine"
    if PATH="$repo/bin:$sys_path" command -v wine >/dev/null 2>&1; then echo "SKIP:real wine on PATH"; return 0; fi
    out=$(PATH="$T/fakebin:$repo/bin:$sys_path" FAKE_DAW_EXIT=5 with-wine-cwd-fix fake-daw 2>&1); rc=$?
    assert_eq "$rc" 5 && assert_contains "$out" "Wine not found, starting fake-daw without the fix" &&
    assert_contains "$out" "fake-daw WINELOADER="
}
t_check_reports_missing_yabridge() {
    out=$(with-wine-cwd-fix --check); rc=$?
    if command -v yabridgectl >/dev/null 2>&1; then echo "SKIP:real yabridge on PATH"; return 0; fi
    assert_eq "$rc" 1 && assert_contains "$out" "ok    Wine found" && assert_contains "$out" "yabridge not found"
}
t_check_ok_with_yabridge() {
    printf '#!/bin/sh\n' >"$T/fakebin/yabridgectl"; chmod +x "$T/fakebin/yabridgectl"
    out=$(WINEPREFIX="$T/prefix" with-wine-cwd-fix --check); rc=$?
    assert_eq "$rc" 0 && assert_contains "$out" "ok    yabridge found"
}
t_launcher_version_and_help() {
    assert_eq "$(with-wine-cwd-fix --version)" "with-wine-cwd-fix $(cat "$repo/VERSION")" &&
    assert_contains "$(with-wine-cwd-fix --help)" "Usage:"
}

# --- desktop entries -----------------------------------------------------
make_entry() { # file exec [extra lines]
    printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s\n%s' "$1" "$2" "${3:-}" >"$T/sys/share/applications/$1"
}
t_desktop_generates_for_known_daws() {
    make_entry com.bitwig.BitwigStudio.desktop "bitwig-studio %U" "Actions=new;
[Desktop Action new]
Name=New
Exec=bitwig-studio --new
"
    make_entry cockos-reaper.desktop "reaper %F"
    make_entry Ardour9.desktop "/opt/Ardour-9/bin/ardour9"
    make_entry org.gnome.TextEditor.desktop "gnome-text-editor"
    out=$(wine-cwd-fix-desktop) || return 1
    d="$XDG_DATA_HOME/applications"
    assert_file "$d/com.bitwig.BitwigStudio.desktop" && assert_file "$d/cockos-reaper.desktop" &&
    assert_file "$d/Ardour9.desktop" && assert_no_file "$d/org.gnome.TextEditor.desktop" || return 1
    b=$(cat "$d/com.bitwig.BitwigStudio.desktop")
    assert_contains "$b" "Exec=$repo/bin/with-wine-cwd-fix bitwig-studio %U" &&
    assert_contains "$b" "Exec=$repo/bin/with-wine-cwd-fix bitwig-studio --new" &&
    assert_contains "$b" "X-Wine-Cwd-Fix-Generated=true" &&
    validate_entry "$d/com.bitwig.BitwigStudio.desktop"
}
t_desktop_is_idempotent() {
    make_entry cockos-reaper.desktop "reaper %F"
    wine-cwd-fix-desktop >/dev/null || return 1
    out=$(wine-cwd-fix-desktop)
    assert_contains "$out" "(unchanged)" || return 1
    n=$(grep -c 'with-wine-cwd-fix' "$XDG_DATA_HOME/applications/cockos-reaper.desktop")
    assert_eq "$n" 1 "(prefix added once)"
}
t_desktop_dry_run_writes_nothing() {
    make_entry cockos-reaper.desktop "reaper"
    out=$(wine-cwd-fix-desktop --dry-run)
    assert_contains "$out" "would write" && assert_no_file "$XDG_DATA_HOME/applications/cockos-reaper.desktop"
}
t_desktop_keeps_user_own_override() {
    make_entry cockos-reaper.desktop "reaper"
    mkdir -p "$XDG_DATA_HOME/applications"
    printf '[Desktop Entry]\nExec=my-reaper\n' >"$XDG_DATA_HOME/applications/cockos-reaper.desktop"
    out=$(wine-cwd-fix-desktop)
    assert_contains "$out" "you already have your own" &&
    assert_eq "$(cat "$XDG_DATA_HOME/applications/cockos-reaper.desktop")" "$(printf '[Desktop Entry]\nExec=my-reaper')" || return 1
    wine-cwd-fix-desktop --remove >/dev/null
    assert_file "$XDG_DATA_HOME/applications/cockos-reaper.desktop"
}
t_desktop_other_names_and_file_flag() {
    make_entry renoise.desktop "renoise"
    printf '[Desktop Entry]\nExec=thing\n' >"$T/custom.desktop"
    out=$(wine-cwd-fix-desktop renoise --file "$T/custom.desktop")
    assert_file "$XDG_DATA_HOME/applications/renoise.desktop" && assert_file "$XDG_DATA_HOME/applications/custom.desktop"
}
t_desktop_skips_flatpak() {
    make_entry com.bitwig.BitwigStudio.desktop "/usr/bin/flatpak run --branch=stable com.bitwig.BitwigStudio"
    out=$(wine-cwd-fix-desktop)
    assert_contains "$out" "Flatpak" && assert_no_file "$XDG_DATA_HOME/applications/com.bitwig.BitwigStudio.desktop"
}
t_desktop_nothing_found_explains() {
    out=$(wine-cwd-fix-desktop); rc=$?
    assert_eq "$rc" 0 && assert_contains "$out" "No matching menu entries found"
}
t_desktop_list_and_remove() {
    make_entry mixbus12.desktop "mixbus12"
    out=$(wine-cwd-fix-desktop --list)
    assert_contains "$out" "found" && assert_no_file "$XDG_DATA_HOME/applications/mixbus12.desktop" || return 1
    wine-cwd-fix-desktop >/dev/null
    out=$(wine-cwd-fix-desktop --remove --dry-run)
    assert_contains "$out" "would remove" && assert_file "$XDG_DATA_HOME/applications/mixbus12.desktop" || return 1
    wine-cwd-fix-desktop --remove >/dev/null
    assert_no_file "$XDG_DATA_HOME/applications/mixbus12.desktop"
}
# Review #2: generated entries are tracked; edited, foreign and symlinked
# entries are left alone, and each installation removes only its own.
t_desktop_keeps_hand_edited_entry() {
    make_entry cockos-reaper.desktop "reaper %F"
    wine-cwd-fix-desktop >/dev/null || return 1
    f="$XDG_DATA_HOME/applications/cockos-reaper.desktop"
    echo "Comment=User customised this file" >>"$f"
    out=$(wine-cwd-fix-desktop --dry-run); assert_contains "$out" "edited" || return 1
    out=$(wine-cwd-fix-desktop); assert_contains "$out" "edited" && assert_contains "$(cat "$f")" "User customised" || return 1
    out=$(wine-cwd-fix-desktop --remove --dry-run); assert_contains "$out" "edited" && assert_not_contains "$out" "would remove" || return 1
    wine-cwd-fix-desktop --remove >/dev/null
    assert_contains "$(cat "$f")" "User customised"
}
t_desktop_refuses_symlink_destination() {
    make_entry cockos-reaper.desktop "reaper"
    mkdir -p "$XDG_DATA_HOME/applications"
    ln -s "$T/missing-target.desktop" "$XDG_DATA_HOME/applications/cockos-reaper.desktop"
    out=$(wine-cwd-fix-desktop --dry-run); assert_contains "$out" "symlink" || return 1
    out=$(wine-cwd-fix-desktop); assert_contains "$out" "symlink" || return 1
    [ -L "$XDG_DATA_HOME/applications/cockos-reaper.desktop" ] || _fail "symlink replaced" || return 1
    assert_no_file "$T/missing-target.desktop"
}
t_desktop_remove_only_own_installation() {
    make_entry cockos-reaper.desktop "reaper"
    wine-cwd-fix-desktop >/dev/null || return 1
    f="$XDG_DATA_HOME/applications/cockos-reaper.desktop"; assert_file "$f" || return 1
    sh "$repo/uninstall.sh" --prefix "$T/never-installed" >/dev/null
    assert_file "$f" "(uninstall of another prefix)" || return 1
    sh "$repo/install.sh" --prefix "$T/p" >/dev/null || return 1
    "$T/p/bin/wine-cwd-fix-desktop" --remove >/dev/null
    assert_file "$f" "(--remove of another installation)" || return 1
    out=$("$T/p/bin/wine-cwd-fix-desktop"); assert_contains "$out" "another installation" || return 1
    wine-cwd-fix-desktop --remove >/dev/null; assert_no_file "$f"
}
# Review r2-3: a registry path that is not our regular file stops everything.
t_desktop_refuses_bad_registry_path() {
    make_entry cockos-reaper.desktop "reaper"
    s="$XDG_STATE_HOME/wine-cwd-fix"; reg="$s/desktop-entries"; d="$XDG_DATA_HOME/applications/cockos-reaper.desktop"
    for kind in folder link foreign statefile; do
        rm -rf "$XDG_STATE_HOME"; mkdir -p "$XDG_STATE_HOME"
        case $kind in
            folder) mkdir -p "$reg" ;;
            link) mkdir -p "$s"; ln -s "$T/elsewhere" "$reg" ;;
            foreign) mkdir -p "$s"; echo "user notes" >"$reg" ;;
            statefile) echo "user file" >"$s" ;;
        esac
        for mode in --dry-run "" --remove; do
            # shellcheck disable=SC2086 # empty mode = plain run
            out=$(wine-cwd-fix-desktop $mode 2>&1); rc=$?
            [ "$rc" != 0 ] || { _fail "($kind, ${mode:-apply}) exit 0:"; printf '%s\n' "$out" | sed 's/^/      | /'; return 1; }
            assert_contains "$out" "refusing" "($kind, ${mode:-apply})" && assert_no_file "$d" || return 1
        done
        case $kind in
            folder) [ -z "$(ls -A "$reg")" ] || _fail "files left inside the registry folder" || return 1 ;;
            foreign) assert_eq "$(cat "$reg")" "user notes" || return 1 ;;
            statefile) assert_eq "$(cat "$s")" "user file" || return 1 ;;
        esac
    done
}
t_desktop_untracked_marker_file_is_not_ours() {
    make_entry cockos-reaper.desktop "reaper"
    mkdir -p "$XDG_DATA_HOME/applications"
    printf '[Desktop Entry]\nX-Wine-Cwd-Fix-Generated=true\nExec=mine\n' >"$XDG_DATA_HOME/applications/cockos-reaper.desktop"
    wine-cwd-fix-desktop >/dev/null; wine-cwd-fix-desktop --remove >/dev/null
    assert_contains "$(cat "$XDG_DATA_HOME/applications/cockos-reaper.desktop")" "Exec=mine"
}

# Review #4: Exec encoding, key parsing, D-Bus and sandboxed entries.
# Decode the first Exec argument the way the freedesktop spec says: string
# escapes first, then quoting, then %% -> %.
exec_argv0() {
    sed -n 's/^Exec=//p' "$1" | head -n 1 | awk '{
        s = $0; out = ""
        for (i = 1; i <= length(s); i++) { c = substr(s, i, 1)
            if (c == "\\") { n = substr(s, ++i, 1)
                if (n == "s") c = " "; else if (n == "t") c = "\t"; else if (n == "n") c = "\n"; else if (n == "r") c = "\r"; else c = n }
            out = out c }
        s = out; arg = ""
        if (substr(s, 1, 1) == "\"") {
            for (i = 2; i <= length(s); i++) { c = substr(s, i, 1)
                if (c == "\\") { arg = arg substr(s, ++i, 1); continue }
                if (c == "\"") break
                arg = arg c }
        } else { arg = s; sub(/ .*/, "", arg) }
        gsub(/%%/, "%", arg); printf "%s", arg }'
}
validate_entry() {
    if ! command -v desktop-file-validate >/dev/null 2>&1; then
        [ "${WINE_CWD_FIX_TEST_STRICT:-0}" = 1 ] && { _fail "desktop-file-validate missing (strict mode)"; return 1; }
        return 0
    fi
    v=$(desktop-file-validate "$1" 2>&1) || { _fail "desktop-file-validate $1:"; printf '%s\n' "$v" | sed 's/^/      | /'; return 1; }
    case $v in *"error:"*) _fail "desktop-file-validate: $v"; return 1 ;; esac
}
t_desktop_exec_encoding_is_valid() {
    make_entry cockos-reaper.desktop "/bin/true %U" "Icon=reaper
Actions=new;
[Desktop Action new]
Name=New project
Exec=/bin/true --new %f
"
    # shellcheck disable=SC2016 # 'apps$HOME' is a literal folder name
    for p in 'apps;local' 'apps space' 'apps$HOME' "it's" 'a"b' 'back\slash' 'semi;and(x)' 'plain'; do
        sh "$repo/install.sh" --prefix "$T/$p" >/dev/null || { _fail "install to $p"; return 1; }
        "$T/$p/bin/wine-cwd-fix-desktop" >/dev/null || { _fail "generate from $p"; return 1; }
        f="$XDG_DATA_HOME/applications/cockos-reaper.desktop"
        validate_entry "$f" || { _fail "(prefix $p)"; return 1; }
        assert_eq "$(exec_argv0 "$f")" "$T/$p/bin/with-wine-cwd-fix" "(decoded Exec, prefix $p)" || return 1
        assert_contains "$(cat "$f")" " /bin/true %U" && assert_contains "$(cat "$f")" " /bin/true --new %f" || return 1
        "$T/$p/bin/wine-cwd-fix-desktop" --remove >/dev/null; assert_no_file "$f" || return 1
    done
    # % is valid as %% but GLib menus refuse to start such an entry: refused.
    sh "$repo/install.sh" --prefix "$T/apps%U" >/dev/null || return 1
    out=$("$T/apps%U/bin/wine-cwd-fix-desktop" 2>&1); rc=$?
    assert_eq "$rc" 2 "(% in install path)" && assert_contains "$out" "contains '%'" &&
    assert_no_file "$XDG_DATA_HOME/applications/cockos-reaper.desktop" || return 1
    out=$(sh "$repo/install.sh" --prefix "$T/tab	here" 2>&1); rc=$?
    assert_eq "$rc" 2 "(tab in prefix)" && assert_contains "$out" "control character"
}
t_desktop_padded_keys_and_groups() {
    make_entry cockos-reaper.desktop "unused" ""
    printf '[Desktop Entry]\nType=Application\nName=Reaper\nExec = /bin/true %%U\nActions=a;\n[Desktop Action a]\nName=A\nExec\t=\t/bin/true --a\n[X-Other Group]\nExec=leave-me\n' \
        >"$T/sys/share/applications/cockos-reaper.desktop"
    wine-cwd-fix-desktop >/dev/null || return 1
    f="$XDG_DATA_HOME/applications/cockos-reaper.desktop"; b=$(cat "$f")
    assert_contains "$b" "Exec=$repo/bin/with-wine-cwd-fix /bin/true %U" &&
    assert_contains "$b" "Exec=$repo/bin/with-wine-cwd-fix /bin/true --a" &&
    assert_contains "$b" "Exec=leave-me" && validate_entry "$f"
}
t_desktop_skips_dbus_entries() {
    make_entry org.example.Reaper.desktop "/bin/true %U" "DBusActivatable = true
"
    out=$(wine-cwd-fix-desktop reaper); rc=$?
    assert_eq "$rc" 0 && assert_contains "$out" "D-Bus" && assert_no_file "$XDG_DATA_HOME/applications/org.example.Reaper.desktop" || return 1
    printf '[Desktop Entry]\nType=Application\nName=Reaper\nDBusActivatable=true\n' >"$T/sys/share/applications/org.example.Reaper.desktop"
    out=$(wine-cwd-fix-desktop reaper)
    assert_contains "$out" "D-Bus" && assert_no_file "$XDG_DATA_HOME/applications/org.example.Reaper.desktop" || return 1
    printf '[Desktop Entry]\nType=Application\nName=Reaper\n' >"$T/sys/share/applications/org.example.Reaper.desktop"
    out=$(wine-cwd-fix-desktop reaper)
    assert_contains "$out" "no Exec" && assert_no_file "$XDG_DATA_HOME/applications/org.example.Reaper.desktop"
}
t_desktop_skips_sandboxed_explicit_file() {
    printf '[Desktop Entry]\nType=Application\nName=App\nExec=env FOO=bar /usr/bin/flatpak --user run net.example.App\n' >"$T/app.desktop"
    out=$(wine-cwd-fix-desktop --file "$T/app.desktop"); rc=$?
    assert_eq "$rc" 1 "(explicit file skipped)" && assert_contains "$out" "Flatpak" && assert_no_file "$XDG_DATA_HOME/applications/app.desktop" || return 1
    printf '[Desktop Entry]\nType=Application\nName=App\nExec=/snap/bin/reaper %%U\n' >"$T/app.desktop"
    out=$(wine-cwd-fix-desktop --file "$T/app.desktop"); rc=$?
    assert_eq "$rc" 1 && assert_contains "$out" "Snap" && assert_no_file "$XDG_DATA_HOME/applications/app.desktop"
}
t_desktop_launcher_path_with_space() {
    mkdir -p "$T/with space"
    sh "$repo/install.sh" --prefix "$T/with space" >/dev/null || return 1
    make_entry cockos-reaper.desktop "reaper"
    "$T/with space/bin/wine-cwd-fix-desktop" >/dev/null
    assert_contains "$(cat "$XDG_DATA_HOME/applications/cockos-reaper.desktop")" "Exec=\"$T/with space/bin/with-wine-cwd-fix\" reaper"
}

# --- install / uninstall -------------------------------------------------
snapshot() { (cd "$T" && find . -path ./sys -prune -o -print | LC_ALL=C sort); }
t_install_dry_run_changes_nothing() {
    before=$(snapshot)
    out=$(sh "$repo/install.sh" --dry-run)
    assert_contains "$out" "would copy" && assert_eq "$(snapshot)" "$before"
}
t_install_uninstall_roundtrip_leaves_nothing() {
    make_entry com.bitwig.BitwigStudio.desktop "bitwig-studio"
    before=$(snapshot)
    sh "$repo/install.sh" >/dev/null || return 1
    assert_file "$HOME/.local/bin/with-wine-cwd-fix" && assert_file "$HOME/.local/libexec/wine-cwd-fix/wine" || return 1
    [ -x "$HOME/.local/bin/with-wine-cwd-fix" ] || _fail "not executable" || return 1
    out=$(sh "$repo/install.sh")
    assert_not_contains "$out" "installed " || return 1
    "$HOME/.local/bin/wine-cwd-fix-desktop" >/dev/null
    assert_contains "$(cat "$XDG_DATA_HOME/applications/com.bitwig.BitwigStudio.desktop")" "$HOME/.local/bin/with-wine-cwd-fix" || return 1
    # The installed copy works on its own (finds its loader).
    out=$(WINEPREFIX="$T/prefix" "$HOME/.local/bin/with-wine-cwd-fix" fake-daw)
    assert_contains "$out" "WINELOADER=$HOME/.local/libexec/wine-cwd-fix/wine" || return 1
    out=$(sh "$repo/uninstall.sh" --dry-run)
    assert_contains "$out" "would remove" && assert_file "$HOME/.local/bin/with-wine-cwd-fix" || return 1
    sh "$repo/uninstall.sh" >/dev/null || return 1
    left=$(cd "$T" && find home -type f)
    assert_eq "$left" "" "(files left after uninstall)" || return 1
    assert_no_file "$HOME/.local/libexec/wine-cwd-fix" || return 1
    # Only empty directories created by mkdir -p may remain (e.g. ~/.local/bin).
    printf '%s\n' "$before" >"$T/sys/before"
    snapshot | grep -vxF -f "$T/sys/before" | while read -r p; do
        [ -d "$T/$p" ] || { _fail "left behind: $p"; exit 1; }
    done || return 1
    sh "$repo/uninstall.sh" >/dev/null; assert_eq "$?" 0 "(second uninstall)"
}
t_uninstall_purge_config() {
    mkdir -p "$XDG_CONFIG_HOME/wine-cwd-fix"; echo dir=drive_c >"$XDG_CONFIG_HOME/wine-cwd-fix/config"
    sh "$repo/install.sh" >/dev/null
    out=$(sh "$repo/uninstall.sh"); assert_contains "$out" "kept your settings" || return 1
    sh "$repo/uninstall.sh" --purge >/dev/null
    assert_no_file "$XDG_CONFIG_HOME/wine-cwd-fix"
}
t_install_custom_prefix_and_bad_option() {
    sh "$repo/install.sh" --prefix "$T/opt" >/dev/null || return 1
    assert_file "$T/opt/bin/wine-cwd-fix-desktop" || return 1
    sh "$repo/install.sh" --what >/dev/null 2>&1; assert_eq "$?" 2 || return 1
    sh "$repo/uninstall.sh" --prefix "$T/opt" >/dev/null
    assert_eq "$(find "$T/opt" -type f)" ""
}
# Review #1: install and uninstall only touch files they own.
t_empty_prefix_is_rejected() {
    out=$(sh "$repo/install.sh" --prefix= 2>&1); rc=$?
    assert_eq "$rc" 2 "(install)" && assert_contains "$out" "empty" || return 1
    out=$(sh "$repo/uninstall.sh" --prefix= --dry-run 2>&1); rc=$?
    assert_eq "$rc" 2 "(uninstall)" && assert_contains "$out" "empty" && assert_not_contains "$out" "/libexec"
}
t_install_refuses_foreign_file() {
    mkdir -p "$T/p/bin"; echo "user file" >"$T/p/bin/with-wine-cwd-fix"
    out=$(sh "$repo/install.sh" --prefix "$T/p" --dry-run 2>&1); rc=$?
    assert_eq "$rc" 1 "(dry run)" && assert_contains "$out" "conflict" && assert_not_contains "$out" "would copy $T/p/bin/with-wine-cwd-fix" || return 1
    out=$(sh "$repo/install.sh" --prefix "$T/p" 2>&1); rc=$?
    assert_eq "$rc" 1 "(install)" && assert_contains "$out" "conflict" || return 1
    assert_eq "$(cat "$T/p/bin/with-wine-cwd-fix")" "user file" && assert_no_file "$T/p/bin/wine-cwd-fix-desktop"
}
t_install_refuses_symlink_destination() {
    mkdir -p "$T/p/bin"; ln -s "$T/nowhere" "$T/p/bin/wine-cwd-fix-desktop"
    out=$(sh "$repo/install.sh" --prefix "$T/p" 2>&1); rc=$?
    assert_eq "$rc" 1 && assert_contains "$out" "symlink" || return 1
    [ -L "$T/p/bin/wine-cwd-fix-desktop" ] || _fail "symlink replaced"
}
t_install_updates_its_own_older_copy() {
    cp -R "$repo" "$T/old"; rm -rf "$T/old/.git"; echo "# older" >>"$T/old/bin/with-wine-cwd-fix"
    sh "$T/old/install.sh" --prefix "$T/p" >/dev/null || return 1
    out=$(sh "$repo/install.sh" --prefix "$T/p" 2>&1); rc=$?
    assert_eq "$rc" 0 && assert_contains "$out" "updated" || return 1
    assert_eq "$(cksum <"$T/p/bin/with-wine-cwd-fix")" "$(cksum <"$repo/bin/with-wine-cwd-fix")"
}
t_uninstall_keeps_files_changed_after_install() {
    sh "$repo/install.sh" --prefix "$T/p" >/dev/null || return 1
    echo "user replacement" >"$T/p/bin/with-wine-cwd-fix"
    out=$(sh "$repo/uninstall.sh" --prefix "$T/p" --dry-run 2>&1)
    assert_contains "$out" "keep" && assert_not_contains "$out" "would remove $T/p/bin/with-wine-cwd-fix" || return 1
    out=$(sh "$repo/uninstall.sh" --prefix "$T/p" 2>&1)
    assert_contains "$out" "kept" && assert_eq "$(cat "$T/p/bin/with-wine-cwd-fix")" "user replacement" &&
    assert_no_file "$T/p/bin/wine-cwd-fix-desktop" && assert_no_file "$T/p/libexec/wine-cwd-fix/wine"
}
t_uninstall_never_installed_prefix_removes_nothing() {
    mkdir -p "$T/p/bin"; echo "user file" >"$T/p/bin/with-wine-cwd-fix"
    out=$(sh "$repo/uninstall.sh" --prefix "$T/p" 2>&1)
    assert_eq "$(cat "$T/p/bin/with-wine-cwd-fix")" "user file"
}
t_uninstall_does_not_run_binaries_at_prefix() {
    mkdir -p "$T/p/bin"
    printf '#!/bin/sh\ntouch "%s/ran"\n' "$T" >"$T/p/bin/wine-cwd-fix-desktop"; chmod +x "$T/p/bin/wine-cwd-fix-desktop"
    sh "$repo/uninstall.sh" --prefix "$T/p" >/dev/null 2>&1
    assert_no_file "$T/ran" && assert_file "$T/p/bin/wine-cwd-fix-desktop"
}
t_uninstall_without_record_removes_only_identical_files() {
    # An install made before the install record existed: same content = ours.
    sh "$repo/install.sh" --prefix "$T/p" >/dev/null || return 1
    rm -f "$T/p/libexec/wine-cwd-fix/install-record"
    echo "changed" >>"$T/p/bin/wine-cwd-fix-desktop"
    sh "$repo/uninstall.sh" --prefix "$T/p" >/dev/null 2>&1
    assert_no_file "$T/p/bin/with-wine-cwd-fix" && assert_file "$T/p/bin/wine-cwd-fix-desktop"
}
# Review r2-1: the install record is owned like any other file.
t_install_refuses_foreign_install_record() {
    r="$T/p/libexec/wine-cwd-fix/install-record"; mkdir -p "${r%/*}"
    for content in "user notes" "$(printf '# wine-cwd-fix install record: <crc> <size> <file below the prefix>. Used by install.sh/uninstall.sh.\nnot a record line')"; do
        printf '%s\n' "$content" >"$r"
        out=$(sh "$repo/install.sh" --prefix "$T/p" --dry-run 2>&1); rc=$?
        assert_eq "$rc" 1 "(dry run)" && assert_contains "$out" "conflict" && assert_contains "$out" "install-record" || return 1
        out=$(sh "$repo/install.sh" --prefix "$T/p" 2>&1); rc=$?
        assert_eq "$rc" 1 "(install)" && assert_eq "$(cat "$r")" "$content" "(record kept)" &&
        assert_no_file "$T/p/bin/with-wine-cwd-fix" || return 1
    done
}
t_install_refuses_symlink_or_folder_record() {
    r="$T/p/libexec/wine-cwd-fix/install-record"; mkdir -p "${r%/*}"
    ln -s "$T/elsewhere" "$r"
    out=$(sh "$repo/install.sh" --prefix "$T/p" 2>&1); rc=$?
    assert_eq "$rc" 1 "(symlink)" || return 1
    [ -L "$r" ] || { _fail "symlink record replaced"; return 1; }
    rm "$r"; mkdir "$r"
    out=$(sh "$repo/install.sh" --prefix "$T/p" 2>&1); rc=$?
    assert_eq "$rc" 1 "(folder)" && assert_no_file "$T/p/bin/with-wine-cwd-fix" || return 1
    [ -d "$r" ] || { _fail "folder record touched"; return 1; }
}
t_install_refuses_blocked_parent_folder() {
    mkdir -p "$T/p/libexec"; echo "user file" >"$T/p/libexec/wine-cwd-fix"
    out=$(sh "$repo/install.sh" --prefix "$T/p" 2>&1); rc=$?
    assert_eq "$rc" 1 && assert_contains "$out" "not a folder" && assert_no_file "$T/p/bin/with-wine-cwd-fix" &&
    assert_eq "$(cat "$T/p/libexec/wine-cwd-fix")" "user file"
}
t_uninstall_keeps_foreign_install_record() {
    r="$T/p/libexec/wine-cwd-fix/install-record"; mkdir -p "${r%/*}"; echo "user notes" >"$r"
    out=$(sh "$repo/uninstall.sh" --prefix "$T/p" --dry-run 2>&1)
    assert_contains "$out" "would keep $r" || return 1
    out=$(sh "$repo/uninstall.sh" --prefix "$T/p" 2>&1)
    assert_contains "$out" "kept       $r" && assert_eq "$(cat "$r")" "user notes"
}
t_uninstall_purge_only_removes_config_file() {
    mkdir -p "$XDG_CONFIG_HOME/wine-cwd-fix"; echo dir=drive_c >"$XDG_CONFIG_HOME/wine-cwd-fix/config"
    echo "keep me" >"$XDG_CONFIG_HOME/wine-cwd-fix/user-notes"
    out=$(sh "$repo/uninstall.sh" --prefix "$T/never" --purge --dry-run)
    assert_contains "$out" "would remove $XDG_CONFIG_HOME/wine-cwd-fix/config" && assert_contains "$out" "user-notes" || return 1
    sh "$repo/uninstall.sh" --prefix "$T/never" --purge >/dev/null
    assert_no_file "$XDG_CONFIG_HOME/wine-cwd-fix/config" && assert_file "$XDG_CONFIG_HOME/wine-cwd-fix/user-notes"
}
# Review #9: a missing tool is named before anything happens.
t_missing_tool_is_named_first() {
    mkdir -p "$T/minbin"
    for tool in sh awk sed grep tr readlink mktemp stat cp mv chmod mkdir dirname basename id cat rm rmdir tail; do
        p=$(PATH=$sys_path command -v "$tool") && ln -s "$p" "$T/minbin/$tool"
    done
    out=$(PATH="$T/minbin" sh "$repo/install.sh" --prefix "$T/p" 2>&1); rc=$?
    assert_eq "$rc" 1 "(install)" && assert_contains "$out" "missing commands: cksum" && assert_no_file "$T/p" || return 1
    out=$(PATH="$T/minbin" sh "$repo/uninstall.sh" --prefix "$T/p" 2>&1); rc=$?
    assert_eq "$rc" 1 "(uninstall)" && assert_contains "$out" "missing commands: cksum" || return 1
    out=$(PATH="$T/minbin" sh "$repo/bin/wine-cwd-fix-desktop" 2>&1); rc=$?
    assert_eq "$rc" 1 "(desktop)" && assert_contains "$out" "cksum command is missing" || return 1
    rm "$T/minbin/stat"; cp "$fixtures/wine" "$T/minbin/wine"
    out=$(PATH="$T/minbin" WINEPREFIX="$T/prefix" sh "$loader" 2>&1); rc=$?
    assert_eq "$rc" 127 "(loader)" && assert_contains "$out" "'stat' command is missing"
}
t_launcher_names_missing_tool() {
    # A tool that disappears after install: --check fails with a name, and the
    # DAW still starts (without the fix) instead of a raw "not found".
    mkdir -p "$T/lb"
    for tool in sh readlink dirname sed cat; do ln -s "$(PATH=$sys_path command -v "$tool")" "$T/lb/$tool"; done
    cp "$fixtures/fake-daw" "$fixtures/wine" "$T/lb/"
    out=$(PATH="$T/lb" sh "$repo/bin/with-wine-cwd-fix" --check 2>&1); rc=$?
    assert_eq "$rc" 1 "(--check)" && assert_contains "$out" "'stat' command is missing" || return 1
    out=$(PATH="$T/lb" FAKE_DAW_EXIT=4 sh "$repo/bin/with-wine-cwd-fix" fake-daw 2>&1); rc=$?
    assert_eq "$rc" 4 "(DAW still starts)" && assert_contains "$out" "missing" && assert_contains "$out" "fake-daw WINELOADER=" &&
    assert_not_contains "$out" "not found"
}
# Review r2 (#9): with ANY one tool missing, the whole workflow (install,
# check, launch, menu entries, uninstall) either works or stops with a named
# "missing" message before changing anything - never a raw "not found".
t_every_missing_tool_fails_cleanly() {
    tools="awk sed grep tr readlink mktemp stat cp mv chmod mkdir dirname basename id cat rm rmdir tail cksum"
    mkdir -p "$T/all"
    for tool in sh $tools; do
        p=$(PATH=$sys_path command -v "$tool") && ln -s "$p" "$T/all/$tool"
    done
    cp "$fixtures/wine" "$fixtures/fake-daw" "$T/all/"; printf '#!/bin/sh\n' >"$T/all/yabridgectl"; chmod +x "$T/all/yabridgectl"
    make_entry cockos-reaper.desktop "reaper"
    for tool in $tools; do
        w="$T/w-$tool"; mkdir -p "$w/bin" "$w/home"
        for f in "$T/all/"*; do [ "${f##*/}" = "$tool" ] || ln -s "$f" "$w/bin/${f##*/}"; done
        out=$( (
            export HOME="$w/home" XDG_DATA_HOME="$w/home/.local/share" XDG_STATE_HOME="$w/home/.local/state" PATH="$w/bin"
            sh "$repo/install.sh" --prefix "$w/p"; echo "rc=$?"
            if [ -x "$w/p/bin/with-wine-cwd-fix" ]; then
                "$w/p/bin/with-wine-cwd-fix" --check; echo "rc=$?"
                WINEPREFIX="$T/prefix" "$w/p/bin/with-wine-cwd-fix" fake-daw; echo "rc=$?"
                "$w/p/bin/wine-cwd-fix-desktop"; echo "rc=$?"
            fi
            sh "$repo/uninstall.sh" --prefix "$w/p"; echo "rc=$?"
        ) 2>&1 )
        case $out in *"not found"*|*"No such file"*|*"can't"*) _fail "without $tool:"; printf '%s\n' "$out" | sed 's/^/      | /'; return 1 ;; esac
        case $out in *rc=[1-9]*) assert_contains "$out" "missing" "(without $tool)" || return 1 ;; esac
    done
}
t_install_unwritable_prefix_explains() {
    [ "$(id -u)" = 0 ] && { echo "SKIP:root can write anywhere"; return 0; }
    mkdir -p "$T/ro"; chmod 555 "$T/ro"
    out=$(sh "$repo/install.sh" --prefix "$T/ro/x" 2>&1); rc=$?
    chmod 755 "$T/ro"
    assert_eq "$rc" 1 && assert_contains "$out" "never uses sudo"
}

# --- CI scripts (review #5, #12) ----------------------------------------
fake_real_wine() {
    mkdir -p "$T/rw"; cp "$fixtures/fake-real-wine/wine" "$fixtures/fake-real-wine/wineserver" "$T/rw/"; chmod +x "$T/rw/"*
    rm -f "$T/fakebin/wine"
}
t_real_wine_check_logic_with_fake_wine() {
    fake_real_wine
    out=$(PATH="$T/rw:$sys_path" sh "$repo/tests/real-wine.sh" 2>&1); rc=$?
    assert_eq "$rc" 0 && assert_contains "$out" "ok: Wine reports C:\\ with the fix" && assert_contains "$out" "without fix: \\\\?\\unix"
}
t_real_wine_required_fails_without_wine() {
    if PATH="$sys_path" command -v wine >/dev/null 2>&1; then echo "SKIP:real wine on PATH"; return 0; fi
    out=$(PATH="$sys_path" sh "$repo/tests/real-wine.sh" 2>&1); rc=$?
    assert_eq "$rc" 0 "(optional)" && assert_contains "$out" "SKIP" || return 1
    out=$(PATH="$sys_path" REQUIRE_WINE=1 sh "$repo/tests/real-wine.sh" 2>&1); rc=$?
    assert_eq "$rc" 1 "(REQUIRE_WINE=1)" && assert_contains "$out" "FAIL"
}
t_real_wine_shows_boot_log_on_failure() {
    fake_real_wine
    out=$(PATH="$T/rw:$sys_path" FAKE_BOOT_EXIT=134 FAKE_BOOT_MSG="free(): invalid pointer" sh "$repo/tests/real-wine.sh" 2>&1); rc=$?
    assert_eq "$rc" 1 && assert_contains "$out" "134" && assert_contains "$out" "free(): invalid pointer" || return 1
    mkdir -p "$T/logs"
    PATH="$T/rw:$sys_path" FAKE_BOOT_EXIT=134 WINE_CWD_FIX_LOG_DIR="$T/logs" sh "$repo/tests/real-wine.sh" >/dev/null 2>&1
    assert_file "$T/logs/wineboot.log"
}
t_real_wine_checks_wine_exit_status() {
    # cmd.exe prints the expected folder but Wine fails: that is a failure.
    fake_real_wine
    out=$(PATH="$T/rw:$sys_path" FAKE_CMD_EXIT=3 FAKE_CMD_MSG="err:module:import_dll failed" sh "$repo/tests/real-wine.sh" 2>&1); rc=$?
    assert_eq "$rc" 1 && assert_contains "$out" "exited with 3" && assert_contains "$out" "import_dll failed"
}
t_make_lint_requires_shellcheck() {
    command -v make >/dev/null 2>&1 || { echo "SKIP:make not installed"; return 0; }
    mkdir -p "$T/nolint"
    for tool in sh make; do ln -s "$(command -v "$tool")" "$T/nolint/$tool"; done
    out=$(cd "$repo" && PATH="$T/nolint" make lint 2>&1); rc=$?
    [ "$rc" != 0 ] || _fail "make lint passed without shellcheck" || return 1
    assert_contains "$out" "shellcheck is not installed"
}

# --- release placeholders (review #7, #8; r2-2) -----------------------
# The suite must pass both before the release values are filled in and
# after: tests about the live tree accept either state, and the fill-in
# workflow itself runs on a small fixture tree.
# Files that may name the placeholders: the release tool and its docs/tests.
placeholder_files() { # token
    grep -rlw --exclude-dir=.git -e "$1" "$repo" |
        grep -vxF -e "$repo/tools/release.sh" -e "$repo/tests/run.sh" -e "$repo/Makefile" -e "$repo/CONTRIBUTING.md" -e "$repo/CHANGELOG.md"
}
t_release_placeholders_live_in_one_place() {
    # Each placeholder is either still in its one place, or filled in (gone).
    for pair in ARTICLE_URL:README.md COPYRIGHT_HOLDER:LICENSE; do
        tok=${pair%%:*}; file=${pair#*:}
        files=$(placeholder_files "$tok")
        [ -z "$files" ] && continue
        assert_eq "$files" "$repo/$file" "($tok)" && assert_eq "$(grep -cw "$tok" "$repo/$file")" 1 "($tok lines)" || return 1
    done
}
t_release_check_matches_placeholder_state() {
    command -v make >/dev/null 2>&1 || { echo "SKIP:make not installed"; return 0; }
    out=$(cd "$repo" && make -s release-check 2>&1); rc=$?
    if [ -n "$(placeholder_files ARTICLE_URL)$(placeholder_files COPYRIGHT_HOLDER)" ]; then
        [ "$rc" != 0 ] || _fail "release-check passed with placeholders" || return 1
        assert_contains "$out" "placeholders are still in"
    else
        assert_eq "$rc" 0 "(release-check with values filled in)" || { printf '%s\n' "$out"; return 1; }
    fi
}
release_fixture() { # a tiny tree with both placeholders, like the repo before release
    mkdir -p "$T/r/tools"; cp "$repo/tools/release.sh" "$T/r/tools/"
    printf 'Background: [article](ARTICLE_URL)\n' >"$T/r/README.md"
    printf 'MIT License\n\nCopyright (c) 2026 COPYRIGHT_HOLDER\n' >"$T/r/LICENSE"
}
t_release_check_fails_while_placeholders_remain() {
    release_fixture
    out=$(sh "$T/r/tools/release.sh" check 2>&1); rc=$?
    assert_eq "$rc" 1 && assert_contains "$out" "README.md:1" && assert_contains "$out" "LICENSE:3"
}
t_suite_passes_with_release_values_filled() {
    # The whole suite again, on a copy with the release values filled in.
    [ "${WINE_CWD_FIX_TEST_NESTED:-0}" = 1 ] && { echo "SKIP:nested run"; return 0; }
    cp -R "$repo" "$T/filled"; rm -rf "$T/filled/.git"
    if [ -n "$(placeholder_files ARTICLE_URL)" ]; then
        sh "$T/filled/tools/release.sh" set "ARTICLE_URL=https://example.org/article?a=1&b=2" >/dev/null || return 1
    fi
    if [ -n "$(placeholder_files COPYRIGHT_HOLDER)" ]; then
        sh "$T/filled/tools/release.sh" set "COPYRIGHT_HOLDER=Example Rights Holder" >/dev/null || return 1
    fi
    sh "$T/filled/tools/release.sh" check >/dev/null || _fail "release check fails on the filled copy" || return 1
    out=$(WINE_CWD_FIX_TEST_NESTED=1 PATH="$sys_path" sh "$T/filled/tests/run.sh" 2>&1); rc=$?
    assert_eq "$rc" 0 "(suite on the filled copy)" || { printf '%s\n' "$out" | grep -E '^(FAIL|    |[0-9]+ passed)' | sed 's/^/      | /'; return 1; }
}
t_release_values_substitute_once_then_check_passes() {
    release_fixture
    out=$(sh "$T/r/tools/release.sh" set ARTICLE_URL=http://insecure.example COPYRIGHT_HOLDER=x 2>&1); rc=$?
    assert_eq "$rc" 2 "(http URL refused)" && assert_contains "$(cat "$T/r/README.md")" "(ARTICLE_URL)" || return 1
    out=$(sh "$T/r/tools/release.sh" set ARTICLE_URL=https://example.org/a COPYRIGHT_HOLDER= 2>&1); rc=$?
    assert_eq "$rc" 2 "(empty holder refused)" || return 1
    sh "$T/r/tools/release.sh" set "ARTICLE_URL=https://example.org/post?a=1&b=2#x" "COPYRIGHT_HOLDER=A & B / C #1 \\ D" || return 1
    assert_contains "$(cat "$T/r/README.md")" "[article](https://example.org/post?a=1&b=2#x)" &&
    assert_contains "$(cat "$T/r/LICENSE")" "Copyright (c) 2026 A & B / C #1 \\ D" || return 1
    out=$(sh "$T/r/tools/release.sh" check 2>&1); rc=$?
    assert_eq "$rc" 0 "(check after set)" || { printf '%s\n' "$out"; return 1; }
    out=$(sh "$T/r/tools/release.sh" set ARTICLE_URL=https://example.org/b 2>&1); rc=$?
    assert_eq "$rc" 1 "(second fill refused)" && assert_contains "$(cat "$T/r/README.md")" "post?a=1&b=2#x"
}

# --- repo hygiene --------------------------------------------------------
t_repo_slug_is_consistent() {
    slug=$(cat "$repo/REPO_SLUG")
    bad=$(grep -rnoE 'github\.com/nap-audio/[A-Za-z0-9._-]+' "$repo" --exclude-dir=.git | grep -v "github.com/$slug" || true)
    assert_eq "$bad" "" "(links not matching REPO_SLUG)"
}

# shellcheck disable=SC2013 # test names are single words
for t in $(sed -n 's/^\(t_[a-z0-9_]*\)() {.*/\1/p' "$0"); do
    run_test "$t"
done
printf '\n%d passed, %d failed, %d skipped\n' "$pass" "$fail" "$skip"
[ "$fail" = 0 ] || { printf 'failed:%s\n' "$failed_names"; exit 1; }
