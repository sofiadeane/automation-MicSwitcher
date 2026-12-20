import Foundation

/// The user's settings, mirrored 1:1 from `config.json`.
public struct Configuration: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var headsetMatching: HeadsetMatching
    public var targetInput: TargetInput
    public var behavior: Behavior
    public var notifications: Notifications
    public var logging: Logging

    public init(
        enabled: Bool = true,
        headsetMatching: HeadsetMatching = .init(),
        targetInput: TargetInput = .init(),
        behavior: Behavior = .init(),
        notifications: Notifications = .init(),
        logging: Logging = .init()
    ) {
        self.enabled = enabled
        self.headsetMatching = headsetMatching
        self.targetInput = targetInput
        self.behavior = behavior
        self.notifications = notifications
        self.logging = logging
    }

    public static let `default` = Configuration()

    // MARK: - Sections

    public struct HeadsetMatching: Codable, Equatable, Sendable {
        public enum Mode: String, Codable, Sendable, CaseIterable {
            case anyBluetoothHeadset
            case allowlist
        }

        public var mode: Mode
        public var allowedDevices: [AllowedDevice]

        public init(mode: Mode = .anyBluetoothHeadset, allowedDevices: [AllowedDevice] = []) {
            self.mode = mode
            self.allowedDevices = allowedDevices
        }
    }

    /// One allowlist entry. `uid` is the reliable bit; `name` is a readable fallback
    /// for when you don't know the UID yet.
    public struct AllowedDevice: Codable, Equatable, Sendable {
        public var name: String?
        public var uid: String?

        public init(name: String? = nil, uid: String? = nil) {
            self.name = name
            self.uid = uid
        }
    }

    public struct TargetInput: Codable, Equatable, Sendable {
        public enum Mode: String, Codable, Sendable, CaseIterable {
            /// Find the Mac's own microphone from hardware metadata.
            case builtIn
            /// Use exactly the device in `deviceUID`.
            case deviceUID
        }

        public var mode: Mode
        public var deviceUID: String?

        public init(mode: Mode = .builtIn, deviceUID: String? = nil) {
            self.mode = mode
            self.deviceUID = deviceUID
        }
    }

    /// These only have one supported value each today. They're spelled out in the
    /// file so the behaviour is visible, and validated so a typo doesn't go unnoticed.
    public struct Behavior: Codable, Equatable, Sendable {
        public var onNewConnection: String
        public var onStartup: String
        public var onDisconnect: String
        public var onManualInputChange: String

        public static let supportedOnNewConnection = "forceBuiltInInput"
        public static let supportedOnStartup = "correctOnlyIfHeadsetMicrophoneIsDefault"
        public static let supportedOnDisconnect = "doNothing"
        public static let supportedOnManualInputChange = "respect"

        public init(
            onNewConnection: String = supportedOnNewConnection,
            onStartup: String = supportedOnStartup,
            onDisconnect: String = supportedOnDisconnect,
            onManualInputChange: String = supportedOnManualInputChange
        ) {
            self.onNewConnection = onNewConnection
            self.onStartup = onStartup
            self.onDisconnect = onDisconnect
            self.onManualInputChange = onManualInputChange
        }
    }

    public struct Notifications: Codable, Equatable, Sendable {
        public var enabled: Bool
        public var onSuccessfulSwitch: Bool
        public var onFailure: Bool

        public init(enabled: Bool = true, onSuccessfulSwitch: Bool = true, onFailure: Bool = true) {
            self.enabled = enabled
            self.onSuccessfulSwitch = onSuccessfulSwitch
            self.onFailure = onFailure
        }
    }

    public struct Logging: Codable, Equatable, Sendable {
        public var level: LogLevel
        public var maxFileSizeMB: Double
        public var maxFiles: Int

        public init(level: LogLevel = .error, maxFileSizeMB: Double = 1, maxFiles: Int = 3) {
            self.level = level
            self.maxFileSizeMB = maxFileSizeMB
            self.maxFiles = maxFiles
        }
    }
}

// MARK: - Validation

public struct ConfigurationError: Error, Equatable, CustomStringConvertible {
    public var problems: [String]

    public init(problems: [String]) {
        self.problems = problems
    }

    public var description: String {
        "Invalid configuration:\n" + problems.map { "  • \($0)" }.joined(separator: "\n")
    }
}

extension Configuration {
    /// Collects every problem instead of stopping at the first one, so the user
    /// can fix the file in a single pass.
    public func validate() throws {
        var problems: [String] = []

        if headsetMatching.mode == .allowlist && headsetMatching.allowedDevices.isEmpty {
            problems.append("headsetMatching.mode is \"allowlist\" but allowedDevices is empty, so nothing would ever match.")
        }
        for (index, entry) in headsetMatching.allowedDevices.enumerated() where entry.uid.isBlank && entry.name.isBlank {
            problems.append("headsetMatching.allowedDevices[\(index)] needs a \"uid\" or a \"name\".")
        }

        if targetInput.mode == .deviceUID && targetInput.deviceUID.isBlank {
            problems.append("targetInput.mode is \"deviceUID\" but targetInput.deviceUID is empty.")
        }

        let behaviorChecks: [(String, String, String)] = [
            ("onNewConnection", behavior.onNewConnection, Behavior.supportedOnNewConnection),
            ("onStartup", behavior.onStartup, Behavior.supportedOnStartup),
            ("onDisconnect", behavior.onDisconnect, Behavior.supportedOnDisconnect),
            ("onManualInputChange", behavior.onManualInputChange, Behavior.supportedOnManualInputChange)
        ]
        for (key, actual, supported) in behaviorChecks where actual != supported {
            problems.append("behavior.\(key) must be \"\(supported)\" (got \"\(actual)\").")
        }

        if !(0.05...100).contains(logging.maxFileSizeMB) {
            problems.append("logging.maxFileSizeMB must be between 0.05 and 100.")
        }
        if !(1...10).contains(logging.maxFiles) {
            problems.append("logging.maxFiles must be between 1 and 10.")
        }

        if !problems.isEmpty {
            throw ConfigurationError(problems: problems)
        }
    }

    /// Decodes and validates in one go. Anything off throws, and the caller decides what "safe" means.
    public static func decode(from data: Data) throws -> Configuration {
        let configuration: Configuration
        do {
            configuration = try JSONDecoder().decode(Configuration.self, from: data)
        } catch let error as DecodingError {
            throw ConfigurationError(problems: [error.readableDescription])
        }
        try configuration.validate()
        return configuration
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        var data = try encoder.encode(self)
        data.append(contentsOf: Array("\n".utf8))
        return data
    }
}

private extension Optional where Wrapped == String {
    var isBlank: Bool {
        self?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
    }
}

private extension DecodingError {
    /// JSONDecoder's default messages are pretty cryptic. This makes them a bit friendlier.
    var readableDescription: String {
        func path(_ context: Context) -> String {
            let keys = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
            return keys.isEmpty ? "the top level" : keys.joined(separator: ".").replacingOccurrences(of: ".[", with: "[")
        }
        switch self {
        case .keyNotFound(let key, let context):
            return "Missing key \"\(key.stringValue)\" in \(path(context))."
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "Wrong value type at \(path(context)): \(context.debugDescription)"
        case .dataCorrupted(let context):
            return "Couldn't read \(path(context)): \(context.debugDescription) \(context.underlyingError.map { "(\($0.localizedDescription))" } ?? "")"
        @unknown default:
            return localizedDescription
        }
    }
}
