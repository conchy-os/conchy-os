#!/usr/bin/env bash
# Полный E2E-тест TPM2+PIN + UEFI Secure Boot + Limine BLAKE2b в QEMU/OVMF + swtpm (задача 3.5.3).
#
# Сценарий:
#   1. Поднимает эмулятор TPM 2.0 (swtpm) в Docker-контейнере Void Linux.
#   2. Загружает Live ISO в QEMU с OVMF Secure Boot (Setup Mode) и чистым диском,
#      автоматически ставит систему через `conchy-install --answers` с LUKS2 + TPM2+PIN + Secure Boot.
#   3. Перезагружается с диска (уже под активным Secure Boot!):
#      - OVMF проверяет подпись BOOTX64.EFI;
#      - Limine проверяет BLAKE2b-хеши limine.conf, ядра и initramfs;
#      - вводит recovery-пароль LUKS, проверяет `SecureBoot=1`, `SetupMode=0`,
#        замеряет размер оптимизированного initramfs и привязывает TPM2+PIN к PCR 7.
#   4. Перезагружается повторно под активным Secure Boot:
#      - проверяет отказ на неверный PIN (`000000`);
#      - вводит верный PIN (`123456`) и проверяет разблокировку `cryptroot` через `conchy-tpm2`!

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONCHY_OS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ISO_PATH="${1:?Использование: test-tpm2-secureboot-vm.sh <ПУТЬ_К_ISO> [OUT_DIR]}"
OUT_DIR="${2:-$CONCHY_OS_DIR/out/test-tpm2-sb-$(date -u +%Y%m%d-%H%M%S)}"
CACHE_DIR="${CACHE_DIR:-$CONCHY_OS_DIR/.cache/xbps-cache-x86_64}"

ISO_PATH="$(realpath "$ISO_PATH")"
mkdir -p "$OUT_DIR" "$CACHE_DIR"
OUT_DIR="$(realpath "$OUT_DIR")"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/conchy-sb-e2e.XXXXXX")"
chmod 755 "$TMP_DIR"
TPM_DIR="$TMP_DIR/tpm"
mkdir -p "$TPM_DIR"
chmod 777 "$TPM_DIR"

SWTPM_CID=""
cleanup() {
    if [[ -n "$SWTPM_CID" ]]; then
        docker rm -f "$SWTPM_CID" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

start_swtpm() {
    if [[ -n "$SWTPM_CID" ]]; then
        docker rm -f "$SWTPM_CID" >/dev/null 2>&1 || true
        SWTPM_CID=""
    fi
    rm -f "$TPM_DIR/swtpm.sock" "$TPM_DIR/swtpm.sock.ctrl"
    SWTPM_CID="$(docker run -d --rm \
        -v "$TPM_DIR:/tpm" \
        -v "$CACHE_DIR:/var/cache/xbps" \
        ghcr.io/void-linux/void-glibc-full:latest \
        sh -c '
            xbps-install -Sy swtpm >/dev/null 2>&1
            umask 0000
            exec swtpm socket --tpm2 \
                --tpmstate dir=/tpm \
                --ctrl type=unixio,path=/tpm/swtpm.sock,mode=0666 \
                --flags not-need-init
        ')"
    for _ in $(seq 1 40); do
        [[ -S "$TPM_DIR/swtpm.sock" ]] && break
        sleep 0.5
    done
    if [[ ! -S "$TPM_DIR/swtpm.sock" ]]; then
        echo "FAIL: swtpm socket did not appear" >&2
        docker logs "$SWTPM_CID" >&2 || true
        exit 1
    fi
    chmod 666 "$TPM_DIR/swtpm.sock" 2>/dev/null || true
}

echo "==> [1/4] Подготовка диска, OVMF NVRAM (Setup Mode) и образа CONCHY_ANSWERS"
DISK="$OUT_DIR/target.qcow2"
OVMF_VARS="$OUT_DIR/OVMF_VARS.fd"
ANSWERS_IMG="$TMP_DIR/answers.img"
qemu-img create -f qcow2 "$DISK" 16G >/dev/null
cp /usr/share/edk2/x64/OVMF_VARS.4m.fd "$OVMF_VARS"

cat > "$TMP_DIR/answers.json" <<'EOF'
{
  "locale": "en_US.UTF-8",
  "keymap": "us",
  "timezone": "UTC",
  "disk": "/dev/vda",
  "encrypt_luks": true,
  "luks_passphrase": "conchy-recovery-2026",
  "enable_tpm2": true,
  "tpm2_pin": "123456",
  "tpm2_pcrs": "7",
  "enable_secure_boot": true,
  "secure_boot_microsoft_keys": true,
  "enable_home_snapshots": false,
  "enable_hibernation": true,
  "swap_size_mib": 256,
  "hostname": "conchy-sb",
  "username": "conchy",
  "user_full_name": "Conchy Test",
  "password": "conchy-user-pass",
  "packages": [
    "base-minimal",
    "bash",
    "conchy-system",
    "conchy-snap-boot",
    "limine",
    "snapper",
    "snooze",
    "btrfs-progs",
    "cryptsetup",
    "e2fsprogs",
    "dosfstools",
    "efibootmgr",
    "dracut",
    "tpm2-tools",
    "sbctl",
    "shadow",
    "sudo",
    "linux"
  ],
  "repositories": [
    "/var/cache/conchy-repo",
    "https://conchy-os.github.io/conchy-packages/x86_64",
    "https://repo-default.voidlinux.org/current"
  ]
}
EOF

cat > "$TMP_DIR/run.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
trap 'sync; poweroff -f' EXIT

echo "=== Starting unattended conchy-install (LUKS2 + TPM2+PIN + Secure Boot) ==="
INSTALL_BIN="/run/conchy-answers/conchy-install"
[ -x "$INSTALL_BIN" ] || INSTALL_BIN="conchy-install"
"$INSTALL_BIN" --answers /run/conchy-answers/answers.json

# Mount installed root+boot briefly to append console=ttyS0,115200 for headless serial testing
# and install a 2-stage boot verification hook in /etc/rc.local, then re-sign Limine!
mkdir -p /mnt/verify /mnt/verify/boot
printf 'conchy-recovery-2026' | cryptsetup open --type luks2 --key-file - /dev/vda2 verifyroot
mount -o subvol=@ /dev/mapper/verifyroot /mnt/verify
mount /dev/vda1 /mnt/verify/boot

# Add serial console to limine.conf cmdline so QEMU serial captures dracut prompts
sed -i 's| quiet| console=tty0 console=ttyS0,115200|' /mnt/verify/boot/limine.conf

cat > /mnt/verify/usr/local/bin/conchy-sb-verify <<'VEOF'
#!/usr/bin/env bash
set -u
TTY="/dev/ttyS0"
[ -w "$TTY" ] || TTY="/dev/console"
{
    echo ""
    echo "=== CONCHY_VERIFY_START ==="
    echo "INITRD_SIZE_BYTES=$(stat -c %s /boot/initramfs-*.img | head -n1)"
    echo "SB_STATUS_BEGIN"
    conchy-system secureboot status --json || true
    echo "SB_STATUS_END"
    echo "TPM_STATUS_BEGIN"
    conchy-system tpm status --device /dev/vda2 --json || true
    echo "TPM_STATUS_END"
    if [ ! -f /var/lib/conchy/tpm2-e2e-enrolled ]; then
        mkdir -p /var/lib/conchy
        if CONCHY_PIN="123456" CONCHY_PASS="conchy-recovery-2026" \
            conchy-system tpm enroll --device /dev/vda2 --pcrs 7 \
                --pin-env CONCHY_PIN --passphrase-env CONCHY_PASS; then
            touch /var/lib/conchy/tpm2-e2e-enrolled
            echo "TPM_ENROLL_BOOT1=OK"
        else
            echo "TPM_ENROLL_BOOT1=FAIL"
        fi
    else
        echo "BOOT2_TPM2_SB_VERIFIED=OK"
    fi
    echo "=== CONCHY_VERIFY_END ==="
} > "$TTY" 2>&1
sync
poweroff -f
VEOF
chmod 0755 /mnt/verify/usr/local/bin/conchy-sb-verify
mkdir -p /mnt/verify/etc
cat >> /mnt/verify/etc/rc.local <<'RCEOF'
/usr/local/bin/conchy-sb-verify >/run/conchy-sb-verify.log 2>&1 &
RCEOF
chmod 0755 /mnt/verify/etc/rc.local

# Re-hash limine.conf and re-sign BOOTX64.EFI inside chroot!
mount --bind /dev /mnt/verify/dev
mount -t proc proc /mnt/verify/proc
mount -t sysfs sysfs /mnt/verify/sys
chroot /mnt/verify conchy-snap-boot sync --secure-boot
umount /mnt/verify/sys /mnt/verify/proc /mnt/verify/dev /mnt/verify/boot /mnt/verify
cryptsetup close verifyroot
echo "INSTALL_AND_SIGN_OK=1"
sync
poweroff -f
EOF
chmod 0755 "$TMP_DIR/run.sh"

# Build ext4 image labeled CONCHY_ANSWERS (FAT labels are limited to 11 chars)
ANSWERS_DIR="$TMP_DIR/answers-root"
mkdir -p "$ANSWERS_DIR"
cp "$TMP_DIR/answers.json" "$TMP_DIR/run.sh" "$ANSWERS_DIR/"
if [[ -x "$CONCHY_OS_DIR/.cache/void-target-conchy-install/release/conchy-install" ]]; then
    cp "$CONCHY_OS_DIR/.cache/void-target-conchy-install/release/conchy-install" "$ANSWERS_DIR/conchy-install"
    chmod 0755 "$ANSWERS_DIR/conchy-install"
fi
chmod 0755 "$ANSWERS_DIR/run.sh"
truncate -s 16M "$ANSWERS_IMG"
mkfs.ext4 -q -L CONCHY_ANSWERS -d "$ANSWERS_DIR" "$ANSWERS_IMG"

echo "==> [2/4] Фаза 1: Установка Conchy OS из Live ISO (OVMF Secure Boot + swtpm)"
start_swtpm
INSTALL_LOG="$OUT_DIR/phase1-install.log"
: > "$INSTALL_LOG"
timeout 600 "$SCRIPT_DIR/run-vm.sh" \
    --headless --gpu soft --ram 4G --cpus 4 \
    --secure-boot --ovmf-vars "$OVMF_VARS" \
    --tpm-sock "$TPM_DIR/swtpm.sock" \
    --disk "$DISK" --writable \
    --serial "$INSTALL_LOG" \
    "$ISO_PATH" \
    -- -drive "file=$ANSWERS_IMG,format=raw,if=virtio,readonly=on" -no-reboot || true

if ! grep -q "INSTALL_AND_SIGN_OK=1" "$INSTALL_LOG"; then
    echo "FAIL: Фаза 1 (установка + подпись Secure Boot) не завершилась успешно!" >&2
    tail -n 80 "$INSTALL_LOG" >&2
    exit 1
fi
echo "    OK: установка, sbctl enroll-keys и подпись Limine завершены."

run_interactive_boot() {
    local phase="$1"
    local log_file="$2"
    start_swtpm
    python3 - "$phase" "$log_file" "$DISK" "$OVMF_VARS" "$TPM_DIR/swtpm.sock" <<'PYEOF'
import os, pty, select, subprocess, sys, time

phase, log_file, disk, ovmf_vars, tpm_sock = sys.argv[1:6]
cmd = [
    "qemu-system-x86_64",
    "-name", f"ConchySB-{phase}",
    "-machine", "q35,smm=on,accel=kvm",
    "-cpu", "host",
    "-m", "4G",
    "-smp", "4",
    "-global", "driver=cfi.pflash01,property=secure,value=on",
    "-drive", "if=pflash,format=raw,readonly=on,file=/usr/share/edk2/x64/OVMF_CODE.secboot.4m.fd",
    "-drive", f"if=pflash,format=raw,file={ovmf_vars}",
    "-chardev", f"socket,id=chrtpm,path={tpm_sock}",
    "-tpmdev", "emulator,id=tpm0,chardev=chrtpm",
    "-device", "tpm-tis,tpmdev=tpm0",
    "-drive", f"file={disk},format=qcow2,if=virtio",
    "-display", "none",
    "-serial", "stdio",
    "-no-reboot",
]

master, slave = pty.openpty()
proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave, close_fds=True)
os.close(slave)

buf = b""
sent_pass = False
sent_wrong_pin = False
sent_good_pin = False
deadline = time.time() + 180

with open(log_file, "wb") as lf:
    while time.time() < deadline:
        r, _, _ = select.select([master], [], [], 0.5)
        if master in r:
            try:
                chunk = os.read(master, 4096)
            except OSError:
                break
            if not chunk:
                break
            lf.write(chunk)
            lf.flush()
            buf += chunk
            text = buf.decode("utf-8", errors="ignore")

            if phase == "boot1":
                if not sent_pass and ("Enter passphrase" in text or "passphrase for" in text.lower()):
                    time.sleep(0.5)
                    os.write(master, b"conchy-recovery-2026\n")
                    sent_pass = True
            elif phase == "boot2":
                if not sent_wrong_pin and "Enter TPM2 PIN for cryptroot" in text:
                    time.sleep(0.5)
                    os.write(master, b"000000\n")
                    sent_wrong_pin = True
                elif sent_wrong_pin and not sent_good_pin and text.count("Enter TPM2 PIN for cryptroot") >= 2:
                    time.sleep(0.5)
                    os.write(master, b"123456\n")
                    sent_good_pin = True

        if proc.poll() is not None:
            break

if proc.poll() is None:
    proc.terminate()
    proc.wait(timeout=10)
os.close(master)
PYEOF
}

echo "==> [3/4] Фаза 2: Загрузка #1 с диска под активным Secure Boot + привязка TPM2+PIN к PCR 7"
BOOT1_LOG="$OUT_DIR/phase2-boot1.log"
run_interactive_boot boot1 "$BOOT1_LOG"
if ! grep -q "TPM_ENROLL_BOOT1=OK" "$BOOT1_LOG"; then
    echo "FAIL: Фаза 2 (загрузка под Secure Boot + enroll TPM2) не прошла!" >&2
    tail -n 80 "$BOOT1_LOG" >&2
    exit 1
fi
if ! grep -q '"secure_boot_active": true' "$BOOT1_LOG"; then
    echo "FAIL: Secure Boot не активен на Загрузке #1!" >&2
    tail -n 60 "$BOOT1_LOG" >&2
    exit 1
fi
echo "    OK: Secure Boot активен, Limine BLAKE2b проверен, TPM2+PIN привязан к PCR 7."

echo "==> [4/4] Фаза 3: Загрузка #2 под Secure Boot + разблокировка LUKS2 по TPM2+PIN (отказ на 000000, успех на 123456)"
BOOT2_LOG="$OUT_DIR/phase3-boot2.log"
run_interactive_boot boot2 "$BOOT2_LOG"
if ! grep -q "conchy-tpm2: unlock failed" "$BOOT2_LOG"; then
    echo "FAIL: Неверный PIN не был отклонён!" >&2
    tail -n 80 "$BOOT2_LOG" >&2
    exit 1
fi
if ! grep -q "conchy-tpm2: unlocked cryptroot via TPM2+PIN." "$BOOT2_LOG"; then
    echo "FAIL: Верный PIN не разблокировал cryptroot через TPM2!" >&2
    tail -n 80 "$BOOT2_LOG" >&2
    exit 1
fi
if ! grep -q "BOOT2_TPM2_SB_VERIFIED=OK" "$BOOT2_LOG"; then
    echo "FAIL: Загрузка #2 не дошла до проверки внутри ОС!" >&2
    tail -n 80 "$BOOT2_LOG" >&2
    exit 1
fi

echo ""
echo "=========================================================="
echo "PASS: Полный E2E тест TPM2+PIN + Secure Boot + Limine пройден!"
grep -E 'INITRD_SIZE_BYTES=|TPM_ENROLL_BOOT1=|BOOT2_TPM2_SB_VERIFIED=' "$BOOT1_LOG" "$BOOT2_LOG" || true
echo "Логи сохранены в: $OUT_DIR"
echo "=========================================================="
