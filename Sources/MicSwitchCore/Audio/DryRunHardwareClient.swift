import Foundation

/// A pretend audio system for dry runs and tests.
///
/// It starts from whatever devices you give it (often a copy of the real list),
/// lets you add and remove devices, and records every attempted change instead
/// of touching macOS.
@MainActor
public final class DryRunHardwareClient: AudioHardwareClient {
    public var devices: [AudioDevice]
    public var defaultInputUID: String?
    public var defaultOutputUID: String?

    /// Every UID passed to `setDefaultInputDevice`, in order.
    public private(set) var inputChanges: [String] = []
    /// Lets tests simulate CoreAudio refusing a switch.
    public var failSetDefaultInput = false
    /// Lets tests simulate macOS overriding our switch right after we make it.
    public var inputAfterSet: String?

    private var observer: (@MainActor () -> Void)?
    public private(set) var observerRegistrationCount = 0

    public init(devices: [AudioDevice], defaultInputUID: String?, defaultOutputUID: String?) {
        self.devices = devices
        self.defaultInputUID = defaultInputUID
        self.defaultOutputUID = defaultOutputUID
    }

    public func currentDevices() throws -> [AudioDevice] { devices }
    public func defaultInputDeviceUID() throws -> String? { defaultInputUID }
    public func defaultOutputDeviceUID() throws -> String? { defaultOutputUID }

    public func setDefaultInputDevice(uid: String) throws {
        inputChanges.append(uid)
        if failSetDefaultInput {
            throw AudioHardwareError.coreAudio(operation: "set the default input device (simulated)", status: -1)
        }
        guard devices.contains(where: { $0.uid == uid }) else { throw AudioHardwareError.deviceNotFound(uid: uid) }
        defaultInputUID = inputAfterSet ?? uid
        inputAfterSet = nil
    }

    public func startObservingDeviceList(_ handler: @escaping @MainActor () -> Void) throws {
        observer = handler
        observerRegistrationCount += 1
    }

    public func stopObservingDeviceList() {
        observer = nil
    }

    public var isObservingDeviceList: Bool { observer != nil }

    // MARK: - Simulation helpers

    /// Adds devices and fires the device-list callback, the way CoreAudio would.
    public func connect(_ newDevices: [AudioDevice], becomeDefaultInput: String? = nil) {
        devices.append(contentsOf: newDevices)
        if let becomeDefaultInput { defaultInputUID = becomeDefaultInput }
        observer?()
    }

    public func disconnect(uids: Set<String>) {
        devices.removeAll { uids.contains($0.uid) }
        // Like macOS, fall back to some other input if the selected one vanished.
        if let current = defaultInputUID, uids.contains(current) {
            defaultInputUID = devices.first(where: \.hasInput)?.uid
        }
        if let current = defaultOutputUID, uids.contains(current) {
            defaultOutputUID = devices.first(where: \.hasOutput)?.uid
        }
        observer?()
    }

    /// Fires the callback without changing anything, like CoreAudio's duplicate notifications.
    public func fireDeviceListChanged() {
        observer?()
    }
}
