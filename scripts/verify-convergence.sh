#!/usr/bin/env bash
# Проверка инварианта сходимости Conchy OS (задача 1.1.5):
# «Свежая установка == обновлённая старая установка».
#
# Поддерживает два режима:
#   1) --fresh DIR1 --upgraded DIR2 : сравнение двух каталогов rootfs;
#   2) --simulate-docker [--repo PATH] : автоматический прогон в контейнере Void Linux
#      (чистая установка conchy-desktop vs имитация старой инсталляции с дрейфом
#      конфигов, последующим обновлением xbps-install -Suy + conchy-system apply/migrate).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONCHY_OS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
WORKSPACE_DIR="$(cd "$CONCHY_OS_DIR/.." && pwd)"

MODE=""
FRESH_ROOT=""
UPGRADED_ROOT=""
CONCHY_REPO="${CONCHY_REPO:-https://conchy-os.github.io/conchy-packages/x86_64}"
VOID_REPO="${VOID_REPO:-https://repo-default.voidlinux.org/current}"
KEY_PLIST="${KEY_PLIST:-$WORKSPACE_DIR/conchy-packages/keys/fa:cb:fa:60:8a:f7:1a:41:91:e1:98:d2:cc:ec:a9:ef.plist}"
CACHE_DIR="${CACHE_DIR:-$CONCHY_OS_DIR/.cache/xbps-cache-x86_64}"

usage() {
    cat <<'EOF'
Использование:
  verify-convergence.sh --fresh DIR --upgraded DIR
  verify-convergence.sh --simulate-docker [--repo PATH_OR_URL] [--key PLIST]

Опции:
  --fresh DIR           Каталог свежеустановленного rootfs
  --upgraded DIR        Каталог обновлённого rootfs
  --simulate-docker     Сравнить свежую и обновлённую инсталляции внутри Docker Void
  --repo URL_OR_PATH    Репозиторий conchy-packages для --simulate-docker
  --void-repo URL       Основной репозиторий Void Linux
  --key PLIST           Публичный ключ репозитория (.plist)
  -h, --help            Показать справку
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --fresh) FRESH_ROOT="${2:?требуется путь}"; MODE="compare"; shift 2 ;;
        --upgraded) UPGRADED_ROOT="${2:?требуется путь}"; MODE="compare"; shift 2 ;;
        --simulate-docker) MODE="simulate-docker"; shift ;;
        --repo) CONCHY_REPO="${2:?требуется repo}"; shift 2 ;;
        --void-repo) VOID_REPO="${2:?требуется void repo}"; shift 2 ;;
        --key) KEY_PLIST="${2:?требуется key}"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "verify-convergence.sh: неизвестный аргумент: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ -z "$MODE" ]]; then
    usage >&2
    exit 2
fi

if [[ "$MODE" == "simulate-docker" ]]; then
    mkdir -p "$CACHE_DIR"
    REPO_MOUNT=()
    if [[ -d "$CONCHY_REPO" ]]; then
        CONCHY_REPO="$(realpath "$CONCHY_REPO")"
        REPO_MOUNT=(-v "$CONCHY_REPO:$CONCHY_REPO:ro")
    fi
    KEY_MOUNT=()
    KEY_OPT=()
    if [[ -n "$KEY_PLIST" && -f "$KEY_PLIST" ]]; then
        KEY_PLIST="$(realpath "$KEY_PLIST")"
        KEY_MOUNT=(-v "$(dirname "$KEY_PLIST"):/conchy-key-dir:ro")
        KEY_OPT=(--key "/conchy-key-dir/$(basename "$KEY_PLIST")")
    fi

    exec docker run --rm \
        -v "$WORKSPACE_DIR:$WORKSPACE_DIR:ro" \
        "${REPO_MOUNT[@]}" \
        "${KEY_MOUNT[@]}" \
        -v "$CACHE_DIR:/var/cache/xbps" \
        ghcr.io/void-linux/void-glibc-full:latest \
        sh -c '
            set -eu
            REPO_ARG="$1"
            VOID_ARG="$2"
            SCRIPT_IN="$3"
            KEY_FILE="${4:-}"

            xbps-install -Syu xbps >/dev/null
            xbps-install -Sy python3 bash diffutils >/dev/null || true

            if [ -n "$KEY_FILE" ] && [ -f "$KEY_FILE" ]; then
                mkdir -p /var/db/xbps/keys
                cp -f "$KEY_FILE" "/var/db/xbps/keys/$(basename "$KEY_FILE")"
            fi

            WORK="$(mktemp -d /tmp/conchy-conv.XXXXXX)"
            FRESH="$WORK/fresh"
            OLD="$WORK/upgraded"
            mkdir -p "$FRESH/var/db/xbps/keys" "$OLD/var/db/xbps/keys"
            cp -a /var/db/xbps/keys/* "$FRESH/var/db/xbps/keys/" 2>/dev/null || true
            cp -a /var/db/xbps/keys/* "$OLD/var/db/xbps/keys/" 2>/dev/null || true

            echo "==> [1/3] Свежая установка conchy-desktop в $FRESH"
            XBPS_ARCH=x86_64 xbps-install -Syu -c /var/cache/xbps -r "$FRESH" -R "$REPO_ARG" -R "$VOID_ARG" \
                base-files shadow runit-void conchy-desktop >/dev/null
            chroot "$FRESH" /usr/bin/conchy-system --root / --no-live-commands apply >/dev/null
            chroot "$FRESH" /usr/bin/conchy-system --root / --no-live-commands migrate >/dev/null

            echo "==> [2/3] Имитация старой системы с дрейфом + обновление до текущего main в $OLD"
            XBPS_ARCH=x86_64 xbps-install -Syu -c /var/cache/xbps -r "$OLD" -R "$REPO_ARG" -R "$VOID_ARG" \
                base-files shadow runit-void conchy-base >/dev/null
            # Имитируем устаревший конфиг greetd (M1 vt = 1 + agreety) и старый 10-conchy.conf
            mkdir -p "$OLD/etc/greetd" "$OLD/etc/xbps.d" "$OLD/etc/runit/runsvdir/default"
            cat > "$OLD/etc/greetd/config.toml" <<GREET
[terminal]
vt = 1
[default_session]
command = "agreety --cmd /bin/sh"
user = "_greeter"
GREET
            echo "repository=https://example.invalid/old-repo" > "$OLD/etc/xbps.d/10-conchy.conf"

            # Обновляем старую систему до актуального conchy-desktop + запускаем conchy-system
            XBPS_ARCH=x86_64 xbps-install -Syu -c /var/cache/xbps -r "$OLD" -R "$REPO_ARG" -R "$VOID_ARG" \
                conchy-desktop >/dev/null
            chroot "$OLD" /usr/bin/conchy-system --root / --no-live-commands apply >/dev/null
            chroot "$OLD" /usr/bin/conchy-system --root / --no-live-commands migrate >/dev/null

            echo "==> [3/3] Сравнение свежего и обновлённого rootfs"
            exec bash "$SCRIPT_IN" --fresh "$FRESH" --upgraded "$OLD"
        ' conv-sim "$CONCHY_REPO" "$VOID_REPO" "$CONCHY_OS_DIR/scripts/verify-convergence.sh" "${KEY_OPT[1]:-}"
fi

if [[ ! -d "$FRESH_ROOT" || ! -d "$UPGRADED_ROOT" ]]; then
    echo "verify-convergence.sh: отсутствуют оба каталога --fresh и --upgraded" >&2
    exit 1
fi

TMP_CMP="$(mktemp -d "${TMPDIR:-/tmp}/conchy-diff.XXXXXX")"
trap 'rm -rf "$TMP_CMP"' EXIT

# 1. Идемпотентность conchy-system (apply --dry-run / status == 0 изменений на обеих машинах)
for label_root in "fresh:$FRESH_ROOT" "upgraded:$UPGRADED_ROOT"; do
    label="${label_root%%:*}"
    root="${label_root#*:}"
    if [[ ! -x "$root/usr/bin/conchy-system" ]]; then
        echo "FAIL ($label): отсутствует $root/usr/bin/conchy-system" >&2
        exit 1
    fi
    if [[ "$(id -u)" -eq 0 ]]; then
        chroot "$root" /usr/bin/conchy-system --root / --no-live-commands --json status > "$TMP_CMP/${label}-status.json"
    else
        "$root/usr/bin/conchy-system" --root "$root" --no-live-commands --json status > "$TMP_CMP/${label}-status.json"
    fi
    python3 - "$label" "$TMP_CMP/${label}-status.json" <<'PY'
import json, sys
label, path = sys.argv[1:3]
data = json.load(open(path))
changes = data.get("changes", [])
if changes:
    print(f"FAIL ({label}): conchy-system status reports {len(changes)} pending changes: {changes}", file=sys.stderr)
    sys.exit(1)
print(f"OK ({label}): conchy-system status converged cleanly (0 pending changes)")
PY
done

# 2. Сравнение установленных пакетов (нормализованный список pkgname-version)
if command -v xbps-query >/dev/null 2>&1; then
    xbps-query -r "$FRESH_ROOT" -l | awk '{print $2}' | sort > "$TMP_CMP/pkgs-fresh.txt"
    xbps-query -r "$UPGRADED_ROOT" -l | awk '{print $2}' | sort > "$TMP_CMP/pkgs-upgraded.txt"
    if ! diff -u "$TMP_CMP/pkgs-fresh.txt" "$TMP_CMP/pkgs-upgraded.txt"; then
        echo "FAIL: список установленных пакетов отличается между fresh и upgraded" >&2
        exit 1
    fi
    echo "OK: списки пакетов xbps полностью идентичны ($(wc -l < "$TMP_CMP/pkgs-fresh.txt") пакетов)"
fi

# 3. Сравнение хешей управляемых системных и пользовательских слоёв (без machine-id/hostname/UUID)
snapshot_tree() {
    local root="$1"
    local out="$2"
    python3 - "$root" "$out" <<'PY'
import hashlib, os, sys

root = os.path.abspath(sys.argv[1])
out_path = sys.argv[2]

check_dirs = [
    "usr/share/conchy",
    "usr/share/polkit-1/actions",
    "etc/conchy",
    "etc/greetd",
    "etc/xbps.d",
    "etc/sysctl.d",
    "etc/udev/rules.d",
    "etc/modprobe.d",
    "etc/skel",
    "etc/dconf",
    "etc/elogind/logind.conf.d",
    "etc/kernel.d",
    "etc/cron.hourly",
    "etc/runit/runsvdir/default",
]

entries = []
for rel_dir in check_dirs:
    base = os.path.join(root, rel_dir)
    if not os.path.exists(base):
        continue
    for cur, dirs, files in os.walk(base, followlinks=False):
        dirs.sort()
        files.sort()
        names = list(dirs) + list(files)
        for name in names:
            if ".new-" in name:
                continue
            full = os.path.join(cur, name)
            rel = os.path.relpath(full, root)
            if os.path.islink(full):
                entries.append(f"L {rel} -> {os.readlink(full)}")
            elif os.path.isfile(full):
                h = hashlib.sha256(open(full, "rb").read()).hexdigest()
                entries.append(f"F {rel} {h}")

# System migration journal (applied IDs only, without timestamps)
mig_journal = os.path.join(root, "var/lib/conchy/migrations/journal.json")
if os.path.isfile(mig_journal):
    import json
    jdata = json.load(open(mig_journal, encoding="utf-8"))
    mids = sorted(jdata.get("applied", {}).keys())
    entries.append("MIG " + ",".join(mids))

with open(out_path, "w") as out:
    out.write("\n".join(sorted(entries)) + "\n")
PY
}

snapshot_tree "$FRESH_ROOT" "$TMP_CMP/tree-fresh.txt"
snapshot_tree "$UPGRADED_ROOT" "$TMP_CMP/tree-upgraded.txt"
if ! diff -u "$TMP_CMP/tree-fresh.txt" "$TMP_CMP/tree-upgraded.txt"; then
    echo "FAIL: обнаружено расхождение системных слоёв между свежей и обновлённой системами" >&2
    exit 1
fi
echo "OK: декларативные системные и skel-слои полностью сошлись ($(wc -l < "$TMP_CMP/tree-fresh.txt") записей)"

# 4. Проверка сходимости чистого пользовательского профиля (defaults + user-migrate)
for label_root in "fresh:$FRESH_ROOT" "upgraded:$UPGRADED_ROOT"; do
    label="${label_root%%:*}"
    root="${label_root#*:}"
    user_home="$TMP_CMP/home-$label"
    mkdir -p "$user_home"
    if [[ -d "$root/etc/skel" ]]; then
        cp -a "$root/etc/skel/." "$user_home/"
    fi
    HOME="$user_home" XDG_CONFIG_HOME="$user_home/.config" XDG_STATE_HOME="$user_home/.local/state" \
        "$root/usr/bin/conchy-system" --root "$root" user-migrate >/dev/null
    : > "$TMP_CMP/cfg-$label.txt"
    for chan in shell wm session; do
        echo "=== $chan ===" >> "$TMP_CMP/cfg-$label.txt"
        CONCHY_DEFAULTS_DIR="$root/usr/share/conchy/defaults" \
            HOME="$user_home" XDG_CONFIG_HOME="$user_home/.config" \
            "$root/usr/bin/conchy-config" list "$chan" >> "$TMP_CMP/cfg-$label.txt"
    done
done
if ! diff -u "$TMP_CMP/cfg-fresh.txt" "$TMP_CMP/cfg-upgraded.txt"; then
    echo "FAIL: эффективные настройки conchy-config отличаются для нового пользователя" >&2
    exit 1
fi

echo "CONVERGENCE_OK: свежая и обновлённая системы полностью сходятся"
