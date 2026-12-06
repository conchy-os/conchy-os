# AGENTS.md — Conchy OS

Этот файл задаёт правила работы для ИИ-агентов (и людей) в репозитории **`conchy-os`**.

## Общие правила Conchy OS

- **Карта и источники правды:** [`ROADMAP.md`](ROADMAP.md), [`roadmap.json`](roadmap.json), [`docs/roadmap.html`](docs/roadmap.html) и skill разработчика [`conchy-dev`](.agents/skills/conchy-dev/SKILL.md).
- **Принципы:**
  - **Rolling release без номеров версий:** даты сборки (`YYYYMMDD`) вместо версий; свежая установка равна обновлённой.
  - **Void в первую очередь, Arch во вторую:** целевой стек — Void Linux (`runit`, `xbps`, `glibc`; без `musl`).
  - **Одна ветка `main`:** короткие PR-ветки удаляются сразу после слияния.
  - **Одна утилита — одна задача:** отдельные инструменты соединяются через пайпы, IPC, D-Bus и файлы.
  - **Свой код только на Rust:** без GTK и Qt в собственном коде.
- **Качество кода:** перед завершением проверяйте `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace` в затронутых Rust-репозиториях без новых предупреждений.

## Правила безопасности

1. **Не трогайте живую сессию пользователя:** не выполняйте `hyprctl reload`, не перезапускайте и не убивайте запущенные `conchy-wm`, `conchy-shell`, `conchy-session`.
2. **Изоляция `XDG_CONFIG_HOME`:** при тестах подменяйте `XDG_CONFIG_HOME` только во временной песочнице (`mktemp -d`). Помните о ловушке `dconf`/`gsettings`: без изоляции D-Bus (`DBUS_SESSION_BUS_ADDRESS` или `GSETTINGS_BACKEND=memory`) изменения могут попасть в живой `dconf` хоста.
3. **Осторожно с `pkill`:** никогда не используйте `pkill -f` с шаблоном, который совпадает с командной строкой самой команды.
4. **Без непроверенных бинарников и `.so`:** не загружайте непроверенные `.so` и не ставьте файлы в `/usr` или `/etc` без явного запроса.

## Специфика `conchy-os`

- **Роль репозитория:** документация, дорожная карта (`roadmap.json`), общие скрипты разработки (`scripts/run-nested.sh`), а позже — сборка ISO (`scripts/build-iso.sh`), скрипты VM (`scripts/run-vm.sh`) и профили устройств (`device-profiles/`).
- **Нет git-сабмодулей:** компоненты живут в отдельных репозиториях (`../conchy-wm`, `../conchy-shell`, `../conchy-config`, `../conchy-session`, `../conchy-files`, `../conchy-shot`, `../conchy-portal`, `../conchy-lock`, `../conchy-vpnx`, `../conchy-packages`).
- **Синхронизация дорожной карты:**
  - Обновив `roadmap.json`, пересоберите HTML: `./scripts/build-roadmap.py`
  - Проверка перед коммитом: `./scripts/build-roadmap.py --check`
- **Безопасное тестирование:**
  - `./scripts/run-nested.sh` запускает `conchy-wm` во вложенном окне внутри текущей сессии (использует `scripts/nested-config.kdl` с `Mod = Alt` и подхватывает бинарники из соседних каталогов `../conchy-*` или `$CONCHY_WORKSPACE`).
- **Язык документации и комментариев в `conchy-os`:** русский (включая `README.md`, `ROADMAP.md`, `docs/`), технические термины и команды — в оригинале.
