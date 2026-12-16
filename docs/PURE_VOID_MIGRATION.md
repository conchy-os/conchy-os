# Переход с Conchy OS на чистый Void Linux (и смена окружения рабочего стола)

Conchy OS построена поверх стандартного **Void Linux (glibc / runit)** без форка базовых системных пакетов. Пакетная иерархия намеренно разделена на независимые слои, поэтому окружение рабочего стола Conchy DE можно удалить в любой момент без поломки системной базы, сети, звука, загрузчика или Btrfs-снапшотов.

---

## 1. Трёхслойная архитектура пакетов

```text
base-system (чистый Void Linux: ядро, runit, eudev, glibc, базовые утилиты)
   │
   ▼
conchy-base (системный фундамент Void + системные утилиты Conchy)
   ├── Void plumbing: dbus, elogind, polkit, seatd, NetworkManager, chrony,
   │                  pipewire, wireplumber, mesa-dri, sof-firmware, tpm2-tools, sbctl
   ├── Системные инструменты: conchy-system (10-conchy-base.kdl), conchy-snap-boot,
   │                          conchy-pkg, conchy-doctor
   └── Репозиторий: /etc/xbps.d/10-conchy.conf
   │
   ▼
conchy-de (графическая оболочка Conchy DE — полностью съёмный слой)
   ├── Дисплей-менеджер и сессия: greetd, conchy-session, conchy-greet, conchy-config
   ├── Композитор и оболочка: conchy-wm, conchy-shell, conchy-lock, conchy-idle,
   │                          xdg-desktop-portal-conchy
   ├── Сетевой прокси: conchy-vpnx, mihomo
   └── Декларативный конфиг greetd: /usr/share/conchy/system/20-conchy-de.kdl
   │
   ▼
conchy-desktop (полная сборка рабочего стола)
   ├── Зависит от: conchy-base + conchy-de
   └── Приложения, порталы, темы, шрифты: conchy-files, conchy-shot, conchy-dev,
       alacritty, wl-clipboard, xdg-desktop-portal, dconf, gvfs, шрифты и иконки
```

### Почему удаление `conchy-de` безопасно
- `conchy-base` зависит от `base-system` и всей системной обвязки (`dbus`, `elogind`, `polkit`, `seatd`, `NetworkManager`, `chrony`, `pipewire`, `wireplumber`, `sof-firmware`, `mesa-dri`), но **не зависит** ни от `greetd`, ни от одного пакета Conchy DE.
- `conchy-de` владеет файлом `/usr/share/conchy/system/20-conchy-de.kdl` (конфигурация `greetd` и пользователя `_greeter`). При удалении `conchy-de` этот файл удаляется, а `10-conchy-base.kdl` (из `conchy-system`) остаётся нетронутым.
- Переменная `XDG_CURRENT_DESKTOP=conchy` выставляется динамически процессом `conchy-session` и не прописана глобально в `/etc/skel/.config/environment.d/10-conchy.conf`, поэтому другие Wayland-композиторы (Hyprland, Niri, Sway, KDE Plasma) не получают чужие переменные окружения.

---

## 2. Вариант A: удалить Conchy DE, но оставить системную базу `conchy-base`

Подходит, если вы хотите использовать **Hyprland / Niri / Sway / KDE Plasma**, сохранив автоматические Btrfs-снапшоты в Limine (`conchy-snap-boot`), авторазблокировку LUKS2 через TPM2 (`conchy-tpm2` в составе `conchy-system`), `conchy-pkg` и `conchy-doctor`.

### Шаг 1. Закрепите `conchy-base` как вручную установленный пакет

```bash
sudo xbps-pkgdb -m manual base-system conchy-base
```

### Шаг 2. Удалите `conchy-desktop` и `conchy-de`

```bash
sudo xbps-remove -R conchy-desktop conchy-de
```

Если `greetd` был запущен через runit, отключите службу (или оставьте, если планируете использовать `greetd` с `tuigreet`/другим композитором):

```bash
sudo rm -f /var/service/greetd
```

### Шаг 3. Установите нужное окружение рабочего стола

#### Sway (Wayland)
```bash
sudo xbps-install -S sway swaybg swaylock swayidle waybar wofi foot \
  xdg-desktop-portal-wlr xdg-desktop-portal-gtk
```

#### Niri (Wayland)
```bash
sudo xbps-install -S niri fuzzel waybar mako foot \
  xdg-desktop-portal-gnome xdg-desktop-portal-gtk
```

#### Hyprland (Wayland)
```bash
sudo xbps-install -S hyprland hyprpaper hyprlock hypridle waybar wofi kitty \
  xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
```
*(Примечание: если пакет `hyprland` отсутствует в основном репозитории Void, используйте официальный шаблон/сторонний репозиторий Void для Hyprland.)*

#### KDE Plasma (Wayland)
```bash
sudo xbps-install -S kde5 kde5-baseapps sddm
sudo ln -s /etc/sv/sddm /var/service/
```

Для Sway / Niri / Hyprland можно либо запускать композитор из TTY (`dbus-run-session sway` / `niri-session` / `Hyprland`), либо поставить дисплей-менеджер (`greetd` + `tuigreet`, `ly` или `sddm`).

---

## 3. Вариант B: полный переход на 100% чистый Void Linux (без пакетов Conchy)

Подходит, если вы хотите удалить **все** пакеты `conchy-*`, включая `conchy-snap-boot`, `conchy-system` (dracut-модуль `90conchy-tpm2`), `conchy-pkg`, `conchy-doctor` и репозиторий Conchy.

### Шаг 1. Закрепите базовые пакеты Void Linux как вручную установленные

```bash
sudo xbps-pkgdb -m manual \
  base-system dbus elogind polkit seatd NetworkManager chrony \
  pipewire wireplumber wireplumber-elogind alsa-pipewire \
  vulkan-loader mesa-dri sof-firmware \
  btrfs-progs cryptsetup e2fsprogs dosfstools efibootmgr limine \
  tpm2-tools sbctl dracut sudo
```

### Шаг 2. Удалите все метапакеты и компоненты Conchy

```bash
sudo xbps-remove -R conchy-desktop conchy-de conchy-base
sudo xbps-remove -o
```

Проверьте, что не осталось пакетов Conchy:

```bash
xbps-query -l | grep conchy || echo "Чистый Void Linux: пакетов conchy-* нет"
```

### Шаг 3. Удалите репозиторий и ключ Conchy (опционально)

```bash
sudo rm -f /etc/xbps.d/10-conchy.conf
sudo rm -f /var/db/xbps/keys/fa:cb:fa:60:8a:f7:1a:41:91:e1:98:d2:cc:ec:a9:ef.plist
sudo xbps-install -S
```

### Шаг 4. Проверьте загрузчик и initramfs после удаления `conchy-system` / `conchy-snap-boot`

Если ранее использовалась авторазблокировка LUKS2 через TPM2 (`90conchy-tpm2`), после удаления `conchy-system` пересоберите initramfs — система вернётся к стандартному запросу парольной фразы LUKS2 при загрузке:

```bash
sudo xbps-reconfigure -f linux$(uname -r | awk -F. '{print $1"."$2}')
```

Стандартный загрузчик Limine и Btrfs-подтома (`@`, `@home`, `@snapshots`) продолжат работать как на обычной установке Void Linux. После этого можно установить любое окружение рабочего стола (см. шаг 3 из варианта A).

---

## 4. Проверка после миграции

1. Проверьте активные службы runit:
   ```bash
   sudo sv status /var/service/*
   ```
   Ожидаются запущенные `dbus`, `polkitd`, `seatd`, `NetworkManager`, `chronyd` (и ваш выбранный дисплей-менеджер, если он используется).
2. Проверьте, что в `~/.config/environment.d/` не осталось устаревшей строки `XDG_CURRENT_DESKTOP=conchy`:
   ```bash
   grep -rn 'XDG_CURRENT_DESKTOP' ~/.config/environment.d/ /etc/environment 2>/dev/null || true
   ```
3. Проверьте целостность базы пакетов XBPS:
   ```bash
   sudo xbps-pkgdb -a
   ```
