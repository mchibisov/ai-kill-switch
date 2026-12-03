#!/bin/bash
# AI Kill Switch installer: https://github.com/mchibisov/ai-kill-switch
# Downloads the app, checks its SHA-256 and signature, puts it in /Applications and opens it.
# Run: curl -fsSL https://raw.githubusercontent.com/mchibisov/ai-kill-switch/main/install.sh | bash
set -euo pipefail

BASE="${AIKS_BASE:-https://github.com/mchibisov/ai-kill-switch/releases/latest/download}"
APP="AI Kill Switch.app"
ZIP="AIKillSwitch.zip"

say() { printf '\033[1m%s\033[0m\n' "$*"; }
fail() { printf 'Ошибка: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "AI Kill Switch работает только на macOS."
[ "$(uname -m)" = arm64 ] || fail "Нужен Mac на Apple silicon (M1 и новее)."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 14 ] || fail "Нужна macOS 14 или новее, у вас $(sw_vers -productVersion)."

TMP=$(mktemp -d "${TMPDIR:-/tmp}/ai-kill-switch.XXXXXX")
trap 'rm -rf -- "$TMP"' EXIT

say "Скачиваю AI Kill Switch…"
curl -fsSL "$BASE/$ZIP" -o "$TMP/$ZIP"
curl -fsSL "$BASE/$ZIP.sha256" -o "$TMP/$ZIP.sha256"

say "Проверяю контрольную сумму…"
expected=$(awk '{print $1}' "$TMP/$ZIP.sha256")
actual=$(shasum -a 256 "$TMP/$ZIP" | awk '{print $1}')
[ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "контрольная сумма не совпала. Ничего не установлено."

ditto -x -k "$TMP/$ZIP" "$TMP/x"
[ -d "$TMP/x/$APP" ] || fail "в архиве нет $APP."
codesign --verify --deep --strict "$TMP/x/$APP" 2>/dev/null || fail "подпись приложения повреждена. Ничего не установлено."

DEST="${AIKS_DEST:-/Applications}"
[ -w "$DEST" ] || fail "нет прав на запись в $DEST. Войдите под администратором или распакуйте .zip вручную."
if [ -d "/Library/$APP" ]; then
  echo "Уже установлена системная копия /Library/$APP. Версия 1.1 и новее обновляется сама (Settings → About → Check for Updates), версия 1.0: из исходников, app/build.sh --system."
  exit 1
fi

if pgrep -xq AIKillSwitch; then
  osascript -e 'quit app id "local.ai-kill-switch"' >/dev/null 2>&1 || pkill -x AIKillSwitch || true
  sleep 1
fi
if [ -d "$DEST/$APP" ]; then mv "$DEST/$APP" "$TMP/old.app"; fi
ditto "$TMP/x/$APP" "$DEST/$APP"
# curl does not set the quarantine flag, so Gatekeeper does not ask. Clear it anyway in case
# the archive was fetched another way.
xattr -dr com.apple.quarantine "$DEST/$APP" 2>/dev/null || true

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Для проверок нужен Python из Command Line Tools: выполните xcode-select --install"
fi

say "Готово. Открываю AI Kill Switch."
[ -n "${AIKS_NO_OPEN:-}" ] || open "$DEST/$APP"
echo "Дальше: щит в строке меню → Install Kill Switch…, проверьте сайты и нажмите Keep Protection."
echo "Пользуетесь Happ, INCY или OneXray из App Store: Settings → VPN → Subscription, вставьте ссылку подписки."
