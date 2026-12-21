#!/usr/bin/env bash
# X server step. Upstream installs XLibre from the official [xlibre] repo at
# x11libre.net — that repo is DEAD (x11libre.net redirects to xlibre.net, whose
# repo paths all 404; the AUR xlibre-server-bin PKGBUILD points at a tarball
# that also 404s). As of 2026-12 there is no buildable XLibre for this system.
#
# Per AGENTS.md, stock xorg-server is the sanctioned fallback: every config in
# this repo is client-side (bspwm/sxhkd/picom/rofi/polybar), not server-side.
# We also must NOT break xorg-xwayland, which depends on xorg-server-common
# (required by hyprland). Stock xorg-server matches the installed
# xorg-server-common version; the AUR XLibre -bin package would not.

set -euo pipefail

: "${DRY_RUN:?}"

run() {
    if [ "$DRY_RUN" = "1" ]; then
        printf '[dry] '; printf '%q ' "$@"; printf '\n'
    else
        printf '+ '; printf '%q ' "$@"; printf '\n'
        "$@"
    fi
}

if command -v Xlibre >/dev/null 2>&1; then
    echo "xlibre: XLibre already present — nothing to do"
    exit 0
fi

echo "xlibre: official XLibre Arch repo is dead (x11libre.net → 404); using stock xorg-server (AGENTS.md fallback)"

if pacman -Qi xorg-server >/dev/null 2>&1; then
    echo "xlibre: xorg-server already installed — nothing to do"
else
    run sudo pacman -S --needed --noconfirm xorg-server
    if [ "$DRY_RUN" != "1" ]; then
        nw-omarchy-track record pkg xorg-server 2>/dev/null || true
    fi
fi

echo "xlibre: done (X server: $(command -v Xorg >/dev/null 2>&1 && echo Xorg || echo 'xorg-server pending install'))"
