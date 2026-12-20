import Foundation

/// Decides whether a headset is one the user wants MicSwitch to react to.
public enum DeviceMatcher {
    public static func matches(_ headset: BluetoothAudioDevice, settings: Configuration.HeadsetMatching) -> Bool {
        guard headset.isHeadset else { return false }
        switch settings.mode {
        case .anyBluetoothHeadset:
            return true
        case .allowlist:
            return settings.allowedDevices.contains { entry in matches(headset, entry: entry) }
        }
    }

    /// A UID wins if one is given. The name is only consulted when there's no UID,
    /// since two people's "AirPods Pro" would otherwise be indistinguishable.
    static func matches(_ headset: BluetoothAudioDevice, entry: Configuration.AllowedDevice) -> Bool {
        if let uid = entry.uid?.trimmingCharacters(in: .whitespaces), !uid.isEmpty {
            return headset.id.caseInsensitiveCompare(uid) == .orderedSame
                || headset.endpointUIDs.contains { $0.caseInsensitiveCompare(uid) == .orderedSame }
        }
        if let name = entry.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            return headset.name.caseInsensitiveCompare(name) == .orderedSame
        }
        return false
    }
}
