#!/bin/bash
# [INPUT]: 已安装的 Command Line Tools 与其当前 macOS SDK。
# [OUTPUT]: 为本次构建设置工具链、SDK 与测试宏路径。
# [POS]: 构建和测试共用入口；不修改全局 xcode-select。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail
export DEVELOPER_DIR="${FOCUSDESK_DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
FOCUSDESK_SDK="${FOCUSDESK_SDK:-$(/usr/bin/xcrun --sdk macosx --show-sdk-path)}"
if [ ! -d "$FOCUSDESK_SDK" ]; then
  echo "找不到 macOS SDK：${FOCUSDESK_SDK}。请通过 FOCUSDESK_SDK 指定已安装的 SDK。" >&2
  exit 1
fi
FOCUSDESK_SWIFT="$(/usr/bin/xcrun --find swift)"
FOCUSDESK_SWIFT_USR="$(cd "$(dirname "$FOCUSDESK_SWIFT")/.." && pwd)"
FOCUSDESK_TEST_PLUGIN="$FOCUSDESK_SWIFT_USR/lib/swift/host/plugins/testing/libTestingMacros.dylib"

# SDK 编译版本与最低运行版本分别传入链接器，避免产物误记为 26.0 SDK。
FOCUSDESK_SDK_VERSION="$(/usr/bin/xcrun --sdk "$FOCUSDESK_SDK" --show-sdk-version)"
FOCUSDESK_LINK_ARGUMENTS=(-Xlinker -platform_version -Xlinker macos -Xlinker 26.0 -Xlinker "$FOCUSDESK_SDK_VERSION")
