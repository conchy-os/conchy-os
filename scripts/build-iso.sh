#!/usr/bin/env bash
# Сборка загрузочного live ISO-образа Conchy OS на базе Void Linux (`void-mklive`).
#
# По умолчанию собирает `out/conchy-YYYY.MM.DD-x86_64.iso` и файл контрольной
# суммы `.sha256`. Если на хосте нет `xbps-install` (не Void Linux), скрипт можно
# запустить с `--docker` или он сам предупредит о необходимости контейнера.
#
# Примеры:
#   ./scripts/build-iso.sh --repo ../conchy-packages/hostdir/binpkgs
#   ./scripts/build-iso.sh --repo https://conchy-os.github.io/conchy-packages/x86_64
#   ./scripts/build-iso.sh --docker --repo ../conchy-packages/hostdir/binpkgs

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
MKLIVE_DIR="${MKLIVE_DIR:-$CONCHY_OS_DIR/.cache/void-mklive}"
CACHE_DIR="${CACHE_DIR:-$CONCHY_OS_DIR/.cache/xbps-cache-$ARCH}"
KEY_PLIST="${KEY_PLIST:-}"
USE_DOCKER=false
KEEP_BUILDDIR=false

usage() {
    cat <<'EOF'
Использование: build-iso.sh [ОПЦИИ]

Опции:
  --repo URL_ИЛИ_ПУТЬ   Репозиторий xbps с пакетами Conchy OS (по умолчанию GH Pages)
  --void-repo URL       Основной репозиторий Void Linux
  --key PATH            Публичный .plist ключ репозитория Conchy OS (для /var/db/xbps/keys)
  --output PATH         Путь к итоговому ISO (по умолчанию out/conchy-YYYY.MM.DD-x86_64.iso)
  --mklive-dir DIR      Каталог с void-mklive (при отсутствии клонируется автоматически)
  --cache-dir DIR       Каталог кеша xbps для ускорения повторных сборок
  --arch ARCH           Архитектура (по умолчанию x86_64)
  --date YYYY.MM.DD     Переопределить дату в имени файла ISO
  --docker              Выполнить сборку внутри Docker-контейнера Void Linux
  --keep                Передать -K в mklive.sh (сохранить временный rootfs)
  -h, --help            Показать эту справку
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo) CONCHY_REPO="${2:?требуется URL или путь}"; shift 2 ;;
        --void-repo) VOID_REPO="${2:?требуется URL}"; shift 2 ;;
        --key) KEY_PLIST="${2:?требуется путь к ключу}"; shift 2 ;;
        --output) OUTPUT_ISO="${2:?требуется путь к ISO}"; shift 2 ;;
        --mklive-dir) MKLIVE_DIR="${2:?требуется путь}"; shift 2 ;;
        --cache-dir) CACHE_DIR="${2:?требуется путь}"; shift 2 ;;
        --arch) ARCH="${2:?требуется архитектура}"; shift 2 ;;
        --date) DATE_STAMP="${2:?требуется дата}"; shift 2 ;;
        --docker) USE_DOCKER=true; shift ;;
        --keep) KEEP_BUILDDIR=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "build-iso.sh: неизвестный флаг: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ -z "$OUTPUT_ISO" ]]; then
    OUTPUT_ISO="$OUTPUT_DIR/conchy-${DATE_STAMP}-${ARCH}.iso"
fi
mkdir -p "$(dirname "$OUTPUT_ISO")" "$CACHE_DIR" "$(dirname "$MKLIVE_DIR")"

if [[ -d "$CONCHY_REPO" ]]; then
    CONCHY_REPO="$(realpath "$CONCHY_REPO")"
fi
if [[ -n "$KEY_PLIST" ]]; then
    KEY_PLIST="$(realpath "$KEY_PLIST")"
fi

if [[ "$USE_DOCKER" == true ]]; then
    if ! command -v docker >/dev/null 2>&1; then
        echo "build-iso.sh: docker не найден" >&2
        exit 1
    fi
    INNER_ARGS=(
        --void-repo "$VOID_REPO"
        --output "$OUTPUT_ISO"
        --mklive-dir "$MKLIVE_DIR"
        --cache-dir "$CACHE_DIR"
        --arch "$ARCH"
        --date "$DATE_STAMP"
        --repo "$CONCHY_REPO"
    )
    [[ -n "$KEY_PLIST" ]] && INNER_ARGS+=(--key "$KEY_PLIST")
    [[ "$KEEP_BUILDDIR" == true ]] && INNER_ARGS+=(--keep)

    mkdir -p "$CACHE_DIR"
    KEY_MOUNT_ARGS=()
    if [[ -n "$KEY_PLIST" && -f "$KEY_PLIST" ]]; then
        KEY_ABS="$(realpath "$KEY_PLIST")"
        KEY_MOUNT_ARGS=(-v "$(dirname "$KEY_ABS"):/conchy-key-dir:ro")
    fi
    exec docker run --rm --privileged \
        -v "$WORKSPACE_DIR:$WORKSPACE_DIR" \
        -v "$CACHE_DIR:/var/cache/xbps" \
        "${KEY_MOUNT_ARGS[@]}" \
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
            xbps-install -Sy git bash squashfs-tools xorriso xz lz4 tar dosfstools mtools e2fsprogs kmod util-linux grub grub-i386-efi grub-x86_64-efi >/dev/null
            [ -c /dev/loop-control ] || mknod -m 660 /dev/loop-control c 10 237 || :
            for i in 0 1 2 3 4 5 6 7; do
                [ -b "/dev/loop$i" ] || mknod -m 660 "/dev/loop$i" b 7 "$i" || :
            done
            modprobe loop >/dev/null 2>&1 || :
            exec ./scripts/build-iso.sh "$@"
        ' build-iso "${INNER_ARGS[@]}"
fi

if ! command -v xbps-install >/dev/null 2>&1; then
    echo "build-iso.sh: xbps-install не найден на хосте; запустите с --docker или на Void Linux" >&2
    exit 1
fi

if [[ ! -d "$MKLIVE_DIR/.git" ]]; then
    git clone --depth=1 https://github.com/void-linux/void-mklive.git "$MKLIVE_DIR"
fi

OVERLAY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/conchy-iso-overlay.XXXXXX")"
POST_SCRIPT="$(mktemp "${TMPDIR:-/tmp}/conchy-iso-post.XXXXXX.sh")"
cleanup() {
    rm -rf "$OVERLAY_DIR" "$POST_SCRIPT"
}
trap cleanup EXIT

# 1. void-installer из void-mklive + ярлык "Install Conchy" в лаунчере
MKLIVE_VER="$(cat "$MKLIVE_DIR/version" 2>/dev/null || echo 'void-mklive')"
if [[ -f "$MKLIVE_DIR/installer.sh" ]]; then
    install -d "$OVERLAY_DIR/usr/bin"
    sed "s/@@MKLIVE_VERSION@@/${MKLIVE_VER}/" "$MKLIVE_DIR/installer.sh" \
        > "$OVERLAY_DIR/usr/bin/void-installer"
    chmod 0755 "$OVERLAY_DIR/usr/bin/void-installer"
fi

install -d "$OVERLAY_DIR/usr/share/applications"
cat > "$OVERLAY_DIR/usr/share/applications/conchy-install.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Install Conchy
GenericName=OS Installer
Comment=Install Conchy OS onto local disk
Exec=alacritty -e sudo void-installer
Icon=system-software-install
Categories=System;
Keywords=install;installer;conchy;void;
EOF

# 2. Автовход live-пользователя `conchy` через greetd initial_session
install -d "$OVERLAY_DIR/etc/greetd"
cat > "$OVERLAY_DIR/etc/greetd/config.toml" <<'EOF'
[terminal]
vt = 7

[default_session]
command = "conchy-wm --greeter -- conchy-greet"
user = "_greeter"

[initial_session]
command = "conchy-session"
user = "conchy"
EOF

# 3. Встроенная проверка чистого пользователя
install -Dm755 "$CONCHY_OS_DIR/scripts/verify-clean-user.sh" \
    "$OVERLAY_DIR/usr/bin/conchy-verify-clean-user"

# 4. Ключ подписи репозитория Conchy OS (для верификации xbps без вопросов)
if [[ -n "$KEY_PLIST" ]]; then
    install -d "$OVERLAY_DIR/var/db/xbps/keys"
    cp "$KEY_PLIST" "$OVERLAY_DIR/var/db/xbps/keys/"
elif [[ -d "$WORKSPACE_DIR/conchy-packages/keys" ]]; then
    install -d "$OVERLAY_DIR/var/db/xbps/keys"
    cp "$WORKSPACE_DIR/conchy-packages/keys/"*.plist "$OVERLAY_DIR/var/db/xbps/keys/" 2>/dev/null || true
fi

# 5. Post-setup внутри rootfs до упаковки squashfs
cat > "$POST_SCRIPT" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
ROOTFS="$1"

# PipeWire, WirePlumber и pipewire-pulse запускает conchy-session;
# подключаем конфиги маршрутизации без дублирующего XDG-autostart pipewire.desktop.
mkdir -p "$ROOTFS/etc/pipewire/pipewire.conf.d" "$ROOTFS/etc/alsa/conf.d"
if [[ -f "$ROOTFS/usr/share/examples/wireplumber/10-wireplumber.conf" ]]; then
    ln -sf /usr/share/examples/wireplumber/10-wireplumber.conf "$ROOTFS/etc/pipewire/pipewire.conf.d/"
fi
if [[ -f "$ROOTFS/usr/share/examples/pipewire/20-pipewire-pulse.conf" ]]; then
    ln -sf /usr/share/examples/pipewire/20-pipewire-pulse.conf "$ROOTFS/etc/pipewire/pipewire.conf.d/"
fi
if [[ -f "$ROOTFS/usr/share/alsa/alsa.conf.d/50-pipewire.conf" ]]; then
    ln -sf /usr/share/alsa/alsa.conf.d/50-pipewire.conf "$ROOTFS/etc/alsa/conf.d/"
fi
if [[ -f "$ROOTFS/usr/share/alsa/alsa.conf.d/99-pipewire-default.conf" ]]; then
    ln -sf /usr/share/alsa/alsa.conf.d/99-pipewire-default.conf "$ROOTFS/etc/alsa/conf.d/"
fi

# Добавляем _greeter в группы video,input,_seatd уже после установки shadow и seatd в rootfs
if chroot "$ROOTFS" id _greeter >/dev/null 2>&1; then
    chroot "$ROOTFS" usermod -aG video,input,_seatd _greeter || true
fi

# Обновляем кеш dconf, если пакет dconf установлен
if [[ -x "$ROOTFS/usr/bin/dconf" ]]; then
    chroot "$ROOTFS" /usr/bin/dconf update || true
fi
EOF
chmod +x "$POST_SCRIPT"

LIVE_PKGS=(
    conchy-desktop
    dialog
    cryptsetup
    lvm2
    mdadm
    dosfstools
    e2fsprogs
    btrfs-progs
    grub-i386-efi
    grub-x86_64-efi
    xtools-minimal
    NetworkManager
    sudo
    chrony
    python3
)

# В Void Linux elogind запускается через D-Bus-активацию; отдельный runit-сервис elogind
# вызывает цикл перезапуска "elogind is already running" (как и в void-mklive/mkiso.sh).
LIVE_SERVICES="dbus polkitd seatd greetd NetworkManager chronyd"
KERNEL_CMDLINE="live.user=conchy live.shell=/bin/bash console=tty0 console=ttyS0,115200"

MKLIVE_ARGS=(
    -a "$ARCH"
    -r "$CONCHY_REPO"
    -r "$VOID_REPO"
    -c "$CACHE_DIR"
    -T "Conchy OS Live"
    -C "$KERNEL_CMDLINE"
    -I "$OVERLAY_DIR"
    -x "$POST_SCRIPT"
    -S "$LIVE_SERVICES"
    -p "${LIVE_PKGS[*]}"
    -o "$OUTPUT_ISO"
)
if [[ "$KEEP_BUILDDIR" == true ]]; then
    MKLIVE_ARGS+=(-K)
fi

echo "==> Сборка ISO: $OUTPUT_ISO"
if [[ -n "$KEY_PLIST" && -f "$KEY_PLIST" ]]; then
    mkdir -p /var/db/xbps/keys
    cp -f "$KEY_PLIST" "/var/db/xbps/keys/$(basename "$KEY_PLIST")"
fi
(
    cd "$MKLIVE_DIR"
    ./mklive.sh "${MKLIVE_ARGS[@]}"
)

# Проверяем, что squashfs.img не пустой (ловит тихий сбой loop-устройств или mkfs.ext3 в контейнере)
SQUASH_BYTES="$(xorriso -indev "$OUTPUT_ISO" -find /LiveOS/squashfs.img -exec lsdl -- 2>/dev/null | awk '/squashfs\.img/{print $5; exit}' || true)"
if [[ -z "$SQUASH_BYTES" || "$SQUASH_BYTES" -lt 104857600 ]]; then
    echo "build-iso.sh: ошибка — /LiveOS/squashfs.img внутри ISO слишком мал или отсутствует (${SQUASH_BYTES:-0} байт)" >&2
    exit 1
fi
EFI_BYTES="$(xorriso -indev "$OUTPUT_ISO" -find /boot/grub/efiboot.img -exec lsdl -- 2>/dev/null | awk '/efiboot\.img/{print $5; exit}' || true)"
if [[ -z "$EFI_BYTES" || "$EFI_BYTES" -lt 1048576 ]]; then
    echo "build-iso.sh: ошибка — /boot/grub/efiboot.img внутри ISO слишком мал или отсутствует (${EFI_BYTES:-0} байт)" >&2
    exit 1
fi

(
    cd "$(dirname "$OUTPUT_ISO")"
    sha256sum "$(basename "$OUTPUT_ISO")" > "$(basename "$OUTPUT_ISO").sha256"
)
echo "CONCHY_ISO_OK: $OUTPUT_ISO"
cat "${OUTPUT_ISO}.sha256"
