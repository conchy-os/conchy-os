#!/usr/bin/env bash
# Сборка единого гибридного TUI+Btrfs ISO-образа Conchy OS на базе Void Linux.
#
# Архитектура ISO (LABEL=CONCHY_LIVE):
#   /boot/vmlinuz, /boot/initrd           — ядро + zstd initramfs (dmsquash-live + overlayfs + btrfs + 90conchy-live)
#   /LiveOS/installer.sfs                 — лёгкий TUI-слой (~160 МБ zstd, kmscon + conchy-install + сеть/LUKS/TPM2)
#   /LiveOS/conchy-root.sfs               — предсобранный сжатый Btrfs-образ целевой ОС (LiveOS/rootfs.img)
#   /LiveOS/conchy-repo/                  — офлайн xbps-репозиторий аппаратной дельты (intel-ucode, nvidia, broadcom, vm, laptop)
#   /LiveOS/try-overlay/                  — live-оверлей только для режима "Just Try" (conchy.mode=live)
#   /LiveOS/SHA256SUMS                    — контрольные суммы для предполётной проверки носителя до wipefs
#
# Примеры:
#   ./scripts/build-iso.sh --docker --fast
#   ./scripts/build-iso.sh --docker --repo ../conchy-packages/hostdir/binpkgs
#   ./scripts/build-iso.sh --docker --local-install ../conchy-install/target/release/conchy-install

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONCHY_OS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE_DIR="$(cd "$CONCHY_OS_DIR/.." && pwd)"

ARCH="${ARCH:-x86_64}"
DATE_STAMP="${DATE_STAMP:-$(date -u +%Y.%m.%d)}"
OUTPUT_DIR="${OUTPUT_DIR:-$CONCHY_OS_DIR/out}"
OUTPUT_ISO=""
CONCHY_REPO="${CONCHY_REPO:-https://conchy-os.github.io/conchy-packages/x86_64}"
VOID_REPO="${VOID_REPO:-https://repo-default.voidlinux.org/current}"
VOID_NONFREE_REPO="${VOID_NONFREE_REPO:-https://repo-default.voidlinux.org/current/nonfree}"
CACHE_DIR="${CACHE_DIR:-$CONCHY_OS_DIR/.cache/xbps-cache-$ARCH}"
KEY_PLIST="${KEY_PLIST:-}"
EMBED_REPO="${EMBED_REPO:-}"
LOCAL_INSTALL_BIN="${LOCAL_INSTALL_BIN:-}"
USE_DOCKER=false
KEEP_BUILDDIR=false
FAST_MODE=false
INCLUDE_NONFREE_DELTA=true

usage() {
    cat <<'EOF'
Использование: build-iso.sh [ОПЦИИ]

Опции:
  --repo URL_ИЛИ_ПУТЬ    Репозиторий xbps с пакетами Conchy OS (по умолчанию GH Pages)
  --embed-repo DIR       Дополнительный локальный xbps-репозиторий для сборки
  --local-install PATH   Подменить бинарь /usr/bin/conchy-install локальной сборкой
  --void-repo URL        Основной репозиторий Void Linux
  --void-nonfree URL     Nonfree-репозиторий Void Linux (для intel-ucode, nvidia, broadcom-wl)
  --no-nonfree-delta     Не включать nonfree-пакеты в офлайн-дельту ISO
  --key PATH             Публичный .plist ключ репозитория Conchy OS
  --output PATH          Путь к итоговому ISO (по умолчанию out/conchy-YYYY.MM.DD-x86_64.iso)
  --cache-dir DIR        Каталог кеша xbps для ускорения повторных сборок
  --arch ARCH            Архитектура (по умолчанию x86_64)
  --date YYYY.MM.DD      Переопределить дату в имени файла ISO
  --fast                 Быстрое сжатие (zstd:1) для локальной разработки и тестов
  --docker               Выполнить сборку внутри Docker-контейнера Void Linux
  --keep                 Сохранить временный каталог сборки
  -h, --help             Показать эту справку
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo) CONCHY_REPO="${2:?требуется URL или путь}"; shift 2 ;;
        --embed-repo) EMBED_REPO="${2:?требуется путь}"; shift 2 ;;
        --local-install) LOCAL_INSTALL_BIN="${2:?требуется путь к бинарю}"; shift 2 ;;
        --void-repo) VOID_REPO="${2:?требуется URL}"; shift 2 ;;
        --void-nonfree) VOID_NONFREE_REPO="${2:?требуется URL}"; shift 2 ;;
        --no-nonfree-delta) INCLUDE_NONFREE_DELTA=false; shift ;;
        --key) KEY_PLIST="${2:?требуется путь к ключу}"; shift 2 ;;
        --output) OUTPUT_ISO="${2:?требуется путь к ISO}"; shift 2 ;;
        --cache-dir) CACHE_DIR="${2:?требуется путь}"; shift 2 ;;
        --arch) ARCH="${2:?требуется архитектура}"; shift 2 ;;
        --date) DATE_STAMP="${2:?требуется дата}"; shift 2 ;;
        --fast) FAST_MODE=true; shift ;;
        --docker) USE_DOCKER=true; shift ;;
        --keep) KEEP_BUILDDIR=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "build-iso.sh: неизвестный флаг: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ -z "$OUTPUT_ISO" ]]; then
    OUTPUT_ISO="$OUTPUT_DIR/conchy-${DATE_STAMP}-${ARCH}.iso"
fi
mkdir -p "$(dirname "$OUTPUT_ISO")" "$CACHE_DIR"
OUTPUT_ISO="$(realpath -m "$OUTPUT_ISO")"

[[ -d "$CONCHY_REPO" ]] && CONCHY_REPO="$(realpath "$CONCHY_REPO")"
[[ -n "$KEY_PLIST" ]] && KEY_PLIST="$(realpath "$KEY_PLIST")"
[[ -n "$EMBED_REPO" ]] && EMBED_REPO="$(realpath "$EMBED_REPO")"
[[ -n "$LOCAL_INSTALL_BIN" ]] && LOCAL_INSTALL_BIN="$(realpath "$LOCAL_INSTALL_BIN")"

if [[ "$USE_DOCKER" == true ]]; then
    if ! command -v docker >/dev/null 2>&1; then
        echo "build-iso.sh: docker не найден" >&2
        exit 1
    fi
    INNER_ARGS=(
        --void-repo "$VOID_REPO"
        --void-nonfree "$VOID_NONFREE_REPO"
        --output "$OUTPUT_ISO"
        --cache-dir "$CACHE_DIR"
        --arch "$ARCH"
        --date "$DATE_STAMP"
        --repo "$CONCHY_REPO"
    )
    [[ -n "$EMBED_REPO" ]] && INNER_ARGS+=(--embed-repo "$EMBED_REPO")
    [[ -n "$LOCAL_INSTALL_BIN" ]] && INNER_ARGS+=(--local-install "$LOCAL_INSTALL_BIN")
    [[ -n "$KEY_PLIST" ]] && INNER_ARGS+=(--key "$KEY_PLIST")
    [[ "$KEEP_BUILDDIR" == true ]] && INNER_ARGS+=(--keep)
    [[ "$FAST_MODE" == true ]] && INNER_ARGS+=(--fast)
    [[ "$INCLUDE_NONFREE_DELTA" == false ]] && INNER_ARGS+=(--no-nonfree-delta)

    KEY_MOUNT_ARGS=()
    if [[ -n "$KEY_PLIST" && -f "$KEY_PLIST" ]]; then
        KEY_ABS="$(realpath "$KEY_PLIST")"
        KEY_MOUNT_ARGS=(-v "$(dirname "$KEY_ABS"):/conchy-key-dir:ro")
    fi
    EMBED_MOUNT_ARGS=()
    if [[ -n "$EMBED_REPO" && -d "$EMBED_REPO" ]]; then
        EMBED_MOUNT_ARGS=(-v "$EMBED_REPO:$EMBED_REPO:ro")
    fi

    exec docker run --rm --privileged \
        -v "$WORKSPACE_DIR:$WORKSPACE_DIR" \
        -v "$CACHE_DIR:/var/cache/xbps" \
        "${KEY_MOUNT_ARGS[@]}" \
        "${EMBED_MOUNT_ARGS[@]}" \
        -w "$CONCHY_OS_DIR" \
        ghcr.io/void-linux/void-glibc-full:latest \
        sh -c '
            set -eu
            KEY_BASENAME="'"$(basename "${KEY_PLIST:-}")"'"
            if [ -n "$KEY_BASENAME" ] && [ -f "/conchy-key-dir/$KEY_BASENAME" ]; then
                mkdir -p /var/db/xbps/keys
                cp "/conchy-key-dir/$KEY_BASENAME" "/var/db/xbps/keys/$KEY_BASENAME"
            fi
            xbps-install -Syu xbps >/dev/null
            xbps-install -Sy bash btrfs-progs squashfs-tools xorriso zstd tar dosfstools mtools e2fsprogs kmod grub grub-i386-efi grub-x86_64-efi >/dev/null
            [ -c /dev/loop-control ] || mknod -m 660 /dev/loop-control c 10 237 || :
            for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
                [ -b "/dev/loop$i" ] || mknod -m 660 "/dev/loop$i" b 7 "$i" || :
            done
            modprobe loop >/dev/null 2>&1 || :
            modprobe btrfs >/dev/null 2>&1 || :
            exec ./scripts/build-iso.sh "$@"
        ' build-iso "${INNER_ARGS[@]}"
fi

if ! command -v xbps-install >/dev/null 2>&1; then
    echo "build-iso.sh: xbps-install не найден на хосте; запустите с --docker или на Void Linux" >&2
    exit 1
fi
if [[ "$(id -u)" -ne 0 ]]; then
    echo "build-iso.sh: требуются права root (или --docker)" >&2
    exit 1
fi

BTRFS_ZSTD_LEVEL=6
SFS_ZSTD_LEVEL=15
ROOT_SFS_ZSTD_LEVEL=9
if [[ "$FAST_MODE" == true ]]; then
    BTRFS_ZSTD_LEVEL=1
    SFS_ZSTD_LEVEL=1
    ROOT_SFS_ZSTD_LEVEL=1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/conchy-iso-build.XXXXXX")"
ISO_STAGE="$WORK/iso"
TARGET_MNT="$WORK/target-mnt"
TOP_MNT="$WORK/btrfs-top"
INST_ROOT="$WORK/installer-root"
TARGET_PKGDB="$WORK/target-pkgdb"
DELTA_CACHE="$WORK/delta-cache"
BTRFS_IMG="$WORK/rootfs.img"
ROOT_SFS_STAGE="$WORK/root-sfs-stage"
EFI_MNT="$WORK/efi-mnt"
LOOP_BTRFS=""
LOOP_EFI=""

cleanup() {
    set +e
    for mp in \
        "$TARGET_MNT/dev/pts" "$TARGET_MNT/dev" "$TARGET_MNT/proc" "$TARGET_MNT/sys" \
        "$TARGET_MNT/home" "$TARGET_MNT/.snapshots" "$TARGET_MNT/var/log" "$TARGET_MNT/var/cache" \
        "$TARGET_MNT" "$TOP_MNT" \
        "$INST_ROOT/dev/pts" "$INST_ROOT/dev" "$INST_ROOT/proc" "$INST_ROOT/sys" \
        "$EFI_MNT"; do
        mountpoint -q "$mp" 2>/dev/null && umount -lf "$mp" 2>/dev/null
    done
    [[ -n "$LOOP_BTRFS" ]] && losetup -d "$LOOP_BTRFS" 2>/dev/null
    [[ -n "$LOOP_EFI" ]] && losetup -d "$LOOP_EFI" 2>/dev/null
    if [[ "$KEEP_BUILDDIR" != true ]]; then
        rm -rf "$WORK"
    else
        echo "==> Сохранён временный каталог сборки: $WORK"
    fi
}
trap cleanup EXIT

mkdir -p "$ISO_STAGE/boot/grub/fonts" "$ISO_STAGE/LiveOS/conchy-repo" "$ISO_STAGE/LiveOS/try-overlay" \
    "$TARGET_MNT" "$TOP_MNT" "$INST_ROOT" "$TARGET_PKGDB" "$DELTA_CACHE" "$ROOT_SFS_STAGE/LiveOS" "$EFI_MNT"

copy_keys_into() {
    local dst="$1/var/db/xbps/keys"
    mkdir -p "$dst"
    cp -a /var/db/xbps/keys/*.plist "$dst/" 2>/dev/null || true
    if [[ -n "$KEY_PLIST" && -f "$KEY_PLIST" ]]; then
        cp -f "$KEY_PLIST" "$dst/"
    elif [[ -d "$WORKSPACE_DIR/conchy-packages/keys" ]]; then
        cp -f "$WORKSPACE_DIR/conchy-packages/keys/"*.plist "$dst/" 2>/dev/null || true
    fi
}
copy_keys_into "/"

XBPS_REPO_ARGS=()
XBPS_QUERY_REPO_ARGS=()
if [[ -n "$EMBED_REPO" && -d "$EMBED_REPO" ]]; then
    XBPS_REPO_ARGS+=(-R "$EMBED_REPO")
    XBPS_QUERY_REPO_ARGS+=(--repository="$EMBED_REPO")
fi
XBPS_REPO_ARGS+=(-R "$CONCHY_REPO" -R "$VOID_REPO")
XBPS_QUERY_REPO_ARGS+=(--repository="$CONCHY_REPO" --repository="$VOID_REPO")

xbps_repo_has_pkg() {
    local root="$1"
    local pkg="$2"
    XBPS_ARCH="$ARCH" xbps-query -i -r "$root" "${XBPS_QUERY_REPO_ARGS[@]}" -R "$pkg" >/dev/null 2>&1
}

mount_api_fs() {
    local root="$1"
    mkdir -p "$root/proc" "$root/sys" "$root/dev" "$root/dev/pts"
    mount -t proc proc "$root/proc"
    mount -t sysfs sysfs "$root/sys"
    mount --rbind /dev "$root/dev"
    mount --make-rslave "$root/dev"
}

umount_api_fs() {
    local root="$1"
    for p in "$root/dev" "$root/proc" "$root/sys"; do
        mountpoint -q "$p" 2>/dev/null && umount -R -f "$p" 2>/dev/null || true
    done
}

# ==============================================================================
# ЭТАП 1: Эталонный сжатый Btrfs-образ целевой ОС (LiveOS/conchy-root.sfs)
# ==============================================================================
echo "==> [1/5] Сборка предсобранного сжатого Btrfs-образа (conchy-root.sfs, zstd:${BTRFS_ZSTD_LEVEL})"
truncate -s 12G "$BTRFS_IMG"
mkfs.btrfs -f -L CONCHY_BTRFS "$BTRFS_IMG" >/dev/null
LOOP_BTRFS="$(losetup --show -f "$BTRFS_IMG")"

mount -o "subvolid=5,compress-force=zstd:${BTRFS_ZSTD_LEVEL},noatime,space_cache=v2" "$LOOP_BTRFS" "$TOP_MNT"
for sub in @ @home @snapshots @var_log @var_cache; do
    btrfs subvolume create "$TOP_MNT/$sub" >/dev/null
done
for rel in boot home .snapshots var/log var/cache swap dev proc sys tmp var/tmp; do
    mkdir -p "$TOP_MNT/@/$rel"
done
chmod 1777 "$TOP_MNT/@/tmp" "$TOP_MNT/@/var/tmp"
umount "$TOP_MNT"

BTRFS_OPTS="rw,noatime,compress-force=zstd:${BTRFS_ZSTD_LEVEL},space_cache=v2"
mount -o "${BTRFS_OPTS},subvol=@" "$LOOP_BTRFS" "$TARGET_MNT"
mount -o "${BTRFS_OPTS},subvol=@home" "$LOOP_BTRFS" "$TARGET_MNT/home"
mount -o "${BTRFS_OPTS},subvol=@snapshots" "$LOOP_BTRFS" "$TARGET_MNT/.snapshots"
mount -o "${BTRFS_OPTS},subvol=@var_log" "$LOOP_BTRFS" "$TARGET_MNT/var/log"
mount -o "${BTRFS_OPTS},subvol=@var_cache" "$LOOP_BTRFS" "$TARGET_MNT/var/cache"

copy_keys_into "$TARGET_MNT"

TARGET_BASE_PKGS=(
    base-files
    runit-void
    conchy-base
    conchy-desktop
    limine
    snapper
    snooze
    btrfs-progs
    cryptsetup
    e2fsprogs
    dosfstools
    efibootmgr
    dracut
    tpm2-tools
    sbctl
    NetworkManager
    sudo
    chrony
    linux-mainline
    linux-mainline-headers
    dkms
    zstd
    intel-thc-hid-dkms
    fprintd
    libfprint-goodix-27c6
    brightnessctl
    power-profiles-daemon
    upower
    linux-firmware
    sof-firmware
    linux-firmware-amd
    linux-firmware-intel
    mesa-vulkan-intel
    intel-media-driver
    mesa-vulkan-radeon
    mesa-vaapi
)
if [[ -n "$LOCAL_INSTALL_BIN" ]]; then
    XBPS_ARCH="$ARCH" xbps-install -S -r "$TARGET_MNT" "${XBPS_REPO_ARGS[@]}" >/dev/null 2>&1 || true
fi
if [[ -z "$LOCAL_INSTALL_BIN" ]] || xbps_repo_has_pkg "$TARGET_MNT" conchy-install; then
    TARGET_BASE_PKGS+=(conchy-install)
fi

XBPS_ARCH="$ARCH" xbps-install -Sy -r "$TARGET_MNT" -c "$CACHE_DIR" "${XBPS_REPO_ARGS[@]}" "${TARGET_BASE_PKGS[@]}"

if [[ -n "$LOCAL_INSTALL_BIN" && -x "$LOCAL_INSTALL_BIN" ]]; then
    install -Dm755 "$LOCAL_INSTALL_BIN" "$TARGET_MNT/usr/bin/conchy-install"
fi

# Включаем обе нативные локали (en_US.UTF-8 и ru_RU.UTF-8) до xbps-reconfigure -fa.
if [[ -f "$TARGET_MNT/etc/default/libc-locales" ]]; then
    sed -i \
        -e 's/^#\(en_US\.UTF-8.*\)/\1/' \
        -e 's/^#\(ru_RU\.UTF-8.*\)/\1/' \
        "$TARGET_MNT/etc/default/libc-locales"
fi

mount_api_fs "$TARGET_MNT"
chroot "$TARGET_MNT" env -i PATH="/usr/sbin:/usr/bin:/sbin:/bin" xbps-reconfigure -f base-files
chroot "$TARGET_MNT" env -i PATH="/usr/sbin:/usr/bin:/sbin:/bin" xbps-reconfigure -fa

# Гарантируем, что модули Intel THC (тачскрин Panther Lake / Lunar Lake) доступны для всех ядер >= 6.13
# (либо собраны DKMS, либо встроены в ядро как CONFIG_INTEL_THC_HID=y).
FOUND_KVER=0
for kdir in "$TARGET_MNT/lib/modules"/*; do
    [[ -d "$kdir" ]] || continue
    kver="$(basename "$kdir")"
    [[ "$kver" =~ ^[0-9]+\.[0-9]+ ]] || continue
    FOUND_KVER=1
    kmaj="${kver%%.*}"
    krest="${kver#*.}"
    kmin="${krest%%[^0-9]*}"
    if (( kmaj < 6 || (kmaj == 6 && kmin < 13) )); then
        continue
    fi
    kcfg=""
    for cand in "$TARGET_MNT/boot/config-$kver" "$kdir/build/.config"; do
        [[ -f "$cand" ]] && { kcfg="$cand"; break; }
    done
    if [[ -n "$kcfg" ]] && grep -q '^CONFIG_INTEL_THC_HID=y$' "$kcfg"; then
        continue
    fi
    for mod in intel-thc intel-quicki2c intel-quickspi; do
        if ! find "$kdir" -name "${mod}.ko*" | grep -q .; then
            echo "ОШИБКА: модуль ${mod} не найден/не собран DKMS для ядра $kver" >&2
            exit 1
        fi
    done
done
if (( FOUND_KVER == 0 )); then
    echo "ОШИБКА: в $TARGET_MNT/lib/modules не найдено ни одного ядра" >&2
    exit 1
fi

# Безопасная интеграция pam_fprintd.so в sudo и greetd:
# префикс `-auth` не ломает вход, если fprintd удалён, `timeout=10` предотвращает долгое
# зависание при недоступном сканере, а `sufficient` переходит к паролю без блокировки.
if [[ -f "$TARGET_MNT/etc/pam.d/sudo" ]] && ! grep -q 'pam_fprintd\.so' "$TARGET_MNT/etc/pam.d/sudo"; then
    sed -i '0,/^auth[[:space:]]/{s/^auth[[:space:]]/-auth\t\tsufficient\tpam_fprintd.so timeout=10\n&/}' "$TARGET_MNT/etc/pam.d/sudo"
fi
if [[ -f "$TARGET_MNT/etc/pam.d/greetd" ]] && ! grep -q 'pam_fprintd\.so' "$TARGET_MNT/etc/pam.d/greetd"; then
    sed -i '0,/^auth[[:space:]]\+include[[:space:]]\+system-local-login/{s/^auth[[:space:]]\+include[[:space:]]\+system-local-login/auth       required     pam_shells.so\n-auth      sufficient   pam_fprintd.so max-tries=1 timeout=10\n&/}' "$TARGET_MNT/etc/pam.d/greetd"
fi

# ALSA → PipeWire маршрутизация и libinput quirks (PipeWire/WirePlumber запускает conchy-session,
# поэтому НЕ кладём дублирующие 10-wireplumber.conf / 20-pipewire-pulse.conf в /etc/pipewire/pipewire.conf.d).
mkdir -p "$TARGET_MNT/etc/alsa/conf.d" "$TARGET_MNT/etc/libinput"
[[ -f "$TARGET_MNT/usr/share/alsa/alsa.conf.d/50-pipewire.conf" ]] && \
    ln -sf /usr/share/alsa/alsa.conf.d/50-pipewire.conf "$TARGET_MNT/etc/alsa/conf.d/"
[[ -f "$TARGET_MNT/usr/share/alsa/alsa.conf.d/99-pipewire-default.conf" ]] && \
    ln -sf /usr/share/alsa/alsa.conf.d/99-pipewire-default.conf "$TARGET_MNT/etc/alsa/conf.d/"
if [[ ! -f "$TARGET_MNT/etc/libinput/local-overrides.quirks" ]]; then
    cat > "$TARGET_MNT/etc/libinput/local-overrides.quirks" <<'QUIRKEOF'
[Xiaomi Book Pro 14 BLTP7853 Touchpad]
MatchName=*BLTP7853*
MatchUdevType=touchpad
AttrEventCode=-ABS_MT_PRESSURE;-ABS_PRESSURE;
QUIRKEOF
fi

# Настраиваем системный репозиторий Flathub (если установлен flatpak).
if [[ -x "$TARGET_MNT/usr/bin/flatpak" ]]; then
    cp -f /etc/resolv.conf "$TARGET_MNT/etc/resolv.conf" 2>/dev/null || true
    chroot "$TARGET_MNT" flatpak remote-add --if-not-exists flathub \
        https://dl.flathub.org/repo/flathub.flatpakrepo >/dev/null 2>&1 || true
fi

if chroot "$TARGET_MNT" id _greeter >/dev/null 2>&1; then
    chroot "$TARGET_MNT" usermod -aG video,input,_seatd _greeter || true
fi
if [[ -x "$TARGET_MNT/usr/bin/dconf" ]]; then
    chroot "$TARGET_MNT" /usr/bin/dconf update || true
fi
# Сначала размонтируем /sys хоста, чтобы conchy-system не запекал DMI-профиль
# сборочной машины (например, TM2424 или MacBook) в универсальный conchy-root.sfs.
umount_api_fs "$TARGET_MNT"
if [[ -x "$TARGET_MNT/usr/bin/conchy-system" ]]; then
    "$TARGET_MNT/usr/bin/conchy-system" --root "$TARGET_MNT" --no-live-commands apply || true
    "$TARGET_MNT/usr/bin/conchy-system" --root "$TARGET_MNT" --no-live-commands migrate || true
fi

# Сохраняем копию pkgdb образа, чтобы дельта-репозиторий содержал ТОЛЬКО отсутствующие пакеты.
mkdir -p "$TARGET_PKGDB/var/db"
cp -a "$TARGET_MNT/var/db/xbps" "$TARGET_PKGDB/var/db/xbps"

# Сохраняем ядра и конфигурации из пакетов перед очисткой @/boot (избегаем дублирования под ESP).
mkdir -p "$TARGET_MNT/usr/lib/conchy/boot-stash"
cp -a "$TARGET_MNT"/boot/vmlinuz-* "$TARGET_MNT/usr/lib/conchy/boot-stash/"
for kernel_config in "$TARGET_MNT"/boot/config-*; do
    [[ -f "$kernel_config" ]] || continue
    cp -a "$kernel_config" "$TARGET_MNT/usr/lib/conchy/boot-stash/"
done
rm -rf "$TARGET_MNT"/boot/*

# Стерилизация образа: удаляем кеши, логи, machine-id, сборочный ключ DKMS MOK и временные файлы.
rm -rf "$TARGET_MNT"/var/cache/xbps/* "$TARGET_MNT"/var/log/* "$TARGET_MNT"/tmp/* "$TARGET_MNT"/var/tmp/* \
    "$TARGET_MNT/etc/machine-id" "$TARGET_MNT/var/lib/dbus/machine-id" "$TARGET_MNT/etc/resolv.conf" \
    "$TARGET_MNT/var/lib/dkms/mok.key" "$TARGET_MNT/var/lib/dkms/mok.pub"

umount "$TARGET_MNT/var/cache" "$TARGET_MNT/var/log" "$TARGET_MNT/.snapshots" "$TARGET_MNT/home" "$TARGET_MNT"

# Назначаем @ дефолтным подтомом для режима "Just Try" (dmsquash-live) и ужимаем Btrfs-образ.
mount -o "subvolid=5" "$LOOP_BTRFS" "$TOP_MNT"
AT_SUBVOL_ID="$(btrfs subvolume list "$TOP_MNT" | awk '$NF=="@"{print $2; exit}')"
btrfs subvolume set-default "$AT_SUBVOL_ID" "$TOP_MNT"

sync
MIN_BYTES="$(btrfs inspect-internal min-dev-size "$TOP_MNT" | awk '{print $1}')"
# Добавляем 96 MiB запаса под метаданные Btrfs и выравниваем по 4 MiB.
PAD_BYTES=$((96 * 1024 * 1024))
ALIGN=$((4 * 1024 * 1024))
TARGET_BYTES=$(( ((MIN_BYTES + PAD_BYTES + ALIGN - 1) / ALIGN) * ALIGN ))
echo "==> Усадка Btrfs-образа: min=${MIN_BYTES} B -> target=$((TARGET_BYTES / 1024 / 1024)) MiB"
btrfs filesystem resize "$TARGET_BYTES" "$TOP_MNT" >/dev/null
umount "$TOP_MNT"
losetup -d "$LOOP_BTRFS"
LOOP_BTRFS=""
truncate -s "$TARGET_BYTES" "$BTRFS_IMG"

mv "$BTRFS_IMG" "$ROOT_SFS_STAGE/LiveOS/rootfs.img"
mksquashfs "$ROOT_SFS_STAGE" "$ISO_STAGE/LiveOS/conchy-root.sfs" \
    -comp zstd -Xcompression-level "$ROOT_SFS_ZSTD_LEVEL" -b 1M -noappend >/dev/null
chmod 0444 "$ISO_STAGE/LiveOS/conchy-root.sfs"
rm -rf "$ROOT_SFS_STAGE"

# ==============================================================================
# ЭТАП 2: Офлайн-репозиторий аппаратной дельты (LiveOS/conchy-repo)
# ==============================================================================
echo "==> [2/5] Сборка офлайн-репозитория аппаратной дельты (nonfree=${INCLUDE_NONFREE_DELTA})"
DELTA_PKGS=(
    qemu-ga
    spice-vdagent
    linux-mainline-headers
    linux
    dkms
)
DELTA_REPO_ARGS=("${XBPS_REPO_ARGS[@]}")
if xbps_repo_has_pkg "$TARGET_PKGDB" conchy-laptop; then
    DELTA_PKGS+=(conchy-laptop)
fi
if xbps_repo_has_pkg "$TARGET_PKGDB" libfprint-goodix-27c6; then
    DELTA_PKGS+=(libfprint-goodix-27c6)
fi
if xbps_repo_has_pkg "$TARGET_PKGDB" intel-thc-hid-dkms; then
    DELTA_PKGS+=(intel-thc-hid-dkms)
fi
if [[ "$INCLUDE_NONFREE_DELTA" == true ]]; then
    DELTA_REPO_ARGS+=(-R "$VOID_NONFREE_REPO")
    DELTA_PKGS+=(
        void-repo-nonfree
        intel-ucode
        nvidia
        broadcom-wl-dkms
    )
fi

# Загружаем недостающие дельта-пакеты в общий кеш (без повторного скачивания базовых пакетов)
# и переносим в /LiveOS/conchy-repo ТОЛЬКО пакеты, отсутствующие в conchy-root.img.
# Локальные репозитории (--embed-repo / локальный --repo) xbps-install -D не копирует в $CACHE_DIR,
# поэтому ищем файлы и в них тоже, и падаем с ошибкой, если дельта-пакет потерялся.
XBPS_ARCH="$ARCH" xbps-install -Sy -D -r "$TARGET_PKGDB" -c "$CACHE_DIR" "${DELTA_REPO_ARGS[@]}" "${DELTA_PKGS[@]}"
mapfile -t DELTA_PKGVERS < <(
    XBPS_ARCH="$ARCH" xbps-install -n -r "$TARGET_PKGDB" "${DELTA_REPO_ARGS[@]}" "${DELTA_PKGS[@]}" \
        | awk '$2 == "install" || $2 == "update" { print $1 }'
)
echo "==> Дельта-пакетов для /LiveOS/conchy-repo: ${#DELTA_PKGVERS[@]}"
DELTA_SEARCH_DIRS=()
[[ -n "$EMBED_REPO" && -d "$EMBED_REPO" ]] && DELTA_SEARCH_DIRS+=("$EMBED_REPO")
[[ -d "$CONCHY_REPO" ]] && DELTA_SEARCH_DIRS+=("$CONCHY_REPO")
DELTA_SEARCH_DIRS+=("$CACHE_DIR")
for pkgver in "${DELTA_PKGVERS[@]}"; do
    found_pkg=""
    for sdir in "${DELTA_SEARCH_DIRS[@]}"; do
        for ext in ".${ARCH}.xbps" ".noarch.xbps"; do
            f="$sdir/${pkgver}${ext}"
            if [[ -f "$f" ]]; then
                cp -a "$f" "$ISO_STAGE/LiveOS/conchy-repo/"
                [[ -f "${f}.sig2" ]] && cp -a "${f}.sig2" "$ISO_STAGE/LiveOS/conchy-repo/"
                [[ -f "${f}.sig" ]] && cp -a "${f}.sig" "$ISO_STAGE/LiveOS/conchy-repo/"
                found_pkg="$f"
                break 2
            fi
        done
    done
    if [[ -z "$found_pkg" ]]; then
        echo "ОШИБКА: дельта-пакет ${pkgver} не найден ни в одном локальном репозитории или кеше (${DELTA_SEARCH_DIRS[*]})" >&2
        exit 1
    fi
done
if compgen -G "$ISO_STAGE/LiveOS/conchy-repo/*.xbps" >/dev/null; then
    XBPS_ARCH="$ARCH" xbps-rindex -a "$ISO_STAGE/LiveOS/conchy-repo"/*.xbps >/dev/null
fi
rm -rf "$TARGET_PKGDB" "$DELTA_CACHE"

# ==============================================================================
# ЭТАП 3: Лёгкий TUI-слой установщика (LiveOS/installer.sfs) + initrd (zstd)
# ==============================================================================
echo "==> [3/5] Сборка лёгкого TUI-слоя (installer.sfs, zstd:${SFS_ZSTD_LEVEL}) и initramfs"
copy_keys_into "$INST_ROOT"

# Исключаем тяжёлый AMD/NVIDIA/Qualcomm GPU firmware из лёгкого TUI-слоя, но оставляем
# сетевой, SOF audio и Intel GPU firmware (нужен для Panther Lake Xe3 / Modern Intel iGPU).
mkdir -p "$INST_ROOT/etc/xbps.d"
cat > "$INST_ROOT/etc/xbps.d/10-installer-slim.conf" <<'EOF'
ignorepkg=linux-firmware
ignorepkg=linux-firmware-amd
ignorepkg=linux-firmware-nvidia
ignorepkg=linux-firmware-qualcomm
EOF

INSTALLER_PKGS=(
    base-minimal
    runit-void
    bash
    shadow
    coreutils
    util-linux
    procps-ng
    kmod
    eudev
    dracut
    device-mapper
    zstd
    ncurses
    linux-mainline
    linux-firmware-network
    kmscon
    dejavu-fonts-ttf
    terminus-font
    NetworkManager
    iwd
    btrfs-progs
    cryptsetup
    gptfdisk
    parted
    dosfstools
    e2fsprogs
    efibootmgr
    tpm2-tools
    sbctl
    kexec-tools
    squashfs-tools
    xbps
    sudo
)
if [[ -n "$LOCAL_INSTALL_BIN" ]]; then
    XBPS_ARCH="$ARCH" xbps-install -S -r "$INST_ROOT" "${XBPS_REPO_ARGS[@]}" >/dev/null 2>&1 || true
fi
if [[ -z "$LOCAL_INSTALL_BIN" ]] || xbps_repo_has_pkg "$INST_ROOT" conchy-install; then
    INSTALLER_PKGS+=(conchy-install)
fi

XBPS_ARCH="$ARCH" xbps-install -Sy -r "$INST_ROOT" -c "$CACHE_DIR" "${XBPS_REPO_ARGS[@]}" "${INSTALLER_PKGS[@]}"

if [[ -n "$LOCAL_INSTALL_BIN" && -x "$LOCAL_INSTALL_BIN" ]]; then
    install -Dm755 "$LOCAL_INSTALL_BIN" "$INST_ROOT/usr/bin/conchy-install"
fi

mount_api_fs "$INST_ROOT"
chroot "$INST_ROOT" env -i PATH="/usr/sbin:/usr/bin:/sbin:/bin" xbps-reconfigure -f base-files
chroot "$INST_ROOT" env -i PATH="/usr/sbin:/usr/bin:/sbin:/bin" xbps-reconfigure -fa

# Устанавливаем наш dracut-модуль 90conchy-live и собираем быстрый zstd initramfs.
mkdir -p "$INST_ROOT/usr/lib/dracut/modules.d/90conchy-live"
cp -a "$SCRIPT_DIR/dracut/90conchy-live/." "$INST_ROOT/usr/lib/dracut/modules.d/90conchy-live/"
chmod 0755 "$INST_ROOT/usr/lib/dracut/modules.d/90conchy-live/"*.sh

KVER="$(basename "$(ls -1 "$INST_ROOT"/boot/vmlinuz-* | sort -V | tail -n1)" | sed 's/^vmlinuz-//')"
chroot "$INST_ROOT" env -i PATH="/usr/sbin:/usr/bin:/sbin:/bin" \
    /usr/bin/dracut -N --zstd \
        --add-drivers "ahci sr_mod iso9660 squashfs overlay loop btrfs" \
        --force-add "dmsquash-live overlayfs btrfs conchy-live" \
        --omit "systemd network network-legacy nfs cifs iscsi fcoe fcoe-uefi plymouth" \
        "/boot/initrd" "$KVER"
umount_api_fs "$INST_ROOT"

cp "$INST_ROOT/boot/vmlinuz-$KVER" "$ISO_STAGE/boot/vmlinuz"
cp "$INST_ROOT/boot/initrd" "$ISO_STAGE/boot/initrd"
rm -rf "$INST_ROOT"/boot/* "$INST_ROOT/usr/lib/dracut/modules.d/90conchy-live"

# Службы runit для мгновенного старта TUI на tty1 (с ранним перехватом CONCHY_ANSWERS).
install -d "$INST_ROOT/usr/libexec" "$INST_ROOT/etc/sv/conchy-installer" "$INST_ROOT/etc/runit/runsvdir/default"
cat > "$INST_ROOT/usr/libexec/conchy-installer-session" <<'EOF'
#!/usr/bin/env bash
set -u
export TERM="${TERM:-xterm-256color}"
export COLORTERM=truecolor
export LANG=en_US.UTF-8
conchy-install
echo ""
echo "Exited Conchy OS Installer. Dropping to root rescue shell (run 'conchy-install' to restart)."
exec /bin/bash -l
EOF
chmod 0755 "$INST_ROOT/usr/libexec/conchy-installer-session"

cat > "$INST_ROOT/etc/sv/conchy-installer/run" <<'EOF'
#!/bin/sh
exec 2>&1

TTY_SERIAL="/dev/ttyS0"
[ -w "$TTY_SERIAL" ] || TTY_SERIAL="/dev/console"

# Ранний автоматический запуск CI/unattended сценариев с диска CONCHY_ANSWERS (без ожидания GUI).
if [ -b /dev/disk/by-label/CONCHY_ANSWERS ]; then
    mkdir -p /run/conchy-answers
    if mount -o ro /dev/disk/by-label/CONCHY_ANSWERS /run/conchy-answers 2>/dev/null; then
        if [ -x /run/conchy-answers/run.sh ]; then
            {
                echo "CONCHY_AUTO_BEGIN"
                /bin/bash /run/conchy-answers/run.sh 2>&1
                echo "CONCHY_AUTO_EXIT=$?"
            } > "$TTY_SERIAL" 2>&1 || true
            umount /run/conchy-answers 2>/dev/null || true
            exec pause
        fi
        umount /run/conchy-answers 2>/dev/null || true
    fi
fi

echo "conchy: installer ready" > "$TTY_SERIAL" 2>/dev/null || true

if ! grep -qw nomodeset /proc/cmdline 2>/dev/null && [ -x /usr/bin/kmscon ] && [ -c /dev/dri/card0 ]; then
    exec /usr/bin/kmscon --vt=tty1 --no-switchvt --font-engine=pango --font-name="DejaVu Sans Mono" --font-size=16 \
        --palette-background=18,20,28 --palette-foreground=228,232,240 \
        --login -- /usr/libexec/conchy-installer-session
else
    exec /sbin/agetty --autologin root --noclear --login-program /usr/libexec/conchy-installer-session tty1 linux
fi
EOF
chmod 0755 "$INST_ROOT/etc/sv/conchy-installer/run"

rm -f "$INST_ROOT/etc/runit/runsvdir/default/agetty-tty1"
# Разрешаем kexec внутри TUI-установщика для кнопки "Just Try" (в целевой ОС остаётся hardening = 1).
# В ядре Linux kernel.kexec_load_disabled — одноразовая защёлка (0 -> 1 без возврата),
# а /etc/runit/core-services/08-sysctl.sh перекрывает /usr/lib/sysctl.d/<name> только файлом
# с тем же именем в /etc/sysctl.d/<name>. Перекрываем все vendor-конфиги, содержащие kexec_load_disabled.
mkdir -p "$INST_ROOT/etc/sysctl.d"
for sysctl_src in "$INST_ROOT"/usr/lib/sysctl.d/*.conf "$INST_ROOT"/lib/sysctl.d/*.conf; do
    [[ -f "$sysctl_src" ]] || continue
    if grep -q 'kernel\.kexec_load_disabled' "$sysctl_src" 2>/dev/null; then
        base_name="$(basename "$sysctl_src")"
        grep -v 'kernel\.kexec_load_disabled' "$sysctl_src" > "$INST_ROOT/etc/sysctl.d/$base_name" || true
        echo "# kexec enabled in TUI installer for zero-overhead 'Just Try' transition" >> "$INST_ROOT/etc/sysctl.d/$base_name"
    fi
done
for svc in udevd dbus NetworkManager conchy-installer agetty-tty2; do
    if [[ -d "$INST_ROOT/etc/sv/$svc" ]]; then
        ln -sf "/etc/sv/$svc" "$INST_ROOT/etc/runit/runsvdir/default/$svc"
    fi
done

rm -rf "$INST_ROOT"/var/cache/xbps/* "$INST_ROOT"/var/log/* "$INST_ROOT"/tmp/*
mksquashfs "$INST_ROOT" "$ISO_STAGE/LiveOS/installer.sfs" \
    -comp zstd -Xcompression-level "$SFS_ZSTD_LEVEL" -b 1M -noappend >/dev/null
chmod 0444 "$ISO_STAGE/LiveOS/installer.sfs"
rm -rf "$INST_ROOT"

# ==============================================================================
# ЭТАП 4: Live-оверлей для "Just Try" (LiveOS/try-overlay) и SHA256SUMS
# ==============================================================================
echo "==> [4/5] Подготовка try-overlay (Just Try) и SHA256SUMS"
TRY_DIR="$ISO_STAGE/LiveOS/try-overlay"
install -d "$TRY_DIR/etc/conchy/system.d" "$TRY_DIR/etc/greetd" \
    "$TRY_DIR/usr/share/applications" "$TRY_DIR/usr/libexec" "$TRY_DIR/usr/bin"

cat > "$TRY_DIR/etc/conchy/system.d/99-live-autologin.kdl" <<'EOF'
greetd {
    initial-command "conchy-session"
    initial-user "conchy"
}
EOF
cat > "$TRY_DIR/etc/greetd/config.toml" <<'EOF'
[terminal]
vt = 7

[default_session]
command = "conchy-wm --greeter -- conchy-greet"
user = "_greeter"

[initial_session]
command = "conchy-session"
user = "conchy"
EOF
cat > "$TRY_DIR/usr/share/applications/conchy-install.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Install Conchy
GenericName=OS Installer
Comment=Install Conchy OS onto local disk
Exec=ghostty -e sudo conchy-install
Icon=system-software-install
Categories=System;
Keywords=install;installer;conchy;void;
EOF
install -Dm755 "$CONCHY_OS_DIR/scripts/verify-clean-user.sh" "$TRY_DIR/usr/bin/conchy-verify-clean-user"

cat > "$TRY_DIR/usr/libexec/conchy-live-probe" <<'EOF'
#!/usr/bin/env bash
set -u
if ! grep -q 'live\.user=' /proc/cmdline 2>/dev/null; then
    exit 0
fi

TTY="/dev/ttyS0"
[ -w "$TTY" ] || TTY="/dev/console"

for _ in $(seq 1 90); do
    uid="$(id -u conchy 2>/dev/null || echo 1000)"
    rt="/run/user/${uid}"
    if pgrep -u conchy conchy-wm >/dev/null 2>&1 \
        && pgrep -u conchy conchy-shell >/dev/null 2>&1 \
        && ls "${rt}"/wayland-* >/dev/null 2>&1; then
        sleep 2
        doc_out="$(mktemp)"
        env_args=()
        shell_pid="$(pgrep -u conchy conchy-shell | head -n1)"
        if [ -n "$shell_pid" ] && [ -r "/proc/${shell_pid}/environ" ]; then
            while IFS= read -r -d '' kv; do
                case "${kv%%=*}" in
                    HOME|USER|LOGNAME|PATH|SHELL|LANG|LANGUAGE|TERM|TZ|XDG_*|WAYLAND_DISPLAY|DISPLAY|DBUS_SESSION_BUS_ADDRESS|CONCHY_SOCKET|NIRI_SOCKET)
                        env_args+=("$kv") ;;
                esac
            done < "/proc/${shell_pid}/environ"
        fi
        env_args+=("HOME=/home/conchy" "USER=conchy" "LOGNAME=conchy" "XDG_RUNTIME_DIR=${rt}")
        for wl in "${rt}"/wayland-*; do
            [ -S "$wl" ] && env_args+=("WAYLAND_DISPLAY=${wl##*/}") && break
        done
        [ -S "${rt}/bus" ] && env_args+=("DBUS_SESSION_BUS_ADDRESS=unix:path=${rt}/bus")
        env_args+=("PATH=/usr/local/bin:/usr/bin:/bin")
        set +e
        su -s /bin/sh -c 'exec "$@"' -- conchy sh env -i "${env_args[@]}" conchy-doctor --json >"$doc_out" 2>&1
        doc_rc=$?
        set -e
        {
            echo ""
            echo "conchy: session ready"
            echo "CONCHY_DOCTOR_EXIT=${doc_rc}"
            echo "CONCHY_DOCTOR_JSON_BEGIN"
            cat "$doc_out"
            echo ""
            echo "CONCHY_DOCTOR_JSON_END"
        } > "$TTY" 2>/dev/null || true
        printf '%s\n' "ready:${doc_rc}" > /run/conchy-smoke.status
        rm -f "$doc_out"
        break
    fi
    sleep 1
done
EOF
chmod 0755 "$TRY_DIR/usr/libexec/conchy-live-probe"

(
    cd "$ISO_STAGE/LiveOS"
    sha256sum installer.sfs conchy-root.sfs > SHA256SUMS
    if [[ -f "conchy-repo/${ARCH}-repodata" ]]; then
        sha256sum "conchy-repo/${ARCH}-repodata" >> SHA256SUMS
    fi
)

# ==============================================================================
# ЭТАП 5: GRUB UEFI (совместимость с Ventoy Secure Boot) и упаковка ISO
# ==============================================================================
echo "==> [5/5] Генерация GRUB UEFI и упаковка итогового ISO: $OUTPUT_ISO"
cat > "$ISO_STAGE/boot/grub/grub.cfg" <<'GRUBEOF'
if [ -z "$ventoy_version" ]; then
    insmod usbms
    insmod usb_keyboard
fi
insmod part_gpt
insmod part_msdos
insmod fat
insmod iso9660
insmod udf
insmod ext2
insmod linux
insmod chain
if [ -n "$ventoy_version" -a -e "(${root})/boot/grub/grub_conchy.cfg" ]; then
    set conchylive="${root}"
else
    search --file --no-floppy --set=conchylive "/boot/grub/grub_conchy.cfg"
    if [ -z "${conchylive}" ]; then
        set conchylive="${root}"
    fi
fi
source "(${conchylive})/boot/grub/grub_conchy.cfg"
GRUBEOF

cat > "$ISO_STAGE/boot/grub/grub_conchy.cfg" <<'GRUBEOF'
set default="install"
set timeout=8

insmod all_video
insmod gfxterm
if loadfont "(${conchylive})/boot/grub/fonts/unicode.pf2"; then
    set gfxmode=1280x800,1280x720,1024x768,auto
    terminal_output gfxterm
fi

menuentry "Install Conchy OS" --id "install" {
    set gfxpayload=keep
    linux "(${conchylive})/boot/vmlinuz" root=live:CDLABEL=CONCHY_LIVE ro init=/sbin/init rd.luks=0 rd.md=0 rd.dm=0 rd.overlay=1 rd.live.squashimg=installer.sfs conchy.mode=install quiet loglevel=3 gpt add_efi_memmap console=tty0 console=ttyS0,115200
    initrd "(${conchylive})/boot/initrd"
}

menuentry "Install Conchy OS (Xiaomi Book Pro 14 / Safe Keyboard & No-PSR)" --id "install-xiaomi" {
    set gfxpayload=keep
    linux "(${conchylive})/boot/vmlinuz" root=live:CDLABEL=CONCHY_LIVE ro init=/sbin/init rd.luks=0 rd.md=0 rd.dm=0 rd.overlay=1 rd.live.squashimg=installer.sfs conchy.mode=install i8042.dumbkbd=1 xe.enable_psr=0 quiet loglevel=3 gpt add_efi_memmap console=tty0 console=ttyS0,115200
    initrd "(${conchylive})/boot/initrd"
}

menuentry "Try Conchy OS Live (Just Try)" --id "live" {
    set gfxpayload=keep
    linux "(${conchylive})/boot/vmlinuz" root=live:CDLABEL=CONCHY_LIVE ro init=/sbin/init rd.luks=0 rd.md=0 rd.dm=0 rd.overlay=1 rd.live.squashimg=conchy-root.sfs conchy.mode=live live.user=conchy live.shell=/bin/bash quiet loglevel=3 gpt add_efi_memmap console=tty0 console=ttyS0,115200
    initrd "(${conchylive})/boot/initrd"
}

menuentry "Try Conchy OS Live (Xiaomi Book Pro 14 / Safe Keyboard & No-PSR)" --id "live-xiaomi" {
    set gfxpayload=keep
    linux "(${conchylive})/boot/vmlinuz" root=live:CDLABEL=CONCHY_LIVE ro init=/sbin/init rd.luks=0 rd.md=0 rd.dm=0 rd.overlay=1 rd.live.squashimg=conchy-root.sfs conchy.mode=live live.user=conchy live.shell=/bin/bash i8042.dumbkbd=1 xe.enable_psr=0 quiet loglevel=3 gpt add_efi_memmap console=tty0 console=ttyS0,115200
    initrd "(${conchylive})/boot/initrd"
}

menuentry "Install Conchy OS (Safe Graphics / nomodeset)" --id "install-nogfx" {
    set gfxpayload=keep
    linux "(${conchylive})/boot/vmlinuz" root=live:CDLABEL=CONCHY_LIVE ro init=/sbin/init rd.luks=0 rd.md=0 rd.dm=0 rd.overlay=1 rd.live.squashimg=installer.sfs conchy.mode=install nomodeset loglevel=4 gpt add_efi_memmap console=tty0 console=ttyS0,115200
    initrd "(${conchylive})/boot/initrd"
}

menuentry "Install Conchy OS (Copy installer to RAM)" --id "install-ram" {
    set gfxpayload=keep
    linux "(${conchylive})/boot/vmlinuz" root=live:CDLABEL=CONCHY_LIVE ro init=/sbin/init rd.luks=0 rd.md=0 rd.dm=0 rd.overlay=1 rd.live.ram rd.live.squashimg=installer.sfs conchy.mode=install loglevel=4 gpt add_efi_memmap console=tty0 console=ttyS0,115200
    initrd "(${conchylive})/boot/initrd"
}

if [ "${grub_platform}" == "efi" ]; then
    menuentry "UEFI Firmware Settings" --id "fwsetup" {
        fwsetup
    }
fi

menuentry "Reboot" --id "reboot" {
    reboot
}

menuentry "Power Off" --id "halt" {
    halt
}
GRUBEOF

if [[ -f /usr/share/grub/unicode.pf2 ]]; then
    cp -f /usr/share/grub/unicode.pf2 "$ISO_STAGE/boot/grub/fonts/"
fi

# Создаём efiboot.img с --disable-shim-lock (совместимость с Ventoy Secure Boot).
truncate -s 32M "$ISO_STAGE/boot/grub/efiboot.img"
mkfs.vfat -F12 -S 512 -n "CONCHY_EFI" "$ISO_STAGE/boot/grub/efiboot.img" >/dev/null
LOOP_EFI="$(losetup --show -f "$ISO_STAGE/boot/grub/efiboot.img")"
mount -o rw,flush -t vfat "$LOOP_EFI" "$EFI_MNT"
mkdir -p "$EFI_MNT/EFI/BOOT"

grub-mkstandalone \
    --directory="/usr/lib/grub/x86_64-efi" \
    --format="x86_64-efi" \
    --disable-shim-lock \
    --output="$EFI_MNT/EFI/BOOT/BOOTX64.EFI" \
    "boot/grub/grub.cfg=$ISO_STAGE/boot/grub/grub.cfg"

if [[ -d /usr/lib/grub/i386-efi ]]; then
    grub-mkstandalone \
        --directory="/usr/lib/grub/i386-efi" \
        --format="i386-efi" \
        --disable-shim-lock \
        --output="$EFI_MNT/EFI/BOOT/BOOTIA32.EFI" \
        "boot/grub/grub.cfg=$ISO_STAGE/boot/grub/grub.cfg"
fi

umount "$EFI_MNT"
losetup -d "$LOOP_EFI"
LOOP_EFI=""

xorriso -as mkisofs \
    -iso-level 3 -rock -joliet -joliet-long -max-iso9660-filenames -omit-period \
    -omit-version-number -relaxed-filenames -allow-lowercase \
    -volid CONCHY_LIVE \
    -e boot/grub/efiboot.img -no-emul-boot \
    -isohybrid-gpt-basdat -isohybrid-apm-hfsplus \
    -output "$OUTPUT_ISO" "$ISO_STAGE" >/dev/null 2>&1

# Валидация итогового ISO.
for required in /LiveOS/installer.sfs /LiveOS/conchy-root.sfs /LiveOS/SHA256SUMS /boot/grub/efiboot.img; do
    bytes="$(xorriso -indev "$OUTPUT_ISO" -find "$required" -exec lsdl -- 2>/dev/null | awk -v f="$(basename "$required")" '$0 ~ f {print $5; exit}' || true)"
    if [[ -z "$bytes" || "$bytes" -lt 64 ]]; then
        echo "build-iso.sh: ошибка — отсутствует или пуст $required внутри ISO" >&2
        exit 1
    fi
done

(
    cd "$(dirname "$OUTPUT_ISO")"
    sha256sum "$(basename "$OUTPUT_ISO")" > "$(basename "$OUTPUT_ISO").sha256"
)

echo "CONCHY_ISO_OK: $OUTPUT_ISO ($(du -h "$OUTPUT_ISO" | awk '{print $1}'))"
echo "  installer.sfs   : $(du -h "$ISO_STAGE/LiveOS/installer.sfs" | awk '{print $1}')"
echo "  conchy-root.sfs : $(du -h "$ISO_STAGE/LiveOS/conchy-root.sfs" | awk '{print $1}')"
echo "  conchy-repo     : $(du -sh "$ISO_STAGE/LiveOS/conchy-repo" | awk '{print $1}')"
cat "${OUTPUT_ISO}.sha256"
