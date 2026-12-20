#!/bin/bash
# [INPUT]: test-core.sh、native-icon.py、check_geb.py、seed-dev.sh 与 build.sh 的构建参数。
# [OUTPUT]: 一次性验证测试、图标摘要、GEB 三层一致、120 日示例与完整发布包构建。
# [POS]: 周末迭代的统一质量硬闸门；每次提交或安装前只需执行此命令。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"

echo "==> [1/5] 核心与 SQLite 测试"
scripts/test-core.sh

echo "==> [2/5] 图标资源摘要校验"
python3 scripts/native-icon.py

echo "==> [3/5] GEB 三层结构与规范硬闸门"
python3 scripts/check_geb.py

echo "==> [4/5] 120 日沙盒示例完整性校验"
scripts/seed-dev.sh --verify

echo "==> [5/5] 统一应用包构建与严格验签"
scripts/build.sh "$@"

echo "全部硬闸门验证通过。"
