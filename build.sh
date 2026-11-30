#!/bin/sh
set -eu
cd "$(dirname "$0")"

if [ "$#" -eq 0 ]; then
    set -- rootless
elif [ "$#" -eq 1 ] && [ "$1" = all ]; then
    set -- rootful rootless roothide
fi

for scheme in "$@"; do
    case "$scheme" in
        rootful|rootless|roothide) ;;
        *) printf 'Unknown scheme: %s\n' "$scheme" >&2; exit 2 ;;
    esac
done

# The CI workflow calls `sh build.sh rootless`. Also emit a roothide build so
# the same artifact covers Roothide hidden-root jailbreaks (e.g. Relaxin).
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
    package_scheme="$scheme"
    if [ "$scheme" = rootful ]; then package_scheme=""; fi
    printf '\nBuilding %s\n' "$scheme"
    make clean THEOS_PACKAGE_SCHEME="$package_scheme"
    make package THEOS_PACKAGE_SCHEME="$package_scheme"
    # Keep every variant in packages/ root so the CI artifact glob
    # ./packages/*.deb picks them all up; disambiguate by filename suffix.
    for deb in packages/*.deb; do
        [ -e "$deb" ] || continue
        case "$deb" in
            *-rootful.deb|*-rootless.deb|*-roothide.deb) continue ;;
        esac
        mv "$deb" "${deb%.deb}-${scheme}.deb"
    done
done
