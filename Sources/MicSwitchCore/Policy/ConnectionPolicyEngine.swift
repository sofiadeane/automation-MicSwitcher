import Foundation

/// The rules from the spec, in one place:
///
/// * New headset connects → switch to the target mic, whatever was selected before.
/// * Launch with a headset already connected → only fix things if *its* mic is the default.
/// * Manual changes afterwards → left alone. We never watch the default input.
/// * Disconnect → nothing at all.
/// * Target mic missing or ambiguous → log, maybe notify, then hands off.
@MainActor
public final class ConnectionPolicyEngine {
    /// After switching, macOS sometimes flips the input to the headset a moment
    /// later on its own. These one-shot checks catch that. They only act if the
    /// *new headset's* mic is selected, so a manual pick of anything else is safe.
    public static let followUpCheckDelays: [TimeInterval] = [2, 5]

    public static let connectionSuccessMessage = "New Bluetooth headset connected. Input switched to %@."
    public static let startupSuccessMessage = "A Bluetooth headset microphone was selected. Input switched to %@."

    private let hardware: AudioHardwareClient
    private let selector: MicrophoneSelectionService
    private let notifier: NotificationPosting
    private let logger: EventLogging
    private let scheduler: Scheduling
    private let followUpDelays: [TimeInterval]

    private var configuration: Configuration?
    private var followUps: [any Cancellable] = []
    /// One notification per connection episode, even if a follow-up has to switch again.
    private var episodeHasNotified = false

    public init(hardware: AudioHardwareClient, notifier: NotificationPosting, logger: EventLogging,
                scheduler: Scheduling, followUpDelays: [TimeInterval] = ConnectionPolicyEngine.followUpCheckDelays) {
        self.hardware = hardware
        self.selector = MicrophoneSelectionService(hardware: hardware)
        self.notifier = notifier
        self.logger = logger
        self.scheduler = scheduler
        self.followUpDelays = followUpDelays
    }

    /// True only with a valid config that has automation turned on.
    public var isActive: Bool { configuration?.enabled == true }

    /// An invalid config parks the engine: no device changes until it's fixed.
    public func apply(_ result: ConfigurationLoadResult) {
        switch result {
        case .loaded(let configuration):
            self.configuration = configuration
            if !configuration.enabled { cancelFollowUps() }
        case .invalid(let error):
            configuration = nil
            cancelFollowUps()
            logger.error("Automation paused until the configuration is fixed. \(error.description)")
        }
    }

    // MARK: - Rule B: startup

    public func handleStartup(devices: [AudioDevice]) {
        guard let configuration, configuration.enabled else { return }

        let headsetMics = matchedHeadsets(in: devices, settings: configuration.headsetMatching)
            .reduce(into: Set<String>()) { $0.formUnion($1.inputUIDs) }
        guard !headsetMics.isEmpty else { return }

        guard let current = try? hardware.defaultInputDeviceUID(), headsetMics.contains(current) else {
            logger.debug("Startup: a headset is connected but its mic isn't the default input. Leaving it alone.")
            return
        }
        logger.info("Startup: a headset microphone is the default input, switching to the target.")
        correct(devices: devices, successFormat: Self.startupSuccessMessage, configuration: configuration)
    }

    // MARK: - Rules A, D, E: connection changes

    public func handle(_ change: DeviceChange) {
        if !change.disconnectedIDs.isEmpty {
            // Rule D. Nothing to do, just a breadcrumb in diagnostic mode.
            logger.debug("Disconnected: \(change.disconnectedIDs.sorted().joined(separator: ", "))")
        }
        guard let configuration, configuration.enabled else { return }

        let newHeadsets = change.connectedHeadsets.filter {
            DeviceMatcher.matches($0, settings: configuration.headsetMatching)
        }
        guard !newHeadsets.isEmpty else {
            if !change.connectedHeadsets.isEmpty {
                logger.debug("Ignoring headsets not on the allowlist: \(change.connectedHeadsets.map(\.name).joined(separator: ", "))")
            }
            return
        }

        logger.info("New headset connected: \(newHeadsets.map { "\($0.name) [\($0.id)]" }.joined(separator: ", "))")
        let result = correct(devices: change.devices, successFormat: Self.connectionSuccessMessage, configuration: configuration)
        // No target mic means there's nothing to retry. Leave macOS in charge (rule F).
        guard result.targetAvailable else { return }
        scheduleFollowUps(for: newHeadsets, alreadyNotified: result.notified)
    }

    public func stop() {
        cancelFollowUps()
    }

    // MARK: - Internals

    private struct CorrectionResult {
        /// A notification went out, so follow-ups shouldn't send a second one.
        var notified: Bool
        var targetAvailable: Bool
    }

    @discardableResult
    private func correct(devices: [AudioDevice], successFormat: String, configuration: Configuration) -> CorrectionResult {
        switch selector.selectTarget(in: devices, settings: configuration.targetInput) {
        case .alreadySelected(let target):
            logger.debug("\(target.name) is already the default input.")
            return CorrectionResult(notified: false, targetAvailable: true)

        case .switched(let previous, let target):
            logger.info("Default input switched from \(previous ?? "none") to \(target.name) [\(target.uid)].")
            let notified = notify(.success, String(format: successFormat, target.name), configuration)
            return CorrectionResult(notified: notified, targetAvailable: true)

        case .targetUnavailable(let error):
            logger.error("Left the input alone: \(error.description)")
            let notified = notify(.failure, "Couldn't switch the microphone. \(error.description)", configuration)
            return CorrectionResult(notified: notified, targetAvailable: false)

        case .failed(let reason):
            logger.error("Couldn't select the target microphone. \(reason)")
            let notified = notify(.failure, "Couldn't switch the microphone. \(reason)", configuration)
            return CorrectionResult(notified: notified, targetAvailable: true)
        }
    }

    private func notify(_ kind: UserNotice.Kind, _ body: String, _ configuration: Configuration) -> Bool {
        let settings = configuration.notifications
        let wanted = kind == .success ? settings.onSuccessfulSwitch : settings.onFailure
        guard settings.enabled, wanted else { return false }
        notifier.post(UserNotice(kind: kind, body: body))
        return true
    }

    private func scheduleFollowUps(for headsets: [BluetoothAudioDevice], alreadyNotified: Bool) {
        cancelFollowUps()
        let headsetMics = headsets.reduce(into: Set<String>()) { $0.formUnion($1.inputUIDs) }
        episodeHasNotified = alreadyNotified

        followUps = followUpDelays.map { delay in
            scheduler.schedule(after: delay) { [weak self] in
                guard let self, let configuration = self.configuration, configuration.enabled else { return }
                guard let current = try? self.hardware.defaultInputDeviceUID(), headsetMics.contains(current) else { return }
                guard let devices = try? self.hardware.currentDevices() else { return }

                self.logger.info("macOS selected the headset mic after our switch. Correcting once more.")
                // Only the first real change in this episode gets a notification.
                let sent = self.correctQuietly(devices: devices, configuration: configuration,
                                               allowNotification: !self.episodeHasNotified)
                self.episodeHasNotified = self.episodeHasNotified || sent
            }
        }
    }

    private func correctQuietly(devices: [AudioDevice], configuration: Configuration, allowNotification: Bool) -> Bool {
        var quiet = configuration
        if !allowNotification { quiet.notifications.enabled = false }
        return correct(devices: devices, successFormat: Self.connectionSuccessMessage, configuration: quiet).notified
    }

    private func cancelFollowUps() {
        followUps.forEach { $0.cancel() }
        followUps = []
    }

    private func matchedHeadsets(in devices: [AudioDevice], settings: Configuration.HeadsetMatching) -> [BluetoothAudioDevice] {
        AudioDeviceClassifier.bluetoothHeadsets(in: devices).filter { DeviceMatcher.matches($0, settings: settings) }
    }
}
