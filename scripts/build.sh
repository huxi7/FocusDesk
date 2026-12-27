#!/bin/bash
# [INPUT]: toolchain.sh、应用源码、LICENSE、已校验分层图标与可选发布模式（personal / --public）。
# [OUTPUT]: 输出带原生分层图标并严格签名的唯一 FocusDesk.app；默认开启界面预览，--public 剥离预览。
# [POS]: 统一单应用构建入口；产物位于 noindex 目录，避免 Spotlight 重复索引。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

MODE="personal"
SHOWS_PREVIEW="true"
OUTPUT_DIRECTORY="$PROJECT_ROOT/build/staging.noindex"

case "${1:-personal}" in
  personal|--personal)
    MODE="personal"
    SHOWS_PREVIEW="true"
    OUTPUT_DIRECTORY="$PROJECT_ROOT/build/staging.noindex"
    ;;
  public|--public)
    MODE="public"
    SHOWS_PREVIEW="false"
    OUTPUT_DIRECTORY="$PROJECT_ROOT/build/public.noindex"
    ;;
  *)
    echo "用法：scripts/build.sh [personal|--public]" >&2
    exit 2
    ;;
esac

if [ "$#" -gt 1 ]; then
  echo "用法：scripts/build.sh [personal|--public]" >&2
  exit 2
fi

APP_NAME="FocusDesk"
BUNDLE_ID="local.focusdesk.app"

source scripts/toolchain.sh
python3 scripts/native-icon.py
"$FOCUSDESK_SWIFT" build --sdk "$FOCUSDESK_SDK" --scratch-path .build/standalone -c release "${FOCUSDESK_LINK_ARGUMENTS[@]}"
BIN_PATH="$("$FOCUSDESK_SWIFT" build --sdk "$FOCUSDESK_SDK" --scratch-path .build/standalone -c release "${FOCUSDESK_LINK_ARGUMENTS[@]}" --show-bin-path)"
BUILT_SDK="$(/usr/bin/xcrun vtool -show-build "$BIN_PATH/FocusDesk" | awk '$1 == "sdk" { print $2; exit }')"
if [ "$BUILT_SDK" != "$FOCUSDESK_SDK_VERSION" ]; then
  echo "构建 SDK 标识不一致：预期 ${FOCUSDESK_SDK_VERSION}，实际 ${BUILT_SDK}。停止打包。" >&2
  exit 1
fi

APP_PATH="$OUTPUT_DIRECTORY/$APP_NAME.app"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
STAGED_EXECUTABLE="$(mktemp "$APP_PATH/Contents/MacOS/.FocusDesk.XXXXXX")"
trap 'rm -f "$STAGED_EXECUTABLE"' EXIT
cp "$BIN_PATH/FocusDesk" "$STAGED_EXECUTABLE"
chmod 755 "$STAGED_EXECUTABLE"
mv -f "$STAGED_EXECUTABLE" "$APP_PATH/Contents/MacOS/FocusDesk"

cp FocusDesk/Resources/Info.plist "$APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $APP_NAME" "$APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $APP_NAME" "$APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable FocusDesk" "$APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :FocusDeskShowsPreview $SHOWS_PREVIEW" "$APP_PATH/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :DTSDKName string macosx$FOCUSDESK_SDK_VERSION" "$APP_PATH/Contents/Info.plist"

python3 scripts/native-icon.py --install "$APP_PATH"
cp LICENSE "$APP_PATH/Contents/Resources/LICENSE"
codesign --force --sign - "$APP_PATH"
codesign --verify --strict "$APP_PATH"
echo "$APP_PATH ($MODE, preview=$SHOWS_PREVIEW)"
