#!/usr/bin/env bash
# run-nested.sh - Запуск композитора во вложенном Wayland-окне на хосте
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKSPACE_DIR="${CONCHY_WORKSPACE:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
CONFIG="${SCRIPT_DIR}/scripts/nested-config.kdl"

resolve_repo_dir() {
    local primary="$1"
    local alias="$2"
    if [ -d "${WORKSPACE_DIR}/${primary}" ]; then
        echo "${WORKSPACE_DIR}/${primary}"
    elif [ -d "${WORKSPACE_DIR}/${alias}" ]; then
        echo "${WORKSPACE_DIR}/${alias}"
    elif [ -d "${SCRIPT_DIR}/${alias}" ]; then
        echo "${SCRIPT_DIR}/${alias}"
    fi
}

prepend_component_bin() {
    local primary="$1"
    local alias="$2"
    local bin_name="$3"
    local repo_dir
    repo_dir="$(resolve_repo_dir "$primary" "$alias")"
    [ -n "$repo_dir" ] || return 0

    local rel="${repo_dir}/target/release"
    local dbg="${repo_dir}/target/debug"
    if [ -x "${rel}/${bin_name}" ] && [ -x "${dbg}/${bin_name}" ]; then
        if [ "${rel}/${bin_name}" -nt "${dbg}/${bin_name}" ]; then
            export PATH="${rel}:${PATH}"
            echo "[*] ${bin_name}: используется релизный бинарник ${rel}/${bin_name}"
        else
            export PATH="${dbg}:${PATH}"
            echo "[*] ${bin_name}: используется отладочный бинарник ${dbg}/${bin_name}"
        fi
    elif [ -x "${rel}/${bin_name}" ]; then
        export PATH="${rel}:${PATH}"
        echo "[*] ${bin_name}: используется релизный бинарник ${rel}/${bin_name}"
    elif [ -x "${dbg}/${bin_name}" ]; then
        export PATH="${dbg}:${PATH}"
        echo "[*] ${bin_name}: используется отладочный бинарник ${dbg}/${bin_name}"
    fi
}

# Добавляем локально собранные бинарники conchy из соседних репозиториев в PATH
prepend_component_bin "conchy-shell" "shell" "conchy-shell"
prepend_component_bin "conchy-shot" "shot" "conchy-shot"
prepend_component_bin "conchy-config" "config" "conchy-config"
prepend_component_bin "conchy-files" "files" "conchy-files"
prepend_component_bin "conchy-portal" "portal" "xdg-desktop-portal-conchy"
prepend_component_bin "conchy-lock" "lock" "conchy-lock"
prepend_component_bin "conchy-vpnx" "vpnx" "conchy-vpnx"

# Изолируем окружение от родительского хостового композитора
unset HYPRLAND_INSTANCE_SIGNATURE
export XDG_CURRENT_DESKTOP="conchy"

# Выбор релизного или дебажного бинарника conchy-wm
WM_DIR="$(resolve_repo_dir "conchy-wm" "compositor")"
BIN=""
if [ -n "$WM_DIR" ]; then
    if [ -x "${WM_DIR}/target/release/conchy-wm" ] && [ -x "${WM_DIR}/target/debug/conchy-wm" ]; then
        if [ "${WM_DIR}/target/release/conchy-wm" -nt "${WM_DIR}/target/debug/conchy-wm" ]; then
            BIN="${WM_DIR}/target/release/conchy-wm"
        else
            BIN="${WM_DIR}/target/debug/conchy-wm"
        fi
    elif [ -x "${WM_DIR}/target/release/conchy-wm" ]; then
        BIN="${WM_DIR}/target/release/conchy-wm"
    elif [ -x "${WM_DIR}/target/debug/conchy-wm" ]; then
        BIN="${WM_DIR}/target/debug/conchy-wm"
    fi
fi

if [ -z "$BIN" ]; then
    echo "[!] Ошибка: бинарник conchy-wm не найден."
    echo "    Соберите проект: cd ${WORKSPACE_DIR}/conchy-wm && cargo build"
    exit 1
fi

echo "[*] Conchy WM: используется ${BIN}"
echo "=================================================================="
echo "  Запуск вложенного Wayland-композитора (Nested Conchy WM)"
echo "  • Рабочий каталог компонентов: $WORKSPACE_DIR"
echo "  • Конфиг: $CONFIG"
echo "  • Управление в окне: клавиша Mod = Alt (не трогает Super в Hyprland)"
echo "  • Хоткеи внутри окна:"
echo "      Alt + Enter / Alt + T  -> Терминал (alacritty)"
echo "      Alt + D                -> Лаунчер Conchy Shell (Alt+Shift+D fuzzel)"
echo "      Alt + I                -> Центр управления Conchy Shell"
echo "      Alt + Q                -> Закрыть окно"
echo "      Alt + M                -> Свернуть окно (Minimize)"
echo "      Alt + Left / Right     -> Скролл колонок"
echo "      Alt + Tab              -> Обзор (Overview)"
echo "      Alt + Space            -> Floating переключатель"
echo "      Alt + Shift + E        -> Выход из вложенного окна"
echo "=================================================================="

export RUST_LOG="${RUST_LOG:-info,conchy_wm=debug,niri=debug}"
exec "$BIN" --config "$CONFIG" "$@"
