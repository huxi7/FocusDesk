#!/bin/bash
# [INPUT]: build.sh、seed-dev.sh 与可选的真实库只读备份。
# [OUTPUT]: 在 /tmp 隔离目录中以新进程启动 FocusDesk.app，零触碰真实学习库。
# [POS]: 替代独立 Dev 应用的轻量实验沙盒；支持空库、120 日示例与真实库只读副本。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

MODE="empty"
REBUILD=0
LAUNCH_ARGS=()

for arg in "$@"; do
  case "$arg" in
    --empty) MODE="empty" ;;
    --seeded) MODE="seeded" ;;
    --copy-live) MODE="copy-live" ;;
    --build) REBUILD=1 ;;
    --workbench) LAUNCH_ARGS+=("--show-workbench") ;;
    --preview) LAUNCH_ARGS+=("--show-interface-preview") ;;
    *)
      echo "用法：scripts/sandbox.sh [--empty|--seeded|--copy-live] [--build] [--workbench] [--preview]" >&2
      exit 2
      ;;
  esac
done

APP_PATH="$PROJECT_ROOT/build/staging.noindex/FocusDesk.app"
if [ "$REBUILD" -eq 1 ] || [ ! -d "$APP_PATH" ]; then
  scripts/build.sh personal >/dev/null
fi

SANDBOX_DIR="/tmp/focusdesk-sandbox-$MODE"
rm -rf "$SANDBOX_DIR"
mkdir -p "$SANDBOX_DIR"

case "$MODE" in
  empty)
    ;;
  seeded)
    scripts/seed-dev.sh --write-directory "$SANDBOX_DIR"
    ;;
  copy-live)
    LIVE_DB="$HOME/Library/Application Support/FocusDesk/Workspace.sqlite"
    if [ ! -f "$LIVE_DB" ]; then
      echo "未找到真实数据库：$LIVE_DB" >&2
      exit 1
    fi
    python3 - "$LIVE_DB" "$SANDBOX_DIR/Workspace.sqlite" <<'PY'
import sqlite3, sys
with sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True) as src, sqlite3.connect(sys.argv[2]) as dst:
    src.backup(dst)
PY
    echo "已复制真实库快照到隔离沙盒：$SANDBOX_DIR"
    ;;
esac

echo "正在启动隔离沙盒（$MODE）：$SANDBOX_DIR"
open -n "$APP_PATH" --args --test-data-directory "$SANDBOX_DIR" "${LAUNCH_ARGS[@]}"
