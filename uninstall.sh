#!/bin/sh
# Remove what install.sh and wine-cwd-fix-desktop created. No sudo.
# Only files that are still exactly as they were installed are removed;
# anything changed since (or not ours) is listed and kept. Safe to run again.
set -eu

usage() {
    cat <<EOF
Usage: ./uninstall.sh [--prefix DIR] [--dry-run] [--purge]

  --prefix DIR  the prefix you installed to (default: ~/.local)
  --dry-run     print what would happen, change nothing
  --purge       also delete your settings file (~/.config/wine-cwd-fix/config)
EOF
}

missing=""
# Everything uninstall.sh and the menu-entry cleanup it runs use, checked
# before anything is removed.
for tool in cksum awk sed grep tr readlink rm rmdir dirname basename mkdir mktemp mv chmod cat; do
    command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
if [ -n "$missing" ]; then
    printf 'uninstall.sh: missing commands:%s. Install coreutils, grep, sed and awk (or busybox) first.\n' "$missing" >&2
    exit 1
fi

prefix="${HOME:?HOME is not set}/.local"
dry=0
purge=0
while [ $# -gt 0 ]; do
    case $1 in
        --prefix) [ $# -ge 2 ] || { usage >&2; exit 2; }; prefix=$2; shift 2 ;;
        --prefix=*) prefix=${1#--prefix=}; shift ;;
        --dry-run|-n) dry=1; shift ;;
        --purge) purge=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'uninstall.sh: unknown option %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done
[ -n "$prefix" ] || { echo "uninstall.sh: --prefix is empty; give the folder you installed to, e.g. --prefix ~/.local" >&2; exit 2; }
case $prefix in
    *[[:cntrl:]]*) echo "uninstall.sh: the --prefix path contains a control character" >&2; exit 2 ;;
    /*) ;;
    *) prefix="$(pwd)/$prefix" ;;
esac
while :; do case $prefix in ?*/) prefix=${prefix%/} ;; *) break ;; esac; done
# The menu-entry tool records its install by its real path; match that.
[ ! -d "$prefix" ] || prefix=$(cd -- "$prefix" && pwd -P)

src=$(dirname -- "$(readlink -f -- "$0")")
record="$prefix/libexec/wine-cwd-fix/install-record"
id_of() { cksum <"$1" | awk '{ print $1 " " $2 }'; }
# Trust the record only if it is exactly what install.sh writes (same check
# as there); anything else at that path is kept and not used.
record_magic='# wine-cwd-fix install record: <crc> <size> <file below the prefix>. Used by install.sh/uninstall.sh.'
record_ours() {
    [ -f "$record" ] && [ ! -L "$record" ] && MAGIC=$record_magic awk '
        NR == 1 { if ($0 != ENVIRON["MAGIC"]) bad = 1; next }
        !/^[0-9]+ [0-9]+ (bin\/with-wine-cwd-fix|bin\/wine-cwd-fix-desktop|libexec\/wine-cwd-fix\/wine)$/ { bad = 1 }
        END { exit (bad || NR == 0) }' "$record" 2>/dev/null
}
if record_ours; then rec_ok=1; else rec_ok=0; fi
recorded() { [ "$rec_ok" = 1 ] && awk -v t="$1" '$3 == t { id = $1 " " $2 } END { print id }' "$record"; }
say_rm() { if [ "$dry" = 1 ]; then printf 'would remove %s\n' "$1"; else rm -f -- "$1"; printf 'removed    %s\n' "$1"; fi; }
say_keep() { if [ "$dry" = 1 ]; then printf 'would keep %s: %s\n' "$1" "$2"; else printf 'kept       %s: %s\n' "$1" "$2"; fi; }

# Menu entries first. Always this checkout's tool, never a program found at
# the prefix (that could be anything); it removes only entries the
# installation at this prefix made and that nobody edited since.
set -- --remove --owner "$prefix/bin/with-wine-cwd-fix"
[ "$dry" = 0 ] || set -- "$@" --dry-run
sh "$src/bin/wine-cwd-fix-desktop" "$@"

grep -v '^#' "$src/MANIFEST" | while read -r from to; do
    [ -n "$from" ] || continue
    dest="$prefix/$to"
    if [ -L "$dest" ]; then
        say_keep "$dest" "it is a symlink, not something install.sh made"
    elif [ ! -e "$dest" ]; then
        printf 'not there  %s\n' "$dest"
    elif [ ! -f "$dest" ]; then
        say_keep "$dest" "not a regular file"
    else
        have=$(id_of "$dest" 2>/dev/null) || have=unreadable
        rec=$(recorded "$to" || true)
        # Ours: exactly as recorded at install time, or identical to this
        # version's file (installs made before the record existed).
        if { [ -n "$rec" ] && [ "$have" = "$rec" ]; } || [ "$have" = "$(id_of "$src/$from")" ]; then
            say_rm "$dest"
        else
            say_keep "$dest" "changed after install or not from wine-cwd-fix; delete it yourself if you don't need it"
        fi
    fi
done

if [ "$rec_ok" = 1 ]; then
    say_rm "$record"
elif [ -L "$record" ]; then
    say_keep "$record" "it is a symlink, not a wine-cwd-fix install record"
elif [ -e "$record" ]; then
    say_keep "$record" "not a wine-cwd-fix install record"
fi
if [ "$dry" = 0 ]; then
    # Only our own folder, and libexec if that left it empty.
    rmdir -- "$prefix/libexec/wine-cwd-fix" 2>/dev/null || true
    rmdir -- "$prefix/libexec" 2>/dev/null || true
fi

config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/wine-cwd-fix"
config="$config_dir/config"
if [ -d "$config_dir" ]; then
    if [ "$purge" = 1 ]; then
        rm_cfg=0
        if [ -f "$config" ] || [ -L "$config" ]; then rm_cfg=1; say_rm "$config"; fi
        others=""
        for f in "$config_dir"/* "$config_dir"/.[!.]* "$config_dir"/..?*; do
            [ -e "$f" ] || [ -L "$f" ] || continue
            if [ "$f" = "$config" ] && [ "$rm_cfg" = 1 ]; then continue; fi
            others="$others${f##*/} "
        done
        if [ -n "$others" ]; then
            say_keep "$config_dir" "it has other files you put there: $others"
        elif [ "$dry" = 1 ]; then
            printf 'would remove %s (empty)\n' "$config_dir"
        else
            rmdir -- "$config_dir" && printf 'removed    %s\n' "$config_dir"
        fi
    else
        printf 'kept your settings in %s (use --purge to delete the config file)\n' "$config_dir"
    fi
fi
[ "$dry" = 0 ] || echo "Dry run: nothing changed."
