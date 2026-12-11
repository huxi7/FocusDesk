#!/bin/bash
# [INPUT]: 业务源文件、seed-sample.swift、toolchain.sh 与校验或隔离目录参数。
# [OUTPUT]: 独立编译的 120 日沙盒示例工具；验证样本或写入指定隔离目录。
# [POS]: 不装入正式应用；拒绝写入真实学习库目录。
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
