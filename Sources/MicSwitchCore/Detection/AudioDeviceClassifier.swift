import Foundation

/// A Bluetooth device's audio endpoints, grouped back together.
///
/// macOS (at least on Tahoe) splits a headset into two CoreAudio devices, e.g.
/// `AA-BB-CC-11-22-33:input` and `AA-BB-CC-11-22-33:output`, and they aren't
/// linked through `kAudioDevicePropertyRelatedDevices`. So we regroup them here.
public struct BluetoothAudioDevice: Equatable, Hashable, Sendable {
    /// Stable group key. Usually the Bluetooth address that prefixes the endpoint UIDs.
    public var id: String
    public var name: String
    public var transport: AudioTransport
    public var inputUIDs: Set<String>
    public var outputUIDs: Set<String>

    public var endpointUIDs: Set<String> { inputUIDs.union(outputUIDs) }

    /// Mic plus headphones. Output-only speakers don't count.
    public var isHeadset: Bool { !inputUIDs.isEmpty && !outputUIDs.isEmpty }
}

public enum TargetInputError: Error, Equatable, CustomStringConvertible {
    case noBuiltInMicrophone
    case ambiguousBuiltInMicrophone(candidates: [String])
    case configuredDeviceMissing(uid: String)
    case configuredDeviceHasNoInput(uid: String)

    public var description: String {
        switch self {
        case .noBuiltInMicrophone:
            "Couldn't find a built-in microphone that can be used as the default input."
        case .ambiguousBuiltInMicrophone(let candidates):
            "Found more than one built-in microphone (\(candidates.joined(separator: ", "))). "
                + "Set targetInput.mode to \"deviceUID\" and pick one with `micswitchctl devices`."
        case .configuredDeviceMissing(let uid):
            "The configured target input (\(uid)) isn't connected."
        case .configuredDeviceHasNoInput(let uid):
            "The configured target input (\(uid)) can't be used as a microphone."
        }
    }
}

/// Pure functions that turn a flat device list into "what's what".
public enum AudioDeviceClassifier {
    /// Suffixes macOS puts on the endpoint UIDs of a split Bluetooth device.
    private static let endpointSuffixes = [":input", ":output"]

    public static func bluetoothDevices(in devices: [AudioDevice]) -> [BluetoothAudioDevice] {
        var groups: [String: BluetoothAudioDevice] = [:]
        var order: [String] = []

        for device in devices where device.transport.isBluetooth && !device.isHidden {
            let key = groupKey(for: device)
            var group = groups[key] ?? {
                order.append(key)
                return BluetoothAudioDevice(id: key, name: device.name, transport: device.transport,
                                            inputUIDs: [], outputUIDs: [])
            }()
            if device.hasInput && device.canBeDefaultInput { group.inputUIDs.insert(device.uid) }
            if device.hasOutput {
                group.outputUIDs.insert(device.uid)
                group.name = device.name // the output side tends to carry the "real" product name
            }
            groups[key] = group
        }
        return order.compactMap { groups[$0] }
    }

    public static func bluetoothHeadsets(in devices: [AudioDevice]) -> [BluetoothAudioDevice] {
        bluetoothDevices(in: devices).filter(\.isHeadset)
    }

    /// Figures out which device to switch to, or explains why it can't.
    public static func targetInput(in devices: [AudioDevice],
                                   settings: Configuration.TargetInput) -> Result<AudioDevice, TargetInputError> {
        switch settings.mode {
        case .deviceUID:
            let uid = settings.deviceUID ?? ""
            guard let device = devices.first(where: { $0.uid == uid }) else {
                return .failure(.configuredDeviceMissing(uid: uid))
            }
            guard device.hasInput && device.canBeDefaultInput else {
                return .failure(.configuredDeviceHasNoInput(uid: uid))
            }
            return .success(device)

        case .builtIn:
            let candidates = devices.filter(isBuiltInMicrophone)
            switch candidates.count {
            case 0: return .failure(.noBuiltInMicrophone)
            case 1: return .success(candidates[0])
            // Better to do nothing than to guess and pick the wrong one.
            default: return .failure(.ambiguousBuiltInMicrophone(candidates: candidates.map { "\($0.name) [\($0.uid)]" }))
            }
        }
    }

    /// Built-in transport, has input channels, and macOS says it can be the default input.
    /// No name matching: "MacBook Pro Microphone" is just what this particular Mac calls it.
    public static func isBuiltInMicrophone(_ device: AudioDevice) -> Bool {
        device.transport == .builtIn && device.hasInput && device.canBeDefaultInput && !device.isHidden
    }

    /// `AA-BB-…:input` and `AA-BB-…:output` both become `AA-BB-…`. If a device
    /// doesn't follow that pattern, fall back to name + model, which still pairs
    /// up split endpoints of the same product.
    static func groupKey(for device: AudioDevice) -> String {
        let lowered = device.uid.lowercased()
        for suffix in endpointSuffixes where lowered.hasSuffix(suffix) {
            return String(device.uid.dropLast(suffix.count))
        }
        if device.hasInput && device.hasOutput {
            return device.uid // one object with both directions, nothing to pair
        }
        return "\(device.name)|\(device.modelUID ?? "-")"
    }
}
