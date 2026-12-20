import Foundation

/// Where MicSwitch keeps its runtime files. All of it lives in the user's Library,
/// and the uninstaller removes exactly these folders.
public struct AppPaths: Sendable {
    public var supportDirectory: URL
    public var logsDirectory: URL

    public init(supportDirectory: URL, logsDirectory: URL) {
        self.supportDirectory = supportDirectory
        self.logsDirectory = logsDirectory
    }

    public static let bundleIdentifier = "local.micswitch.MicSwitch"

    public static var standard: AppPaths {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        return AppPaths(
            supportDirectory: library.appendingPathComponent("Application Support/MicSwitch"),
            logsDirectory: library.appendingPathComponent("Logs/MicSwitch")
        )
    }

    public var configurationFile: URL { supportDirectory.appendingPathComponent("config.json") }
    public var lockFile: URL { supportDirectory.appendingPathComponent("agent.lock") }
    public var logFile: URL { logsDirectory.appendingPathComponent("micswitch.log") }
}

public enum ConfigurationLoadResult: Equatable, Sendable {
    case loaded(Configuration)
    case invalid(ConfigurationError)
}

/// Loads, saves and watches `config.json`.
///
/// Watching uses two kqueue-backed dispatch sources, no polling:
/// * one on the *folder*, because most editors save by writing a temp file and
///   renaming it over the original (a file-only watch would go deaf after that), and
/// * one on the file itself, for tools that overwrite it in place, which doesn't
///   touch the folder at all. It's re-armed after every reload since the file may be new.
@MainActor
public final class ConfigurationManager {
    public let paths: AppPaths
    private var directoryWatcher: DispatchSourceFileSystemObject?
    private var fileWatcher: DispatchSourceFileSystemObject?
    private var onChange: (@MainActor (ConfigurationLoadResult) -> Void)?
    private var pendingReload: DispatchWorkItem?

    /// Saves usually come as a burst of events. Wait for them to calm down before re-reading.
    private let reloadSettleDelay: TimeInterval = 0.3

    public init(paths: AppPaths = .standard) {
        self.paths = paths
    }

    /// Reads the config. If there's no file yet, writes the defaults first.
    public func load() -> ConfigurationLoadResult {
        do {
            try createDefaultFileIfMissing()
            let data = try Data(contentsOf: paths.configurationFile)
            return .loaded(try Configuration.decode(from: data))
        } catch let error as ConfigurationError {
            return .invalid(error)
        } catch {
            return .invalid(ConfigurationError(problems: ["Couldn't read \(paths.configurationFile.path): \(error.localizedDescription)"]))
        }
    }

    public func save(_ configuration: Configuration) throws {
        try configuration.validate()
        try FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true)
        try configuration.encoded().write(to: paths.configurationFile, options: .atomic)
    }

    public func createDefaultFileIfMissing() throws {
        guard !FileManager.default.fileExists(atPath: paths.configurationFile.path) else { return }
        try save(.default)
    }

    public func startWatching(onChange: @escaping @MainActor (ConfigurationLoadResult) -> Void) {
        stopWatching()
        try? FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true)
        self.onChange = onChange
        directoryWatcher = makeWatcher(for: paths.supportDirectory, events: [.write, .rename, .delete, .extend])
        rearmFileWatcher()
    }

    public func stopWatching() {
        pendingReload?.cancel()
        pendingReload = nil
        directoryWatcher?.cancel()
        directoryWatcher = nil
        fileWatcher?.cancel()
        fileWatcher = nil
        onChange = nil
    }

    public var isWatching: Bool { directoryWatcher != nil }

    private func rearmFileWatcher() {
        fileWatcher?.cancel()
        fileWatcher = makeWatcher(for: paths.configurationFile, events: [.write, .extend, .delete, .rename, .attrib])
    }

    private func makeWatcher(for url: URL, events: DispatchSource.FileSystemEvent) -> DispatchSourceFileSystemObject? {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func scheduleReload() {
        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let onChange = self.onChange else { return }
                self.rearmFileWatcher()
                // Mid-save the file can briefly not exist. The next event will catch the new one.
                guard FileManager.default.fileExists(atPath: self.paths.configurationFile.path) else { return }
                onChange(self.load())
            }
        }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + reloadSettleDelay, execute: work)
    }
}
