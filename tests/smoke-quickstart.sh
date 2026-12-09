#!/bin/sh
# Smoke test: runs the README's quickstart and undo blocks word for word in a
# throwaway HOME, with a fake wine, a fake yabridgectl and a fake DAW menu
# entry. Only the clone URL is swapped for this checkout (the test must not
# need the network). PATH is a clean system PATH: ~/.local/bin is NOT on it,
# like on a fresh account, so the README must work without it.
# Needs git and a real git checkout. Run: sh tests/smoke-quickstart.sh
set -eu

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
command -v git >/dev/null 2>&1 || { echo "smoke: git is required"; exit 1; }
git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 ||
    { echo "smoke: $repo is not a git checkout (CI must install git before actions/checkout)"; exit 1; }

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export HOME="$work/home" XDG_CONFIG_HOME="$work/home/.config" XDG_DATA_HOME="$work/home/.local/share"
export XDG_STATE_HOME="$work/home/.local/state" XDG_DATA_DIRS="$work/sys/share"
mkdir -p "$HOME" "$work/sys/share/applications" "$work/fakebin"
cp "$repo/tests/fixtures/wine" "$work/fakebin/wine"
printf '#!/bin/sh\necho yabridgectl stub\n' >"$work/fakebin/yabridgectl"
chmod +x "$work/fakebin/"*
printf '[Desktop Entry]\nType=Application\nName=Bitwig Studio\nExec=bitwig-studio %%U\n' \
    >"$work/sys/share/applications/com.bitwig.BitwigStudio.desktop"
# Clean PATH: system folders and the fake wine/yabridgectl only.
git_dir=$(dirname -- "$(command -v git)")
export PATH="$work/fakebin:/usr/local/bin:/usr/bin:/bin:$git_dir"
unset WINELOADER WINEPREFIX WINE_CWD_FIX_WINE WINE_CWD_FIX_DIR

# A clone source owned by this user (avoids git's safe.directory refusal),
# named like the real URL so `git clone` picks the same folder name.
origin="$work/origin/$(basename -- "$(cat "$repo/REPO_SLUG")").git"
git clone -q "$repo" "$origin"

block() { # print the shell block between <!-- $1:start --> and <!-- $1:end -->
    sed -n "/<!-- $1:start -->/,/<!-- $1:end -->/p" "$repo/README.md" | sed '/^<!--/d; /^```/d'
}
slug=$(cat "$repo/REPO_SLUG")
quick=$(block quickstart | sed "s#https://github.com/$slug.git#$origin#")
undo=$(block undo)
if [ -z "$quick" ] || [ -z "$undo" ]; then echo "smoke: README blocks not found"; exit 1; fi
n=$(printf '%s\n' "$quick" | grep -c .)
[ "$n" -lt 5 ] || { echo "smoke: quickstart has $n commands, the promise is under five"; exit 1; }

echo "--- quickstart ($n commands, PATH=$PATH)"; printf '%s\n' "$quick"
(cd "$HOME" && sh -ex -c "$quick")
dst="$XDG_DATA_HOME/applications/com.bitwig.BitwigStudio.desktop"
grep -q "^Exec=$HOME/.local/bin/with-wine-cwd-fix bitwig-studio %U" "$dst" || { echo "smoke: menu entry not rewritten"; exit 1; }
[ -x "$HOME/.local/libexec/wine-cwd-fix/wine" ] || { echo "smoke: loader not installed"; exit 1; }

echo "--- undo"; printf '%s\n' "$undo"
(cd "$HOME" && sh -ex -c "$undo")
left=$(find "$HOME" -type f ! -path "$HOME/wine-plugin-cwd-fix/*")
[ -z "$left" ] || { echo "smoke: files left after undo:"; echo "$left"; exit 1; }
echo "smoke: ok"
