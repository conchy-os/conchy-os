#!/usr/bin/env bash
# Автоматическая проверка чистого пользовательского профиля Conchy OS (3.2.2).
#
# Режимы работы:
#   1) Внутри VM / установленной ОС (root): создаёт временного пользователя из /etc/skel,
#      поднимает user D-Bus + conchy-session, ждёт готовности сессии, запускает
#      `conchy-doctor --json`, проверяет чистоту ~/.config/conchy и удаляет пользователя.
#   2) В изолированной песочнице без root (--isolated): эмулирует чистого пользователя
#      с пустым HOME (копируя локальный skel при наличии), без записи в хостовый ~/.config.

set -euo pipefail

MODE="auto"
TEST_USER="conchy-clean-check"
TIMEOUT_SECS="${CONCHY_VERIFY_TIMEOUT:-25}"
SCREENSHOT_OUT=""
KEEP_USER=false

usage() {
    cat <<'EOF'
Использование: verify-clean-user.sh [ОПЦИИ]

Опции:
  --system              Создать реального системного пользователя (требует root)
  --isolated            Изолированная проверка во временном HOME (без root)
  --user NAME           Имя тестового пользователя (по умолчанию: conchy-clean-check)
  --timeout SECS        Таймаут ожидания сессии (по умолчанию: 25)
  --screenshot PATH     Сохранить скриншот сессии в PATH (если доступен композитор)
  --keep-user           Не удалять тестового пользователя после завершения (--system)
  -h, --help            Показать эту справку
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --system) MODE="system"; shift ;;
        --isolated) MODE="isolated"; shift ;;
        --user) TEST_USER="${2:?требуется имя пользователя}"; shift 2 ;;
        --timeout) TIMEOUT_SECS="${2:?требуется таймаут}"; shift 2 ;;
        --screenshot) SCREENSHOT_OUT="${2:?требуется путь}"; shift 2 ;;
        --keep-user) KEEP_USER=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Неизвестный параметр: $1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ "$MODE" == "auto" ]]; then
    if [[ "$(id -u)" -eq 0 ]]; then
        MODE="system"
    else
        MODE="isolated"
    fi
fi

if [[ "$MODE" == "system" && "$(id -u)" -ne 0 ]]; then
    echo "verify-clean-user.sh: режим --system требует прав root" >&2
    exit 1
fi

run_checks_in_env() {
    local check_home="$1"
    local check_runtime="$2"
    local fail=0

    echo "==> Проверка чистого профиля: HOME=$check_home"

    # У чистого пользователя не должно быть заранее скопированных конфигов ~/.config/conchy/*.kdl
    if [[ -d "$check_home/.config/conchy" ]]; then
        local copied
        copied="$(find "$check_home/.config/conchy" -maxdepth 1 -name '*.kdl' -print 2>/dev/null || true)"
        if [[ -n "$copied" ]]; then
            echo "FAIL: обнаружены предзаписанные пользовательские KDL-файлы: $copied" >&2
            fail=1
        fi
    fi

    # GTK 3/4 настройки из skel (в системном режиме обязательны)
    if [[ "$MODE" == "system" ]]; then
        for f in ".config/gtk-3.0/settings.ini" ".config/gtk-4.0/settings.ini"; do
            if [[ ! -f "$check_home/$f" ]]; then
                echo "FAIL: отсутствует файл из /etc/skel: $check_home/$f" >&2
                fail=1
            fi
        done
    fi

    if command -v conchy-doctor >/dev/null 2>&1; then
        local doctor_json
        doctor_json="$(HOME="$check_home" XDG_RUNTIME_DIR="$check_runtime" \
            XDG_CONFIG_HOME="$check_home/.config" \
            conchy-doctor --json 2>&1 || true)"
        echo "$doctor_json"
        if ! python3 -c '
import json, sys
data = json.loads(sys.stdin.read())
checks = data.get("checks", [])
failed = [c for c in checks if c.get("status") in ("fail", "error")]
if failed:
    print("FAIL checks:", failed, file=sys.stderr)
    sys.exit(1)
print(f"OK: conchy-doctor проверил {len(checks)} пунктов без ошибок")
' <<<"$doctor_json"; then
            fail=1
        fi
    fi

    if [[ -n "$SCREENSHOT_OUT" && -n "${WAYLAND_DISPLAY:-}" ]] && command -v conchy-shot >/dev/null 2>&1; then
        HOME="$check_home" XDG_RUNTIME_DIR="$check_runtime" \
            conchy-shot --portal-output "$SCREENSHOT_OUT" || true
    fi

    return "$fail"
}

if [[ "$MODE" == "system" ]]; then
    CLEANUP_USER=false
    if ! id "$TEST_USER" >/dev/null 2>&1; then
        useradd -m -G audio,video,wheel "$TEST_USER"
        CLEANUP_USER=true
    fi
    TEST_HOME="$(getent passwd "$TEST_USER" | cut -d: -f6)"
    TEST_UID="$(id -u "$TEST_USER")"
    TEST_RUN="/run/user/$TEST_UID"
    mkdir -p "$TEST_RUN"
    chown "$TEST_USER:$TEST_USER" "$TEST_RUN"
    chmod 0700 "$TEST_RUN"

    cleanup_system() {
        pkill -u "$TEST_USER" -TERM 2>/dev/null || true
        sleep 1
        pkill -u "$TEST_USER" -KILL 2>/dev/null || true
        if [[ "$CLEANUP_USER" == true && "$KEEP_USER" == false ]]; then
            userdel -r "$TEST_USER" 2>/dev/null || true
        fi
    }
    trap cleanup_system EXIT

    # Проверяем наличие системных файлов по умолчанию (3.2.1)
    for req in \
        /usr/share/conchy/defaults/wm.kdl \
        /usr/share/conchy/defaults/shell.kdl \
        /usr/share/conchy/defaults/theme.kdl \
        /usr/share/conchy/defaults/session.kdl \
        /usr/share/conchy/defaults/files.kdl \
        /usr/share/conchy/defaults/lock.kdl \
        /usr/share/conchy/defaults/shot.kdl \
        /usr/share/wayland-sessions/conchy.desktop \
        /usr/share/xdg-desktop-portal/conchy-portals.conf \
        /usr/share/xdg-desktop-portal/portals/conchy.portal \
        /etc/greetd/config.toml \
        /etc/elogind/logind.conf.d/10-conchy.conf; do
        if [[ ! -e "$req" ]]; then
            echo "FAIL: отсутствует системный файл $req" >&2
            exit 1
        fi
    done

    # Запускаем изолированный dbus-run-session с conchy-config & проверкой
    su -s /bin/bash "$TEST_USER" -c "
        export HOME='$TEST_HOME'
        export XDG_RUNTIME_DIR='$TEST_RUN'
        export XDG_CONFIG_HOME='$TEST_HOME/.config'
        export XDG_DATA_HOME='$TEST_HOME/.local/share'
        export XDG_STATE_HOME='$TEST_HOME/.local/state'
        exec dbus-run-session -- bash -c '
            conchy-config daemon >/tmp/conchy-clean-cfg.log 2>&1 &
            CFG_PID=\$!
            trap \"kill \$CFG_PID 2>/dev/null || true\" EXIT
            for _ in \$(seq 1 30); do
                if conchy-config get session compositor >/dev/null 2>&1; then break; fi
                sleep 0.1
            done
            conchy-config get session compositor >/dev/null
            '
    "
    run_checks_in_env "$TEST_HOME" "$TEST_RUN"
    echo "CLEAN_USER_SYSTEM_OK"
else
    TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/conchy-clean-user.XXXXXX")"
    trap 'rm -rf "$TMP_ROOT"' EXIT
    mkdir -p "$TMP_ROOT/home/.config" "$TMP_ROOT/runtime"
    chmod 0700 "$TMP_ROOT/runtime"
    if [[ -d /etc/skel ]]; then
        cp -a /etc/skel/. "$TMP_ROOT/home/" 2>/dev/null || true
    fi
    run_checks_in_env "$TMP_ROOT/home" "$TMP_ROOT/runtime"
    echo "CLEAN_USER_ISOLATED_OK"
fi
