#!/usr/bin/env python3
"""
[INPUT]: 应用和测试源码、已编译原生分层图标。
[OUTPUT]: 两种应用身份的工程；共用图标资源与测试方案。
[POS]: 用标准库维护构建元数据，不引入工程生成依赖。
[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
"""
from pathlib import Path
import hashlib

ROOT = Path(__file__).resolve().parent.parent
PROJECT = ROOT / "FocusDesk.xcodeproj"
objects = {}


def uid(value):
    return hashlib.sha256(value.encode()).hexdigest()[:24].upper()


def quote(value):
    return '"' + str(value).replace('\\', '\\\\').replace('"', '\\"') + '"'


def obj(key, fields):
    identifier = uid(key)
    objects[identifier] = fields
    return identifier


def array(values):
    return "(" + ", ".join(values) + ",)" if values else "()"


def configurations(key, extra, overrides=None):
    ids = []
    for name in ["Debug", "Release"]:
        settings = {
            "CLANG_ENABLE_MODULES": "YES", "MACOSX_DEPLOYMENT_TARGET": "26.0",
            "SDKROOT": "macosx", "SWIFT_VERSION": "6.0",
            "SWIFT_STRICT_CONCURRENCY": "complete", "CODE_SIGN_IDENTITY": '"-"',
            "CODE_SIGN_STYLE": "Manual", "COMBINE_HIDPI_IMAGES": "YES",
            "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"' if name == "Debug" else '"-O"',
            "ENABLE_TESTABILITY": "YES" if name == "Debug" else "NO",
            "DEBUG_INFORMATION_FORMAT": "dwarf" if name == "Debug" else '"dwarf-with-dsym"',
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": '"DEBUG $(inherited)"' if name == "Debug" else '"$(inherited)"',
        }
        settings.update(extra)
        settings.update((overrides or {}).get(name, {}))
        content = "{ " + " ".join(f"{k} = {v};" for k, v in settings.items()) + " }"
        ids.append(obj(key + name, {"isa": "XCBuildConfiguration", "buildSettings": content, "name": name}))
    return obj(key + "configs", {"isa": "XCConfigurationList", "buildConfigurations": array(ids),
                                "defaultConfigurationIsVisible": "0", "defaultConfigurationName": "Release"})


products = []
groups = []
targets = []
app_target = uid("targetFocusDesk")
project_id = uid("project")
for name, folder, product_type, extension in [
    ("FocusDesk", "FocusDesk", "com.apple.product-type.application", "app"),
    ("FocusDeskTests", "FocusDeskTests", "com.apple.product-type.bundle.unit-test", "xctest"),
    ("FocusDeskUITests", "FocusDeskUITests", "com.apple.product-type.bundle.ui-testing", "xctest"),
]:
    references, build_files = [], []
    for file in sorted((ROOT / folder).rglob("*.swift")):
        path = str(file.relative_to(ROOT))
        reference = obj("file" + path, {"isa": "PBXFileReference", "lastKnownFileType": "sourcecode.swift",
                         "path": quote(path), "sourceTree": "SOURCE_ROOT"})
        references.append(reference)
        build_files.append(obj("build" + path, {"isa": "PBXBuildFile", "fileRef": reference}))
    resource_files = []
    if name == "FocusDesk":
        for filename in ["Assets.car", "FocusDesk.icns"]:
            path = "FocusDesk/Resources/CompiledIcon/" + filename
            reference = obj("file" + path, {"isa": "PBXFileReference", "lastKnownFileType": "file",
                            "path": quote(path), "sourceTree": "SOURCE_ROOT"})
            references.append(reference)
            resource_files.append(obj("build" + path, {"isa": "PBXBuildFile", "fileRef": reference}))
    groups.append(obj("group" + name, {"isa": "PBXGroup", "children": array(references), "name": name, "sourceTree": '"<group>"'}))
    product = obj("product" + name, {"isa": "PBXFileReference", "explicitFileType": "wrapper.application" if extension == "app" else "wrapper.cfbundle",
                  "includeInIndex": "0", "path": quote(name + "." + extension), "sourceTree": "BUILT_PRODUCTS_DIR"})
    products.append(product)
    phases = [obj("sources" + name, {"isa": "PBXSourcesBuildPhase", "buildActionMask": "2147483647", "files": array(build_files), "runOnlyForDeploymentPostprocessing": "0"}),
              obj("frameworks" + name, {"isa": "PBXFrameworksBuildPhase", "buildActionMask": "2147483647", "files": "()", "runOnlyForDeploymentPostprocessing": "0"}),
              obj("resources" + name, {"isa": "PBXResourcesBuildPhase", "buildActionMask": "2147483647", "files": array(resource_files), "runOnlyForDeploymentPostprocessing": "0"})]
    settings = {"PRODUCT_NAME": '"$(TARGET_NAME)"', "PRODUCT_BUNDLE_IDENTIFIER": quote("local.focusdesk." + ("app" if name == "FocusDesk" else name)),
                "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/../Frameworks @loader_path/../Frameworks"'}
    dependencies = []
    overrides = {}
    if name == "FocusDesk":
        settings["INFOPLIST_FILE"] = '"FocusDesk/Resources/Info.plist"'
        settings["GENERATE_INFOPLIST_FILE"] = "NO"
        settings["PRODUCT_MODULE_NAME"] = "FocusDesk"
        settings["EXECUTABLE_NAME"] = "FocusDesk"
        overrides["Debug"] = {
            "PRODUCT_NAME": quote("FocusDesk Dev"),
            "PRODUCT_BUNDLE_IDENTIFIER": quote("local.focusdesk.app.dev"),
        }
    else:
        settings["GENERATE_INFOPLIST_FILE"] = "YES"
        if name == "FocusDeskTests":
            settings["TEST_HOST"] = '"$(BUILT_PRODUCTS_DIR)/FocusDesk.app/Contents/MacOS/FocusDesk"'
            settings["BUNDLE_LOADER"] = '"$(TEST_HOST)"'
            overrides["Debug"] = {
                "TEST_HOST": quote("$(BUILT_PRODUCTS_DIR)/FocusDesk Dev.app/Contents/MacOS/FocusDesk"),
            }
        else:
            settings["TEST_TARGET_NAME"] = "FocusDesk"
        proxy = obj("proxy" + name, {"isa": "PBXContainerItemProxy", "containerPortal": project_id, "proxyType": "1", "remoteGlobalIDString": app_target, "remoteInfo": "FocusDesk"})
        dependencies.append(obj("dependency" + name, {"isa": "PBXTargetDependency", "target": app_target, "targetProxy": proxy}))
    target = obj("target" + name, {"isa": "PBXNativeTarget", "buildConfigurationList": configurations(name, settings, overrides),
                "buildPhases": array(phases), "buildRules": "()", "dependencies": array(dependencies), "name": name,
                "productName": name, "productReference": product, "productType": quote(product_type)})
    targets.append(target)

product_group = obj("products", {"isa": "PBXGroup", "children": array(products), "name": "Products", "sourceTree": '"<group>"'})
main_group = obj("main", {"isa": "PBXGroup", "children": array(groups + [product_group]), "sourceTree": '"<group>"'})
obj("project", {"isa": "PBXProject", "attributes": "{ BuildIndependentTargetsInParallel = YES; LastUpgradeCheck = 2600; }",
                "buildConfigurationList": configurations("project", {}), "compatibilityVersion": '"Xcode 16.0"',
                "developmentRegion": "zh_CN", "hasScannedForEncodings": "0", "knownRegions": "(zh_CN, en, Base,)",
                "mainGroup": main_group, "productRefGroup": product_group, "projectDirPath": '""', "projectRoot": '""', "targets": array(targets)})
PROJECT.mkdir(exist_ok=True)
lines = ["// !$*UTF8*$!",
         "// [INPUT]: scripts/generate_project.py 与源码成员。",
         "// [OUTPUT]: 开发和日常应用目标及测试宿主配置。",
         "// [POS]: 生成的 Xcode 工程；从脚本修改构建规则。",
         "// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md",
         "{", "archiveVersion = 1;", "classes = {};", "objectVersion = 77;", "objects = {"]
for identifier, fields in sorted(objects.items()):
    lines.append(identifier + " = { " + " ".join(k + " = " + v + ";" for k, v in fields.items()) + " };")
lines += ["};", "rootObject = " + project_id + ";", "}"]
(PROJECT / "project.pbxproj").write_text("\n".join(lines) + "\n")

scheme_dir = PROJECT / "xcshareddata" / "xcschemes"
scheme_dir.mkdir(parents=True, exist_ok=True)


def reference(name, extension, development=False):
    product_name = "FocusDesk Dev" if development and name == "FocusDesk" else name
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("target" + name)}" BuildableName="{product_name}.{extension}" BlueprintName="{name}" ReferencedContainer="container:FocusDesk.xcodeproj"/>'


scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<!--
[INPUT]: scripts/generate_project.py 与工程目标。
[OUTPUT]: Debug 开发运行和测试、Release 日常归档。
[POS]: 共享构建方案；测试参数隔离数据。
[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-->
<Scheme LastUpgradeVersion="2600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{reference("FocusDesk", "app", development=True)}</BuildActionEntry>
</BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="NO"><CommandLineArguments><CommandLineArgument argument="--ui-testing" isEnabled="YES"/></CommandLineArguments><Testables>
<TestableReference skipped="NO">{reference("FocusDeskTests", "xctest")}</TestableReference>
<TestableReference skipped="NO">{reference("FocusDeskUITests", "xctest")}</TestableReference>
</Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference("FocusDesk", "app", development=True)}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference("FocusDesk", "app")}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/>
<ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
(scheme_dir / "FocusDesk.xcscheme").write_text(scheme)
print(PROJECT)
