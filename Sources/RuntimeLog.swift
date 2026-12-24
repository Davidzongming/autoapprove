import Darwin
import Foundation

struct RuntimeLog {
    var url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/AutoApprove.log")

    /// Text from a card or a setting must not start a new line, and so a false entry, in the log.
    static func oneLine(_ text: String) -> String {
        text.split(omittingEmptySubsequences: false) { $0.isNewline }.joined(separator: " ")
    }

    func append(_ line: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: Data((line + "\n").utf8))
    }
}
