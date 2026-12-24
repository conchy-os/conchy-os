#!/bin/bash
check() { return 255; }
depends() { echo kernel-modules; }
installkernel() {
    local conf="$initdir/etc/modprobe.d/99-tm2424-psr.conf"
    mkdir -p "${conf%/*}" || return 1
    # Avoid writing through links to host files during a host-only build.
    printf 'options xe enable_psr=0\n' > "$conf.new" && mv -f "$conf.new" "$conf" || return 1
    if /usr/bin/python3 -I "$moddir/choose_xe.py" "$initdir" "$kernel"; then
        printf 'options xe enable_psr=2\n' > "$conf" || return 1
        dinfo "TM2424: PSR2 enabled for $kernel"
    else
        dwarn "TM2424: PSR disabled for $kernel (no matching verified Xe fix)"
    fi
    return 0
}
