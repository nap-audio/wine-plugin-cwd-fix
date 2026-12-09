#!/bin/sh
# Install wine-cwd-fix for the current user (default: ~/.local). No sudo.
# Safe to run again. It replaces only files it installed itself and that are
# unchanged since (an install record per prefix keeps their checksums). If
# anything else is in the way it lists it and changes nothing.
set -eu

usage() {
    cat <<EOF
Usage: ./install.sh [--prefix DIR] [--dry-run]

  --prefix DIR  install below DIR (default: ~/.local) -> DIR/bin, DIR/libexec
  --dry-run     print what would happen, change nothing
EOF
}

missing=""
# Everything install.sh and the installed tools use, so a missing one is
# named here instead of failing halfway.
for tool in cksum awk sed grep tr readlink mktemp stat cp mv chmod mkdir dirname basename id cat rm rmdir tail; do
    command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
if [ -n "$missing" ]; then
    printf 'install.sh: missing commands:%s. Install coreutils, grep, sed and awk (or busybox) first.\n' "$missing" >&2
    exit 1
fi

prefix="${HOME:?HOME is not set}/.local"
dry=0
while [ $# -gt 0 ]; do
    case $1 in
        --prefix) [ $# -ge 2 ] || { usage >&2; exit 2; }; prefix=$2; shift 2 ;;
        --prefix=*) prefix=${1#--prefix=}; shift ;;
        --dry-run|-n) dry=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'install.sh: unknown option %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done
[ -n "$prefix" ] || { echo "install.sh: --prefix is empty; give a folder, e.g. --prefix ~/.local" >&2; exit 2; }
case $prefix in
    *[[:cntrl:]]*) echo "install.sh: the --prefix path contains a tab, newline or other control character; pick a simpler path" >&2; exit 2 ;;
    /*) ;;
    *) prefix="$(pwd)/$prefix" ;;
esac
while :; do case $prefix in ?*/) prefix=${prefix%/} ;; *) break ;; esac; done

src=$(dirname -- "$(readlink -f -- "$0")")
record="$prefix/libexec/wine-cwd-fix/install-record"
[ "$(id -u)" != 0 ] || printf 'note: you are root; this installs into %s. Normally run it as your own user.\n' "$prefix"

# Shell-quote a value for the copy-and-paste lines we print.
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
# Content identity: "<crc> <size>".
id_of() { cksum <"$1" | awk '{ print $1 " " $2 }'; }

# The install record is ours only if it has exactly our header and lines;
# anything else at that path is someone else's file and is left alone.
record_magic='# wine-cwd-fix install record: <crc> <size> <file below the prefix>. Used by install.sh/uninstall.sh.'
record_state() { # none | ours | symlink | notfile | foreign
    if [ -L "$record" ]; then echo symlink
    elif [ ! -e "$record" ]; then echo none
    elif [ ! -f "$record" ]; then echo notfile
    elif MAGIC=$record_magic awk '
        NR == 1 { if ($0 != ENVIRON["MAGIC"]) bad = 1; next }
        !/^[0-9]+ [0-9]+ (bin\/with-wine-cwd-fix|bin\/wine-cwd-fix-desktop|libexec\/wine-cwd-fix\/wine)$/ { bad = 1 }
        END { exit (bad || NR == 0) }' "$record" 2>/dev/null; then echo ours
    else echo foreign
    fi
}
rstate=$(record_state)
recorded() { [ "$rstate" = ours ] && awk -v t="$1" '$3 == t { id = $1 " " $2 } END { print id }' "$record"; }
# Print the first folder on the way from the prefix to $1 that exists but is
# not a folder (a file or a dangling symlink there would make mkdir fail).
blocked() {
    p=$(dirname -- "$1")
    while [ "${#p}" -ge "${#prefix}" ]; do
        if { [ -e "$p" ] || [ -L "$p" ]; } && [ ! -d "$p" ]; then printf '%s\n' "$p"; return 0; fi
        [ "$p" != "$prefix" ] || break
        p=$(dirname -- "$p")
    done
    return 1
}

# 1. Decide what to do with every file, before changing anything. The dry run
#    and the real run use the same decisions.
plan=$(grep -v '^#' "$src/MANIFEST" | while read -r from to; do
    [ -n "$from" ] || continue
    dest="$prefix/$to"
    want=$(id_of "$src/$from")
    if blocked "$dest" >/dev/null; then
        echo "conflict-parent $from $to"
    elif [ -L "$dest" ]; then
        echo "conflict-symlink $from $to"
    elif [ -e "$dest" ] && [ ! -f "$dest" ]; then
        echo "conflict-notfile $from $to"
    elif [ ! -e "$dest" ]; then
        echo "new $from $to"
    else
        have=$(id_of "$dest" 2>/dev/null) || have=unreadable
        rec=$(recorded "$to" || true)
        if [ "$have" = "$want" ]; then echo "same $from $to"
        elif [ -n "$rec" ] && [ "$rec" = "$have" ]; then echo "update $from $to"
        elif [ -n "$rec" ]; then echo "conflict-changed $from $to"
        else echo "conflict-foreign $from $to"
        fi
    fi
done)
case $rstate in
    none|ours) ;;
    *) plan="$plan
conflict-record-$rstate - libexec/wine-cwd-fix/install-record" ;;
esac

conflicts=0
printf '%s\n' "$plan" | {
    while read -r what from to; do
        dest="$prefix/$to"
        case $what in
            conflict-symlink) printf 'conflict   %s is a symlink; not touching it\n' "$dest" ;;
            conflict-notfile) printf 'conflict   %s is not a regular file; not touching it\n' "$dest" ;;
            conflict-changed) printf 'conflict   %s was changed after wine-cwd-fix installed it; not replacing it\n' "$dest" ;;
            conflict-foreign) printf 'conflict   %s exists and is not from wine-cwd-fix; not replacing it\n' "$dest" ;;
            conflict-parent) printf 'conflict   %s is not a folder, so %s cannot be installed; not touching it\n' "$(blocked "$dest")" "$dest" ;;
            conflict-record-symlink) printf 'conflict   %s is a symlink; not touching it\n' "$dest" ;;
            conflict-record-notfile) printf 'conflict   %s is not a regular file; not touching it\n' "$dest" ;;
            conflict-record-foreign) printf 'conflict   %s is not a wine-cwd-fix install record; not replacing it\n' "$dest" ;;
        esac
    done
}
case $plan in *conflict-*) conflicts=1 ;; esac
if [ "$conflicts" = 1 ]; then
    if [ "$dry" = 1 ]; then echo "Dry run: the install would stop here and change nothing."; else echo "Nothing was changed."; fi
    echo "Move the files listed above out of the way (they are not ours), or pick another --prefix."
    exit 1
fi

if [ "$dry" = 0 ]; then
    mkdir -p -- "$prefix" 2>/dev/null || true
    if [ ! -w "$prefix" ]; then
        printf 'install.sh: cannot write to %s. Pick a folder you own with --prefix (this script never uses sudo).\n' "$prefix" >&2
        exit 1
    fi
fi

# 2. Apply. Each file goes to a temporary name next to its target first, so a
#    target is either the old or the new file, never half written.
printf '%s\n' "$plan" | while read -r what from to; do
    [ -n "$what" ] || continue
    dest="$prefix/$to"
    case $what in
        same) printf 'unchanged  %s\n' "$dest"; continue ;;
        new) verb="installed  "; would="would copy" ;;
        update) verb="updated    "; would="would update" ;;
    esac
    if [ "$dry" = 1 ]; then
        printf '%s %s\n' "$would" "$dest"
        continue
    fi
    mkdir -p -- "$(dirname -- "$dest")"
    tmp=$(mktemp "$dest.XXXXXX")
    cp -- "$src/$from" "$tmp"
    chmod 755 "$tmp"
    mv -f -- "$tmp" "$dest"
    printf '%s%s\n' "$verb" "$dest"
done

if [ "$dry" = 1 ]; then
    echo "Dry run: nothing changed."
    exit 0
fi

# 3. Remember what we installed and its checksums; uninstall.sh and the next
#    install.sh only touch files that still match.
tmp=$(mktemp "$record.XXXXXX")
{
    printf '%s\n' "$record_magic"
    grep -v '^#' "$src/MANIFEST" | while read -r from to; do
        [ -n "$from" ] || continue
        printf '%s %s\n' "$(id_of "$src/$from")" "$to"
    done
} >"$tmp"
chmod 644 "$tmp"
mv -f -- "$tmp" "$record"

bin="$prefix/bin"
case ":$PATH:" in
    *":$bin:"*) ;;
    *) # shellcheck disable=SC2016 # "$PATH" must stay literal in the line we print
       printf '\nnote: %s is not on your PATH, so type the full paths below (or add this line to ~/.profile and log in again):\n  export PATH=%s:"$PATH"\n' "$bin" "$(q "$bin")" ;;
esac
undo="$(q "$src/uninstall.sh")"
[ "$prefix" = "$HOME/.local" ] || undo="$undo --prefix $(q "$prefix")"
cat <<EOF

Next steps (copy and paste):
  $(q "$bin/with-wine-cwd-fix") --check      # are Wine and yabridge found?
  $(q "$bin/wine-cwd-fix-desktop")           # make your DAW's menu entry use the fix
Or start any DAW by hand:  $(q "$bin/with-wine-cwd-fix") <daw-command>
Undo: $undo
EOF
