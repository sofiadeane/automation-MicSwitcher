import Foundation

/// Makes sure only one background copy runs, using an advisory `flock` on a file
/// in our support folder. The kernel drops the lock automatically if we crash,
/// so there's no stale-lock cleanup to worry about.
final class InstanceLock {
    private let url: URL
    private var descriptor: Int32 = -1

    init(url: URL) {
        self.url = url
    }

    deinit { release() }

    /// Returns false if another copy already holds the lock.
    func acquire() -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return false }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false
        }
        ftruncate(fd, 0)
        let pid = "\(getpid())\n"
        _ = pid.withCString { write(fd, $0, strlen($0)) }
        descriptor = fd
        return true
    }

    func release() {
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        close(descriptor)
        descriptor = -1
    }

    /// Peeks without taking the lock for long: returns the PID of the running agent, if any.
    static func runningAgentPID(lockFile: URL) -> Int32? {
        let fd = open(lockFile.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 {
            flock(fd, LOCK_UN) // nobody holds it, so nothing is running
            return nil
        }
        let contents = (try? String(contentsOf: lockFile, encoding: .utf8)) ?? ""
        return Int32(contents.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
