// swift-tools-version: 6.2
// [INPUT]: Swift Package Manager 与本机 macOS SDK。
// [OUTPUT]: 原生应用及 Swift Testing 构建入口。
// [POS]: 无需 Xcode 工程的完整构建与测试路径。
// [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
import PackageDescription
let appExcludes = [
    "Resources", "CLAUDE.md", "App/CLAUDE.md", "Domain/CLAUDE.md",
    "Persistence/CLAUDE.md", "Platform/CLAUDE.md", "Features/CLAUDE.md",
    "Features/MenuBar/CLAUDE.md", "Features/History/CLAUDE.md",
    "Features/Settings/CLAUDE.md", "Features/Shared/CLAUDE.md", "Features/Planning/CLAUDE.md",
    "Features/Workbench/CLAUDE.md", "Features/Preview/CLAUDE.md", "Features/Category/CLAUDE.md",
    "Features/Ritual/CLAUDE.md"
]
let package = Package(
    name: "FocusDesk",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "FocusDesk", targets: ["FocusDesk"])],
    targets: [
        .executableTarget(name: "FocusDesk", path: "FocusDesk", exclude: appExcludes),
        .testTarget(name: "FocusDeskTests", dependencies: ["FocusDesk"],
                    path: "FocusDeskTests", exclude: ["CLAUDE.md"])
    ],
    swiftLanguageModes: [.v6]
)
