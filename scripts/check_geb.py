#!/usr/bin/env python3
"""
[INPUT]: 仓库全部 Swift 源码、各目录 CLAUDE.md 与可执行脚本。
[OUTPUT]: 校验 L3 头部、L2 成员、生产文件行数、界面文案、日志子系统与 Bash 变量边界。
[POS]: 仓库结构与工程规范的自动化硬闸门，供 check.sh 调用。
[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAX_PRODUCTION_LINES = 800
REQUIRED_L3_MARKERS = (
    "[INPUT]:",
    "[OUTPUT]:",
    "[POS]:",
    "[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md",
)

# 检查直接传给界面控件的单语字面量。插值内容、日期格式与用户数据由行为测试覆盖。
UNLOCALIZED_LABEL = re.compile(
    r'\b(?:Button|Text|Label|TextField|Picker|Toggle|Menu|GroupBox|CommandMenu|DatePicker|'
    r'SettingsRow|EditorRow|accessibilityLabel|accessibilityHint|help|alert)\(\s*"[^"\\]*[\u4e00-\u9fff]'
)

errors: list[str] = []


def check_l3_and_code_rules():
    adjacent_unicode = re.compile(r"\$[A-Za-z_][A-Za-z_0-9]*(?=[^\x00-\x7F])")
    for script in sorted((ROOT / "scripts").glob("*.sh")):
        for number, line in enumerate(script.read_text(encoding="utf-8").splitlines(), 1):
            if match := adjacent_unicode.search(line):
                errors.append(f"[Bash 变量边界] {script.name}:{number} 请为 {match.group()} 加上花括号")
    for folder_name in ("FocusDesk", "FocusDeskTests", "FocusDeskUITests"):
        base = ROOT / folder_name
        for swift_file in sorted(base.rglob("*.swift")):
            rel = swift_file.relative_to(ROOT)
            text = swift_file.read_text(encoding="utf-8")
            lines = text.splitlines()
            head = "\n".join(lines[:25])
            for marker in REQUIRED_L3_MARKERS:
                if marker not in head:
                    errors.append(f"[L3 缺失] {rel} 缺少 {marker}")
            if folder_name == "FocusDesk":
                if len(lines) > MAX_PRODUCTION_LINES:
                    errors.append(f"[规模超限] {rel} 达到 {len(lines)} 行（上限 {MAX_PRODUCTION_LINES}）")
                for lineno, line in enumerate(lines, start=1):
                    if not line.lstrip().startswith(("//", "*")) and UNLOCALIZED_LABEL.search(line):
                        errors.append(f"[界面单语文案] {rel}:{lineno} 请提供中英文标题")
                    if "Logger(subsystem:" in line and "AppIdentity.subsystem" not in line:
                        errors.append(f"[日志不统一] {rel}:{lineno} 必须使用 AppIdentity.subsystem")


def check_l2_membership():
    checked_dirs = [
        ROOT / "FocusDesk",
        ROOT / "FocusDesk/App",
        ROOT / "FocusDesk/Domain",
        ROOT / "FocusDesk/Persistence",
        ROOT / "FocusDesk/Platform",
        ROOT / "FocusDesk/Features",
        ROOT / "FocusDesk/Features/Category",
        ROOT / "FocusDesk/Features/History",
        ROOT / "FocusDesk/Features/MenuBar",
        ROOT / "FocusDesk/Features/Planning",
        ROOT / "FocusDesk/Features/Preview",
        ROOT / "FocusDesk/Features/Ritual",
        ROOT / "FocusDesk/Features/Settings",
        ROOT / "FocusDesk/Features/Shared",
        ROOT / "FocusDesk/Features/Workbench",
        ROOT / "FocusDeskTests",
        ROOT / "FocusDeskUITests",
        ROOT / ".github",
        ROOT / ".github/workflows",
        ROOT / "scripts",
    ]
    entry_re = re.compile(r"^([A-Za-z0-9_.-]+\.(?:swift|sh|py|yml|plist)|[A-Za-z0-9_.-]+/):\s+")
    for directory in checked_dirs:
        doc = directory / "CLAUDE.md"
        if not doc.is_file():
            errors.append(f"[L2 缺失] {directory.relative_to(ROOT)}/CLAUDE.md 不存在")
            continue
        text = doc.read_text(encoding="utf-8")
        if "[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md" not in text:
            errors.append(f"[L2 协议缺失] {doc.relative_to(ROOT)} 缺少固定协议尾注")
        listed: set[str] = set()
        for line in text.splitlines():
            match = entry_re.match(line.strip())
            if match:
                listed.add(match.group(1))
        actual_files = {
            p.name
            for p in directory.iterdir()
            if p.is_file() and p.suffix in {".swift", ".sh", ".py", ".yml"} and not p.name.startswith(".")
        }
        actual_dirs = {
            p.name + "/"
            for p in directory.iterdir()
            if p.is_dir() and not p.name.startswith(".") and p.name != "__pycache__"
        }
        actual = actual_files | actual_dirs
        for missing in sorted(actual - listed):
            errors.append(f"[L2 漏记] {doc.relative_to(ROOT)} 未列出 {missing}")
        for ghost in sorted(listed - actual):
            errors.append(f"[L2 幽灵项] {doc.relative_to(ROOT)} 列出了不存在的 {ghost}")


def main() -> int:
    check_l3_and_code_rules()
    check_l2_membership()
    if errors:
        for item in errors:
            print(item, file=sys.stderr)
        print(f"GEB 与规范校验失败，共 {len(errors)} 项。", file=sys.stderr)
        return 1
    print("GEB 与代码规范硬闸门全部通过。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
