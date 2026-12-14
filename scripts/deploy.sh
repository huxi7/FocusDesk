#!/bin/bash
# [INPUT]: test-core.sh、build.sh、本机运行状态与 ~/Library/Application Support/FocusDesk。
# [OUTPUT]: 校验本机包的预览开关，备份数据库后替换 /Applications/FocusDesk.app。
# [POS]: 本机日常更新入口。对外打包由 build.sh --public 执行。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

SKIP_TESTS=0
CONFIRM_RUNNING=0
NO_LAUNCH=0

for arg in "$@"; do
  case "$arg" in
    --public)
      echo "本机更新保留界面预览。生成对外分享包请运行 scripts/build.sh --public。" >&2
      exit 2
      ;;
    --skip-tests) SKIP_TESTS=1 ;;
    --yes|-y) CONFIRM_RUNNING=1 ;;
    --no-launch) NO_LAUNCH=1 ;;
    *)
      echo "用法：scripts/deploy.sh [--skip-tests] [--yes] [--no-launch]" >&2
      exit 2
      ;;
  esac
done

BUNDLE_ID="local.focusdesk.app"
TARGET_APP="/Applications/FocusDesk.app"
DATA_DIR="$HOME/Library/Application Support/FocusDesk"
DB_FILE="$DATA_DIR/Workspace.sqlite"
BACKUP_DIR="$DATA_DIR/Backups"

if [ "$SKIP_TESTS" -eq 0 ]; then
  echo "==> [1/5] 运行全部核心与 SQLite 测试..."
  scripts/test-core.sh
else
  echo "==> [1/5] 已跳过测试（--skip-tests）"
fi

echo "==> [2/5] 构建带界面预览的本机 FocusDesk.app..."
scripts/build.sh personal >/dev/null
SOURCE_APP="$PROJECT_ROOT/build/staging.noindex/FocusDesk.app"
codesign --verify --strict "$SOURCE_APP"
if [ "$(plutil -extract FocusDeskShowsPreview raw -expect bool -o - "$SOURCE_APP/Contents/Info.plist")" != "true" ]; then
  echo "构建包未开启界面预览，已停止本机更新。" >&2
  exit 1
fi

echo "==> [3/5] 检查运行状态与活跃计时..."
IS_RUNNING=0
if pgrep -f "$TARGET_APP/Contents/MacOS/FocusDesk" >/dev/null 2>&1; then
  IS_RUNNING=1
fi

if [ "$IS_RUNNING" -eq 1 ] && [ -f "$DB_FILE" ]; then
  ACTIVE_TITLE="$(sqlite3 -readonly "$DB_FILE" "SELECT title FROM sessions WHERE status = 'running' LIMIT 1;" 2>/dev/null || true)"
  if [ -n "$ACTIVE_TITLE" ] && [ "$CONFIRM_RUNNING" -eq 0 ]; then
    echo "检测到正在计时：「${ACTIVE_TITLE}」。" >&2
    echo "请先在菜单栏暂停或结束计时，或传入 --yes 确认（退出时会自动暂停并保存）。" >&2
    exit 3
  fi
fi

if [ "$IS_RUNNING" -eq 1 ]; then
  echo "    正在优雅退出 FocusDesk（保存计时、合并 WAL 并等待备份）..."
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do
    if ! pgrep -f "$TARGET_APP/Contents/MacOS/FocusDesk" >/dev/null 2>&1; then
      break
    fi
    sleep 0.25
  done
  if pgrep -f "$TARGET_APP/Contents/MacOS/FocusDesk" >/dev/null 2>&1; then
    echo "FocusDesk 未在 10 秒内退出（可能存在未保存错误弹窗）。已取消替换。" >&2
    exit 1
  fi
fi

echo "==> [4/5] 创建升级前 SQLite 保护快照..."
if [ -f "$DB_FILE" ]; then
  mkdir -p "$BACKUP_DIR"
  STAMP="$(date +%Y%m%d-%H%M%S)"
  PRE_UPGRADE="$BACKUP_DIR/pre-upgrade-$STAMP.sqlite"
  python3 - "$DB_FILE" "$PRE_UPGRADE" <<'PY'
import sqlite3, sys
src_path, dst_path = sys.argv[1], sys.argv[2]
with sqlite3.connect(f"file:{src_path}?mode=ro", uri=True) as src, sqlite3.connect(dst_path) as dst:
    src.backup(dst)
    check = dst.execute("PRAGMA quick_check(1)").fetchone()
    if not check or check[0] != "ok":
        raise SystemExit(1)
PY
  # 只保留最近 5 份升级前 SQLite 快照，避免占满目录。
  ls -1t "$BACKUP_DIR"/pre-upgrade-*.sqlite 2>/dev/null | tail -n +6 | while IFS= read -r old; do
    [ -n "$old" ] && rm -f "$old"
  done
  echo "    已备份：$PRE_UPGRADE"
else
  echo "    尚无现有数据库，跳过升级前快照。"
fi

echo "==> [5/5] 原子替换 $TARGET_APP..."
STAGING_TARGET="/Applications/.FocusDesk-staging-$$.app"
ROLLBACK_TARGET="/Applications/.FocusDesk-old-$$.app"
cleanup_staging() {
  rm -rf "$STAGING_TARGET"
}
trap cleanup_staging EXIT

ditto "$SOURCE_APP" "$STAGING_TARGET"
codesign --verify --strict "$STAGING_TARGET"

if [ -d "$TARGET_APP" ]; then
  mv "$TARGET_APP" "$ROLLBACK_TARGET"
fi

if mv "$STAGING_TARGET" "$TARGET_APP" && codesign --verify --strict "$TARGET_APP"; then
  rm -rf "$ROLLBACK_TARGET"
else
  echo "替换或验签失败，正在回滚旧版..." >&2
  rm -rf "$TARGET_APP"
  if [ -d "$ROLLBACK_TARGET" ]; then
    mv "$ROLLBACK_TARGET" "$TARGET_APP"
  fi
  exit 1
fi

if [ "$NO_LAUNCH" -eq 0 ]; then
  open "$TARGET_APP"
  sleep 1
  if pgrep -f "$TARGET_APP/Contents/MacOS/FocusDesk" >/dev/null 2>&1; then
    echo "完成：已更新并启动 $TARGET_APP"
  else
    echo "警告：已更新 ${TARGET_APP}，但未检测到启动进程，请手动打开核查。" >&2
    exit 1
  fi
else
  echo "完成：已更新 ${TARGET_APP}（未启动，--no-launch）"
fi
