import CoreAudio
import Foundation

/// The real thing: talks to the CoreAudio HAL.
///
/// Everything runs on the main actor. The app has no UI, so the main queue is
/// effectively our private serial queue for hardware events.
@MainActor
public final class CoreAudioHardwareClient: AudioHardwareClient {
    private var deviceListListener: AudioObjectPropertyListenerBlock?

    public init() {}

    public func currentDevices() throws -> [AudioDevice] {
        // A device can vanish while we're reading it. Skip it instead of failing the whole snapshot.
        try CoreAudioProperty.deviceIDs().compactMap { try? makeDevice(from: $0) }
    }

    public func defaultInputDeviceUID() throws -> String? {
        try defaultDeviceUID(kAudioHardwarePropertyDefaultInputDevice)
    }

    public func defaultOutputDeviceUID() throws -> String? {
        try defaultDeviceUID(kAudioHardwarePropertyDefaultOutputDevice)
    }

    public func setDefaultInputDevice(uid: String) throws {
        guard let id = try objectID(forUID: uid) else {
            throw AudioHardwareError.deviceNotFound(uid: uid)
        }
        try CoreAudioProperty.setDefaultInput(id)
    }

    public func startObservingDeviceList(_ handler: @escaping @MainActor () -> Void) throws {
        stopObservingDeviceList()

        // CoreAudio calls this on the queue we hand it, which is main. The closure
        // just pokes the handler; the actual work gets debounced elsewhere.
        let listener: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { handler() }
        }
        var address = CoreAudioProperty.address(kAudioHardwarePropertyDevices)
        let status = AudioObjectAddPropertyListenerBlock(CoreAudioProperty.systemObject, &address, .main, listener)
        try CoreAudioProperty.check(status, "register the device-list listener")
        deviceListListener = listener
    }

    public func stopObservingDeviceList() {
        guard let listener = deviceListListener else { return }
        var address = CoreAudioProperty.address(kAudioHardwarePropertyDevices)
        // Has to be the exact same block object we registered, or CoreAudio won't find it.
        AudioObjectRemovePropertyListenerBlock(CoreAudioProperty.systemObject, &address, .main, listener)
        deviceListListener = nil
    }

    public var isObservingDeviceList: Bool { deviceListListener != nil }

    // MARK: - Helpers

    private func makeDevice(from id: AudioObjectID) throws -> AudioDevice {
        let transportCode: UInt32 = (try? CoreAudioProperty.value(
            kAudioDevicePropertyTransportType, of: id, initial: UInt32(0))) ?? 0
        let canBeDefaultInput: UInt32 = (try? CoreAudioProperty.value(
            kAudioDevicePropertyDeviceCanBeDefaultDevice, of: id,
            scope: kAudioObjectPropertyScopeInput, initial: UInt32(0))) ?? 0
        let isHidden: UInt32 = (try? CoreAudioProperty.value(
            kAudioDevicePropertyIsHidden, of: id, initial: UInt32(0))) ?? 0

        return AudioDevice(
            uid: try CoreAudioProperty.string(kAudioDevicePropertyDeviceUID, of: id),
            name: (try? CoreAudioProperty.string(kAudioObjectPropertyName, of: id)) ?? "Unnamed device",
            modelUID: try? CoreAudioProperty.string(kAudioDevicePropertyModelUID, of: id),
            transport: Self.transport(from: transportCode),
            inputChannelCount: CoreAudioProperty.channelCount(of: id, scope: kAudioObjectPropertyScopeInput),
            outputChannelCount: CoreAudioProperty.channelCount(of: id, scope: kAudioObjectPropertyScopeOutput),
            canBeDefaultInput: canBeDefaultInput != 0,
            isHidden: isHidden != 0
        )
    }

    private func defaultDeviceUID(_ selector: AudioObjectPropertySelector) throws -> String? {
        let id: AudioObjectID = try CoreAudioProperty.value(
            selector, of: CoreAudioProperty.systemObject, initial: AudioObjectID(kAudioObjectUnknown))
        guard id != kAudioObjectUnknown else { return nil }
        return try CoreAudioProperty.string(kAudioDevicePropertyDeviceUID, of: id)
    }

    /// Numeric IDs aren't stable, so always resolve them fresh from the UID right before use.
    private func objectID(forUID uid: String) throws -> AudioObjectID? {
        try CoreAudioProperty.deviceIDs().first { id in
            (try? CoreAudioProperty.string(kAudioDevicePropertyDeviceUID, of: id)) == uid
        }
    }

    static func transport(from code: UInt32) -> AudioTransport {
        switch code {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeBluetooth: .bluetooth
        case kAudioDeviceTransportTypeBluetoothLE: .bluetoothLE
        case kAudioDeviceTransportTypeUSB: .usb
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: .aggregate
        case kAudioDeviceTransportTypeVirtual: .virtual
        default: .other(code: code)
        }
    }
}
