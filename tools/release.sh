#!/bin/sh
# Release placeholders: each lives in exactly one place.
#   ARTICLE_URL       README.md, the article link
#   COPYRIGHT_HOLDER  LICENSE, the copyright line
#
#   sh tools/release.sh check   fail while a placeholder is left (make release-check)
#   sh tools/release.sh set ARTICLE_URL=https://... COPYRIGHT_HOLDER='Name'
#                               fill both in, once (make release-values ...)
set -eu

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
me="release.sh"

# Every file that still contains a placeholder, except this tool and the
# files that document or test it.
leftovers() {
    (cd "$repo" && grep -rnw --exclude-dir=.git -e ARTICLE_URL -e COPYRIGHT_HOLDER . |
        grep -v -e '^\./tools/release\.sh:' -e '^\./tests/run\.sh:' -e '^\./Makefile:' \
            -e '^\./CONTRIBUTING\.md:' -e '^\./CHANGELOG\.md:' | sed 's#^\./#  #') || true
}

# Replace a literal token in one file (no regex or & surprises), atomically.
replace() { # file token value
    tmp=$(mktemp "$1.XXXXXX")
    TOKEN=$2 VALUE=$3 awk '{
        line = $0; out = ""
        while ((i = index(line, ENVIRON["TOKEN"])) > 0) {
            out = out substr(line, 1, i - 1) ENVIRON["VALUE"]; line = substr(line, i + length(ENVIRON["TOKEN"]))
        }
        print out line }' "$1" >"$tmp"
    chmod 644 "$tmp"
    mv -f -- "$tmp" "$1"
}

case ${1:-} in
    check)
        left=$(leftovers)
        if [ -n "$left" ]; then
            echo "$me: release placeholders are still in:"
            printf '%s\n' "$left"
            echo "Fill them in with: make release-values ARTICLE_URL=https://... COPYRIGHT_HOLDER='Name'"
            exit 1
        fi
        echo "$me: no placeholders left"
        ;;
    set)
        shift
        url="" holder="" have_url=0 have_holder=0
        for a in "$@"; do
            case $a in
                ARTICLE_URL=*) url=${a#ARTICLE_URL=}; have_url=1 ;;
                COPYRIGHT_HOLDER=*) holder=${a#COPYRIGHT_HOLDER=}; have_holder=1 ;;
                *) echo "$me: unknown argument '$a'" >&2; exit 2 ;;
            esac
        done
        [ "$have_url" = 1 ] || [ "$have_holder" = 1 ] || { echo "$me: give ARTICLE_URL=... and/or COPYRIGHT_HOLDER=..." >&2; exit 2; }
        if [ "$have_url" = 1 ]; then
            case $url in
                https://*[[:space:]\(\)\<\>]*|*[[:cntrl:]]*) echo "$me: ARTICLE_URL must not contain spaces, brackets or control characters" >&2; exit 2 ;;
                https://?*) ;;
                *) echo "$me: ARTICLE_URL must start with https://" >&2; exit 2 ;;
            esac
        fi
        if [ "$have_holder" = 1 ]; then
            case $holder in
                ""|*[[:cntrl:]]*|*COPYRIGHT_HOLDER*) echo "$me: COPYRIGHT_HOLDER must be a non-empty single line" >&2; exit 2 ;;
            esac
        fi
        if [ "$have_url" = 1 ]; then
            grep -qw ARTICLE_URL "$repo/README.md" || { echo "$me: ARTICLE_URL was already filled in (README.md)" >&2; exit 1; }
            replace "$repo/README.md" ARTICLE_URL "$url"
            echo "README.md: article link -> $url"
        fi
        if [ "$have_holder" = 1 ]; then
            grep -qw COPYRIGHT_HOLDER "$repo/LICENSE" || { echo "$me: COPYRIGHT_HOLDER was already filled in (LICENSE)" >&2; exit 1; }
            replace "$repo/LICENSE" COPYRIGHT_HOLDER "$holder"
            echo "LICENSE: copyright holder -> $holder"
        fi
        ;;
    *)
        sed -n '2,8s/^# \{0,1\}//p' "$0"
        exit 2
        ;;
esac
