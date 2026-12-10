#!/bin/sh
# Dracut pre-pivot hook for Conchy OS unified ISO.
# Handles serial getty setup in both modes and applies /LiveOS/try-overlay
# + live user provisioning ONLY when booted with `conchy.mode=live` ("Just Try").

type getarg >/dev/null 2>&1 || . /lib/dracut-lib.sh

CONSOLE="$(getarg console)"
case "$CONSOLE" in
    *ttyS0*)
        if [ -d "${NEWROOT}/etc/sv/agetty-ttyS0" ]; then
            ln -sf /etc/sv/agetty-ttyS0 "${NEWROOT}/etc/runit/runsvdir/default/"
        fi
        ;;
esac

MODE="$(getarg conchy.mode)"
if [ "$MODE" = "live" ]; then
    # Apply live-only desktop overlay onto tmpfs upperdir (conchy-root.img stays pure).
    TRY_OVERLAY="/run/initramfs/live/LiveOS/try-overlay"
    if [ -d "$TRY_OVERLAY" ]; then
        cp -a "${TRY_OVERLAY}/." "${NEWROOT}/"
    fi

    # Provision ephemeral live user `conchy` (password: conchy) for Just Try mode.
    LIVE_USER="$(getarg live.user)"
    [ -z "$LIVE_USER" ] && LIVE_USER="conchy"
    LIVE_SHELL="$(getarg live.shell)"
    [ -z "$LIVE_SHELL" ] && LIVE_SHELL="/bin/bash"

    if ! chroot "${NEWROOT}" id -u "$LIVE_USER" >/dev/null 2>&1; then
        chroot "${NEWROOT}" /bin/sh -c "
            gs=''
            for g in wheel video input audio network _seatd; do
                grep -q \"^\${g}:\" /etc/group && gs=\"\${gs:+\$gs,}\$g\"
            done
            if [ -n \"\$gs\" ]; then
                useradd -m -G \"\$gs\" -s '${LIVE_SHELL}' '${LIVE_USER}'
            else
                useradd -m -s '${LIVE_SHELL}' '${LIVE_USER}'
            fi
            echo '${LIVE_USER}:${LIVE_USER}' | chpasswd
        "
    fi

    mkdir -p "${NEWROOT}/etc/sudoers.d"
    echo "${LIVE_USER} ALL=(ALL:ALL) NOPASSWD: ALL" > "${NEWROOT}/etc/sudoers.d/99-conchy-live"
    chmod 0440 "${NEWROOT}/etc/sudoers.d/99-conchy-live"

    # Enable desktop live services if present.
    for svc in dbus polkitd seatd greetd NetworkManager chronyd; do
        if [ -d "${NEWROOT}/etc/sv/${svc}" ]; then
            ln -sf "/etc/sv/${svc}" "${NEWROOT}/etc/runit/runsvdir/default/"
        fi
    done

    # Start live readiness probe in background when live.user= is present.
    if [ -x "${NEWROOT}/usr/libexec/conchy-live-probe" ]; then
        cat >> "${NEWROOT}/etc/rc.local" <<'RCEOF'
if [ -x /usr/libexec/conchy-live-probe ]; then
    /usr/libexec/conchy-live-probe >/run/conchy-live-probe.log 2>&1 &
fi
RCEOF
        chmod 0755 "${NEWROOT}/etc/rc.local"
    fi
fi
