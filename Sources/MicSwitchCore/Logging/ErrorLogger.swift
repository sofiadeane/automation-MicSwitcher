import Foundation

public enum LogLevel: String, Codable, Sendable, CaseIterable, Comparable {
    case error
    case info
    case debug

    private var rank: Int {
        switch self {
        case .error: 0
        case .info: 1
        case .debug: 2
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rank < rhs.rank }
}

/// Anything that wants to write to the log. Tests swap in an in-memory version.
@MainActor
public protocol EventLogging: AnyObject {
    func log(_ level: LogLevel, _ message: String)
}

public extension EventLogging {
    func error(_ message: String) { log(.error, message) }
    func info(_ message: String) { log(.info, message) }
    func debug(_ message: String) { log(.debug, message) }
}

/// A tiny rotating file logger. Errors only by default.
///
/// We don't use the unified system log for app data on purpose: those entries
/// outlive an uninstall, and the brief was clear that uninstalling should take
/// the logs with it.
@MainActor
public final class ErrorLogger: EventLogging {
    public private(set) var settings: Configuration.Logging
    private let file: URL
    private let dateFormatter = ISO8601DateFormatter()

    public init(file: URL, settings: Configuration.Logging = .init()) {
        self.file = file
        self.settings = settings
    }

    public func update(settings: Configuration.Logging) {
        self.settings = settings
    }

    public func log(_ level: LogLevel, _ message: String) {
        guard level <= settings.level else { return }
        let line = "\(dateFormatter.string(from: Date())) [\(level.rawValue.uppercased())] \(message)\n"
        // Logging must never take the app down, so failures here are swallowed.
        try? rotateIfNeeded(adding: line.utf8.count)
        try? append(line)
    }

    private func append(_ line: String) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(line.utf8))
    }

    /// Shifts micswitch.log → .1 → .2 … and drops the oldest, so we never keep more than `maxFiles`.
    private func rotateIfNeeded(adding byteCount: Int) throws {
        let limit = Int(settings.maxFileSizeMB * 1_048_576)
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let currentSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard currentSize + byteCount > limit else { return }

        let manager = FileManager.default
        let archiveCount = max(settings.maxFiles - 1, 0)
        try? manager.removeItem(at: archive(number: archiveCount))
        if archiveCount > 0 {
            for number in stride(from: archiveCount - 1, through: 1, by: -1) {
                try? manager.moveItem(at: archive(number: number), to: archive(number: number + 1))
            }
            try manager.moveItem(at: file, to: archive(number: 1))
        } else {
            try manager.removeItem(at: file)
        }
    }

    private func archive(number: Int) -> URL {
        file.deletingLastPathComponent().appendingPathComponent("\(file.lastPathComponent).\(number)")
    }
}
