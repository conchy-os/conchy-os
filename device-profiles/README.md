# Профили устройств Conchy OS (`device-profiles/`)

[Conchy OS](../README.md) · [Conchy System](https://github.com/conchy-os/conchy-system) · [Xiaomi TM2424](xiaomi/tm2424.kdl) · [MacBook Pro](apple/macbookpro.kdl)

Выполните `conchy-system device-profile`, чтобы увидеть данные DMI и выбранный профиль. Команда не применяет настройки.

Каталог содержит декларативные KDL-профили оборудования для конкретных моделей ноутбуков и ПК.
`conchy-system apply` автоматически подбирает подходящий профиль по данным DMI (`/sys/class/dmi/id`)
и применяет его поверх базовых настроек (`/usr/share/conchy/system/*.kdl`), но ниже локальных
переопределений администратора (`/etc/conchy/system.d/*.kdl`).

## Структура каталогов

```text
device-profiles/
└── <vendor>/
    └── <product>.kdl
```

Имена `<vendor>` и `<product>` нормализуются в нижний регистр с дефисами (например,
`Apple Inc.` → `apple`, `MacBookPro16,1` → `macbookpro16-1` с откатом на семейство `macbookpro`).

Порядок поиска профиля для устройства:
1. `<vendor>/<product_name>.kdl` (точное совпадение модели, например `apple/macbookpro16-1.kdl`)
2. `<vendor>/<product_prefix>.kdl` (совпадение семейства, например `apple/macbookpro.kdl`)
3. `<vendor>/<product_family>.kdl` (по `product_family` из DMI)
4. `<vendor>/<board_name>.kdl` (по `board_name` из DMI)
5. `<vendor>/default.kdl` (общий профиль производителя)

## Как добавить профиль для своего устройства (PR)

1. Сгенерируйте черновик профиля командой:
   ```sh
   conchy-doctor device-profile
   ```
2. Сохраните результат в `device-profiles/<vendor>/<product>.kdl` и добавьте проверенные
   параметры ядра, режим сна, quirks звука/тачпада или лимит заряда батареи.
3. Проверьте применение в песочнице без изменения хоста:
   ```sh
   conchy-system --root /tmp/test-root --device-profiles-dir ./device-profiles apply --dry-run
   ```
4. Откройте Pull Request в репозиторий `conchy-os`.
