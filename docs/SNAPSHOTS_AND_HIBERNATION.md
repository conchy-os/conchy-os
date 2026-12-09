# Снапшоты Btrfs (Snapper + Limine) и гибернация на Void Linux

Документ фиксирует результаты исследований по задачам `4.1.1` («Разметка btrfs и snapper по умолчанию»), `4.1.3` («Загрузка из снимка через Limine») и `2.4.3` («Гибернация на btrfs и сон с переходом в гибернацию») для целевого стека **Void Linux (`glibc` / `runit` / `xbps`)**.

---

## 1. Разметка Btrfs и схема подтомов (`3.5.1`, `4.1.1`)

На системном разделе Btrfs (поверх GPT или внутри контейнера `LUKS2` `cryptroot`) создаётся плоская схема подтомов верхнего уровня (`subvolid=5`):

| Подтом | Точка монтирования | Опции монтирования | Назначение и снапшоты |
| :--- | :--- | :--- | :--- |
| `@` | `/` | `rw,noatime,compress=zstd:3,space_cache=v2,subvol=@` | Корень ОС; снимается `snapper` (`root`). |
| `@home` | `/home` | `rw,noatime,compress=zstd:3,space_cache=v2,subvol=@home` | Домашние каталоги; отдельный конфиг `home` включается опционально в `conchy-install`. |
| `@snapshots` | `/.snapshots` | `rw,noatime,compress=zstd:3,space_cache=v2,subvol=@snapshots` | Хранилище снимков `snapper` (`/.snapshots/<N>/snapshot`). |
| `@var_log` | `/var/log` | `rw,noatime,compress=zstd:3,space_cache=v2,subvol=@var_log` | Журналы (`/var/log`) не теряются при откате `@`. |
| `@var_cache` | `/var/cache` | `rw,noatime,compress=zstd:3,space_cache=v2,subvol=@var_cache` | Кеш `xbps` и пакетов исключён из снимков. |
| `@swap` | `/swap` | `rw,noatime,subvol=@swap` | Каталог с `nocow` (`chattr +C`) для swap-файла гибернации. |

Отдельный EFI System Partition (`FAT32`, от `1 GiB`, точка монтирования `/boot`) хранит загрузчик Limine (`/boot/EFI/BOOT/BOOTX64.EFI`, `/boot/EFI/limine/BOOTX64.EFI`), активное ядро/initramfs и синхронизированные ядра снимков (`conchy-snap-boot`), поскольку Limine не читает файлы напрямую из подтомов Btrfs.

---

## 2. Snapper на Void Linux без systemd (`4.1.1`)

Проверка пакета `snapper` в контейнере Void Linux показала следующую нативную обвязку без `systemd`:

1. **`runit`-сервис `snapperd`**: `/etc/sv/snapperd/run` запускает `/usr/bin/snapperd` для D-Bus-интерфейса `org.opensuse.Snapper`.
2. **Ежечасный сценарий `/etc/cron.hourly/snapper`**:
   - Читает `/etc/conf.d/snapper` (переменная `SNAPPER_CONFIGS="root"` или `"root home"`).
   - Для каждого конфига `/etc/snapper/configs/<CONFIG>` при `TIMELINE_CREATE="yes"` создаёт снимок `--cleanup-algorithm="timeline"`.
   - Выполняет алгоритмы очистки `number`, `timeline` и `empty-pre-post` при соответствующих флагах `="yes"`.
3. **Запуск расписания без `systemd` (`snooze`)**:
   - На Void Linux пакет `snooze` поставляет сервис `/etc/sv/snooze-hourly/run` (`snooze -H \* -s 1h ... run-parts --lsbsysinit /etc/cron.hourly`).
   - Включение служб `snapperd` и `snooze-hourly` через `conchy-system` (`runit`) даёт автоматические ежечасные снимки и их ротацию из коробки.
4. **Рекомендуемые лимиты для `/etc/snapper/configs/root`**:
   - `SUBVOLUME="/"` (при смонтированном `@snapshots` в `/.snapshots`).
   - `TIMELINE_CREATE="yes"`, `TIMELINE_CLEANUP="yes"`, `TIMELINE_MIN_AGE="3600"`, `TIMELINE_LIMIT_HOURLY="6"`, `TIMELINE_LIMIT_DAILY="7"`, `TIMELINE_LIMIT_WEEKLY="2"`, `TIMELINE_LIMIT_MONTHLY="0"`, `TIMELINE_LIMIT_YEARLY="0"`.
   - `NUMBER_CLEANUP="yes"`, `NUMBER_MIN_AGE="3600"`, `NUMBER_LIMIT="30"`, `NUMBER_LIMIT_IMPORTANT="10"`.
   - `EMPTY_PRE_POST_CLEANUP="yes"`, `SPACE_LIMIT="0.5"`, `FREE_LIMIT="0.2"`.
5. **Интеграция с обновлениями (`4.1.2`)**: `xbps` не имеет транзакционных хуков уровня `pacman` (`snap-pac`), поэтому пару снимков `pre`/`post` создаёт `conchy-update` (и `conchy-dev build`). Запуск голого `xbps-install -Su` напрямую снимков не делает — это зафиксировано в [`DELIVERY.md`](DELIVERY.md).

---

## 3. Загрузка из снимка через Limine (`4.1.3`)

- Void Linux поставляет актуальный Limine (`12.11.3`) в пакете `limine` (`/usr/share/limine/BOOTX64.EFI`, `/usr/share/doc/limine/CONFIG.md`).
- Конфигурация `/boot/limine.conf` использует протокол `protocol: linux`, пути `path: boot():/...`, `module_path: boot():/...` и `cmdline: ...`.
- Для загрузки **read-only снимка** `@snapshots/<N>/snapshot` без поломки системных служб в Void:
  - Используется встроенный модуль `dracut` **`70overlayfs`** (`/usr/lib/dracut/modules.d/70overlayfs/`), активируемый параметром `rd.overlay=1` (монтирует `tmpfs` `upperdir` поверх `NEWROOT`).
  - Запись в `limine.conf`:
    `cmdline: ... rootflags=subvol=@snapshots/<N>/snapshot rd.overlay=1 rw`
  - При старте системы компонент `conchy-snap-boot` анализирует `/proc/cmdline` и `/proc/mounts`: если корень смонтирован из `@snapshots/<N>/snapshot`, оболочка `conchy-shell` выводит баннер с предложением откатиться и перезагрузиться.
- **Корректный откат при плоской схеме `@` + `rootflags=subvol=@`**: стандартная команда `snapper rollback` меняет `btrfs default subvolume`, чего недостаточно, если `fstab` и `limine.conf` явно указывают `subvol=@`. Поэтому `conchy-pkg-helper snapshot-rollback <N>`:
  1. Создаёт страховочный pre-снимок текущего состояния.
  2. На верхнем уровне Btrfs (`subvolid=5`) заменяет старый `@` (через переименование/удаление) новым read-write снимком из `@snapshots/<N>/snapshot` и гарантирует наличие директорий точек монтирования (`.snapshots`, `home`, `var/log`, `var/cache`, `swap`).
  3. Синхронизирует ядро/initramfs в ESP и обновляет `/boot/limine.conf` через `conchy-snap-boot`.
- **Защита ESP от переполнения**: `conchy-snap-boot` хранит ядра и initramfs снимков дедуплицированно по версии ядра в `/boot/conchy-kernels/<kver>/` и контролирует свободное место на ESP (`/boot`), удаляя самые старые загрузочные пункты снимков до записи новых, если свободный резерв ниже порога.

---

## 4. Гибернация на Btrfs, LUKS2 и сон с переходом в гибернацию (`2.4.3`)

1. **Swap-файл в подтоме `@swap`**:
   - Каталог `/swap` создаётся с `chattr +C` (`nodatacow`), внутри создаётся swap-файл размером не меньше объёма ОЗУ командой `btrfs filesystem mkswapfile --size <RAM_MiB>m /swap/swapfile`, затем `swapon` и запись в `/etc/fstab` (`/swap/swapfile none swap defaults 0 0`).
   - Смещение физического экстента вычисляется командой `btrfs inspect-internal map-swapfile -r /swap/swapfile`.
2. **`dracut` и параметры ядра**:
   - В `/etc/dracut.conf.d/10-conchy-resume.conf` включаются модули `add_dracutmodules+=" btrfs resume crypt dm overlayfs "`.
   - Для открытой схемы без шифрования: `resume=UUID=<BTRFS_UUID> resume_offset=<OFFSET>`.
   - Для схемы с `LUKS2`: `rd.luks.uuid=<LUKS_UUID> rd.luks.name=<LUKS_UUID>=cryptroot root=/dev/mapper/cryptroot resume=/dev/mapper/cryptroot resume_offset=<OFFSET>`.
   - Скрипт `dracut` `74resume/resume.sh` в `pre-mount` ожидает `cryptroot` и записывает устройство в `/sys/power/resume`, а ядро применяет `resume_offset=` из `cmdline`.
3. **Реализация `suspend-then-hibernate` в `elogind` и `conchy-idle`**:
   - В Void Linux `elogind 252` (`loginctl --help` и `/etc/elogind/sleep.conf`) поддерживает `SuspendThenHibernate`, `AllowSuspendThenHibernate=yes` и `HibernateDelaySec=`.
   - `conchy-idle` проверяет метод `CanSuspendThenHibernate()` на `org.freedesktop.login1.Manager`: при `"yes"` вызывает `SuspendThenHibernate(false)`; если платформа или конфигурация `elogind` сообщает `"na"`/`"no"` при доступной гибернации, `conchy-idle` использует fallback через будильник `rtcwake -m no -s <delay>` перед `Suspend` и переход в `Hibernate` после пробуждения по таймеру.
