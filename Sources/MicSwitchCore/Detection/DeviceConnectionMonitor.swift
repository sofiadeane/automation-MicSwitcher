import Foundation

/// What the monitor saw after a burst of device-list changes calmed down.
public struct DeviceChange: Equatable, Sendable {
    /// Headsets (mic + output) that weren't there, or weren't complete, before.
    public var connectedHeadsets: [BluetoothAudioDevice]
    /// Group IDs of Bluetooth devices that are completely gone now.
    public var disconnectedIDs: Set<String>
    /// The full device list at the moment we looked.
    public var devices: [AudioDevice]
}

/// Listens for CoreAudio device-list changes and turns them into "a headset showed up" events.
///
/// It's entirely event-driven. The only timer is a short debounce after a change,
/// because Bluetooth endpoints tend to appear one after another rather than all at once.
@MainActor
public final class DeviceConnectionMonitor {
    /// How long to wait for the device list to stop changing before we look at it.
    public static let defaultSettleDelay: TimeInterval = 1.5

    private let hardware: AudioHardwareClient
    private let scheduler: Scheduling
    private let settleDelay: TimeInterval
    private var pendingEvaluation: (any Cancellable)?
    private var onChange: (@MainActor (DeviceChange) -> Void)?

    /// Headsets we've already reported (or that were here at startup). An entry is
    /// only dropped once every endpoint of that device is gone, which is what lets
    /// a reconnect count as new again.
    public private(set) var knownHeadsetIDs: Set<String> = []

    public init(hardware: AudioHardwareClient, scheduler: Scheduling,
                settleDelay: TimeInterval = DeviceConnectionMonitor.defaultSettleDelay) {
        self.hardware = hardware
        self.scheduler = scheduler
        self.settleDelay = settleDelay
    }

    /// Takes the first snapshot and starts listening. Returns that snapshot so the
    /// caller can apply startup rules. Nothing present right now counts as "new".
    @discardableResult
    public func start(onChange: @escaping @MainActor (DeviceChange) -> Void) throws -> [AudioDevice] {
        stop()
        let devices = try hardware.currentDevices()
        knownHeadsetIDs = Set(AudioDeviceClassifier.bluetoothHeadsets(in: devices).map(\.id))
        self.onChange = onChange
        try hardware.startObservingDeviceList { [weak self] in
            self?.deviceListDidChange()
        }
        return devices
    }

    public func stop() {
        hardware.stopObservingDeviceList()
        pendingEvaluation?.cancel()
        pendingEvaluation = nil
        onChange = nil
    }

    /// Restarts the settle timer on every callback, so a burst of changes produces one evaluation.
    func deviceListDidChange() {
        pendingEvaluation?.cancel()
        pendingEvaluation = scheduler.schedule(after: settleDelay) { [weak self] in
            self?.evaluate()
        }
    }

    private func evaluate() {
        pendingEvaluation = nil
        guard let onChange else { return }
        guard let devices = try? hardware.currentDevices() else { return }

        let presentIDs = Set(AudioDeviceClassifier.bluetoothDevices(in: devices).map(\.id))
        let disconnected = knownHeadsetIDs.subtracting(presentIDs)
        knownHeadsetIDs.subtract(disconnected)

        let newHeadsets = AudioDeviceClassifier.bluetoothHeadsets(in: devices)
            .filter { !knownHeadsetIDs.contains($0.id) }
        knownHeadsetIDs.formUnion(newHeadsets.map(\.id))

        guard !newHeadsets.isEmpty || !disconnected.isEmpty else { return }
        onChange(DeviceChange(connectedHeadsets: newHeadsets, disconnectedIDs: disconnected, devices: devices))
    }
}
