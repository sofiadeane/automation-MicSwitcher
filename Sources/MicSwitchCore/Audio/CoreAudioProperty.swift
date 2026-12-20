import CoreAudio
import Foundation

/// The only place that does raw pointer work against the CoreAudio HAL.
///
/// Every helper reads or writes a single property and turns OSStatus codes
/// into Swift errors. Keep it small; the rest of the app shouldn't need to know
/// what an `AudioObjectPropertyAddress` is.
enum CoreAudioProperty {
    static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Reads a fixed-size value such as a UInt32 or an AudioObjectID.
    /// `BitwiseCopyable` keeps object references out, which would be unsafe to fill byte-by-byte.
    static func value<Value: BitwiseCopyable>(
        _ selector: AudioObjectPropertySelector,
        of object: AudioObjectID,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        initial: Value
    ) throws -> Value {
        var address = address(selector, scope: scope)
        var result = initial
        var size = UInt32(MemoryLayout<Value>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result)
        try check(status, "read '\(FourCharCode.string(from: selector))'")
        return result
    }

    /// Reads a CFString property. CoreAudio hands back a +1 reference, hence `takeRetainedValue`.
    static func string(_ selector: AudioObjectPropertySelector, of object: AudioObjectID) throws -> String {
        var address = address(selector)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result)
        try check(status, "read '\(FourCharCode.string(from: selector))'")
        guard let result else {
            throw AudioHardwareError.coreAudio(operation: "read '\(FourCharCode.string(from: selector))'", status: 0)
        }
        return result.takeRetainedValue() as String
    }

    static func hasProperty(_ selector: AudioObjectPropertySelector, of object: AudioObjectID,
                            scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
        var address = address(selector, scope: scope)
        return AudioObjectHasProperty(object, &address)
    }

    static func deviceIDs() throws -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size), "size the device list")

        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try check(AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &ids), "read the device list")
        // The list can shrink between the two calls if something disconnects mid-read.
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    /// Total channels across all streams in one direction. Zero means "no input" (or "no output").
    static func channelCount(of device: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }

        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, buffer) == noErr else { return 0 }

        let list = UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func setDefaultInput(_ device: AudioObjectID) throws {
        var address = address(kAudioHardwarePropertyDefaultInputDevice)
        var value = device
        let status = AudioObjectSetPropertyData(systemObject, &address, 0, nil,
                                                UInt32(MemoryLayout<AudioObjectID>.size), &value)
        try check(status, "set the default input device")
    }

    static func check(_ status: OSStatus, _ operation: @autoclosure () -> String) throws {
        guard status == noErr else {
            throw AudioHardwareError.coreAudio(operation: operation(), status: status)
        }
    }
}
