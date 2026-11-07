#!/usr/bin/env python3
# [INPUT]: FocusDesk.icon、Xcode actool 或已校验的云端编译资源。
# [OUTPUT]: 编译分层 Assets.car 和 ICNS；向两种身份的应用写入图标。
# [POS]: 图标编译与打包边界；本机 CLT 构建复用云端产物。
# [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
import argparse
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCUMENT = ROOT / 'FocusDesk/Resources/FocusDesk.icon'
OUTPUT_NAMES = ('Assets.car', 'FocusDesk.icns', 'icon-info.plist')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sources():
    document = json.loads((DOCUMENT / 'icon.json').read_text())
    paths = [DOCUMENT / 'icon.json']
    for group in document['groups']:
        for layer in group['layers']:
            path = (DOCUMENT / 'Assets' / layer['image-name']).resolve()
            if not path.is_relative_to(DOCUMENT.resolve()) or not path.is_file():
                raise RuntimeError('图标素材路径无效')
            paths.append(path)
    return {str(p.relative_to(DOCUMENT.resolve())): digest(p)
            for p in sorted({p.resolve() for p in paths})}


def validate(compiled):
    manifest = json.loads((compiled / 'manifest.json').read_text())
    if manifest['sources'] != sources():
        raise RuntimeError('云端图标源摘要不符，请重新编译')
    for name in OUTPUT_NAMES:
        if digest(compiled / name) != manifest['outputs'][name]:
            raise RuntimeError(f'编译资源摘要不符：{name}')


def compile_icon(destination):
    source_hashes = sources()
    destination.mkdir(parents=True, exist_ok=False)
    subprocess.run([
        'xcrun', 'actool', str(DOCUMENT), '--compile', str(destination),
        '--output-format', 'human-readable-text', '--notices', '--warnings',
        '--output-partial-info-plist', str(destination / 'icon-info.plist'),
        '--app-icon', 'FocusDesk', '--include-all-app-icons',
        '--enable-on-demand-resources', 'NO', '--development-region', 'zh_CN',
        '--target-device', 'mac', '--minimum-deployment-target', '26.0',
        '--platform', 'macosx', '--lightweight-asset-runtime-mode=enabled',
    ], check=True)
    for name in OUTPUT_NAMES:
        if (destination / name).stat().st_size == 0:
            raise RuntimeError(f'编译资源为空：{name}')
    manifest = {
        'sources': source_hashes,
        'outputs': {name: digest(destination / name) for name in OUTPUT_NAMES},
        'xcode': subprocess.check_output(['xcodebuild', '-version'], text=True).strip(),
        'repository': os.environ.get('GITHUB_REPOSITORY'),
        'run_id': os.environ.get('GITHUB_RUN_ID'),
        'commit': os.environ.get('GITHUB_SHA'),
    }
    (destination / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    validate(destination)


def install(app, compiled):
    validate(compiled)
    info_path = app / 'Contents/Info.plist'
    info = plistlib.loads(info_path.read_bytes())
    if info.get('CFBundleIdentifier') not in ('local.focusdesk.app', 'local.focusdesk.app.dev'):
        raise RuntimeError('拒绝写入 FocusDesk 以外的应用')
    generated = plistlib.loads((compiled / 'icon-info.plist').read_bytes())
    icon_info = {k: v for k, v in generated.items() if k.startswith('CFBundleIcon')}
    if icon_info.get('CFBundleIconName') != 'FocusDesk':
        raise RuntimeError('原生图标名称无效')
    resources = app / 'Contents/Resources'
    resources.mkdir(exist_ok=True)
    for name in ('Assets.car', 'FocusDesk.icns'):
        shutil.copy2(compiled / name, resources / name)
    for key in list(info):
        if key.startswith('CFBundleIcon'):
            del info[key]
    info.update(icon_info)
    info_path.write_bytes(plistlib.dumps(info))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='编译与装配 FocusDesk 原生分层图标')
    parser.add_argument('--output', type=Path)
    parser.add_argument('--compiled', type=Path, default=ROOT / 'FocusDesk/Resources/CompiledIcon')
    parser.add_argument('--install', type=Path)
    args = parser.parse_args()
    if args.output:
        compile_icon(args.output.resolve())
    elif args.install:
        install(args.install.resolve(), args.compiled.resolve())
    else:
        validate(args.compiled.resolve())
        print('分层图标源与编译资源摘要一致')
