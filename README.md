# Conchy OS: Modern Scrolling-Tiling Desktop Environment & Opinionated OS

Независимое, легковесное и бескомпромиссное десктопное окружение (DE) и rolling-дистрибутив на базе **Void Linux**, построенное по философии Unix и принципам максимальной производительности (Rust-only, Wayland-first, Scrolling-first).

---

## 🧭 Ключевые принципы

1. **Rolling release, без версий:** нет нумерованных релизов; пакеты помечаются датой сборки (`YYYYMMDD`), образы ISO — датой. Свежая установка и обновлённая система приходят к одинаковому состоянию.
2. **Scrolling-first (ленточный тайлинг):** оконный менеджер [**`conchy-wm`**](https://github.com/conchy-os/conchy-wm) с бесконечной горизонтальной лентой колонок и нативным сворачиванием окон (`Minimize`).
3. **Wayland & Rust Only:** весь собственный код пишется на Rust (без GTK и Qt); одна утилита решает одну задачу.
4. **Аппаратные фиксы и HDR:**
   - Поддержка HDR через `wp_color_management_v1` и `frog_color_management_v1`.
   - Поддержка `linux-drm-syncobj-v1` (Explicit Sync) и `wp_tearing_control_v1` / Direct Scanout.
5. **Void Linux First:**
   - Без `systemd` (glibc, `runit`, `xbps`).
   - Оркестратор сессии [**`conchy-session`**](https://github.com/conchy-os/conchy-session) поднимает D-Bus активацию, композитор, шелл, PipeWire и супервизию сервисов.
6. **Что в планах (см. [дорожную карту](docs/roadmap.html)):**
   - Btrfs с подтомами и снапшотами Snapper — в планах ([4.1.1](docs/roadmap.html#t-4-1-1), [4.1.3](docs/roadmap.html#t-4-1-3)).
   - Полнодисковое шифрование LUKS2, авторазблокировка TPM2 и Secure Boot — в планах ([3.5.1](docs/roadmap.html#t-3-5-1), фаза «потом»).
   - Загрузчик Limine со стартом из снимков Btrfs — в планах ([3.5.1](docs/roadmap.html#t-3-5-1), [4.1.3](docs/roadmap.html#t-4-1-3)).
   - ИИ-помощник как Agent Skill с аппаратной базой знаний устройства — в планах ([8.1.1](docs/roadmap.html#t-8-1-1), [8.1.2](docs/roadmap.html#t-8-1-2)).

---

## 📂 Структура `conchy-os` и экосистемы

`conchy-os` — мета-репозиторий дистрибутива (документация, дорожная карта, скрипты запуска и будущие сборка ISO, установщик и профили устройств). Компоненты окружения живут в отдельных репозиториях на ветке `main` (без git-сабмодулей):

### Внутри `conchy-os`
```text
conchy-os/
├── README.md
├── ROADMAP.md                # Правила работы с дорожной картой
├── roadmap.json              # Машиночитаемые данные карты (источник правды)
├── AGENTS.md                 # Правила для ИИ-агентов (CLAUDE.md -> AGENTS.md)
├── scripts/
│   ├── build-roadmap.py      # Генерация и проверка docs/roadmap.html из roadmap.json
│   ├── build-iso.sh          # Сборка live-ISO на базе void-mklive (--docker / нативный Void)
│   ├── run-vm.sh             # Запуск ISO или образа диска в QEMU/KVM (--gpu virgl|venus|soft)
│   ├── verify-clean-user.sh  # Проверка чистого пользователя без ~/dotfiles (conchy-doctor)
│   ├── run-nested.sh         # Запуск композитора во вложенном окне (бинарники из ../conchy-*)
│   └── nested-config.kdl     # Конфигурация для вложенного тестирования (Mod = Alt)
└── docs/
    ├── ARCHITECTURE.md       # Архитектура окружения и компонентов
    ├── DELIVERY.md           # Четырёхслойная модель доставки изменений (rolling)
    ├── FIREFOX_SCALING.md    # Масштаб Firefox на экранах с разной плотностью пикселей
    ├── RESEARCH.md           # Сравнительный анализ форков Niri и решений проблем
    ├── SOFTWARE_RENDERING.md # Работа на llvmpipe/lavapipe и профили QEMU
    └── roadmap.html          # Интерактивная дорожная карта проекта
```

### Репозитории компонентов (`github.com/conchy-os/*`)

| Репозиторий | Назначение |
| :--- | :--- |
| [**`conchy-wm`**](https://github.com/conchy-os/conchy-wm) | Скроллинг-тайлинг Wayland-композитор (форк Niri: HDR, Tearing, SyncObj, Minimizing, Vulkan) |
| [**`smithay`**](https://github.com/conchy-os/smithay) | Модифицированный Smithay (DRM atomic colorop, HDR connectors) |
| [**`conchy-session`**](https://github.com/conchy-os/conchy-session) | Оркестратор пользовательской сессии Wayland и супервизор процессов под Void/runit |
| [**`conchy-shell`**](https://github.com/conchy-os/conchy-shell) | Системный шелл на GPUI: панель, трей, OSD, док, лаунчер, настройки, эквалайзер |
| [**`conchy-config`**](https://github.com/conchy-os/conchy-config) | Единый KDL-демон `org.conchy.Config`, библиотека схем и CLI |
| [**`conchy-files`**](https://github.com/conchy-os/conchy-files) | Файловый менеджер на GPUI с анализом занятого места (treemap) и режимом пикера |
| [**`conchy-shot`**](https://github.com/conchy-os/conchy-shot) | Инструмент скриншотов и аннотаций с единым мультимониторным холстом |
| [**`conchy-portal`**](https://github.com/conchy-os/conchy-portal) | Собственный Rust-бэкенд `xdg-desktop-portal` (Settings, Screenshot, FileChooser, AppChooser, Access…) |
| [**`conchy-lock`**](https://github.com/conchy-os/conchy-lock) | Блокировщик экрана `ext-session-lock-v1` на `tiny-skia` + PAM |
| [**`conchy-greet`**](https://github.com/conchy-os/conchy-greet) | Графический экран входа (`greetd` IPC + PAM + раскладка + Caps Lock) |
| [**`conchy-idle`**](https://github.com/conchy-os/conchy-idle) | Демон простоя (`ext-idle-notify-v1` + `logind` sleep/lid-switch) |
| [**`conchy-doctor`**](https://github.com/conchy-os/conchy-doctor) | Диагностика окружения (`--json`, `--bundle` с редактированием секретов) |
| [**`conchy-vpnx`**](https://github.com/conchy-os/conchy-vpnx) | VPN-клиент и D-Bus демон на базе `mihomo` |
| [**`conchy-packages`**](https://github.com/conchy-os/conchy-packages) | Репозиторий пакетов: шаблоны `xbps-src` для Void Linux и публикация на GitHub Pages |

---

## 🚀 Быстрый старт (Тестирование на хосте)

Клонируйте `conchy-os` и нужные репозитории компонентов рядом в общий каталог (либо задайте `CONCHY_WORKSPACE=/path/to/repos`). Композитор запускается как обычное окно внутри текущего сеанса без выхода из сессии:

```bash
./scripts/run-nested.sh
```

Внутри вложенного окна клавиша `Mod` назначена на **`Alt`**, чтобы не перехватывать системные хоткеи хоста (`Super`):
- `Alt + Enter` / `Alt + T` — открыть терминал (`alacritty`)
- `Alt + D` — лаунчер `conchy-shell` (`Alt + Shift + D` — `fuzzel`)
- `Alt + I` — центр управления `conchy-shell`
- `Alt + Q` — закрыть окно
- `Alt + M` — свернуть окно (`Minimize`)
- `Alt + H / L` (или `Alt + Left / Right`) — горизонтальный скроллинг колонок
- `Alt + Tab` / `Alt + O` — режим обзора (`Overview`)
- `Alt + Shift + E` — закрыть вложенный сеанс

---

## 💿 Сборка и запуск Live-ISO в QEMU (`run-vm.sh`)

### Быстрый запуск скачанного ISO в QEMU

```bash
# С 3D-ускорением OpenGL (virgl, режим по умолчанию):
./scripts/run-vm.sh ./out/conchy-YYYY.MM.DD-x86_64.iso --gpu virgl

# Без GPU-ускорения (программный llvmpipe + Lavapipe, см. docs/SOFTWARE_RENDERING.md):
./scripts/run-vm.sh ./out/conchy-YYYY.MM.DD-x86_64.iso --gpu soft

# Legacy BIOS вместо UEFI (OVMF) + запись serial-консоли:
./scripts/run-vm.sh ./out/conchy-YYYY.MM.DD-x86_64.iso --bios --gpu soft --serial /tmp/conchy-vm.log
```

По умолчанию `run-vm.sh` загружается через UEFI (`OVMF`), выделяет `4G` ОЗУ и `4` vCPU, подключает временный CoW-диск поверх `qcow2` (сброс изменений без потери базового диска; для несохраняемого live-теста используйте `--no-disk`). Для Vulkan-ускорения поддерживается `--gpu venus` при наличии поддержки в QEMU и драйвере хоста.

Учётные записи live-образа: `conchy` (пароль `voidlinux`, автовход в сессию; `sudo` без пароля) и `root` (`voidlinux`). Для проверки чистого пользователя внутри ВМ доступна команда `conchy-verify-clean-user`.

### Локальная сборка Live-ISO (через Void Docker)

```bash
./scripts/build-iso.sh --docker
```

Скрипт собирает гибридный UEFI + BIOS образ `out/conchy-YYYY.MM.DD-x86_64.iso` и файл `.sha256` на базе `void-mklive`. Для сборки из локального подписанного `binpkgs/` передайте `--repo <dir> --key <pubkey.plist>`.
