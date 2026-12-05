#!/bin/bash
# AI Kill Switch installer: https://github.com/mchibisov/ai-kill-switch
# Downloads the app, checks its SHA-256 and signature, puts it in /Applications and opens it.
# Run: curl -fsSL https://github.com/mchibisov/ai-kill-switch/releases/latest/download/install.sh | bash
set -euo pipefail

BASE="${AIKS_BASE:-https://github.com/mchibisov/ai-kill-switch/releases/latest/download}"
APP="AI Kill Switch.app"
ZIP="AIKillSwitch.zip"
DEST="/Applications/$APP"
LEGACY="/Library/$APP"
LEGACY_BACKUP="/Library/.AI Kill Switch.previous.app"

say() { printf '\033[1m%s\033[0m\n' "$*"; }
fail() { printf 'Ошибка: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "AI Kill Switch работает только на macOS."
[ "$(uname -m)" = arm64 ] || fail "Нужен Mac на Apple silicon (M1 и новее)."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 14 ] || fail "Нужна macOS 14 или новее, у вас $(sw_vers -productVersion)."

TMP=$(mktemp -d "${TMPDIR:-/tmp}/ai-kill-switch.XXXXXX")
STAGE=
installed=false
cleanup() {
  if [ -n "$STAGE" ]; then
    if ! $installed && [ -d "$STAGE/previous.app" ]; then
      mv "$STAGE/previous.app" "$DEST" || { echo "Предыдущая версия сохранена в $STAGE/previous.app" >&2; return; }
    fi
    rm -rf -- "$STAGE"
  fi
  rm -rf -- "$TMP"
}
trap cleanup EXIT

if [ "${1:-}" = "--local-app" ] && [ "$#" -eq 2 ]; then
  source_app=$2
elif [ "$#" -eq 0 ]; then
  say "Скачиваю AI Kill Switch…"
  curl -fsSL "$BASE/$ZIP" -o "$TMP/$ZIP"
  curl -fsSL "$BASE/$ZIP.sha256" -o "$TMP/$ZIP.sha256"

  say "Проверяю контрольную сумму…"
  expected=$(awk '{print $1}' "$TMP/$ZIP.sha256")
  actual=$(shasum -a 256 "$TMP/$ZIP" | awk '{print $1}')
  [ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "контрольная сумма не совпала. Ничего не установлено."

  ditto -x -k "$TMP/$ZIP" "$TMP/x"
  source_app="$TMP/x/$APP"
else
  fail "неизвестные аргументы установщика."
fi

is_our_app() {
  [ ! -L "$1" ] && [ -d "$1" ] &&
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist")" = local.ai-kill-switch ]
}

is_our_app "$source_app" || fail "ожидался подписанный бандл $APP."
[ -w "${DEST%/*}" ] || fail "нет прав на запись в ${DEST%/*}. Запустите установщик из учётной записи администратора."
for existing in "$DEST" "$LEGACY" "$LEGACY_BACKUP"; do
  if [ -e "$existing" ] || [ -L "$existing" ]; then
    is_our_app "$existing" || fail "не удалось подтвердить, что $existing принадлежит AI Kill Switch."
  fi
done
STAGE=$(mktemp -d "${DEST%/*}/.ai-kill-switch.XXXXXX")
ditto "$source_app" "$STAGE/$APP"
codesign --verify --deep --strict "$STAGE/$APP" 2>/dev/null || fail "подпись приложения повреждена. Ничего не установлено."
xattr -dr com.apple.quarantine "$STAGE/$APP" 2>/dev/null || true

if [ -d "$LEGACY" ] || [ -d "$LEGACY_BACKUP" ]; then
  say "Переношу приложение из /Library в /Applications. macOS может запросить пароль администратора."
  sudo -v </dev/tty
  if sudo -n /bin/launchctl print system/local.ai-kill-switch.guard >/dev/null 2>&1; then
    fail "работает старая фоновая служба. См. перенос из /Library в руководстве: https://github.com/mchibisov/ai-kill-switch/blob/v1.1.1/docs/MANUAL.md"
  fi
fi

pkill -u "$(id -u)" -x AIKillSwitch 2>/dev/null || true
pkill -u "$(id -u)" -x AIControl 2>/dev/null || true
if [ -d "$DEST" ]; then mv "$DEST" "$STAGE/previous.app"; fi
if ! mv "$STAGE/$APP" "$DEST"; then fail "не удалось установить $DEST."; fi
if [ -d "$LEGACY" ] || [ -d "$LEGACY_BACKUP" ]; then
  if ! sudo -n /bin/rm -rf -- "$LEGACY" "$LEGACY_BACKUP"; then
    mv "$DEST" "$STAGE/$APP"
    fail "не удалось удалить старую копию из /Library."
  fi
fi
installed=true

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Для проверок нужен Python из Command Line Tools: выполните xcode-select --install"
fi

say "Готово. Открываю AI Kill Switch."
[ -n "${AIKS_NO_OPEN:-}" ] || open "$DEST"
echo "Дальше: щит в строке меню → Install Kill Switch…, проверьте сайты и нажмите Keep Protection."
echo "Пользуетесь Happ, INCY или OneXray из App Store: Settings → VPN → Subscription, вставьте ссылку подписки."
