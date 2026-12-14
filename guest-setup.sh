#!/usr/bin/env bash
# Необязательный post-install скрипт: запускать с ХОСТА после установки macOS,
# когда в госте включён Remote Login (System Settings -> General -> Sharing).
#
#   GUEST_PASSWORD='...' ./guest-setup.sh
#
# Пароль никуда не сохраняется — только передаётся в sshpass на время вызова.
set -euo pipefail

HOST="${GUEST_HOST:-127.0.0.1}"
PORT="${GUEST_PORT:-2222}"
USER="${GUEST_USER:-verento}"
PASS="${GUEST_PASSWORD:-}"

[ -n "$PASS" ] || { echo 'Нужно задать GUEST_PASSWORD' >&2; exit 2; }
command -v sshpass >/dev/null || { echo 'Нужен sshpass (pacman -S sshpass)' >&2; exit 1; }

PASS_Q=${PASS//\'/\'\\\'\'}
SSH=(sshpass -p "$PASS" ssh -o StrictHostKeyChecking=no
     -o PreferredAuthentications=password -o PubkeyAuthentication=no
     -p "$PORT" "$USER@$HOST")

echo "[*] Проверяю SSH в госте"
"${SSH[@]}" 'echo OK; sw_vers | head -2'

echo "[*] Comfort: PATH, Homebrew 4.6 (Intel), Node, VS Code, fastfetch/neofetch, PerfPowerServices"
"${SSH[@]}" "SUDO_PASS='$PASS_Q' bash -s" <<'REMOTE'
set -e
SUDO() { printf '%s\n' "$SUDO_PASS" | sudo -S -p '' "$@"; }
grep -q '/usr/local/bin' ~/.zshrc 2>/dev/null || echo 'export PATH=/usr/local/bin:$PATH' >> ~/.zshrc

if ! xcode-select -p >/dev/null 2>&1; then
  echo '>>> Устанавливаю Command Line Developer Tools (диалог появится в окне VM)'
  xcode-select --install || true
  for i in $(seq 1 120); do
    xcode-select -p >/dev/null 2>&1 && break
    sleep 10
  done
  xcode-select -p >/dev/null 2>&1 || { echo 'CLT не установились — прервал'; exit 1; }
fi

if [ ! -x /usr/local/bin/brew ]; then
  echo '>>> Homebrew 4.6.0 (последняя версия с Intel-поддержкой)'
  SUDO git clone -q --depth 1 --branch 4.6.0 https://github.com/Homebrew/brew.git /usr/local/Homebrew
  SUDO ln -sf /usr/local/Homebrew/bin/brew /usr/local/bin/brew
  SUDO mkdir -p /usr/local/var/homebrew/locks /usr/local/Cellar /usr/local/opt
  SUDO chown -R "$USER":wheel /usr/local/Homebrew /usr/local/var/homebrew /usr/local/Cellar /usr/local/opt /usr/local/bin
fi

if ! /usr/local/bin/node --version >/dev/null 2>&1; then
  echo '>>> Node.js (latest v22)'
  VER=$(curl -fsSL https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt | awk '/node-v.*\.pkg$/ {print $2; exit}')
  curl -fsSL -o /tmp/node.pkg "https://nodejs.org/dist/latest-v22.x/$VER"
  SUDO installer -pkg /tmp/node.pkg -target /
fi

if [ ! -d '/Applications/Visual Studio Code.app' ]; then
  echo '>>> Visual Studio Code'
  curl -fsSL -o /tmp/VSCode-darwin.zip 'https://update.code.visualstudio.com/latest/darwin/stable'
  unzip -q /tmp/VSCode-darwin.zip -d /Applications
  xattr -dr com.apple.quarantine '/Applications/Visual Studio Code.app' 2>/dev/null || true
fi

echo '>>> fastfetch + neofetch'
FF=$(curl -fsSL https://api.github.com/repos/fastfetch-cli/fastfetch/releases/latest \
     | grep -oE 'https://[^"]*fastfetch-macos-universal\.tar\.gz' | head -1)
curl -fsSL -o /tmp/fastfetch.tar.gz "$FF"
mkdir -p /tmp/ff && tar -xzf /tmp/fastfetch.tar.gz -C /tmp/ff
cp "$(find /tmp/ff -type f -name fastfetch | head -1)" /usr/local/bin/fastfetch
chmod 755 /usr/local/bin/fastfetch
curl -fsSL -o /usr/local/bin/neofetch https://raw.githubusercontent.com/dylanaraps/neofetch/master/neofetch
chmod 755 /usr/local/bin/neofetch

echo '>>> Заморозка PerfPowerServices (ест 100% CPU в VM без SMC)'
cat > /tmp/stop-pps.sh <<'EOF'
#!/bin/sh
for p in $(/usr/bin/pgrep PerfPowerServices 2>/dev/null); do /bin/kill -STOP "$p" 2>/dev/null; done
exit 0
EOF
SUDO cp /tmp/stop-pps.sh /usr/local/bin/stop-pps.sh
SUDO chmod 755 /usr/local/bin/stop-pps.sh
cat > /tmp/local.stopps.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.stopps</string>
<key>ProgramArguments</key><array><string>/usr/local/bin/stop-pps.sh</string></array>
<key>RunAtLoad</key><true/>
<key>StartInterval</key><integer>30</integer>
</dict></plist>
EOF
SUDO cp /tmp/local.stopps.plist /Library/LaunchDaemons/local.stopps.plist
SUDO chmod 644 /Library/LaunchDaemons/local.stopps.plist
SUDO launchctl unload /Library/LaunchDaemons/local.stopps.plist 2>/dev/null || true
SUDO launchctl load /Library/LaunchDaemons/local.stopps.plist
/usr/local/bin/stop-pps.sh

echo '>>> Итог'
zsh -lc 'node --version; npm --version; brew --version | head -1; fastfetch --version | head -1; neofetch --version | head -1'
REMOTE

echo '[+] Готово. В Terminal госта: fastfetch / neofetch'
