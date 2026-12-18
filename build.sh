#!/bin/sh
set -eu
cd "$(dirname "$0")"

if [ "$#" -eq 0 ]; then
    set -- rootless
elif [ "$#" -eq 1 ] && [ "$1" = all ]; then
    set -- rootless roothide
fi

for scheme in "$@"; do
    case "$scheme" in
        rootless|roothide) ;;
        *) printf 'Unknown scheme: %s\n' "$scheme" >&2; exit 2 ;;
    esac
done

# 只要编 rootless，就追加 roothide（用户主力机是隐根）
has_rootless=0
has_roothide=0
for scheme in "$@"; do
    if [ "$scheme" = rootless ]; then has_rootless=1; fi
    if [ "$scheme" = roothide ]; then has_roothide=1; fi
done
if [ "$has_rootless" -eq 1 ] && [ "$has_roothide" -eq 0 ]; then
    set -- "$@" roothide
fi

: "${THEOS:?Set THEOS to a compatible Theos toolchain first}"
for scheme in "$@"; do
    printf '\nBuilding %s\n' "$scheme"
    make clean THEOS_PACKAGE_SCHEME="$scheme"
    make package THEOS_PACKAGE_SCHEME="$scheme"
    for deb in packages/*.deb; do
        [ -e "$deb" ] || continue
        case "$deb" in
            *-rootless.deb|*-roothide.deb) continue ;;
        esac
        mv "$deb" "${deb%.deb}-${scheme}.deb"
    done
done
