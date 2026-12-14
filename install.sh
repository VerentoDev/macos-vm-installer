#!/usr/bin/env bash
# Установщик macOS VM на x86_64 Linux с KVM (OpenCore + QEMU), без переустановки хоста.
# Основа: kholia/OSX-KVM. Всё создаётся внутри --dir (по умолчанию ~/macos-vm/OSX-KVM).
set -Eeuo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
VM_DIR="${VM_DIR:-$HOME/macos-vm/OSX-KVM}"
MACOS_SHORTNAME='sonoma'       # Sonoma 14 recovery: проверено с OpenCore 1.0.8
OC_VERSION='1.0.8'
MODEL='MacBookAir7,2'
YEAR='2019'
SERIAL=''
MLB=''
MAC='00:16:CB:11:22:33'
RAM_MB=8192
CPUS=12
CORES=6
DRY_RUN=0
SKIP_DEPS=0
IGNORE_MSRS=1

log()  { printf '\033[1m[*]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
run()  { if [ "$DRY_RUN" -eq 1 ]; then echo "DRY-RUN: $*"; else "$@"; fi; }

usage() {
  cat <<EOF
Использование: $0 [опции]

Опции:
  --dir PATH          каталог VM (по умолчанию: \$HOME/macos-vm/OSX-KVM)
  --model NAME        SMBIOS-модель (по умолчанию: MacBookAir7,2)
  --year YYYY         год для генерации серийника (по умолчанию: 2019)
  --serial SN         свой серийник (иначе сгенерируется через macserial)
  --mlb MLB           свой MLB (иначе сгенерируется/выведется из серийника)
  --mac XX:..         MAC-адрес = ROM (по умолчанию: 00:16:CB:11:22:33)
  --ram MB            память VM (по умолчанию: 8192)
  --cpus N            логические CPU (по умолчанию: 12)
  --cores N           ядер на сокет (по умолчанию: 6)
  --os NAME           shortname recovery: sonoma|ventura|monterey (по умолчанию: sonoma)
  --skip-deps         не ставить пакеты хоста
  --no-ignore-msrs    не включать kvm ignore_msrs
  --dry-run           только напечатать действия
  -h, --help          этот экран

Пример:
  $0 --dir ~/macos-vm/OSX-KVM --ram 8192 --cpus 12 --cores 6
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dir) VM_DIR=$2; shift 2 ;;
    --model) MODEL=$2; shift 2 ;;
    --year) YEAR=$2; shift 2 ;;
    --serial) SERIAL=$2; shift 2 ;;
    --mlb) MLB=$2; shift 2 ;;
    --mac) MAC=$2; shift 2 ;;
    --ram) RAM_MB=$2; shift 2 ;;
    --cpus) CPUS=$2; shift 2 ;;
    --cores) CORES=$2; shift 2 ;;
    --os) MACOS_SHORTNAME=$2; shift 2 ;;
    --skip-deps) SKIP_DEPS=1; shift ;;
    --no-ignore-msrs) IGNORE_MSRS=0; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "неизвестный аргумент: $1 (см. --help)" ;;
  esac
done

command -v python3 >/dev/null || die 'нужен python3'
[ "$(uname -m)" = 'x86_64' ] || die 'установщик рассчитан на x86_64'

# ------------------------------------------------------------------预检
log 'Проверка окружения'
[ -e /dev/kvm ] || die '/dev/kvm отсутствует — включите SVM/VT-x в BIOS'
if [ "$DRY_RUN" -eq 0 ]; then
  FREE_GB=$(df -BG --output=avail "$HOME" | tail -1 | tr -dc '0-9')
  [ "${FREE_GB:-0}" -ge 25 ] || die "нужно минимум 25 ГБ свободно (сейчас ${FREE_GB} ГБ)"
fi

install_deps() {
  [ "$SKIP_DEPS" -eq 1 ] && { log 'Пропускаю установку пакетов'; return; }
  local pm pkgs=()
  if command -v pacman >/dev/null; then
    pm='pacman'; pkgs=(qemu-full mtools gptfdisk git curl unzip python3)
  elif command -v apt-get >/dev/null; then
    pm='apt'; pkgs=(qemu-kvm qemu-utils mtools gdisk git curl unzip python3)
  elif command -v dnf >/dev/null; then
    pm='dnf'; pkgs=(qemu-kvm qemu-img mtools gdisk git curl unzip python3)
  else
    warn 'Неизвестный пакетный менеджер — установите qemu, mtools, gptfdisk, dmg2img вручную'
    return
  fi
  log "Устанавливаю пакеты ($pm)"
  case "$pm" in
    pacman) run sudo pacman -S --noconfirm --needed "${pkgs[@]}" ;;
    apt)    run sudo apt-get update -qq; run sudo apt-get install -y "${pkgs[@]}" ;;
    dnf)    run sudo dnf install -y "${pkgs[@]}" ;;
  esac
  if ! command -v dmg2img >/dev/null; then
    if command -v yay >/dev/null; then
      log 'dmg2img из AUR (yay)'
      run yay -S --noconfirm dmg2img
    elif command -v paru >/dev/null; then
      run paru -S --noconfirm dmg2img
    else
      warn 'dmg2img не найден; установите его вручную (AUR: dmg2img) — иначе конвертация recovery не сработает'
    fi
  fi
}
install_deps

if [ "$IGNORE_MSRS" -eq 1 ]; then
  CUR=$(cat /sys/module/kvm/parameters/ignore_msrs 2>/dev/null || echo N)
  if [ "$CUR" != 'Y' ]; then
    log 'Включаю kvm ignore_msrs (иначе macOS может зависнуть на загрузке)'
    run sh -c 'sudo sh -c "echo 1 > /sys/module/kvm/parameters/ignore_msrs"'
    warn 'После перезагрузки хоста ignore_msrs сбросится. Для фиксации: options kvm ignore_msrs=1 в /etc/modprobe.d/kvm.conf'
  fi
fi

# ------------------------------------------------------------------клон
if [ ! -d "$VM_DIR/.git" ]; then
  log "Клонирую kholia/OSX-KVM в $VM_DIR"
  mkdir -p "$(dirname "$VM_DIR")"
  run git clone --depth 1 https://github.com/kholia/OSX-KVM.git "$VM_DIR"
else
  log "OSX-KVM уже есть: $VM_DIR"
fi

# macrecovery вызывает os.get_terminal_size(), который падает без TTY ( Errno 25 ).
# Заменяем на shutil.get_terminal_size() с безопасным fallback-ом.
if [ -f "$VM_DIR/fetch-macOS-v2.py" ]; then
  python3 - "$VM_DIR/fetch-macOS-v2.py" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
if 'import shutil' not in s:
    s = s.replace('import os\n', 'import os\nimport shutil\n', 1)
s = s.replace('os.get_terminal_size().columns', 'shutil.get_terminal_size().columns')
open(p, 'w').write(s)
PY
fi

# --------------------------------------------------------------серийник
WORK=$(mktemp -d /tmp/opencode/macos-installer.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

build_macserial() {
  log 'Собираю macserial из исходников OpenCorePkg'
  local d="$WORK/macserial"
  mkdir -p "$d/inc"
  for f in macserial.c macserial.h modelinfo.h modelinfo_autogen.h Makefile; do
    curl -fsSL --max-time 60 -o "$d/$f" \
      "https://raw.githubusercontent.com/acidanthera/OpenCorePkg/master/Utilities/macserial/$f"
  done
  curl -fsSL --max-time 60 -o "$d/inc/UserPseudoRandom.h" \
    https://raw.githubusercontent.com/acidanthera/OpenCorePkg/master/User/Include/UserPseudoRandom.h
  curl -fsSL --max-time 60 -o "$d/UserPseudoRandom.c" \
    https://raw.githubusercontent.com/acidanthera/OpenCorePkg/master/User/Library/UserPseudoRandom.c
  ( cd "$d" && gcc -O2 -DSTANDALONE=1 -Iinc -o macserial macserial.c UserPseudoRandom.c -lm )
  echo "$d/macserial"
}

if [ -z "$SERIAL" ] || [ -z "$MLB" ]; then
  MCSERIAL=$(build_macserial)
  if [ -z "$SERIAL" ]; then
    PAIR=$("$MCSERIAL" -m "$MODEL" -y "$YEAR" -n 1)
    SERIAL=$(awk '{print $1}' <<<"$PAIR")
    MLB=$(awk '{print $3}' <<<"$PAIR")
    log "Сгенерирована пара: $SERIAL / $MLB"
    "$MCSERIAL" -i "$SERIAL" || true
  elif [ -z "$MLB" ]; then
    MLB=$("$MCSERIAL" --mlb "$SERIAL" | awk 'NF {print $1; exit}')
    log "MLB из серийника: $MLB"
  fi
fi

# ---------------------------------------------------------config.plist
CONFIG="$WORK/config.plist"
log 'Генерирую config.plist'
python3 "$SCRIPT_DIR/generate-config.py" \
  --template "$SCRIPT_DIR/config.template.plist" --out "$CONFIG" \
  --model "$MODEL" --serial "$SERIAL" --mlb "$MLB" --rom "$MAC"

# -------------------------------------------------------------recovery
DMG="$VM_DIR/BaseSystem.dmg"
IMG="$VM_DIR/BaseSystem.img"
if [ ! -f "$IMG" ]; then
  if [ ! -f "$DMG" ]; then
    log "Скачиваю recovery ($MACOS_SHORTNAME, ~1 ГБ)"
    if [ "$DRY_RUN" -eq 0 ]; then
      ( cd "$VM_DIR" && python3 fetch-macOS-v2.py --shortname "$MACOS_SHORTNAME" )
      [ -f "$DMG" ] || die "не скачался $DMG"
    else
      echo "DRY-RUN: fetch-macOS-v2.py --shortname $MACOS_SHORTNAME"
    fi
  else
    log "DMG уже скачан, пропускаю загрузку: $DMG"
  fi
  log "Конвертирую в BaseSystem.img (~3 ГБ)"
  if [ "$DRY_RUN" -eq 0 ]; then
    command -v dmg2img >/dev/null || die 'dmg2img не найден'
    dmg2img "$DMG" "$IMG"
  else
    echo "DRY-RUN: dmg2img $DMG $IMG"
  fi
else
  log "Recovery уже есть: $IMG"
fi

# ------------------------------------------------------------------EFI
log 'Собираю OpenCore.qcow2'
if [ "$DRY_RUN" -eq 1 ]; then
  echo "DRY-RUN: make-efi.sh --vm-dir $VM_DIR --config $CONFIG --oc-version $OC_VERSION"
else
  bash "$SCRIPT_DIR/make-efi.sh" --vm-dir "$VM_DIR" --config "$CONFIG" --oc-version "$OC_VERSION"
fi

# ----------------------------------------------------------диск VM
if [ ! -f "$VM_DIR/mac_hdd_ng.img" ]; then
  log 'Создаю диск VM (256 ГБ, разреженный qcow2)'
  run qemu-img create -f qcow2 "$VM_DIR/mac_hdd_ng.img" 256G
else
  log "Диск VM уже есть: $VM_DIR/mac_hdd_ng.img"
fi

# ---------------------------------------------------------boot-скрипт
log 'Генерирую boot.sh'
BOOT="$VM_DIR/boot.sh"
if [ "$DRY_RUN" -eq 0 ]; then
  sed -e "s/__RAM_MB__/$RAM_MB/g" -e "s/__CPUS__/$CPUS/g" \
      -e "s/__CORES__/$CORES/g" -e "s/__MAC__/$MAC/g" \
      "$SCRIPT_DIR/boot.sh.template" > "$BOOT"
  chmod +x "$BOOT"
  cp "$SCRIPT_DIR/guest-setup.sh" "$VM_DIR/guest-setup.sh" 2>/dev/null || true
  chmod +x "$VM_DIR/guest-setup.sh" 2>/dev/null || true
else
  echo "DRY-RUN: сгенерировать $BOOT и скопировать guest-setup.sh"
fi

# ------------------------------------------------------------------готово
cat <<EOF

[+] Установка подготовлена: $VM_DIR

Дальше вручную:
  1) cd "$VM_DIR" && ./boot.sh
  2) В macOS Installer: Disk Utility -> erase mac_hdd_ng.img в APFS (GUID), имя "Macintosh HD"
  3) Install macOS, дождитесь перезагрузки
  4) После установки запускайте: WITH_INSTALL_MEDIA=0 ./boot.sh

Полезно:
  - В госте включите System Settings -> General -> Sharing -> Remote Login (SSH, порт 2222)
  - post-install софт: GUEST_PASSWORD=... ./guest-setup.sh (на хосте)
  - подробности и ограничения: см. README.md
EOF
