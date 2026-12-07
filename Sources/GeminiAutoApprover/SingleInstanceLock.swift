import Darwin
import Foundation

/// Process-level exclusive file lock preventing duplicate app instances.
final class SingleInstanceLock {
    private var fileDescriptor: Int32

    private init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    /// Attempts to acquire a non-blocking exclusive lock in `directory`.
    /// Returns `nil` when another process already holds the lock.
    static func acquire(in directory: URL, name: String = ".instance.lock") throws -> SingleInstanceLock? {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let lockPath = directory.appendingPathComponent(name).path
        let fd = open(lockPath, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            return SingleInstanceLock(fileDescriptor: fd)
        }
        let code = errno
        close(fd)
        if code == EWOULDBLOCK || code == EAGAIN {
            return nil
        }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    func release() {
        guard fileDescriptor >= 0 else { return }
        flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
        fileDescriptor = -1
    }

    deinit {
        release()
    }
}
