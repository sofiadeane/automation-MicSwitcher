import Foundation

/// Wires the monitor, the policy engine and config reloads together.
/// The app creates one of these at launch and keeps it until quit.
@MainActor
public final class AutomationCoordinator {
    public let monitor: DeviceConnectionMonitor
    public let engine: ConnectionPolicyEngine
    private let logger: EventLogging
    private var currentConfiguration: ConfigurationLoadResult?
    public private(set) var isRunning = false

    public init(hardware: AudioHardwareClient, notifier: NotificationPosting, logger: EventLogging,
                scheduler: Scheduling,
                settleDelay: TimeInterval = DeviceConnectionMonitor.defaultSettleDelay,
                followUpDelays: [TimeInterval] = ConnectionPolicyEngine.followUpCheckDelays) {
        self.monitor = DeviceConnectionMonitor(hardware: hardware, scheduler: scheduler, settleDelay: settleDelay)
        self.engine = ConnectionPolicyEngine(hardware: hardware, notifier: notifier, logger: logger,
                                             scheduler: scheduler, followUpDelays: followUpDelays)
        self.logger = logger
    }

    public func start(configuration: ConfigurationLoadResult) throws {
        apply(configuration)
        let devices = try monitor.start { [weak self] change in
            self?.engine.handle(change)
        }
        isRunning = true
        engine.handleStartup(devices: devices)
    }

    /// Hot-swaps the config. Reloads that don't actually change anything are ignored,
    /// which matters because our folder watcher also fires for unrelated files.
    public func apply(_ configuration: ConfigurationLoadResult) {
        guard configuration != currentConfiguration else { return }
        currentConfiguration = configuration
        engine.apply(configuration)
        if case .loaded(let loaded) = configuration {
            logger.debug("Configuration applied (enabled: \(loaded.enabled), mode: \(loaded.headsetMatching.mode.rawValue)).")
        }
    }

    public func stop() {
        monitor.stop()
        engine.stop()
        isRunning = false
    }
}
