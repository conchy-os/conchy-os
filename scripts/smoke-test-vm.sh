#!/usr/bin/env bash
# Смоук-тест Live ISO Conchy OS в headless QEMU UEFI (задача 3.4.1).
#
# Загружает ISO через ./scripts/run-vm.sh, ждёт маркер `conchy: session ready`
# на ttyS0 и успешный `conchy-doctor --json`, снимает скриншот через QMP и
# проверяет непустой framebuffer, после чего корректно завершает VM.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONCHY_OS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE_DIR="$(cd "$CONCHY_OS_DIR/.." && pwd)"

ISO_PATH=""
OUT_DIR=""
MODE="installer"
GPU="soft"
FIRMWARE="uefi"
TIMEOUT_SECS="${CONCHY_SMOKE_TIMEOUT:-120}"
RAM="4G"
CPUS="4"
USE_DOCKER=false
NO_KVM=false
CACHE_DIR="${CACHE_DIR:-$CONCHY_OS_DIR/.cache/xbps-cache-x86_64}"

usage() {
    cat <<'EOF'
Использование: smoke-test-vm.sh [ОПЦИИ] <ПУТЬ_К_ISO>

Опции:
  --out DIR             Каталог для serial.log, boot.png и doctor.json
  --mode MODE           Режим проверки: installer (по умолчанию, TUI) или live (десктоп)
  --gpu MODE            Режим GPU для run-vm.sh (по умолчанию: soft)
  --bios                Загрузка в Legacy BIOS вместо UEFI OVMF
  --timeout SECS        Таймаут ожидания `conchy: session ready` (по умолчанию: 120)
  --ram SIZE            ОЗУ VM (по умолчанию: 4G)
  --cpus N              Число vCPU (по умолчанию: 4)
  --no-kvm              Отключить KVM (использовать TCG)
  --docker              Запустить QEMU внутри контейнера Void Linux
  -h, --help            Показать эту справку
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out) OUT_DIR="${2:?требуется каталог вывода}"; shift 2 ;;
        --mode) MODE="${2:?требуется режим (installer|live)}"; shift 2 ;;
        --gpu) GPU="${2:?требуется режим GPU}"; shift 2 ;;
        --bios) FIRMWARE="bios"; shift ;;
        --timeout) TIMEOUT_SECS="${2:?требуется таймаут}"; shift 2 ;;
        --ram) RAM="${2:?требуется размер ОЗУ}"; shift 2 ;;
        --cpus) CPUS="${2:?требуется число CPU}"; shift 2 ;;
        --no-kvm) NO_KVM=true; shift ;;
        --docker) USE_DOCKER=true; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) echo "smoke-test-vm.sh: неизвестный параметр: $1" >&2; usage >&2; exit 2 ;;
        *)
            if [[ -z "$ISO_PATH" ]]; then
                ISO_PATH="$1"
                shift
            else
                echo "smoke-test-vm.sh: лишний аргумент: $1" >&2
                exit 2
            fi
            ;;
    esac
done

if [[ -z "$ISO_PATH" || ! -f "$ISO_PATH" ]]; then
    echo "smoke-test-vm.sh: файл ISO не найден: ${ISO_PATH:-<пусто>}" >&2
    exit 1
fi
ISO_PATH="$(realpath "$ISO_PATH")"

if [[ -z "$OUT_DIR" ]]; then
    OUT_DIR="$CONCHY_OS_DIR/out/smoke-$(date -u +%Y%m%d-%H%M%S)"
fi
mkdir -p "$OUT_DIR"
OUT_DIR="$(realpath "$OUT_DIR")"

if [[ "$USE_DOCKER" == true ]]; then
    mkdir -p "$CACHE_DIR"
    KVM_ARGS=()
    if [[ "$NO_KVM" == false && -r /dev/kvm && -w /dev/kvm ]]; then
        KVM_ARGS=(--device /dev/kvm)
    fi
    INNER_ARGS=(
        --out "$OUT_DIR"
        --mode "$MODE"
        --gpu "$GPU"
        --timeout "$TIMEOUT_SECS"
        --ram "$RAM"
        --cpus "$CPUS"
    )
    [[ "$FIRMWARE" == "bios" ]] && INNER_ARGS+=(--bios)
    [[ "$NO_KVM" == true ]] && INNER_ARGS+=(--no-kvm)
    INNER_ARGS+=("$ISO_PATH")

    exec docker run --rm \
        "${KVM_ARGS[@]}" \
        -v "$WORKSPACE_DIR:$WORKSPACE_DIR" \
        -v "$OUT_DIR:$OUT_DIR" \
        -v "$(dirname "$ISO_PATH"):$(dirname "$ISO_PATH"):ro" \
        -v "$CACHE_DIR:/var/cache/xbps" \
        -w "$CONCHY_OS_DIR" \
        ghcr.io/void-linux/void-glibc-full:latest \
        sh -c '
            set -eu
            xbps-install -Syu xbps >/dev/null
            xbps-install -Sy qemu-system-amd64 qemu-tools edk2-ovmf python3 bash >/dev/null
            exec ./scripts/smoke-test-vm.sh "$@"
        ' smoke-test "${INNER_ARGS[@]}"
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/conchy-smoke.XXXXXX")"
SERIAL_LOG="$OUT_DIR/serial.log"
QMP_SOCK="$TMP_DIR/qmp.sock"
BOOT_PPM="$TMP_DIR/boot.ppm"
BOOT_PNG="$OUT_DIR/boot.png"
DOCTOR_JSON="$OUT_DIR/doctor.json"
VM_PID=""

cleanup() {
    if [[ -n "$VM_PID" ]] && kill -0 "$VM_PID" 2>/dev/null; then
        kill "$VM_PID" 2>/dev/null || true
        wait "$VM_PID" 2>/dev/null || true
    fi
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

: > "$SERIAL_LOG"

VM_ARGS=(
    --headless
    --gpu "$GPU"
    --ram "$RAM"
    --cpus "$CPUS"
    --no-disk
    --serial "$SERIAL_LOG"
    --qmp "$QMP_SOCK"
)
[[ "$FIRMWARE" == "bios" ]] && VM_ARGS+=(--bios) || VM_ARGS+=(--uefi)
[[ "$NO_KVM" == true ]] && VM_ARGS+=(--no-kvm)
VM_ARGS+=("$ISO_PATH")

echo "==> Запуск смоук-теста ISO: $ISO_PATH"
"$SCRIPT_DIR/run-vm.sh" "${VM_ARGS[@]}" &
VM_PID=$!

READY_FOUND=false
DOCTOR_EXIT=""
EXPECTED_MARKER="conchy: installer ready"
if [[ "$MODE" == "live" ]]; then
    EXPECTED_MARKER="conchy: session ready"
fi
for _ in $(seq 1 "$TIMEOUT_SECS"); do
    if ! kill -0 "$VM_PID" 2>/dev/null; then
        echo "FAIL: процесс QEMU завершился преждевременно" >&2
        tail -n 60 "$SERIAL_LOG" >&2 || true
        exit 1
    fi
    if grep -q "$EXPECTED_MARKER" "$SERIAL_LOG" 2>/dev/null; then
        READY_FOUND=true
        if [[ "$MODE" == "installer" ]]; then
            sleep 3
            break
        fi
    fi
    if [[ "$MODE" == "live" && "$READY_FOUND" == true ]] && grep -q "CONCHY_DOCTOR_JSON_END" "$SERIAL_LOG" 2>/dev/null; then
        DOCTOR_EXIT="$(awk -F= '/^CONCHY_DOCTOR_EXIT=/{val=$2} END{gsub(/\r/,"",val); print val}' "$SERIAL_LOG")"
        break
    fi
    sleep 1
done

if [[ "$READY_FOUND" != true ]]; then
    echo "FAIL: истёк таймаут (${TIMEOUT_SECS}s) ожидания маркера '${EXPECTED_MARKER}'" >&2
    tail -n 80 "$SERIAL_LOG" >&2 || true
    exit 1
fi

if [[ "$MODE" == "live" ]]; then
    # Извлекаем вывод conchy-doctor --json из serial.log
    awk '{ line=$0; sub(/\r$/,"",line) } line=="CONCHY_DOCTOR_JSON_BEGIN"{flag=1; next} line=="CONCHY_DOCTOR_JSON_END"{flag=0} flag { print line }' "$SERIAL_LOG" > "$DOCTOR_JSON" || true
    echo "==> Маркер 'conchy: session ready' получен (CONCHY_DOCTOR_EXIT=${DOCTOR_EXIT:-missing})"
else
    echo "==> Маркер 'conchy: installer ready' получен (режим TUI)"
fi

# Делаем QMP screendump, конвертируем PPM -> PNG и проверяем непустой экран
python3 - "$QMP_SOCK" "$BOOT_PPM" "$BOOT_PNG" <<'PY'
import json, socket, struct, sys, time, zlib

sock_path, ppm_path, png_path = sys.argv[1:4]
for _ in range(30):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(10)
        s.connect(sock_path)
        break
    except OSError:
        time.sleep(0.2)
else:
    raise SystemExit("QMP socket not reachable")

def recv_line(sock):
    buf = bytearray()
    while True:
        b = sock.recv(1)
        if not b or b == b"\n":
            return buf.decode("utf-8", errors="replace")
        buf.extend(b)

_ = recv_line(s)  # greeting
s.sendall(b'{"execute":"qmp_capabilities"}\n')
_ = recv_line(s)
s.sendall(json.dumps({"execute": "screendump", "arguments": {"filename": ppm_path}}).encode() + b"\n")
for _ in range(10):
    resp = recv_line(s)
    if '"return"' in resp or '"error"' in resp:
        break

with open(ppm_path, "rb") as f:
    raw = f.read()

# Parse P6 binary PPM
pos = 0
tokens = []
while len(tokens) < 4:
    while pos < len(raw) and raw[pos] in b" \t\r\n":
        pos += 1
    if raw[pos:pos+1] == b"#":
        while pos < len(raw) and raw[pos] != 10:
            pos += 1
        continue
    start = pos
    while pos < len(raw) and raw[pos] not in b" \t\r\n":
        pos += 1
    tokens.append(raw[start:pos])
pos += 1  # single whitespace byte after maxval
magic, w_b, h_b, maxval_b = tokens
assert magic == b"P6", f"unexpected magic {magic}"
w, h, maxval = int(w_b), int(h_b), int(maxval_b)
pixels = raw[pos:pos + w * h * 3]
assert len(pixels) == w * h * 3, "truncated PPM pixels"
assert w >= 640 and h >= 480, f"tiny framebuffer {w}x{h}"

# Verify framebuffer is not solid black
non_zero = sum(1 for i in range(0, len(pixels), 97) if pixels[i] or pixels[i+1] or pixels[i+2])
print(f"Screenshot captured: {w}x{h}, sampled non-black={non_zero}")
assert non_zero > 0, "framebuffer is completely black"

# Minimal PNG encoder (RGB8)
def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)

scanlines = bytearray()
stride = w * 3
for y in range(h):
    scanlines.append(0)
    scanlines.extend(pixels[y*stride:(y+1)*stride])

png = (
    b"\x89PNG\r\n\x1a\n"
    + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    + chunk(b"IDAT", zlib.compress(bytes(scanlines), 6))
    + chunk(b"IEND", b"")
)
with open(png_path, "wb") as out:
    out.write(png)

try:
    s.sendall(b'{"execute":"system_powerdown"}\n')
except OSError:
    pass
s.close()
PY

for _ in $(seq 1 10); do
    if ! kill -0 "$VM_PID" 2>/dev/null; then
        wait "$VM_PID" 2>/dev/null || true
        VM_PID=""
        break
    fi
    sleep 1
done

if [[ -n "${DOCTOR_EXIT}" && "${DOCTOR_EXIT}" != "0" ]]; then
    echo "FAIL: conchy-doctor --json завершился с кодом ${DOCTOR_EXIT}" >&2
    cat "$DOCTOR_JSON" >&2 || true
    exit 1
fi

echo "SMOKE_OK: screenshot=$BOOT_PNG serial=$SERIAL_LOG doctor=$DOCTOR_JSON"
