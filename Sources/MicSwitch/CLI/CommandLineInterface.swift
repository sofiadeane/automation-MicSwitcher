import Foundation
import MicSwitchCore

/// The one-shot commands behind `micswitchctl`. Every command runs, prints, and exits.
/// Nothing here stays in the background.
@MainActor
struct CommandLineInterface {
    private let paths = AppPaths.standard
    private var configurationManager: ConfigurationManager { ConfigurationManager(paths: paths) }

    func run(_ arguments: [String]) async -> Int32 {
        guard let command = arguments.first else { return usage() }
        let rest = Array(arguments.dropFirst())

        do {
            switch command {
            case "status": return await status()
            case "devices": return try devices(json: rest.contains("--json"))
            case "diagnose": return try await diagnose()
            case "simulate": return try simulate(rest)
            case "config": return try config(rest)
            case "login": return try login(rest)
            case "notifications": return await notifications(rest)
            case "version", "--version": print(Self.version); return 0
            case "help", "--help", "-h": return usage(exitCode: 0)
            default:
                printError("Unknown command \"\(command)\".")
                return usage()
            }
        } catch {
            printError(String(describing: error))
            return 1
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "MicSwitch \(info?["CFBundleShortVersionString"] as? String ?? "dev") (\(info?["CFBundleVersion"] as? String ?? "0"))"
    }

    // MARK: - status

    private func status() async -> Int32 {
        print(Self.version)
        if let pid = InstanceLock.runningAgentPID(lockFile: paths.lockFile) {
            print("Agent:          running (pid \(pid))")
        } else {
            print("Agent:          not running")
        }
        print("Start at login: \(LoginItemManager.explanation)")
        print("Notifications:  \(Self.explain(await NotificationService().authorizationStatus()))")

        switch configurationManager.load() {
        case .loaded(let configuration):
            print("Config:         valid, automation \(configuration.enabled ? "ENABLED" : "DISABLED"), "
                  + "matching \(configuration.headsetMatching.mode.rawValue), target \(configuration.targetInput.mode.rawValue)")
        case .invalid(let error):
            print("Config:         INVALID, automation is paused until it's fixed.\n\(error)")
        }
        print("Config file:    \(paths.configurationFile.path)")
        print("Log file:       \(paths.logFile.path)")

        let hardware = CoreAudioHardwareClient()
        let devices = (try? hardware.currentDevices()) ?? []
        print("Default input:  \(Self.name(of: try? hardware.defaultInputDeviceUID(), in: devices))")
        print("Default output: \(Self.name(of: try? hardware.defaultOutputDeviceUID(), in: devices))")
        return 0
    }

    // MARK: - devices

    private func devices(json: Bool) throws -> Int32 {
        let hardware = CoreAudioHardwareClient()
        let devices = try hardware.currentDevices()
        if json {
            let rows = devices.map { device -> [String: Any] in
                ["name": device.name, "uid": device.uid, "transport": device.transport.description,
                 "inputChannels": device.inputChannelCount, "outputChannels": device.outputChannelCount,
                 "canBeDefaultInput": device.canBeDefaultInput, "modelUID": device.modelUID ?? NSNull()]
            }
            let data = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: data, as: UTF8.self))
            return 0
        }

        let defaultInput = try? hardware.defaultInputDeviceUID()
        let defaultOutput = try? hardware.defaultOutputDeviceUID()
        print("Audio devices (\(devices.count)):\n")
        for device in devices {
            var marks: [String] = []
            if device.uid == defaultInput { marks.append("default input") }
            if device.uid == defaultOutput { marks.append("default output") }
            print("  \(device.name)\(marks.isEmpty ? "" : "  ← " + marks.joined(separator: ", "))")
            print("    UID:       \(device.uid)")
            print("    Transport: \(device.transport)   In: \(device.inputChannelCount) ch   Out: \(device.outputChannelCount) ch")
        }

        let bluetooth = AudioDeviceClassifier.bluetoothDevices(in: devices)
        if !bluetooth.isEmpty {
            print("\nBluetooth devices, grouped (use the ID with `micswitchctl allow <ID>`):\n")
            for device in bluetooth {
                print("  \(device.name)  [\(device.isHeadset ? "headset: mic + output" : "no mic, ignored")]")
                print("    ID: \(device.id)")
            }
        }
        return 0
    }

    // MARK: - diagnose

    private func diagnose() async throws -> Int32 {
        var problems = 0
        func check(_ ok: Bool, _ message: String) {
            print("  [\(ok ? " OK " : "FAIL")] \(message)")
            if !ok { problems += 1 }
        }
        func note(_ message: String) { print("  [INFO] \(message)") }

        print("MicSwitch diagnostic (read-only, changes nothing)\n")
        let hardware = CoreAudioHardwareClient()
        let devices = try hardware.currentDevices()
        check(!devices.isEmpty, "CoreAudio enumeration returned \(devices.count) device(s).")

        let configuration: Configuration
        switch configurationManager.load() {
        case .loaded(let loaded):
            configuration = loaded
            check(true, "Configuration is valid.")
            if !loaded.enabled { note("Automation is DISABLED in the config (`micswitchctl enable` to turn it on).") }
        case .invalid(let error):
            check(false, "Configuration is invalid. Automation is paused.\n\(error)")
            configuration = .default
        }

        switch AudioDeviceClassifier.targetInput(in: devices, settings: configuration.targetInput) {
        case .success(let target): check(true, "Target input: \(target.name) [\(target.uid)].")
        case .failure(let error): check(false, "Target input: \(error)")
        }

        let headsets = AudioDeviceClassifier.bluetoothHeadsets(in: devices)
        if headsets.isEmpty {
            note("No Bluetooth headsets connected right now.")
        }
        for headset in headsets {
            let matched = DeviceMatcher.matches(headset, settings: configuration.headsetMatching)
            note("Headset \(headset.name) [\(headset.id)]: mic \(headset.inputUIDs.sorted()), "
                 + "output \(headset.outputUIDs.sorted()), \(matched ? "WOULD trigger" : "would NOT trigger") a switch.")
        }

        let currentInput = try? hardware.defaultInputDeviceUID()
        note("Default input: \(Self.name(of: currentInput, in: devices)).")
        note("Default output: \(Self.name(of: try? hardware.defaultOutputDeviceUID(), in: devices)) (MicSwitch never changes this).")
        if headsets.contains(where: { $0.inputUIDs.contains(currentInput ?? "") }) {
            note("A headset microphone is the default input right now. The agent fixes this at launch or on the next connection.")
        }

        let agentPID = InstanceLock.runningAgentPID(lockFile: paths.lockFile)
        check(agentPID != nil, agentPID.map { "Background agent is running (pid \($0))." } ?? "Background agent is not running.")
        check(LoginItemManager.state == .enabled, "Start at login: \(LoginItemManager.explanation)")
        note("Notifications: \(Self.explain(await NotificationService().authorizationStatus()))")

        print(problems == 0 ? "\nAll checks passed." : "\n\(problems) check(s) need attention.")
        return problems == 0 ? 0 : 2
    }

    // MARK: - simulate (dry run)

    /// Replays a headset connection against a copy of the real device list, using a fake
    /// audio system. Real macOS settings are never touched.
    private func simulate(_ arguments: [String]) throws -> Int32 {
        let real = CoreAudioHardwareClient()
        let realDevices = try real.currentDevices()
        let configuration: Configuration
        switch configurationManager.load() {
        case .loaded(let loaded): configuration = loaded
        case .invalid(let error):
            print("Config is invalid, so the real agent would do nothing. Simulating anyway with defaults.\n\(error)\n")
            configuration = .default
        }

        // Reuse a real connected headset if there is one, otherwise invent one.
        let headsetName = value(after: "--headset", in: arguments)
        let existing = AudioDeviceClassifier.bluetoothHeadsets(in: realDevices)
            .first { headsetName == nil || $0.name.caseInsensitiveCompare(headsetName ?? "") == .orderedSame }
        let headsetDevices: [AudioDevice]
        if let existing {
            headsetDevices = realDevices.filter { existing.endpointUIDs.contains($0.uid) }
        } else {
            let id = "SIMULATED-00-00-00-00-01"
            let name = headsetName ?? "Simulated Headset"
            headsetDevices = [
                AudioDevice(uid: "\(id):input", name: name, transport: .bluetooth, inputChannelCount: 1, outputChannelCount: 0),
                AudioDevice(uid: "\(id):output", name: name, transport: .bluetooth, inputChannelCount: 0, outputChannelCount: 2)
            ]
        }
        let headsetUIDs = Set(headsetDevices.map(\.uid))
        let baseline = realDevices.filter { !headsetUIDs.contains($0.uid) }
        let realOutput = try? real.defaultOutputDeviceUID()

        let fake = DryRunHardwareClient(devices: baseline, defaultInputUID: try? real.defaultInputDeviceUID(),
                                        defaultOutputUID: realOutput)
        let notices = RecordingNotifier()
        let logger = ConsoleLogger()
        let scheduler = ManualScheduler()
        let coordinator = AutomationCoordinator(hardware: fake, notifier: notices, logger: logger, scheduler: scheduler)
        try coordinator.start(configuration: .loaded(configuration))

        print("DRY RUN. Nothing on this Mac will change.\n")
        let headsetMic = headsetDevices.first(where: \.hasInput)?.uid
        print("1. Connecting \(headsetDevices.first?.name ?? "headset") and letting macOS pick its mic as the default input…")
        fake.connect(headsetDevices, becomeDefaultInput: headsetMic)
        scheduler.runUntilIdle()

        let changes = fake.inputChanges
        print("\n2. Result")
        print("   Input switches attempted: \(changes.isEmpty ? "none" : changes.joined(separator: " → "))")
        print("   Final default input:      \(Self.name(of: fake.defaultInputUID, in: fake.devices))")
        print("   Default output untouched: \(fake.defaultOutputUID == realOutput ? "yes" : "NO")")
        print("   Notifications:            \(notices.posted.isEmpty ? "none" : notices.posted.map(\.body).joined(separator: " | "))")

        print("\n3. Disconnecting it again (expect: no changes)…")
        fake.disconnect(uids: headsetUIDs)
        scheduler.runUntilIdle()
        print("   Input switches after disconnect: \(fake.inputChanges.count - changes.count)")
        coordinator.stop()
        return 0
    }

    // MARK: - config

    private func config(_ arguments: [String]) throws -> Int32 {
        let manager = configurationManager
        guard let action = arguments.first else { return usage() }
        let argument = arguments.dropFirst().first

        switch action {
        case "path":
            print(manager.paths.configurationFile.path)
            return 0
        case "show":
            try manager.createDefaultFileIfMissing()
            print(try String(contentsOf: manager.paths.configurationFile, encoding: .utf8), terminator: "")
            return 0
        case "validate":
            switch manager.load() {
            case .loaded: print("Configuration is valid."); return 0
            case .invalid(let error): printError(error.description); return 1
            }
        case "reset":
            try manager.save(.default)
            print("Configuration reset to defaults.")
            return 0
        default:
            break
        }

        // Everything below edits the file. Refuse to build on top of a broken one.
        guard case .loaded(var configuration) = manager.load() else {
            printError("The config file is invalid. Fix it first (`micswitchctl edit-config`) or run `micswitchctl config reset`.")
            return 1
        }

        switch (action, argument) {
        case ("enable", _): configuration.enabled = true
        case ("disable", _): configuration.enabled = false
        case ("mode", "any"?), ("mode", "anyBluetoothHeadset"?): configuration.headsetMatching.mode = .anyBluetoothHeadset
        case ("mode", "allowlist"?): configuration.headsetMatching.mode = .allowlist
        case ("allow", let id?): configuration.headsetMatching.allowedDevices.append(try allowlistEntry(for: id))
        case ("allow-name", let name?): configuration.headsetMatching.allowedDevices.append(.init(name: name))
        case ("disallow", let id?):
            let before = configuration.headsetMatching.allowedDevices.count
            configuration.headsetMatching.allowedDevices.removeAll { $0.uid == id || $0.name == id }
            if before == configuration.headsetMatching.allowedDevices.count {
                printError("Nothing on the allowlist matches \"\(id)\".")
                return 1
            }
        case ("target", "builtin"?), ("target", "builtIn"?):
            configuration.targetInput = .init(mode: .builtIn, deviceUID: nil)
        case ("target", let uid?):
            configuration.targetInput = .init(mode: .deviceUID, deviceUID: uid)
        case ("notifications", "on"?): configuration.notifications.enabled = true
        case ("notifications", "off"?): configuration.notifications.enabled = false
        case ("notify-success", let value?): configuration.notifications.onSuccessfulSwitch = try onOff(value)
        case ("notify-failure", let value?): configuration.notifications.onFailure = try onOff(value)
        case ("log-level", let value?):
            guard let level = LogLevel(rawValue: value) else {
                printError("Log level must be one of: \(LogLevel.allCases.map(\.rawValue).joined(separator: ", ")).")
                return 1
            }
            configuration.logging.level = level
        default:
            printError("Unknown or incomplete config command: \(arguments.joined(separator: " "))")
            return usage()
        }

        try manager.save(configuration)
        print("Saved. The running agent picks this up within a second.")
        return 0
    }

    /// If the ID matches a connected headset, store its proper group ID and name too.
    private func allowlistEntry(for identifier: String) throws -> Configuration.AllowedDevice {
        let devices = (try? CoreAudioHardwareClient().currentDevices()) ?? []
        let match = AudioDeviceClassifier.bluetoothDevices(in: devices).first {
            $0.id == identifier || $0.endpointUIDs.contains(identifier)
                || $0.name.caseInsensitiveCompare(identifier) == .orderedSame
        }
        if let match {
            print("Matched connected device \(match.name) [\(match.id)].")
            return .init(name: match.name, uid: match.id)
        }
        print("Not connected right now, storing \"\(identifier)\" as a UID.")
        return .init(uid: identifier)
    }

    private func onOff(_ value: String) throws -> Bool {
        switch value {
        case "on", "true", "yes": return true
        case "off", "false", "no": return false
        default: throw ConfigurationError(problems: ["Expected on or off, got \"\(value)\"."])
        }
    }

    // MARK: - login

    private func login(_ arguments: [String]) throws -> Int32 {
        switch arguments.first {
        case "register":
            // Respect a user who switched us off in System Settings. Don't fight it.
            if LoginItemManager.state == .requiresApproval {
                print(LoginItemManager.explanation)
                return 3
            }
            try LoginItemManager.register()
            print(LoginItemManager.explanation)
            return LoginItemManager.state == .enabled ? 0 : 3
        case "unregister":
            if LoginItemManager.state != .notRegistered {
                try LoginItemManager.unregister()
            }
            print("Start at login: \(LoginItemManager.state.rawValue)")
            return 0
        case "open-settings":
            LoginItemManager.openLoginItemsSettings()
            return 0
        case "status", nil:
            print(LoginItemManager.explanation)
            return LoginItemManager.state == .enabled ? 0 : 3
        default:
            return usage()
        }
    }

    // MARK: - notifications

    private func notifications(_ arguments: [String]) async -> Int32 {
        let service = NotificationService()
        switch arguments.first {
        case "request":
            let status = await service.requestAuthorizationIfNeeded()
            print(Self.explain(status))
            return 0
        case "debug":
            // Prints exactly what macOS answers. Never shows a second prompt: macOS won't re-ask once decided.
            print("Bundle: \(Bundle.main.bundleIdentifier ?? "none") at \(Bundle.main.bundlePath)")
            print(await service.rawAuthorizationReport())
            return 0
        case "test":
            let result = await service.deliver(UserNotice(kind: .success,
                                                          body: "Test notification. If you can read this, notifications work."))
            switch result {
            case .success:
                print("Test notification sent.")
                return 0
            case .failure(let error):
                printError("\(error)\n\(Self.explain(await service.authorizationStatus()))")
                return 1
            }
        case "status", nil:
            print(Self.explain(await service.authorizationStatus()))
            return 0
        default:
            return usage()
        }
    }

    // MARK: - Helpers

    static func explain(_ status: NotificationAuthorization) -> String {
        switch status {
        case .authorized, .provisional: "allowed"
        case .notDetermined: "not asked yet (the agent asks once on first launch)"
        case .denied: "turned off. MicSwitch still works. To get alerts: System Settings → Notifications → MicSwitch → Allow Notifications."
        case .unknown: "unknown"
        }
    }

    static func name(of uid: String?, in devices: [AudioDevice]) -> String {
        guard let uid else { return "none" }
        guard let device = devices.first(where: { $0.uid == uid }) else { return uid }
        return "\(device.name) [\(uid)]"
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    private func printError(_ message: String) {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    }

    @discardableResult
    private func usage(exitCode: Int32 = 64) -> Int32 {
        print("""
        Usage: MicSwitch <command>   (normally called through micswitchctl)

          status                         agent, login item, notifications, current devices
          devices [--json]               list audio devices and their UIDs
          diagnose                       read-only health check
          simulate [--headset NAME]      dry-run a headset connection (changes nothing)
          config path|show|validate|reset
          config enable|disable
          config mode any|allowlist
          config allow <ID or name>      add a headset to the allowlist
          config allow-name <name>       add a headset by name only
          config disallow <ID or name>
          config target builtin|<UID>
          config notifications on|off
          config notify-success on|off
          config notify-failure on|off
          config log-level error|info|debug
          login register|unregister|status|open-settings
          notifications request|status|test|debug
          version
        """)
        return exitCode
    }
}

/// Collects notices instead of showing them. Used by `simulate`.
@MainActor
final class RecordingNotifier: NotificationPosting {
    private(set) var posted: [UserNotice] = []
    func post(_ notice: UserNotice) { posted.append(notice) }
}

/// Prints log lines to the terminal so a dry run shows its reasoning.
@MainActor
final class ConsoleLogger: EventLogging {
    func log(_ level: LogLevel, _ message: String) {
        print("   · [\(level.rawValue)] \(message)")
    }
}
