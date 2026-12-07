# Исследование программного рендеринга в Conchy OS (`mesa-vulkan-lavapipe` / `llvmpipe`)

Документ описывает результаты исследования работы графического стека Conchy OS без аппаратного GPU (QEMU `-display none` / `virtio-gpu` без 3D-ускорения, CI-окружения, ВМ и серверы без DRM render-нод), внесённые оптимизации и наблюдаемые ограничения.

## 1. Архитектура и ограничения Lavapipe / llvmpipe

По данным официальной документации Mesa ([llvmpipe](https://docs.mesa3d.org/drivers/llvmpipe.html), [Mesa environment variables](https://docs.mesa3d.org/envvars.html)):

- **Lavapipe (`lvp`)** реализует Vulkan поверх CPU-растеризатора **llvmpipe** с JIT-компиляцией шейдеров через LLVM и векторизацией (SSE/AVX/AVX2).
- В среде без `/dev/dri` в контейнере Void Linux с установленным пакетом `mesa-vulkan-lavapipe-26.2.8_1` (`VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json`) `vulkaninfo --summary` определяет:
  - `Vulkan Instance Version: 1.4.363`
  - Устройство: `llvmpipe (LLVM 22.1.8, 256 bits)` (`PHYSICAL_DEVICE_TYPE_CPU`)
  - `apiVersion = 1.4.354`, `driverVersion = 26.2.8`, `Mesa 26.2.8 (LLVM 22.1.8)`, `conformanceVersion = 1.3.1.1`
- Ключевые ограничения CPU-рендеринга для Wayland-композитора (`conchy-wm` / Smithay) и GPU-клиентов (`conchy-shell`, `conchy-files` / GPUI + `wgpu`):
  1. **Отсутствие аппаратной видеопамяти (VRAM) и zero-copy scanout** — копирование буферов между клиентом и композитором происходит через системную RAM.
  2. **Задержка холодного старта и компиляции шейдеров** — при первом запуске и первой отрисовке новых сцен LLVM JIT компилирует графические конвейеры на CPU, что вызывает заметный всплеск CPU и времени первого кадра (порядка `~1.0–2.1 с` на процесс).
  3. **Высокая стоимость полноэкранного blur и плавных анимаций** — многопроходное размытие фона и перерисовка 60+ FPS на CPU линейно нагружают ядра.
  4. **Потоки растеризации (`LP_NUM_THREADS`)** — по умолчанию llvmpipe использует доступные потоки CPU; на слабых ВМ (1–2 vCPU) тяжёлые сцены и анимации быстро насыщают все ядра.
  5. **Требование наличия ICD/драйверов** — при отсутствии и GPU-драйверов, и `mesa-vulkan-lavapipe` инициализация Vulkan/`wgpu` завершается ошибкой до появления первого окна.

## 2. Адаптации в компонентах Conchy OS

Для предсказуемой работы на `lavapipe` / `llvmpipe` в стек Conchy OS внесены следующие механизмы:

- **`conchy-config` (`gpu`)**: содержит определение программного Vulkan (`is_software_vulkan_expected`), используемое компонентами для выбора облегчённого режима.
- **`conchy-wm`**: при обнаружении программного рендеринга автоматически применяет настройки снижения нагрузки (`apply_software_renderer_tuning`: отключение размытия `blur.off = true` и анимаций `animations.off = true`), а также пропускает DRM leasing.
- **`conchy-shell` и `conchy-files`**: при обнаружении программного Vulkan (`Lavapipe`) переключают поверхности оболочки на непрозрачный фон (`WindowBackgroundAppearance::Opaque`), снижая стоимость композитинга.
- **Обработка сбоев инициализации GPU**: при невозможности открыть GPU-окно `conchy-shell` и `conchy-files` выводят графический диалог ошибки `conchy-lock --error-dialog` с рекомендацией проверить драйверы GPU или установить `mesa-vulkan-lavapipe`. Проверено в изолированном Wayland-запуске с принудительно отключёнными ICD/EGL: процесс логирует диагностику (`"Install mesa-vulkan-lavapipe for software rendering or check GPU drivers."`) и открывает окно `conchy-shell — Graphics Error`.
- **`conchy-doctor`**: проверяет доступность Vulkan/GPU (`gpu` check), фиксирует отсутствие Vulkan (`status: "fail"`, `"Vulkan is not available"`) и предупреждает о программном режиме.
- **Пакеты Void Linux (`conchy-base` / live ISO)**: `mesa-vulkan-lavapipe`, `mesa-dri` и `vulkan-loader` включаются по умолчанию, чтобы любой старт без GPU-ускорения сразу имел рабочий Lavapipe.

## 3. Замеры производительности в программном режиме

### Изолированный стенд на хосте (`LIBGL_ALWAYS_SOFTWARE=1`, `CONCHY_SOFTWARE_RENDER=1`, `llvmpipe LLVM 23.1.4`)

| Компонент / сценарий | Время до готовности | Потребление памяти (RSS) | Примечания |
| --- | --- | --- | --- |
| `conchy-wm` (старт Wayland-композитора) | `2060.0 ms` | `269.1 MiB` | `GL Renderer: "llvmpipe (LLVM 23.1.4, 256 bits)"` |
| `conchy-shell` (daemon + панель/док/рамка) | `1861.6 ms` | `358.6 MiB` | Режим `Opaque` для поверхностей; переключение Launcher: `1162.1 ms` |
| `conchy-files` (первый запуск окна) | `1660.3 ms` | `99.7 MiB` | Режим программного рендеринга без прозрачности/блюра |
| `conchy-lock --png` (рендер кадра) | `1749.0 ms` | — | Однократная генерация экрана блокировки |
| `conchy-greet --png` (рендер кадра) | `2053.8 ms` | — | Однократная генерация экрана входа |

### Нативный контейнер Void Linux (`mesa-vulkan-lavapipe 26.2.8_1`, `LLVM 22.1.8`)

| Сценарий | Результат | Примечания |
| --- | --- | --- |
| Чистая установка `conchy-desktop` | `212` пакетов установлены (`exit 0`) | Из локального подписанного репозитория `xbps-rindex` |
| `conchy-lock --png` | `354 ms` | Рендер кадра через `tiny-skia` / CPU |
| `conchy-greet --png` | `369 ms` | Рендер экрана входа без GPU |

### Живой ISO в QEMU/KVM (`conchy-2026.12.07-x86_64.iso`, OVMF UEFI, 4 vCPU, 4 GiB RAM)

- **`--gpu soft` (`virtio-vga`, без 3D-ускорения; `llvmpipe / Lavapipe LLVM 22.1.8`)**:
  - `conchy-wm`: загружает `/usr/share/conchy/defaults/wm.kdl`, логирует `"software renderer detected; disabling compositor blur and animations"` и поднимает выход `Virtual-1` (`1280x800@75Hz`, от старта композитора до `DRM compositor created` ~`12.3 s`).
  - `conchy-greet`: корректно отрисовывается в `--greeter`, реагирует на `Caps Lock` (индикатор `Caps Lock is on`, `CAPSLOCK_DIFF_RATIO=0.004134`), показывает `pam_authenticate: AUTH_ERR` на неверном пароле (`WRONGPASS_DIFF_RATIO=0.012803`) и после входа `conchy` запускает полную сессию `conchy-shell` (`1280x800`, 5% CPU / 14% RAM).
  - `conchy-doctor --json`: `8 ok · 2 warning(s) · 0 problem(s)` (`exit 0`; предупреждения только о программном `llvmpipe` и запуске диагностической команды вне графического seat при тесте из `ttyS0`).
- **`--gpu virgl` (`virtio-vga-gl`, `[drm] features: +virgl`, 1 scanout)**:
  - `conchy-wm`: инициализирует основной OpenGL/EGL-рендерер на `/dev/dri/renderD128` без перехода в `software renderer detected` и создаёт DRM-композитор на `Virtual-1`.
  - `conchy-doctor --json`: `wayland`, `portals` (`8/9`), `audio`, `dbus`, `config` (`8/8`), `components` (`12/12`) — `ok`. Проверка `gpu` продолжает выводить `warn` о `llvmpipe`, так как она проверяет Vulkan (`virtio-vga-gl` ускоряет OpenGL, а аппаратный Vulkan в QEMU даёт режим `--gpu venus`).

## 4. Рекомендации для ВМ и CI и известные ограничения

- **Минимальная конфигурация ВМ / QEMU без 3D-ускорения**:
  - `>= 2 vCPU` с поддержкой AVX2 (рекомендуется `4 vCPU` для более отзывчивого Launcher и перерисовки окон).
  - `>= 2 GiB RAM` для headless-тестов и загрузки минимальной сессии; `4 GiB RAM` рекомендуется для одновременной работы композитора, `conchy-shell`, `conchy-files` и браузерных/системных окон.
  - В QEMU с KVM (`-enable-kvm -cpu host`) производительность JIT LLVM заметно выше эмуляции без KVM; для программного режима используйте скрипт [`run-vm.sh`](../scripts/run-vm.sh) с `--gpu soft`, для аппаратно-ускоренного OpenGL в ВМ — `--gpu virgl`.
- **Известные ограничения программного режима**:
  - Отключены blur и анимации переходов в композиторе и оболочке.
  - Первое открытие окон и переключение Launcher занимают `~1–2 с` из-за компиляции шейдеров и загрузки LLVM-конвейера.
  - Режим предназначен для совместимости, ВМ без GPU-passthrough, диагностики и автотестов в CI; аппаратное декодирование видео и 3D-приложения не поддерживаются с интерактивной частотой кадров.
