#!/usr/bin/env bash
# Запуск live ISO или образа диска Conchy OS в QEMU/KVM.
#
# Примеры:
#   ./scripts/run-vm.sh out/conchy-2026.12.07-x86_64.iso
#   ./scripts/run-vm.sh --gpu soft --bios out/conchy.iso
#   ./scripts/run-vm.sh --gpu venus --disk vm-disk.qcow2 out/conchy.iso
#   ./scripts/run-vm.sh --headless --serial /tmp/vm.log --qmp /tmp/vm.qmp out/conchy.iso

set -euo pipefail

GPU="virgl"
FIRMWARE="uefi"
SECURE_BOOT=false
OVMF_VARS_PATH=""
TPM_SOCK=""
RAM="4G"
CPUS="4"
DISK=""
DISK_SIZE="20G"
NO_DISK=false
WRITABLE=false
HEADLESS=false
NO_KVM=false
SERIAL_LOG=""
QMP_SOCK=""
ISO_PATH=""
EXTRA_QEMU_ARGS=()

usage() {
    cat <<'EOF'
Использование: run-vm.sh [ОПЦИИ] [ПУТЬ_К_ISO] [-- ДОП_АРГУМЕНТЫ_QEMU...]

Опции:
  --iso PATH            Путь к live ISO (можно передать позиционным аргументом)
  --gpu MODE            Режим GPU: virgl | venus | soft (по умолчанию: virgl)
  --uefi                Загрузка через UEFI OVMF (по умолчанию)
  --secure-boot         Использовать OVMF Secure Boot (SMM + pflash secure)
  --ovmf-vars PATH      Постоянный файл NVRAM OVMF_VARS (сохраняет ключи Secure Boot)
  --tpm-sock PATH       Подключить эмулятор TPM 2.0 (swtpm UNIX-сокет)
  --bios                Загрузка через Legacy BIOS (SeaBIOS)
  --ram SIZE            Объём ОЗУ (по умолчанию: 4G)
  --cpus N              Число vCPU (по умолчанию: 4)
  --disk PATH           Файл qcow2-диска (создаётся автоматически при отсутствии)
  --disk-size SIZE      Размер нового диска (по умолчанию: 20G)
  --writable            Не создавать временный CoW-снимок поверх --disk
  --no-disk             Не подключать виртуальный диск
  --headless            Запуск без окна GUI (display none / egl-headless)
  --serial PATH         Записывать serial console (ttyS0) в файл PATH
  --qmp PATH            Открыть QMP-сокет по пути PATH (для screendump/powerdown)
  --no-kvm              Принудительно отключить KVM (TCG)
  -h, --help            Показать эту справку
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --iso)
            ISO_PATH="${2:?требуется путь к ISO}"
            shift 2
            ;;
        --gpu)
            GPU="${2:?требуется virgl|venus|soft}"
            shift 2
            ;;
        --uefi)
            FIRMWARE="uefi"
            shift
            ;;
        --secure-boot)
            FIRMWARE="uefi"
            SECURE_BOOT=true
            shift
            ;;
        --ovmf-vars)
            OVMF_VARS_PATH="${2:?требуется путь к OVMF_VARS}"
            shift 2
            ;;
        --tpm-sock)
            TPM_SOCK="${2:?требуется путь к swtpm UNIX-сокету}"
            shift 2
            ;;
        --bios)
            FIRMWARE="bios"
            shift
            ;;
        --ram)
            RAM="${2:?требуется размер ОЗУ}"
            shift 2
            ;;
        --cpus)
            CPUS="${2:?требуется число CPU}"
            shift 2
            ;;
        --disk)
            DISK="${2:?требуется путь к диску}"
            shift 2
            ;;
        --disk-size)
            DISK_SIZE="${2:?требуется размер диска}"
            shift 2
            ;;
        --writable)
            WRITABLE=true
            shift
            ;;
        --no-disk)
            NO_DISK=true
            shift
            ;;
        --headless)
            HEADLESS=true
            shift
            ;;
        --serial)
            SERIAL_LOG="${2:?требуется путь к файлу лога}"
            shift 2
            ;;
        --qmp)
            QMP_SOCK="${2:?требуется путь к QMP-сокету}"
            shift 2
            ;;
        --no-kvm)
            NO_KVM=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            EXTRA_QEMU_ARGS+=("$@")
            break
            ;;
        -*)
            echo "run-vm.sh: неизвестный флаг: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            if [[ -z "$ISO_PATH" ]]; then
                ISO_PATH="$1"
                shift
            else
                echo "run-vm.sh: лишний аргумент: $1" >&2
                usage >&2
                exit 2
            fi
            ;;
    esac
done

case "$GPU" in
    virgl|venus|soft) ;;
    *)
        echo "run-vm.sh: недопустимый --gpu '$GPU' (ожидалось virgl | venus | soft)" >&2
        exit 2
        ;;
esac

QEMU_BIN="${QEMU_BIN:-qemu-system-x86_64}"
if ! command -v "$QEMU_BIN" >/dev/null 2>&1; then
    echo "run-vm.sh: не найден $QEMU_BIN (установите qemu / qemu-system-amd64)" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/conchy-vm.XXXXXX")"
cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

find_ovmf_pair() {
    local pairs=()
    if [[ "$SECURE_BOOT" == true ]]; then
        pairs=(
            "/usr/share/edk2/x64/OVMF_CODE.secboot.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd"
            "/usr/share/OVMF/x64/OVMF_CODE.secboot.4m.fd:/usr/share/OVMF/x64/OVMF_VARS.4m.fd"
            "/usr/share/OVMF/OVMF_CODE_4M.secboot.fd:/usr/share/OVMF/OVMF_VARS_4M.fd"
            "/usr/share/edk2-ovmf/x64/OVMF_CODE.secboot.fd:/usr/share/edk2-ovmf/x64/OVMF_VARS.fd"
        )
    else
        pairs=(
            "/usr/share/edk2/x64/OVMF_CODE.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd"
            "/usr/share/edk2/x64/OVMF_CODE.fd:/usr/share/edk2/x64/OVMF_VARS.fd"
            "/usr/share/OVMF/x64/OVMF_CODE.4m.fd:/usr/share/OVMF/x64/OVMF_VARS.4m.fd"
            "/usr/share/OVMF/OVMF_CODE.fd:/usr/share/OVMF/OVMF_VARS.fd"
            "/usr/share/edk2-ovmf/x64/OVMF_CODE.fd:/usr/share/edk2-ovmf/x64/OVMF_VARS.fd"
        )
    fi
    local p code vars
    for p in "${pairs[@]}"; do
        code="${p%%:*}"
        vars="${p##*:}"
        if [[ -r "$code" && -r "$vars" ]]; then
            printf '%s\n%s\n' "$code" "$vars"
            return 0
        fi
    done
    return 1
}

QEMU_ARGS=(
    -name "ConchyOS"
    -m "$RAM"
    -smp "$CPUS"
    -device qemu-xhci
    -device usb-kbd
    -device usb-tablet
    -audiodev none,id=snd0
    -netdev user,id=net0
    -device virtio-net-pci,netdev=net0
)

MACHINE_OPTS="q35"
if [[ "$SECURE_BOOT" == true ]]; then
    MACHINE_OPTS="q35,smm=on"
fi
if [[ "$NO_KVM" == false && -r /dev/kvm && -w /dev/kvm ]]; then
    QEMU_ARGS+=(-machine "${MACHINE_OPTS},accel=kvm" -cpu host)
else
    QEMU_ARGS+=(-machine "${MACHINE_OPTS},accel=tcg" -cpu max)
fi

if [[ "$FIRMWARE" == "uefi" ]]; then
    if ! mapfile -t OVMF_PAIR < <(find_ovmf_pair); then
        echo "run-vm.sh: OVMF firmware не найден; установите edk2-ovmf или используйте --bios" >&2
        exit 1
    fi
    OVMF_CODE="${OVMF_PAIR[0]}"
    OVMF_VARS_SRC="${OVMF_PAIR[1]}"
    if [[ -n "$OVMF_VARS_PATH" ]]; then
        if [[ ! -f "$OVMF_VARS_PATH" ]]; then
            mkdir -p "$(dirname "$OVMF_VARS_PATH")"
            cp "$OVMF_VARS_SRC" "$OVMF_VARS_PATH"
        fi
        OVMF_VARS_USE="$OVMF_VARS_PATH"
    else
        OVMF_VARS_USE="$TMP_DIR/OVMF_VARS.fd"
        cp "$OVMF_VARS_SRC" "$OVMF_VARS_USE"
    fi
    if [[ "$SECURE_BOOT" == true ]]; then
        QEMU_ARGS+=(-global driver=cfi.pflash01,property=secure,value=on)
    fi
    QEMU_ARGS+=(
        -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE"
        -drive "if=pflash,format=raw,file=$OVMF_VARS_USE"
    )
fi

if [[ -n "$TPM_SOCK" ]]; then
    QEMU_ARGS+=(
        -chardev "socket,id=chrtpm,path=$TPM_SOCK"
        -tpmdev "emulator,id=tpm0,chardev=chrtpm"
        -device "tpm-tis,tpmdev=tpm0"
    )
fi

case "$GPU" in
    virgl)
        if [[ "$HEADLESS" == true ]]; then
            QEMU_ARGS+=(-device virtio-vga-gl -display egl-headless)
        else
            QEMU_ARGS+=(-device virtio-vga-gl -display gtk,gl=on)
        fi
        ;;
    venus)
        if ! "$QEMU_BIN" -device virtio-vga-gl,help 2>/dev/null | grep -q "venus"; then
            echo "run-vm.sh: текущая сборка QEMU не поддерживает venus (требуется virglrenderer с venus)" >&2
            exit 1
        fi
        QEMU_ARGS+=(
            -object "memory-backend-memfd,id=mem1,size=$RAM"
            -machine memory-backend=mem1
            -device "virtio-vga-gl,venus=on,blob=true,hostmem=2G"
        )
        if [[ "$HEADLESS" == true ]]; then
            QEMU_ARGS+=(-display egl-headless)
        else
            QEMU_ARGS+=(-display gtk,gl=on)
        fi
        ;;
    soft)
        QEMU_ARGS+=(-device virtio-vga)
        if [[ "$HEADLESS" == true ]]; then
            QEMU_ARGS+=(-display none)
        else
            QEMU_ARGS+=(-display gtk)
        fi
        ;;
esac

if [[ -n "$ISO_PATH" ]]; then
    if [[ ! -f "$ISO_PATH" ]]; then
        echo "run-vm.sh: файл ISO не найден: $ISO_PATH" >&2
        exit 1
    fi
    QEMU_ARGS+=(-cdrom "$ISO_PATH" -boot d)
fi

if [[ "$NO_DISK" == false ]]; then
    if [[ -n "$DISK" ]]; then
        if [[ ! -f "$DISK" ]]; then
            if ! command -v qemu-img >/dev/null 2>&1; then
                echo "run-vm.sh: требуется qemu-img для создания $DISK" >&2
                exit 1
            fi
            qemu-img create -f qcow2 "$DISK" "$DISK_SIZE" >/dev/null
        fi
        if [[ "$WRITABLE" == true ]]; then
            QEMU_ARGS+=(-drive "if=virtio,format=qcow2,file=$DISK")
        else
            OVERLAY="$TMP_DIR/overlay.qcow2"
            qemu-img create -f qcow2 -F qcow2 -b "$(realpath "$DISK")" "$OVERLAY" >/dev/null
            QEMU_ARGS+=(-drive "if=virtio,format=qcow2,file=$OVERLAY")
        fi
    elif command -v qemu-img >/dev/null 2>&1; then
        SCRATCH="$TMP_DIR/scratch.qcow2"
        qemu-img create -f qcow2 "$SCRATCH" "$DISK_SIZE" >/dev/null
        QEMU_ARGS+=(-drive "if=virtio,format=qcow2,file=$SCRATCH")
    fi
fi

if [[ -n "$SERIAL_LOG" ]]; then
    mkdir -p "$(dirname "$SERIAL_LOG")"
    QEMU_ARGS+=(-serial "file:$SERIAL_LOG")
elif [[ "$HEADLESS" == true ]]; then
    QEMU_ARGS+=(-serial stdio)
fi

if [[ -n "$QMP_SOCK" ]]; then
    mkdir -p "$(dirname "$QMP_SOCK")"
    QEMU_ARGS+=(-qmp "unix:$QMP_SOCK,server=on,wait=off")
fi

exec "$QEMU_BIN" "${QEMU_ARGS[@]}" "${EXTRA_QEMU_ARGS[@]}"
