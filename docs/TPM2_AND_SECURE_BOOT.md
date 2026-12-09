# Автоматическая разблокировка через TPM2 + PIN, UEFI Secure Boot и быстрый `dracut`

Документ фиксирует исследование и реализацию задачи `3.5.3` («Автоматическая разблокировка через TPM2 и Secure Boot») для целевого стека **Void Linux (`glibc` / `runit` / `xbps`) + Limine + Btrfs + LUKS2**.

---

## 1. Выбор initramfs: почему оптимизированный `dracut`, а не `booster`

В официальных репозиториях Void Linux доступны все четыре популярных генератора initramfs (`xbps-alternatives -g initramfs`):

| Генератор (версия в Void) | Размер образа | Пересборка при обновлении ядра | Время initrd на NVMe | LUKS2 + Btrfs + `resume_offset` | RO-снапшоты (`overlayfs`) | TPM2 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`dracut` (`112`)** | ~15–25 МБ (с тюнингом) | ~10–20 с | ~400–600 мс | Да | **Да** (`70overlayfs`, `rd.overlay=1`) | Модуль `90conchy-tpm2` (`tpm2-tools`) |
| **`booster` (`0.13`, Go)** | ~4–15 МБ | ~1–2 с | ~150–300 мс | Да | **Нет** (`overlayfs` на корне отсутствует) | Нативно (`clevis` и `systemd-tpm2`) |
| **`mkinitcpio` (`41`)** | ~15–35 МБ | ~8–15 с | ~300–500 мс | Да | Через сторонний хук | Нет готового non-systemd TPM2+PIN |
| **`tinyramfs` (`0.3.0`)** | ~2–5 МБ | ~1–2 с | ~150–250 мс | Базово | Нет | Нет |

**Принятое решение:** остаться на **`dracut`** (чтобы сохранить нативную загрузку read-only снимков Btrfs через `rd.overlay=1` в `conchy-snap-boot`), но включить оптимизации в `/etc/dracut.conf.d/10-conchy-resume.conf`:

```ini
hostonly="yes"
hostonly_cmdline="no"
compress="zstd"
omit_dracutmodules+=" network network-legacy nfs cifs iscsi fcoe fcoe-uefi plymouth "
add_dracutmodules+=" btrfs resume crypt dm overlayfs conchy-tpm2 "
```

Это уменьшает размер initramfs и сокращает разрыв с `booster` на этапе ранней загрузки до ~0.2–0.5 с на NVMe без отказа от RO-снапшотов.

---

## 2. TPM2 + пользовательский PIN без `systemd-cryptenroll`

### Почему не `clevis`
В `clevis` слово *pin* означает «плагин» (`tpm2`, `tang`, `sss`), а не пользовательский PIN-код: `clevis luks bind ... tpm2 '{}'` выполняет только авторазблокировку по PCR без ввода PIN.

### Архитектура `conchy-system tpm` + модуль `dracut` `90conchy-tpm2`
1. **Запечатывание ключа (`conchy-system tpm enroll`):**
   - Генерируется случайный 256-битный ключ LUKS2 (64 hex-символа) и 16-байтовая соль.
   - Из пользовательского PIN и соли вычисляется `authValue` через **PBKDF2-HMAC-SHA256** (10 000 итераций).
   - В иерархии `owner` создаётся быстрый ECC NIST-P256 SRK (`tpm2_createprimary -C o -G ecc`).
   - Через trial-сессию собирается составная политика **`PolicyPCR(sha256:7)` + `PolicyAuthValue`**.
   - Ключ запечатывается командой `tpm2_create` с атрибутами **`fixedtpm|fixedparent|adminwithpolicy`** (без `userwithauth` — это гарантирует, что разблокировка по одному только PIN в обход проверки PCR невозможна, а аппаратный счётчик `DA lockout` чипа TPM защищает от перебора PIN).
   - Ключ добавляется в отдельный слот LUKS2 (`cryptsetup luksAddKey`), а запечатанные `tpm2_pub`, `tpm2_priv`, соль, банк и список PCR записываются в заголовок LUKS2 в виде JSON-токена типа **`conchy-tpm2`** (`cryptsetup token import`).
2. **Разблокировка при загрузке (`90conchy-tpm2`):**
   - Модуль `/usr/lib/dracut/modules.d/90conchy-tpm2/` написан на чистом POSIX `sh` (совместим с `dash` в Void) и явно включает `libtss2-tcti-device.so*` и `libtss2-tctildr.so*` (которые `tpm2-tools` подгружает через `dlopen`).
   - Хук `initqueue/settled` (`10-conchy-tpm2-unlock.sh`) запускается **до** стандартного `cryptroot-ask`, проверяет наличие `/dev/tpmrm0` и токена `conchy-tpm2`, запрашивает PIN (до 3 попыток) и вызывает `conchy-system tpm unseal --device ... --unlock-name cryptroot`.
   - При пустом вводе (Enter), 3 неверных попытках или расхождении PCR управление мгновенно передаётся стандартному `cryptroot-ask` для ввода резервной парольной фразы LUKS2.

---

## 3. UEFI Secure Boot с Limine (`limine 12.11.3` + `sbctl 0.18`)

При `protocol: linux` Limine загружает ядро напрямую, не передавая его прошивке UEFI, поэтому подписывать `vmlinuz` через `sbctl` бессмысленно. Вместо этого используется встроенная цепочка целостности Limine:

1. **Подпись загрузчика:** `BOOTX64.EFI` (в `/boot/EFI/BOOT/` и `/boot/EFI/limine/`) подписывается ключом `sbctl` (`sbctl create-keys`, `sbctl enroll-keys --microsoft` в UEFI Setup Mode). Флаг `--microsoft` сохраняет совместимость с Windows и Option ROM видеокарт/NVMe.
2. **Хеширование файлов в `limine.conf`:** `conchy-snap-boot` (при включённом `/etc/conchy/secureboot.conf` или флаге `--secure-boot`) дописывает 128-символьный **BLAKE2b-512** хеш (`#<hash>`) ко всем `path:` и `module_path:` — как основной записи `/Conchy OS`, так и всем снимкам `/+Snapshots`.
3. **Вшивание хеша конфига и подпись:** `conchy-snap-boot` копирует чистый `/usr/share/limine/BOOTX64.EFI`, вызывает `limine enroll-config <BOOTX64.EFI> <blake2b(limine.conf)>` и подписывает бинарник командой `sbctl sign`.
4. **Защита от подмены `cmdline`:** при активном Secure Boot и вшитом хеше конфига Limine принудительно включает `hash_mismatch_panic=yes`, отключает редактор меню и UEFI Shell, а также включает `measured_boot=yes` (PCR 8/9).

### Почему привязка TPM2 идёт именно к **PCR 7**
Так как `BOOTX64.EFI` пересобирается при каждом обновлении ядра или снапшота (`limine enroll-config`), привязка к **PCR 4** (хеш загрузчика) или **PCR 9** (сырые байты `limine.conf`/ядра) ломала бы TPM2 при каждом обновлении.

**PCR 7** (состояние и ключи UEFI Secure Boot) стабилен при обновлениях ядра, снапшотах и даже обновлениях BIOS, а целостность `limine.conf`, ядра, initramfs и `cmdline` полностью гарантирована подписью `BOOTX64.EFI` и BLAKE2b-хешами Limine.

---

## 4. Использование и команды

### При установке (`conchy-install`)
В TUI (шаг 3 «Btrfs, LUKS2, TPM2+PIN & Secure Boot») или в `--answers answers.json`:
```json
{
  "encrypt_luks": true,
  "luks_passphrase": "...",
  "enable_tpm2": true,
  "tpm2_pin": "123456",
  "tpm2_pcrs": "7",
  "enable_secure_boot": true,
  "secure_boot_microsoft_keys": true
}
```
- Если UEFI уже в **Setup Mode**, `conchy-install` автоматически создаёт и регистрирует ключи `sbctl` (с `--microsoft`), хеширует `limine.conf` и подписывает `BOOTX64.EFI`.
- Поскольку во время установки с Live ISO Secure Boot ещё не активен (`SecureBoot=0`), после первой перезагрузки под активным Secure Boot (`SecureBoot=1`) нужно один раз ввести резервный пароль LUKS2 и привязать TPM2+PIN к боевому значению PCR 7:
  ```bash
  sudo conchy-system tpm enroll --device /dev/nvme0n1p2 --pcrs 7
  ```

### Включение на уже установленной системе
```bash
# 1. Перевести UEFI BIOS в Secure Boot Setup Mode (Clear/Reset Keys), затем:
sudo conchy-system secureboot enroll

# 2. Перезагрузиться, убедиться что Secure Boot активен:
conchy-system secureboot status

# 3. Привязать TPM2 + PIN к PCR 7 и пересобрать initramfs:
sudo conchy-system tpm enroll --device /dev/nvme0n1p2 --pcrs 7
sudo xbps-reconfigure -f linux
sudo conchy-snap-boot sync --secure-boot
```

### Проверка и диагностика
```bash
conchy-system secureboot status --json
conchy-system tpm status --device /dev/nvme0n1p2 --json
sudo conchy-system tpm wipe --device /dev/nvme0n1p2
```

---

## 5. Воспроизводимая проверка в QEMU (OVMF Secure Boot + `swtpm`)

Для автоматического E2E-теста добавлены флаги `--secure-boot`, `--ovmf-vars`, `--tpm-sock` в [`scripts/run-vm.sh`](../scripts/run-vm.sh) и сквозной тест [`scripts/test-tpm2-secureboot-vm.sh`](../scripts/test-tpm2-secureboot-vm.sh):

```bash
./scripts/test-tpm2-secureboot-vm.sh out/conchy-YYYY.MM.DD-x86_64.iso
```

Скрипт проверяет все три фазы на реальных OVMF Secure Boot и `swtpm`:
1. Установка из Live ISO с LUKS2 + Secure Boot (`sbctl enroll-keys --microsoft` + `limine enroll-config` + `sbctl sign`).
2. Загрузка #1 с диска под активным Secure Boot (`SecureBoot=1`, `SetupMode=0`) и привязка TPM2+PIN к PCR 7.
3. Загрузка #2 под активным Secure Boot: отказ на неверный PIN (`000000`) → успешная разблокировка `cryptroot` по верному PIN (`123456`) через `90conchy-tpm2`.

---

## 6. Совместимость Live ISO с Ventoy и Secure Boot

В [`scripts/build-iso.sh`](../scripts/build-iso.sh) автоматически применяются два патча к `void-mklive` перед сборкой ISO:
1. **`grub-mkstandalone --disable-shim-lock`**: отключает требование UEFI-протокола `shim_lock` в GRUB 2.12 внутри `efiboot.img`. Это устраняет ошибку `error: shim_lock protocol not found / error: you need to load the kernel first` при загрузке Live ISO через Ventoy с включённым Secure Boot (после регистрации ключа Ventoy MOK).
2. **Адаптация `grub/grub.cfg` под Ventoy GRUB2 mode**: пропуск `insmod usbms`/`usb_keyboard` при наличии `$ventoy_version` и fallback `voidlive="${root}"`.

