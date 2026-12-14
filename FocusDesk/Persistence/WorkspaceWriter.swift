/**
 * [INPUT]: L10n、依赖工作区数据库路径和 Darwin 文件锁。
 * [OUTPUT]: 提供与应用写入生命周期一致的 WorkspaceWriter。
 * [POS]: 应用在数据库迁移与计时恢复之前取得写入权。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
import Darwin
import Foundation

final class WorkspaceWriter {
    private let descriptor: Int32

    init(database: URL) throws {
        let path = database.resolvingSymlinksInPath().appendingPathExtension("writer").path
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw FocusDeskError.invalid(L10n.text("无法取得工作区写入权限。请检查数据目录。", "No write access to the workspace. Check the data folder.")) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw FocusDeskError.invalid(L10n.text("另一份 FocusDesk 正在使用此工作区。请退出其中一份再重试。", "Another copy of FocusDesk is using this workspace. Quit one copy and try again."))
        }
        descriptor = fd
    }

    deinit { close(descriptor) }
}
