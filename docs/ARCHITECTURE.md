# Архитектура Conchy OS

## Структура проекта

Компоненты Conchy OS разрабатываются в отдельных репозиториях организации [`conchy-os`](https://github.com/conchy-os), а `conchy-os` хранит документацию, дорожную карту, общие скрипты запуска и будущие инструменты сборки дистрибутива (ISO, установщик, профили устройств):

```text
conchy/                         # Общий рабочий каталог (CONCHY_WORKSPACE)
├── conchy-os/                  # Документация, roadmap.json, скрипты (run-nested.sh) и сборка ISO
├── conchy-wm/                  # Композитор (форк Niri: HDR, Tearing, Vulkan, SyncObj, Minimizing)
├── smithay/                    # Форк библиотеки Smithay (Colorop, DRM atomic, HDR connectors)
├── conchy-session/             # Rust Session Manager (супервизия процессов под Void/runit, D-Bus)
├── conchy-shell/               # Desktop Shell & Bar на GPUI (панель, док, OSD, лаунчер, настройки)
├── conchy-config/              # Реактивный KDL-конфиг демон org.conchy.Config, схемы и CLI
├── conchy-files/               # Файловый менеджер на GPUI с treemap и пикером для портала
├── conchy-shot/                # Скриншотер и аннотации (единый холст на layer-shell)
├── conchy-portal/              # Бэкенд xdg-desktop-portal (org.freedesktop.impl.portal.desktop.conchy)
├── conchy-lock/                # Блокировщик экрана ext-session-lock-v1 (tiny-skia + PAM)
├── conchy-vpnx/                # Клиент и демон VPN на базе mihomo
└── conchy-packages/            # Шаблоны сборки xbps-src для Void Linux (и будущие PKGBUILD)
```

> Сборка пакетов для Void Linux ведётся из ветки `main` каждого репозитория в отдельном репозитории [`conchy-packages`](https://github.com/conchy-os/conchy-packages) (в разработке, см. [1.2.1](roadmap.html#t-1-2-1)).

## Основные компоненты

### 1. Compositor (`conchy-wm`)
- Ядро: скроллинг-тайлинг на базе Smithay (`../smithay`).
- Особенности:
  - Поддержка HDR и протокола `wp_color_management_v1` / `frog_color_management_v1`.
  - Явная синхронизация `linux-drm-syncobj-v1` (плавная работа на Intel, AMD и Nvidia).
  - Поддержка `wp_tearing_control_v1` и Direct Scanout для игр с низкой задержкой.
  - Нативное сворачивание окон (Minimizing).
  - Вложенный режим (Nested Wayland) для разработки на хосте (`conchy-os/scripts/run-nested.sh`).

### 2. Session Orchestrator (`conchy-session`)
- Заменяет `systemd --user` на Void Linux (`runit` / `seatd`).
- Запуск D-Bus сессии и экспорт переменных окружения (`WAYLAND_DISPLAY`, `XDG_CURRENT_DESKTOP=conchy`, `XDG_SESSION_TYPE=wayland`).
- Фазовый запуск и супервизия процессов (`pipewire`, `wireplumber`, `conchy-config daemon`, `conchy-shell daemon`), чтение `~/.config/conchy/session.kdl`.
- Обработка XDG Autostart и корректное завершение группы процессов при выходе.

### 3. Desktop Shell (`conchy-shell`)
- Статус-бар и док: индикация воркспейсов, свёрнутых окон, трей (StatusNotifierItem), часы, календарь, сеть, батарея.
- Центр управления (Quick Settings): Wi-Fi, Bluetooth, профили питания, VPN (`conchy-vpnx`), звук.
- Лаунчер и модули (`;cfg` настройки, `;equ` эквалайзер, `;mic` эффекты микрофона, `;wp` обои/темы).
- OSD: громкость, яркость, Caps Lock.
- Хост порталов `org.conchy.Portal.ShellHost` (Access, выбор источника ScreenCast).

### 4. Configuration & Portals (`conchy-config`, `conchy-portal`)
- `conchy-config` стандартизирует настройки на KDL (`session.kdl`, `wm.kdl`, `shell.kdl`, `files.kdl`, `appearance.kdl` / `theme.kdl`), сохраняет комментарии при мутации AST и рассылает `PropertyChanged` по `org.conchy.Config`.
- `conchy-portal` (`xdg-desktop-portal-conchy`) реализует `Settings`, `Screenshot`/`PickColor` (через `conchy-wm` и `conchy-shot`), `FileChooser`/`AppChooser` (через `conchy-files`) и `Access`/`ScreenCast` (через `conchy-shell` и `conchy-wm`).

### 5. Утилиты и безопасность (`conchy-files`, `conchy-shot`, `conchy-lock`, `conchy-vpnx`)
- Каждая программа решает одну задачу и взаимодействует через D-Bus, Wayland-протоколы, IPC и файлы:
  - `conchy-files` — файловый менеджер + анализ диска + пикер для портала.
  - `conchy-shot` — скриншоты области/экрана и экспорт для портала (`--portal-output`).
  - `conchy-lock` — лёгкий SHM-блокировщик экрана без зависимости от GPU-контекста.
  - `conchy-vpnx` — прокси/TUN через `mihomo`.
