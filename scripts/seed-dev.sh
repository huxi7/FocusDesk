#!/bin/bash
# [INPUT]: 现有业务源文件、toolchain.sh 与显式写入参数。
# [OUTPUT]: 独立编译的 Dev 空库模拟数据工具。
# [POS]: 不装入正式应用；工具本身拒绝覆盖与并发 Dev。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
source scripts/toolchain.sh
mkdir -p .build/dev-tools
FOCUSDESK_SWIFTC="${FOCUSDESK_SWIFT%/*}/swiftc"
"$FOCUSDESK_SWIFTC" -parse-as-library -swift-version 6 \
  -sdk "$FOCUSDESK_SDK" -target arm64-apple-macos26.0 \
  FocusDesk/AppIdentity.swift FocusDesk/Domain/*.swift FocusDesk/Persistence/*.swift \
  scripts/seed-dev.swift -o .build/dev-tools/seed-dev
.build/dev-tools/seed-dev "$@"
