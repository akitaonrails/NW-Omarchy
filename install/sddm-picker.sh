#!/usr/bin/env bash
# Session-picker integration — two flavors, picked by what the system runs.
#
#   SDDM present (Omarchy 3.x): install the nw-omarchy SDDM theme — a clone
#   of the omarchy theme with a session picker added — and switch SDDM to it
#   via /etc/sddm.conf.d/. (Original behavior, unchanged.)
#
#   greetd present (Omarchy 4.x): Omarchy replaced SDDM with greetd and a
#   Quickshell-on-Hyprland greeter whose login command is hardcoded in its
#   QML — there is no session picker, and editing Omarchy's packaged files
#   is off-limits (AGENTS.md hard rules). Instead we install
#   `nw-omarchy-use-session`, a CLI that repoints greetd's AUTLOGIN session
#   at either Hyprland (Omarchy default) or the nw-bspwm X session; the
#   change takes effect on next boot. Password login at the greeter always
#   goes to Hyprland; from a TTY, startx still reaches bspwm directly.
#
# Idempotent. Records every file/dir/symlink in the manifest so uninstall
# replays cleanly.

set -euo pipefail

: "${NW_OMARCHY_PATH:?}"
: "${NW_OMARCHY_STATE:?}"
: "${DRY_RUN:?}"

run() {
    if [ "$DRY_RUN" = "1" ]; then
        printf '[dry] '; printf '%q ' "$@"; printf '\n'
    else
        printf '+ '; printf '%q ' "$@"; printf '\n'
        "$@"
    fi
}

# ── flavor detection ──────────────────────────────────────────────────
SDDM_THEME="/usr/share/sddm/themes/omarchy"
GREETD_CFG="/etc/greetd/config.toml"

if [ -d "$SDDM_THEME" ] || command -v sddm >/dev/null 2>&1; then
    FLAVOR=sddm
elif [ -f "$GREETD_CFG" ] || command -v greetd >/dev/null 2>&1; then
    FLAVOR=greetd
else
    echo "sddm-picker: neither SDDM nor greetd found — cannot install a session picker" >&2
    exit 1
fi

if [ "$FLAVOR" = greetd ]; then
    # ── greetd flavor (Omarchy 4.x) ───────────────────────────────────
    echo "==> greetd detected (no SDDM) — installing nw-omarchy-use-session CLI"

    SRC="$NW_OMARCHY_PATH/bin/nw-omarchy-use-session"
    DST="/usr/local/bin/nw-omarchy-use-session"
    [ -f "$SRC" ] || { echo "sddm-picker: missing $SRC" >&2; exit 1; }

    if [ -L "$DST" ] && [ "$(readlink "$DST")" = "$SRC" ]; then
        echo "  up-to-date: $DST"
        run nw-omarchy-track record symlink "$DST"
    else
        BACKUP="-"
        if [ -e "$DST" ] || [ -L "$DST" ]; then
            ts="$(date +%Y%m%d-%H%M%S)"
            BACKUP="$NW_OMARCHY_STATE/backups/usr_local_bin_nw-omarchy-use-session.$ts"
            run mkdir -p "$NW_OMARCHY_STATE/backups"
            run sudo cp -a "$DST" "$BACKUP"
            run sudo rm -f "$DST"
        fi
        run sudo ln -s "$SRC" "$DST"
        run nw-omarchy-track record symlink "$DST" "$BACKUP"
    fi

    echo
    echo "sddm-picker (greetd): done. Omarchy 4.x has no session picker — the"
    echo "  autologin target is switched with:"
    echo "      sudo nw-omarchy-use-session bspwm      # boot into nw-bspwm (X11)"
    echo "      sudo nw-omarchy-use-session hyprland   # boot into Omarchy/Hyprland"
    echo "      nw-omarchy-use-session status          # show current setting"
    echo "  Reboot after switching. Password login at the greeter always lands"
    echo "  in Hyprland; from a TTY: startx -- /usr/bin/Xorg (with"
    echo "  ~/.xinitrc pointing at default/xinit/xinitrc-bspwm) reaches bspwm."
    exit 0
fi

    # ── SDDM flavor (Omarchy 3.x) — original behavior ─────────────────
    OMARCHY_THEME="$SDDM_THEME"
OUR_THEME_DIR="/usr/share/sddm/themes/nw-omarchy"
# Must sort LAST in /etc/sddm.conf.d/ so our [Theme] Current= wins the
# last-writer merge. Omarchy ships a non-prefixed `autologin.conf` carrying
# `[Theme] Current=omarchy`; a numeric prefix (20-) sorts BEFORE it ('2' < 'a')
# and loses, so the picker theme never loads. 'zz-' sorts after any digit or
# the bare `autologin` name. See docs/sddm-picker.md.
OUR_CONF="/etc/sddm.conf.d/zz-nw-omarchy.conf"
STALE_CONF="/etc/sddm.conf.d/20-nw-omarchy.conf"   # pre-fix name; removed below

SRC_QML="$NW_OMARCHY_PATH/default/sddm-theme/Main.qml"
SRC_META="$NW_OMARCHY_PATH/default/sddm-theme/metadata.desktop"
SRC_CONF="$NW_OMARCHY_PATH/default/sddm-conf/zz-nw-omarchy.conf"

[ -d "$OMARCHY_THEME" ] || { echo "sddm-picker: $OMARCHY_THEME missing — is omarchy installed?" >&2; exit 1; }
[ -f "$SRC_QML" ]  || { echo "missing $SRC_QML"  >&2; exit 1; }
[ -f "$SRC_META" ] || { echo "missing $SRC_META" >&2; exit 1; }
[ -f "$SRC_CONF" ] || { echo "missing $SRC_CONF" >&2; exit 1; }

# Install $1 (source) to $2 (dest) as a system file owned by root, idempotent.
# Records `file $2` in the manifest. No backup tracking — these files live
# inside our own theme dir, which didn't exist before us.
install_theme_file() {
    local src="$1" dst="$2"
    if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
        echo "  up-to-date: $dst"
    else
        run sudo install -m 0644 "$src" "$dst"
    fi
    run nw-omarchy-track record file "$dst"
}

echo "==> ensure theme dir exists: $OUR_THEME_DIR"
if [ ! -d "$OUR_THEME_DIR" ]; then
    run sudo mkdir -p "$OUR_THEME_DIR"
fi
# Record dir BEFORE files, so reverse-replay removes files first then rmdir's the dir.
run nw-omarchy-track record dir "$OUR_THEME_DIR"

echo "==> seed theme dir from $OMARCHY_THEME"
shopt -s nullglob
for src in "$OMARCHY_THEME"/*; do
    # Only top-level files. The omarchy theme has no subdirs today; bail loudly
    # if that ever changes so we don't silently miss assets.
    if [ -d "$src" ]; then
        echo "sddm-picker: $src is a directory — theme has unexpected subdirs, aborting" >&2
        exit 1
    fi
    [ -f "$src" ] || continue
    name="$(basename "$src")"
    install_theme_file "$src" "$OUR_THEME_DIR/$name"
done
shopt -u nullglob

echo "==> overlay our patched Main.qml + metadata.desktop"
install_theme_file "$SRC_QML"  "$OUR_THEME_DIR/Main.qml"
install_theme_file "$SRC_META" "$OUR_THEME_DIR/metadata.desktop"

# Remove the pre-fix 20-nw-omarchy.conf from older installs. It sorts before
# omarchy's autologin.conf and lost the [Theme] merge — leaving it behind would
# do no harm now (zz- wins) but it's dead state, so converge by deleting it.
if [ -e "$STALE_CONF" ]; then
    echo "==> removing stale conf from a previous install: $STALE_CONF"
    run sudo rm -f "$STALE_CONF"
fi

echo "==> drop SDDM conf override: $OUR_CONF"
if [ -f "$OUR_CONF" ] && cmp -s "$SRC_CONF" "$OUR_CONF"; then
    echo "  up-to-date: $OUR_CONF"
    run nw-omarchy-track record file "$OUR_CONF"
else
    BACKUP="-"
    if [ -e "$OUR_CONF" ]; then
        ts="$(date +%Y%m%d-%H%M%S)"
        BACKUP="$NW_OMARCHY_STATE/backups/etc_sddm.conf.d_zz-nw-omarchy.conf.$ts"
        mkdir -p "$NW_OMARCHY_STATE/backups"
        run sudo cp -a "$OUR_CONF" "$BACKUP"
    fi
    run sudo install -m 0644 "$SRC_CONF" "$OUR_CONF"
    run nw-omarchy-track record file "$OUR_CONF" "$BACKUP"
fi

echo
echo "sddm-picker: done. The picker takes effect next time SDDM (re)starts the greeter."
echo "             Try:  sudo systemctl restart sddm   (this kills the current X session)"

# ── autologin guard ──────────────────────────────────────────────────
# An active [Autologin] User= makes SDDM skip the greeter entirely — no theme,
# no picker, no way to reach nw-bspwm. Our zz- theme override is irrelevant
# while that's set. Offer to move the file OUT of /etc/sddm.conf.d/ (a
# `.disabled` rename in-place is not enough — SDDM parses every file in that
# dir regardless of extension). The move is recorded in the manifest as a
# `file` action with the new location as its backup, so uninstall restores it.
AUTOLOGIN_FILE=""
for f in /etc/sddm.conf.d/*; do
    [ -f "$f" ] || continue
    if awk '/^\[Autologin\]/{inauto=1; next} /^\[/{inauto=0} inauto && /^User=.+/{found=1} END{exit !found}' "$f"; then
        AUTOLOGIN_FILE="$f"
        break
    fi
done

if [ -n "$AUTOLOGIN_FILE" ]; then
    DISABLED_DST="/etc/sddm-autologin.conf.disabled"
    [ -e "$DISABLED_DST" ] && DISABLED_DST="${DISABLED_DST}.$(date +%Y%m%d-%H%M%S)"
    echo
    echo "⚠  $AUTOLOGIN_FILE declares [Autologin] User=… — SDDM will skip the greeter,"
    echo "   so you will never see the session picker or the nw-bspwm option."

    if [ "$DRY_RUN" = "1" ]; then
        echo "   [dry] --apply would offer to move it to $DISABLED_DST (reversible on uninstall)."
    else
        # Read the choice from the controlling terminal. The pipeline's stdin may
        # be a pipe (curl|bash reattaches /dev/tty); fall back to "no" if neither
        # is interactive so an unattended run never silently disables autologin.
        ans=""
        if [ -r /dev/tty ]; then
            read -rp "   Move it aside now so the greeter shows? [y/N] " ans </dev/tty || ans=""
        elif [ -t 0 ]; then
            read -rp "   Move it aside now so the greeter shows? [y/N] " ans || ans=""
        fi
        case "$ans" in
            [Yy]*)
                run sudo mv "$AUTOLOGIN_FILE" "$DISABLED_DST"
                run nw-omarchy-track record file "$AUTOLOGIN_FILE" "$DISABLED_DST"
                echo "   moved → $DISABLED_DST (uninstall will move it back)"
                ;;
            *)
                echo "   left in place. To enable the picker later, move it out yourself:"
                echo "       sudo mv $AUTOLOGIN_FILE $DISABLED_DST"
                ;;
        esac
    fi
fi
