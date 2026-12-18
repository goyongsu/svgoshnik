#!/bin/bash
# Local developer build: no Developer ID, no Gatekeeper setting changes.
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$PWD"

if [[ "$(uname -s)" != Darwin ]]; then
    echo "Сборка доступна только на macOS." >&2
    exit 1
fi

if ! /usr/bin/xcodebuild -version >/dev/null 2>&1; then
    echo "Установи и один раз запусти полный Xcode. В Xcode → Settings → Locations выбери Command Line Tools." >&2
    exit 1
fi

if [[ ! -d "$ROOT/SVGoshnik.xcodeproj" ]]; then
    echo "Помести Build.command в папку проекта рядом с SVGoshnik.xcodeproj." >&2
    exit 1
fi

if /usr/bin/pgrep -x svgoshnik >/dev/null 2>&1; then
    echo "Сначала закрой запущенный svgoshnik (⌘Q), затем повтори сборку." >&2
    exit 1
fi

# Build entirely from source on this Mac, in a fresh temporary directory.
# Do not use any downloaded application bundle or cached build products.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/svgoshnik.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

ARCH="$(uname -m)"
case "$ARCH" in
    arm64|x86_64) ;;
    *) echo "Неподдерживаемая архитектура: $ARCH" >&2; exit 1 ;;
esac

echo "Сборка svgoshnik для ${ARCH}..."
/usr/bin/xcodebuild -project "$ROOT/SVGoshnik.xcodeproj" \
    -scheme svgoshnik -configuration Release \
    -derivedDataPath "$WORK/DerivedData" \
    -destination 'generic/platform=macOS' \
    ARCHS="$ARCH" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build

APP="$WORK/DerivedData/Build/Products/Release/svgoshnik.app"
test -x "$APP/Contents/MacOS/svgoshnik"

echo "Локальная подпись и проверка целостности…"
/usr/bin/codesign --force --sign - "$APP"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"

DEST="$ROOT/build/svgoshnik.app"
mkdir -p "$ROOT/build"
BACKUP=""
if [[ -e "$DEST" || -L "$DEST" ]]; then
    mkdir -p "$ROOT/build/LocalBackups"
    BACKUP="$ROOT/build/LocalBackups/svgoshnik-$(date +%Y%m%d-%H%M%S)-$$.app"
    mv "$DEST" "$BACKUP"
fi

# Only replace the previous local build after compilation and verification.
if ! mv "$APP" "$DEST"; then
    if [[ -n "$BACKUP" && ! -e "$DEST" && ! -L "$DEST" ]]; then
        mv "$BACKUP" "$DEST"
    fi
    echo "Не удалось разместить новый .app. Предыдущая сборка сохранена." >&2
    exit 1
fi

echo "Готово: $DEST"
if [[ -n "$BACKUP" ]]; then
    echo "Резервная копия: $BACKUP"
fi

echo "Запускаем локально собранное приложение…"
/usr/bin/open "$DEST"
