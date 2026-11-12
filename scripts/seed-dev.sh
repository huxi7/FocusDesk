#!/bin/bash
# [INPUT]: 业务源文件、seed-sample.swift、toolchain.sh 与显式写入参数。
# [OUTPUT]: 独立编译的 Dev 模拟数据工具；空库填充或无备份重置。
# [POS]: 不装入正式应用；工具仅访问 Dev，拒绝并发进程。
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
  scripts/seed-sample.swift scripts/seed-dev.swift -o .build/dev-tools/seed-dev
.build/dev-tools/seed-dev "$@"
