#!/bin/bash

check() {
    return 255
}

depends() {
    echo "dmsquash-live overlayfs btrfs"
}

install() {
    inst /usr/bin/chroot
    inst /usr/bin/chmod
    inst /usr/bin/cp
    inst /usr/bin/ln
    inst /usr/bin/mkdir
    inst /usr/bin/sed
    inst_hook pre-pivot 02 "$moddir/conchy-live-mode.sh"
}
