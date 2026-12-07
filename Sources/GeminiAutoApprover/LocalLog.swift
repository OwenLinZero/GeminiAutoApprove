import Darwin
import Foundation

enum AppLog {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/GeminiAutoApprover", isDirectory: true)
    static let local = LocalLog(directory: directory)
    static let samples = CardSampleStore(directory: directory.appendingPathComponent("CardSamples", isDirectory: true)) { message in
        DispatchQueue.main.async { log(message) }
    }

    static func formatTimestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    static func write(_ message: String) {
        let line = "\(formatTimestamp(Date())) \(message)"
        print(line)
        fflush(stdout)
        local.append(line)
    }
}

func log(_ message: String) {
    AppLog.write(message)
}

final class LocalLog {
    let fileURL: URL
    private let directory: URL
    private let previousURL: URL
    private let maxBytes: Int
    private let queue = DispatchQueue(label: "GeminiAutoApprover.local-log", qos: .utility)
    private var reportedFailure = false

    init(directory: URL, maxBytes: Int = 256 * 1024) {
        self.directory = directory
        self.maxBytes = maxBytes
        fileURL = directory.appendingPathComponent("activity.log")
        previousURL = directory.appendingPathComponent("activity.previous.log")
    }

    func append(_ line: String) {
        let entry = Data((line + "\n").utf8)
        queue.async {
            do {
                try self.write(entry)
                self.reportedFailure = false
            } catch {
                guard !self.reportedFailure else { return }
                self.reportedFailure = true
                let notice = "GeminiAutoApprove 本地日志暂不可写（\(error.localizedDescription)）\n"
                FileHandle.standardError.write(Data(notice.utf8))
            }
        }
    }

    func flush() {
        queue.sync {}
    }

    private func write(_ entry: Data) throws {
        // The installed app and a terminal instance may write here at the same time.
        try withPrivateDirectoryLock(directory) {
            let files = FileManager.default
            let bytes = (try? files.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue ?? 0
            if bytes > 0, bytes + entry.count > maxBytes {
                guard rename(fileURL.path, previousURL.path) == 0 else { throw posixError() }
            }
            let output = open(fileURL.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard output >= 0 else { throw posixError() }
            defer { close(output) }
            try FileHandle(fileDescriptor: output, closeOnDealloc: false).write(contentsOf: entry)
        }
    }
}

func withPrivateDirectoryLock<T>(_ directory: URL, _ work: () throws -> T) throws -> T {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    let lock = open(directory.appendingPathComponent(".lock").path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0 else { throw posixError() }
    defer { close(lock) }
    guard flock(lock, LOCK_EX) == 0 else { throw posixError() }
    return try work()
}

private func posixError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}
