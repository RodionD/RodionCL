# RodionCL

[English](README.md) | **Русский**

Пользовательский Portage-оверлей для [Calculate Linux](https://www.calculate-linux.org/), системные и пользовательские шаблоны, а также скрипты сборки и тестирования для трёх десктопных дистрибутивов `amd64` (`calculate-utils 3.8+`, профили `amd64/20`).

## Дистрибутивы

| Профиль | Базовый ISO | Окружение | Дисплейный менеджер | Особенности |
| :--- | :--- | :--- | :--- | :--- |
| **`CLDLite`** (`CLDLite/amd64/20`) | `CLD` | KDE Plasma 6 (только Qt6) | SDDM | Удалены Akonadi, KMail/Kontact/KOrganizer, Baloo, GIMP, KTorrent, KRDC; добавлены `libreoffice-bin`, `zoitechat` и `media-gfx/krita-bin` (Krita 6 из официального AppImage, без пакетов Qt5) |
| **`CLDO`** (`CLDO/amd64/20`) | `CLS` | X11 + OpenBox | `greetd` + `tuigreet` | Классическое лёгкое X11-окружение: `tint2` (верхняя панель + автоскрываемый нижний лаунчер), `jgmenu`, `obmenu-generator`, `spacefm`, `rxvt-unicode`, `qt6ct`, `flameshot`, `nm-applet`, `blueman` |
| **`CLDLWC`** (`CLDLWC/amd64/20`) | `CLS` | Wayland + Labwc | `greetd` + `tuigreet` | Современное лёгкое Wayland-окружение: `waybar`, автоскрываемый нижний док (`labwc-dock` на `gtk-layer-shell`), `rofi` (Wayland), `foot`, `mako`, `swaybg`/`swaylock`/`swayidle`, `grim`/`slurp`/`swappy`, `pcmanfm-qt`, `featherpad`, `imv`, `nm-applet` |

В `CLDO` и `CLDLWC` `greetd` + `tuigreet` интегрирован с хуками Calculate (`/usr/libexec/calculate/greetd-xdm-hook` и `/usr/libexec/calculate/greetd-session`), что обеспечивает автологин `guest` в LiveCD и автоматическое создание пользовательского профиля Calculate при первом входе.

## Локальные ебилды

В оверлее поддерживаются несколько дополнительных ебилдов (`EAPI=8`):

- [`media-gfx/krita-bin`](media-gfx/krita-bin/) — распаковывает официальный AppImage KDE Krita 6.0.5 в `/opt/krita` вместе с `.desktop`-файлами и иконками (быстрая установка без долгой компиляции из исходников и без зависимостей Qt5).
- [`x11-misc/jgmenu`](x11-misc/jgmenu/), [`x11-misc/gsimplecal`](x11-misc/gsimplecal/), [`x11-misc/obdevicemenu`](x11-misc/obdevicemenu/), [`x11-misc/gxkb`](x11-misc/gxkb/) — вспомогательные утилиты для `CLDO`.

## Сборка ISO (`cld_custom_build.sh`)

### Требования

Хост с Calculate Linux и установленными утилитами сборки (`cl-builder-prepare`, `cl-builder-update`, `cl-builder-profile`, `cl-builder-image`, `cl-builder-break`), `curl` и `sha256sum`.

### Использование

Интерактивное меню:

```bash
./cld_custom_build.sh
```

Запуск из командной строки:

```bash
# Полная сборка ISO (сжатие zstd)
./cld_custom_build.sh cldlite
./cld_custom_build.sh cldo
./cld_custom_build.sh cldlwc

# Обновить сборочное окружение без генерации ISO (удобно для проверки в libvirt)
./cld_custom_build.sh cldlwc --no-image

# Только проверка зависимостей (--pretend, автоматически пропускает сборку ISO)
./cld_custom_build.sh cldlite --pretend

# Удалить существующий контейнер сборки и пересобрать с нуля
./cld_custom_build.sh cldo --break
```

### Переменные окружения

| Переменная | По умолчанию | Описание |
| :--- | :--- | :--- |
| `CALC_URL` | `https://ftp.acc.umu.se/mirror/calculate-linux.org/release/` | URL зеркала релизов Calculate Linux |
| `GIT_URL` | `https://github.com/RodionD/RodionCL` | URL Git-репозитория оверлея для `cl-builder-profile` |
| `IMAGE_DIR` | `/var/calculate/linux` | Каталог сохранения собранных `.iso` |
| `COMPRESS` | `zstd` | Алгоритм сжатия SquashFS |

Скрипт сам находит последний релиз Calculate, поддерживает докачку ISO при обрыве и проверяет контрольную сумму по `SHA256SUMS`.

## Тестирование без сборки ISO (`test_libvirt_boot.sh`)

Чтобы не собирать ISO после каждого изменения шаблонов, можно загрузить rootfs из `cl-builder` напрямую в QEMU/KVM через `libvirt` и `virtiofs`.

### Требования

- `app-emulation/libvirt` (`virsh`), `app-emulation/qemu`, `app-emulation/virtiofsd`
- Клиент просмотра экрана, например `virt-viewer` или `virt-manager`

### Использование

```bash
# 1. Обновить rootfs сборки без создания ISO
./cld_custom_build.sh cldlwc --no-image

# 2. Запустить rootfs в libvirt (через временный overlayfs — исходная сборка не меняется)
./test_libvirt_boot.sh cldlwc

# Запуск без автологина LiveCD (для проверки экрана входа SDDM / tuigreet)
./test_libvirt_boot.sh cldlwc --no-autologin

# Указать объём памяти и число ядер
./test_libvirt_boot.sh cldlite --ram 6144 --vcpus 4

# Остановить ВМ и размонтировать временный overlayfs
./test_libvirt_boot.sh cldlwc --cleanup

# Показать сгенерированный XML домена libvirt без запуска ВМ
./test_libvirt_boot.sh cldlwc --dry-run
```

По умолчанию `test_libvirt_boot.sh` монтирует rootfs сборки в режиме только чтения под временным `overlayfs` в `/tmp/cl-libvirt-<id>/`, включает `NetworkManager` и добавляет временный хук автологина `guest`, имитируя загрузку с LiveCD без внесения изменений в каталог `cl-builder`.

## Горячие клавиши и управление в `CLDLWC` (Labwc / Wayland)

| Действие | Сочетание / управление |
| :--- | :--- |
| Меню приложений (`rofi`) | Кнопка `Menu`, `Win+D` или `Alt+F2` (закрытие: `Esc` или ПКМ) |
| Меню питания / сессии | Кнопка `Power` или `Win+Shift+E` |
| Терминал (`foot`) | `Win+Enter` или `Ctrl+Alt+T` |
| Файловый менеджер (`pcmanfm-qt`) | `Win+E` |
| Блокировка экрана (`swaylock`) | `Win+L` |
| Скриншот (экран / область → `swappy`) | `Print` / `Shift+Print` |
| Переключение раскладки | `Alt+Shift` |
| Контекстное меню рабочего стола | Правый клик по пустому месту |
| Нижняя панель запуска (`labwc-dock`) | Навести курсор к нижнему краю по центру (автоскрытие при уводе) |
| Переключение рабочих столов | `Win+1..4` или `Ctrl+Alt+Left/Right` |

## Скачивание готовых ISO

Самые свежие сборки публикуются в Cloudflare R2 по постоянным ссылкам:

- **Страница загрузки:** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/index.html
- **CLDLite (Plasma 6):** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/cldlite-latest-x86_64.iso
- **CLDO (OpenBox / X11):** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/cldo-latest-x86_64.iso
- **CLDLWC (Labwc / Wayland):** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/cldlwc-latest-x86_64.iso
- **Контрольные суммы SHA256:** https://pub-945d12ad1f2c4dea9df6822d9bde7809.r2.dev/SHA256SUMS

## Публикация ISO (`publish_iso.sh`)

Публикация образов вынесена в отдельный скрипт, не связанный с `cld_custom_build.sh`. Скрипт `publish_iso.sh` поддерживает два назначения:

- **Cloudflare R2** (через `rclone`): заливает **только самую свежую** копию каждого профиля под постоянным именем `<profile>-latest-x86_64.iso` (вместе с `.DIGESTS`, `.list`, `SHA256SUMS` и `index.html` с указанием даты сборки), удаляя лишнее до заливки (`--delete-before`), чтобы не выходить за бесплатные 10 ГБ.
- **Synology NAS** (опционально, через `rsync`): архивирует образы **с датами** (`<profile>-<YYYYMMDD>-x86_64.iso` + сопутствующие файлы) на локальную точку монтирования SMB/NFS или по SSH и хранит последние `NAS_KEEP` копий (по умолчанию `4`) для каждого профиля, автоматически удаляя более старые.

```bash
# 1. Один раз настроить remote "r2" в rclone (S3 -> Cloudflare R2)
rclone config

# 2. Создать локальный конфиг (вне git)
cp publish_iso.env.example ~/.config/rodioncl-publish.env
chmod 600 ~/.config/rodioncl-publish.env

# 3. Проверить план заливки и очистки без реальных изменений
./publish_iso.sh --dry-run

# 4. Залить в R2 и на NAS (или отдельно --r2-only / --nas-only)
./publish_iso.sh
```

## Структура репозитория

```text
.
├── cld_custom_build.sh        # Скрипт автоматической сборки ISO через cl-builder
├── test_libvirt_boot.sh       # Тестовый запуск rootfs в libvirt (virtiofs + overlayfs)
├── publish_iso.sh             # Отдельный скрипт публикации в R2 (свежие) и на NAS (хранит N копий)
├── publish_iso.env.example    # Пример конфигурации для publish_iso.sh
├── metadata/                  # Метаданные Portage-оверлея (layout.conf)
├── media-gfx/krita-bin/       # Бинарный ебилд Krita 6 из AppImage
├── x11-misc/                  # Дополнительные X11-ебилды для CLDO
└── profiles/
    ├── profiles.desc          # Регистрация профилей CLDO, CLDLWC, CLDLite
    ├── CLDO/                  # Профиль OpenBox (X11) и package.*
    ├── CLDLWC/                # Профиль Labwc (Wayland) и package.*
    ├── CLDLite/               # Профиль Plasma 6 Lite и package.*
    └── templates/
        ├── 2_ac_install_merge/    # Шаблоны при установке пакетов (greetd, display-manager, .desktop)
        ├── 3_ac_install_live/     # Системные/Live-шаблоны (greetd, labwc-appmenu/powermenu/dock)
        ├── 6_ac_desktop_profile/  # Пользовательские конфиги (OpenBox, Labwc, Waybar, Rofi, Foot, Mako, Plasma 6)
        └── 6_ac_update_sync/      # Списки пакетов @world для дистрибутивов (cldlite, cldo, cldlwc)
```
