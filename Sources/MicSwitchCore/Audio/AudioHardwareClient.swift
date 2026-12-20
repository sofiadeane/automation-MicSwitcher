import Foundation

public enum AudioHardwareError: Error, Equatable, CustomStringConvertible {
    case deviceNotFound(uid: String)
    case coreAudio(operation: String, status: Int32)

    public var description: String {
        switch self {
        case .deviceNotFound(let uid):
            "No audio device with UID \(uid) is connected."
        case .coreAudio(let operation, let status):
            "CoreAudio failed to \(operation) (OSStatus \(status), '\(FourCharCode.string(from: UInt32(bitPattern: status)))')."
        }
    }
}

/// Everything MicSwitch needs from the audio system, and nothing more.
///
/// Notice there's no way to change the default *output* here. That's deliberate:
/// the app physically can't touch it through this interface.
@MainActor
public protocol AudioHardwareClient: AnyObject {
    func currentDevices() throws -> [AudioDevice]
    func defaultInputDeviceUID() throws -> String?
    func defaultOutputDeviceUID() throws -> String?
    func setDefaultInputDevice(uid: String) throws

    /// Calls `handler` whenever the system's device list changes. Only one observer at a time.
    func startObservingDeviceList(_ handler: @escaping @MainActor () -> Void) throws
    func stopObservingDeviceList()
}
