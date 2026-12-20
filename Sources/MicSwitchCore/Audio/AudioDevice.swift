import Foundation

/// How a device is attached to the Mac. We only care about a few of these,
/// everything else lands in `.other` along with its raw four-char code.
public enum AudioTransport: Equatable, Hashable, Sendable, CustomStringConvertible {
    case builtIn
    case bluetooth
    case bluetoothLE
    case usb
    case aggregate
    case virtual
    case other(code: UInt32)

    public var isBluetooth: Bool {
        self == .bluetooth || self == .bluetoothLE
    }

    public var description: String {
        switch self {
        case .builtIn: "Built-in"
        case .bluetooth: "Bluetooth"
        case .bluetoothLE: "Bluetooth LE"
        case .usb: "USB"
        case .aggregate: "Aggregate"
        case .virtual: "Virtual"
        case .other(let code): "Other (\(FourCharCode.string(from: code)))"
        }
    }
}

/// A plain snapshot of one CoreAudio device. No live handles, so it's safe to
/// pass around, compare and fake in tests.
public struct AudioDevice: Equatable, Hashable, Sendable {
    /// Persistent identifier. Survives reconnects and reboots, unlike the numeric object ID.
    public var uid: String
    public var name: String
    public var modelUID: String?
    public var transport: AudioTransport
    public var inputChannelCount: Int
    public var outputChannelCount: Int
    public var canBeDefaultInput: Bool
    public var isHidden: Bool

    public init(
        uid: String,
        name: String,
        modelUID: String? = nil,
        transport: AudioTransport,
        inputChannelCount: Int,
        outputChannelCount: Int,
        canBeDefaultInput: Bool? = nil,
        isHidden: Bool = false
    ) {
        self.uid = uid
        self.name = name
        self.modelUID = modelUID
        self.transport = transport
        self.inputChannelCount = inputChannelCount
        self.outputChannelCount = outputChannelCount
        self.canBeDefaultInput = canBeDefaultInput ?? (inputChannelCount > 0)
        self.isHidden = isHidden
    }

    public var hasInput: Bool { inputChannelCount > 0 }
    public var hasOutput: Bool { outputChannelCount > 0 }
}

enum FourCharCode {
    static func string(from code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        let printable = bytes.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
        return printable ? String(decoding: bytes, as: UTF8.self) : String(code)
    }
}
