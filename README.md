# macOS VM installer (x86_64 Linux + KVM)

Ставит рабочую macOS-VM «с нуля» без переустановки хоста: OpenCore 1.0.8 + QEMU/KVM + kholia/OSX-KVM. Всё создаётся в одном каталоге (по умолчанию `~/macos-vm/OSX-KVM`), удаляется просто `rm -rf`.

## Что делает `install.sh`

1. Проверяет `/dev/kvm`, x86_64 и свободное место (≥25 ГБ).
2. Ставит зависимости хоста (pacman / apt / dnf): QEMU, mtools, gptfdisk, dmg2img (AUR на Arch), git, curl, unzip, python3.
3. Включает `kvm ignore_msrs=1` (без этого macOS может зависнуть).
4. Клонирует `kholia/OSX-KVM` в каталог VM.
5. Генерирует SMBIOS: модель, валидный серийник/MLB через `macserial`, уникальные UUID/ApECID, ROM = MAC с Apple OUI.
6. Скачивает recovery нужной версии (`fetch-macOS-v2.py`) и конвертирует `BaseSystem.dmg` → `BaseSystem.img` через `dmg2img`.
7. Обновляет бинарники OpenCore до 1.0.8 и собирает `OpenCore.qcow2`.
8. Создаёт разреженный диск `mac_hdd_ng.img` (256 ГБ) и готовый `boot.sh`.
9. Копирует необязательный `guest-setup.sh`.

**Никаких паролей и серийников в репозитории нет** — они генерируются или передаются флагами.

## Использование

```bash
git clone https://github.com/VerentoDev/macos-vm-installer.git
cd macos-vm-installer
./install.sh
```

Свои параметры:

```bash
./install.sh \
  --dir ~/macos-vm/OSX-KVM \
  --model iMac19,1 --year 2019 \
  --ram 8192 --cpus 12 --cores 6 \
  --mac 00:16:CB:11:22:33
```

Посмотреть действия без изменений: `./install.sh --dry-run`.

### Дальше вручную (установка macOS)

```bash
cd ~/macos-vm/OSX-KVM
./boot.sh
```

1. В загрузчике OpenCore выбрать **Install macOS Sonoma**.
2. Disk Utility → стереть виртуальный диск → **APFS**, схема **GUID Partition Map**, имя `Macintosh HD`.
3. Пройти установку; после перезагрузки выбрать загрузку с `Macintosh HD`.
4. Потом запускать так, чтобы установщик не мешал:

```bash
WITH_INSTALL_MEDIA=0 ./boot.sh
```

### Софт внутри гостя (необязательно)

В macOS включите **System Settings → General → Sharing → Remote Login**, затем на хосте:

```bash
GUEST_PASSWORD='...' ./guest-setup.sh
```

Он поставит Homebrew 4.6.0 (последняя с Intel), Node.js, VS Code, `fastfetch`/`neofetch` и заморозит `PerfPowerServices` (в VM он ест 100% CPU, потому что нет SMC).

## Требования и ограничения

- x86_64 CPU с VT-x/SVM и `/dev/kvm`;推荐 8 ГБ RAM и 12 vCPU (6C/12T).
- Графика только `vmware-svga` — **без Metal/GPU**. RTX 3050 и Renoir Vega macOS не поддерживаются.
- Поэтому не работают/не запускаются: игры (Roblox: `RenderView is NULL`), видеомонтаж, Metal-приложения.
- Вход в Apple ID в App Store может дать `-7018` (iServices не принимает VM); обход — сайдлоад `.dmg`/`.pkg` с сайтов разработчиков.
- Homebrew 7+ выкинул Intel: не делайте `brew update`, используйте зафиксированную 4.6.0.
- После перезагрузки хоста `ignore_msrs` сбрасывается. Для постоянного эффекта добавить в `/etc/modprobe.d/kvm.conf`:
  `options kvm ignore_msrs=1 report_ignored_msrs=0`

## Структура

| Файл | Назначение |
|---|---|
| `install.sh` | главный установщик |
| `generate-config.py` | подстановка SMBIOS в `config.template.plist` |
| `config.template.plist` | обезличенный конфиг OpenCore |
| `make-efi.sh` | сборка `OpenCore.qcow2` |
| `boot.sh.template` | шаблон QEMU-запуска |
| `guest-setup.sh` | необязательный софт внутри macOS |

Основа: [kholia/OSX-KVM](https://github.com/kholia/OSX-KVM), [OpenCorePkg](https://github.com/acidanthera/OpenCorePkg).
