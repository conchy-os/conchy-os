#!/bin/bash
# Build in a new scratch directory. No installation or privileged commands.
set -euo pipefail
base=$(cd "$(dirname "$0")" && pwd)
release=7.3.9_1
test "$(uname -r)" = "$release"
archive=$(realpath "${1:?Pass the path to linux-7.3.9.tar.xz}")
printf '%s  %s\n' 0b4e36affa68dcfe85fee4575e1760060fbf5d47b1794d63f9509c1a5dcc34ae "$archive" | sha256sum -c -
tmp=$(mktemp -d)
echo "Build directory $tmp"
cd "$tmp"
cp -a "/usr/src/kernel-headers-$release" build
tar -xJf "$archive" linux-7.3.9/{include,arch/x86/include,scripts,drivers/gpu/drm/{i915,xe},tools/{bpf/resolve_btfids,lib,build,scripts,include,arch,Makefile}}
cp -a linux-7.3.9/drivers/gpu/drm/{i915,xe} build/drivers/gpu/drm/
cp -a --update=none linux-7.3.9/include/. build/include/
cp -a --update=none linux-7.3.9/arch/x86/include/. build/arch/x86/include/
make -j4 -C linux-7.3.9/tools/bpf/resolve_btfids
mkdir -p build/tools/bpf/resolve_btfids
cp linux-7.3.9/tools/bpf/resolve_btfids/resolve_btfids build/tools/bpf/resolve_btfids/
cp /sys/kernel/btf/vmlinux build/vmlinux
xe=$PWD/build/drivers/gpu/drm/xe
zstd -dc "$(modinfo -n xe)" >stock.ko
make -j5 -C build M="$xe" modules
objcopy -O binary -j .text stock.ko stock.text
objcopy -O binary -j .text "$xe/xe.ko" control.text
cmp stock.text control.text
(cd build && git apply "$base/tm2424-7.3.9.patch")
python3 "$base/test.py" build
make -j5 -C build M="$xe" modules
objcopy --strip-debug "$xe/xe.ko" xe.ko
for key in vermagic depends alias parm firmware; do
    diff <(modinfo -F "$key" ./stock.ko | sort) <(modinfo -F "$key" ./xe.ko | sort)
done
diff <(nm -u stock.ko | sort) <(nm -u xe.ko | sort)
echo "Unsigned test artifact $tmp/xe.ko"
