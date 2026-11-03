#!/bin/bash
# [INPUT]: toolchain.sh、Swift Testing 与 SQLite 集成测试。
# [OUTPUT]: 全部业务、恢复、数据库和备份测试结果。
# [POS]: 复用旧命令名，测试已覆盖正式 SQLite 磁盘实现。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
source scripts/toolchain.sh
PLUGIN_ARGUMENTS=()
if [ -f "$FOCUSDESK_TEST_PLUGIN" ]; then
  PLUGIN_ARGUMENTS=(-Xswiftc -load-plugin-library -Xswiftc "$FOCUSDESK_TEST_PLUGIN")
fi
"$FOCUSDESK_SWIFT" test --sdk "$FOCUSDESK_SDK" --scratch-path .build/standalone "${FOCUSDESK_LINK_ARGUMENTS[@]}" "${PLUGIN_ARGUMENTS[@]}" "$@"
