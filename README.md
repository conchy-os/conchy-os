<h1 align="center">Conchy OS</h1>

<p align="center"><strong>Дистрибутив на базе Void Linux с прокручиваемым рабочим столом Wayland.</strong></p>
<p align="center">
  <a href="#как-попробовать">Как попробовать</a> ·
  <a href="#приложения">Приложения</a> ·
  <a href="docs/ARCHITECTURE.md">Архитектура</a> ·
  <a href="ROADMAP.md">Дорожная карта</a> ·
  <a href="https://github.com/conchy-os">English</a>
</p>

![Меню приложений Conchy Shell на фоне маяка Beacon](docs/media/launcher.jpg)

Откройте папку с фотографиями, выберите снимок и разверните его в соседней колонке. Файловый менеджер останется на своём месте. Если окнам станет тесно, прокрутите рабочий стол в сторону. Для другой задачи переключитесь на рабочее пространство выше или ниже.

[Conchy WM](https://github.com/conchy-os/conchy-wm) управляет окнами, а [Conchy Shell](https://github.com/conchy-os/conchy-shell) объединяет панель, док и поиск. Откройте меню и введите `;`, чтобы увидеть команды. Попробуйте `;wp` для выбора обоев, `;cfg` для настроек или `;pkg` для обновлений.

![Прокрутка между папкой с миниатюрами в Files и снимком в View](https://raw.githubusercontent.com/conchy-os/conchy-wm/main/docs/media/scroll.gif)

## Как попробовать

**С готовым ISO** переходите к [запуску в QEMU](#запуск-в-qemu). Наличие образов и контрольных сумм можно проверить в [Releases](https://github.com/conchy-os/conchy-os/releases). Если там нет пары `.iso` и `.sha256`, соберите образ из исходников. Ход ночных сборок виден в [Actions](https://github.com/conchy-os/conchy-os/actions/workflows/iso.yml).

### Сборка ISO

На Linux x86_64 нужны Git, Docker и поддержка loop-устройств. [Скрипт сборки](scripts/build-iso.sh) запускает привилегированный контейнер и монтирует в него родительский каталог проекта. Используйте отдельную рабочую папку. Из репозитория пакетов понадобится публичный ключ XBPS.

```bash
mkdir conchy-build && cd conchy-build
git clone --depth 1 https://github.com/conchy-os/conchy-os.git
git clone --depth 1 --filter=blob:none --sparse https://github.com/conchy-os/conchy-packages.git
git -C conchy-packages sparse-checkout set keys
cd conchy-os
./scripts/build-iso.sh --docker --key ../conchy-packages/keys/fa:cb:fa:60:8a:f7:1a:41:91:e1:98:d2:cc:ec:a9:ef.plist
(cd out && sha256sum -c conchy-*.iso.sha256)
```

В `out/` появятся образ `conchy-YYYY.MM.DD-x86_64.iso` и контрольная сумма. Для локального репозитория пакетов используйте `--repo` и соответствующий `--key`.

### Запуск в QEMU

Из корня этого репозитория укажите путь к одному ISO. Для первого знакомства запустите машину без виртуального диска и выберите **Try Conchy OS Live (Just Try)** в меню загрузки.

```bash
./scripts/run-vm.sh --no-disk --gpu soft out/conchy-*.iso
```

По умолчанию [run-vm.sh](scripts/run-vm.sh) использует KVM, UEFI с OVMF, 4 виртуальных процессора и 4 ГиБ памяти. Для ускорения графики можно выбрать `--gpu virgl` или `--gpu venus`, для Legacy BIOS — `--bios`. Подробности есть в [руководстве по рендерингу](docs/SOFTWARE_RENDERING.md).

[Мастер установки](https://github.com/conchy-os/conchy-install) запускается отдельно. Для его проверки подключите пустой виртуальный диск. Перед подтверждением разметки проверьте выбранное устройство — установка может удалить данные.

### Запуск композитора в окне

Клонируйте [Conchy WM](https://github.com/conchy-os/conchy-wm#build) и [форк Smithay](https://github.com/conchy-os/smithay) в соседние с этим репозиторием каталоги. Соберите Conchy WM по инструкции в его README. [Сценарий](scripts/run-nested.sh) ищет локальные бинарники в соседних каталогах или в `$CONCHY_WORKSPACE`. [Тестовая конфигурация](scripts/nested-config.kdl) также вызывает Ghostty, Hyprpaper и Conchy Shell. Команда ниже создаёт для запуска отдельную шину D-Bus.

```bash
dbus-run-session -- ./scripts/run-nested.sh
```

| Клавиши во вложенном окне | Действие |
| --- | --- |
| `Alt+Enter` или `Alt+T` | Открыть Ghostty |
| `Alt+D` / `Alt+I` | Меню приложений / центр управления |
| `Alt+H` / `Alt+L` | Перейти в соседнюю колонку |
| `Alt+Shift+H` / `Alt+Shift+L` | Переместить колонку |
| `Alt+Tab` или `Alt+O` | Показать обзор рабочих пространств |
| `Alt+M` / `Alt+Q` | Свернуть / закрыть окно |
| `Alt+Shift+E` | Выйти из вложенного сеанса |

## Приложения

| [Files](https://github.com/conchy-os/conchy-files) · папки и занятое место | [Draw](https://github.com/conchy-os/conchy-draw) · схемы и рисунки |
| --- | --- |
| [![Миниатюры и карта занятого места](https://raw.githubusercontent.com/conchy-os/conchy-files/main/docs/media/files.jpg)](https://github.com/conchy-os/conchy-files) | [![Редактирование схемы в Draw](https://raw.githubusercontent.com/conchy-os/conchy-draw/main/docs/media/draw.jpg)](https://github.com/conchy-os/conchy-draw) |
| [**View**](https://github.com/conchy-os/conchy-view) · фотографии и RAW | [**Play**](https://github.com/conchy-os/conchy-play) · видео и субтитры |
| [![Изображение Koi в View](https://raw.githubusercontent.com/conchy-os/conchy-view/main/docs/media/view.jpg)](https://github.com/conchy-os/conchy-view) | [![Сцена Meridian в Play](https://raw.githubusercontent.com/conchy-os/conchy-play/main/docs/media/play.jpg)](https://github.com/conchy-os/conchy-play) |

Для скриншотов и разметки есть [Shot](https://github.com/conchy-os/conchy-shot), для записи экрана — [Rec](https://github.com/conchy-os/conchy-rec). [Wallpaper](https://github.com/conchy-os/conchy-wallpaper) оживляет иллюстрации по сценариям KDL. [Расширение Firefox](https://github.com/conchy-os/conchy-firefox) переносит палитру рабочего стола на новую вкладку.

## Как устроена система

Основа — **Void Linux x86_64 с glibc**, runit и XBPS. Собственные компоненты на Rust живут в отдельных репозиториях. [Сеанс](https://github.com/conchy-os/conchy-session) запускает службы, [Config](https://github.com/conchy-os/conchy-config) отслеживает изменения KDL, а [портал](https://github.com/conchy-os/conchy-portal) даёт приложениям доступ к выбору файлов и демонстрации экрана.

Conchy OS обновляется непрерывно. Пакеты и образы отмечены датой сборки. Перед обновлением можно посмотреть [объявления](news/README.md) и список доступных пакетов.

```bash
conchy-update --news
conchy-update --check
```

| Что вас интересует | Где читать |
| --- | --- |
| Сеанс, процессы и IPC | [Архитектура](docs/ARCHITECTURE.md) · [Все компоненты](https://github.com/conchy-os) |
| Пакеты, настройки и миграции | [Доставка обновлений](docs/DELIVERY.md) · [Шаблоны XBPS](https://github.com/conchy-os/conchy-packages) · [Состояние системы](https://github.com/conchy-os/conchy-system) |
| Восстановление и загрузка | [Btrfs, Snapper и Limine](docs/SNAPSHOTS_AND_HIBERNATION.md) · [TPM2 и Secure Boot](docs/TPM2_AND_SECURE_BOOT.md) |
| Ноутбуки и дисплеи | [Профили устройств](device-profiles/README.md) · [Масштаб Firefox](docs/FIREFOX_SCALING.md) |
| Разработка | [Задачи](roadmap.json) · [Работа с картой](ROADMAP.md) · [Локальные сборки](https://github.com/conchy-os/conchy-dev) |

Нашли ошибку? Запустите [`conchy-doctor`](https://github.com/conchy-os/conchy-doctor), проверьте отчёт на личные данные и приложите к [обращению](https://github.com/conchy-os/conchy-os/issues) шаги воспроизведения. Укажите, где проявилась проблема — на установленной системе, в Live-режиме или в виртуальной машине.
