#!/usr/bin/env bash
# Собирает OpenCore.qcow2 из EFI-деревья kholia/OSX-KVM и готового config.plist.
set -euo pipefail

VM_DIR=''
CONFIG=''
OC_VERSION='1.0.8'
OC_ZIP_URL="https://github.com/acidanthera/OpenCorePkg/releases/download/${OC_VERSION}/OpenCore-${OC_VERSION}-RELEASE.zip"

usage() {
  cat <<EOF
Использование: $0 --vm-dir DIR --config FILE [--oc-version VER]
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --vm-dir) VM_DIR=$2; shift 2 ;;
    --config) CONFIG=$2; shift 2 ;;
    --oc-version) OC_VERSION=$2; OC_ZIP_URL="https://github.com/acidanthera/OpenCorePkg/releases/download/${OC_VERSION}/OpenCore-${OC_VERSION}-RELEASE.zip"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Неизвестный аргумент: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -n "$VM_DIR" ] || { echo "--vm-dir обязателен" >&2; exit 2; }
[ -n "$CONFIG" ] || { echo "--config обязателен" >&2; exit 2; }
[ -f "$CONFIG" ] || { echo "config не найден: $CONFIG" >&2; exit 2; }
[ -d "$VM_DIR/OpenCore/EFI/OC" ] || { echo "нет EFI в $VM_DIR/OpenCore" >&2; exit 2; }

for tool in qemu-img sgdisk mcopy mformat mmd mdir unzip curl; do
  command -v "$tool" >/dev/null || { echo "не найдена утилита: $tool" >&2; exit 1; }
done

WORK=$(mktemp -d /tmp/opencode/macos-efi.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

echo "[*] Обновляю бинарники OpenCore до $OC_VERSION"
curl -fsSL --retry 3 --retry-delay 2 --max-time 600 -o "$WORK/OpenCore.zip" "$OC_ZIP_URL"
unzip -q "$WORK/OpenCore.zip" -d "$WORK/oc"
OC_SRC="$WORK/oc/X64/EFI/OC"
cp -f "$OC_SRC/OpenCore.efi" "$VM_DIR/OpenCore/EFI/OC/OpenCore.efi"
for drv in OpenRuntime.efi OpenCanopy.efi OpenHfsPlus.efi OpenPartitionDxe.efi \
           ResetNvramEntry.efi ToggleSipEntry.efi; do
  [ -f "$OC_SRC/Drivers/$drv" ] && cp -f "$OC_SRC/Drivers/$drv" "$VM_DIR/OpenCore/EFI/OC/Drivers/$drv"
done
cp -f "$WORK/oc/X64/EFI/BOOT/BOOTx64.efi" \
      "$VM_DIR/OpenCore/EFI/BOOT/BOOTx64.efi"
if [ -d "$OC_SRC/Resources" ]; then
  mkdir -p "$VM_DIR/OpenCore/EFI/OC/Resources"
  cp -a "$OC_SRC/Resources/." "$VM_DIR/OpenCore/EFI/OC/Resources/"
fi

echo "[*] Создаю EFI-образ"
RAW="$WORK/OpenCore.raw"
truncate -s 384M "$RAW"
sgdisk --clear \
  --new=1:2048:300000 --typecode=1:EF00 --change-name=1:EFI \
  --new=2:302048:-2048 --typecode=2:AF00 --change-name=2:OpenCore \
  "$RAW" >/dev/null
IMG="$RAW@@1048576"   # смещение первого раздела: 2048 * 512
mformat -i "$IMG" -F -v EFI ::
mmd -i "$IMG" ::/EFI
mcopy -s -i "$IMG" "$VM_DIR/OpenCore/EFI/BOOT" ::/EFI/
mcopy -s -i "$IMG" "$VM_DIR/OpenCore/EFI/OC"   ::/EFI/
if [ -d "$VM_DIR/resources/OcBinaryData/Resources" ]; then
  mcopy -s -i "$IMG" "$VM_DIR/resources/OcBinaryData/Resources" ::/EFI/OC/
fi
mcopy -i "$IMG" "$CONFIG" ::/EFI/OC/config.plist

mkdir -p "$VM_DIR/OpenCore"
qemu-img convert -f raw -O qcow2 "$RAW" "$VM_DIR/OpenCore/OpenCore.qcow2"
echo "[+] Готово: $VM_DIR/OpenCore/OpenCore.qcow2"
