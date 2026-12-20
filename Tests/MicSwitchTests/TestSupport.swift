import Foundation
@testable import MicSwitchCore

/// Devices modelled on the real inventory of the development MacBook Pro (macOS 26.7.2),
/// plus a handful of troublemakers for the negative cases.
enum Fixtures {
    static let builtInMic = AudioDevice(uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone", modelUID: "Digital Mic",
                                        transport: .builtIn, inputChannelCount: 1, outputChannelCount: 0)
    static let builtInSpeakers = AudioDevice(uid: "BuiltInSpeakerDevice", name: "MacBook Pro Speakers", modelUID: "Speaker",
                                             transport: .builtIn, inputChannelCount: 0, outputChannelCount: 2)
    static let aggregate = AudioDevice(uid: "~:AMS2_Aggregate:0", name: "Aggregate Device",
                                       transport: .aggregate, inputChannelCount: 1, outputChannelCount: 0)

    // The JBL shows up as two separate CoreAudio devices sharing the Bluetooth address.
    static let jblInput = AudioDevice(uid: "AA-BB-CC-11-22-33:input", name: "JBL Tune 520BT", modelUID: "223b 5d",
                                      transport: .bluetooth, inputChannelCount: 1, outputChannelCount: 0)
    static let jblOutput = AudioDevice(uid: "AA-BB-CC-11-22-33:output", name: "JBL Tune 520BT", modelUID: "223b 5d",
                                       transport: .bluetooth, inputChannelCount: 0, outputChannelCount: 2)
    static var jbl: [AudioDevice] { [jblInput, jblOutput] }
    static let jblID = "AA-BB-CC-11-22-33"

    static let otherHeadsetInput = AudioDevice(uid: "11-22-33-44-55-66:input", name: "Other Buds",
                                               transport: .bluetoothLE, inputChannelCount: 1, outputChannelCount: 0)
    static let otherHeadsetOutput = AudioDevice(uid: "11-22-33-44-55-66:output", name: "Other Buds",
                                                transport: .bluetoothLE, inputChannelCount: 0, outputChannelCount: 2)
    static var otherHeadset: [AudioDevice] { [otherHeadsetInput, otherHeadsetOutput] }

    // Mice and keyboards don't normally show up in CoreAudio at all. If one ever did,
    // it would look like this: Bluetooth, but no audio channels.
    static let bluetoothMouse = AudioDevice(uid: "AA-AA-AA-AA-AA-01", name: "Magic Mouse",
                                            transport: .bluetooth, inputChannelCount: 0, outputChannelCount: 0)
    static let bluetoothKeyboard = AudioDevice(uid: "AA-AA-AA-AA-AA-02", name: "Magic Keyboard",
                                               transport: .bluetooth, inputChannelCount: 0, outputChannelCount: 0)
    static let bluetoothSpeaker = AudioDevice(uid: "BB-BB-BB-BB-BB-01:output", name: "Party Speaker",
                                              transport: .bluetooth, inputChannelCount: 0, outputChannelCount: 2)
    static let usbHeadset = AudioDevice(uid: "AppleUSBAudioEngine:Logi:Headset:1", name: "USB Headset",
                                        transport: .usb, inputChannelCount: 1, outputChannelCount: 2)

    static var baseline: [AudioDevice] { [builtInMic, builtInSpeakers, aggregate] }
}

@MainActor
final class RecordingNotifier: NotificationPosting {
    private(set) var posted: [UserNotice] = []
    func post(_ notice: UserNotice) { posted.append(notice) }
}

/// Behaves like a notifier whose permission was denied: accepts the call, shows nothing.
@MainActor
final class DeniedNotifier: NotificationPosting {
    private(set) var attempts = 0
    func post(_ notice: UserNotice) { attempts += 1 }
}

@MainActor
final class RecordingLogger: EventLogging {
    private(set) var entries: [(LogLevel, String)] = []
    func log(_ level: LogLevel, _ message: String) { entries.append((level, message)) }
    var errors: [String] { entries.filter { $0.0 == .error }.map(\.1) }
}

/// Everything a scenario needs, wired the same way the app wires it, but with fakes.
@MainActor
final class Harness {
    let hardware: DryRunHardwareClient
    let scheduler = ManualScheduler()
    let notifier: NotificationPosting
    let logger = RecordingLogger()
    let coordinator: AutomationCoordinator

    static let settle: TimeInterval = DeviceConnectionMonitor.defaultSettleDelay
    /// Long enough for the debounce plus every follow-up check.
    static let fullEpisode: TimeInterval = 30

    init(devices: [AudioDevice] = Fixtures.baseline,
         defaultInput: String? = Fixtures.builtInMic.uid,
         defaultOutput: String? = Fixtures.builtInSpeakers.uid,
         configuration: ConfigurationLoadResult = .loaded(.default),
         notifier: NotificationPosting = RecordingNotifier(),
         start: Bool = true) throws {
        hardware = DryRunHardwareClient(devices: devices, defaultInputUID: defaultInput, defaultOutputUID: defaultOutput)
        self.notifier = notifier
        coordinator = AutomationCoordinator(hardware: hardware, notifier: notifier, logger: logger, scheduler: scheduler)
        if start { try coordinator.start(configuration: configuration) }
    }

    var notices: [UserNotice] { (notifier as? RecordingNotifier)?.posted ?? [] }

    /// Connects devices the way macOS does: they appear, and macOS grabs the headset mic.
    func connect(_ devices: [AudioDevice], macOSSelects input: String? = nil) {
        hardware.connect(devices, becomeDefaultInput: input)
        scheduler.advance(by: Self.fullEpisode)
    }

    func disconnect(_ devices: [AudioDevice]) {
        hardware.disconnect(uids: Set(devices.map(\.uid)))
        scheduler.advance(by: Self.fullEpisode)
    }

    func userSelects(_ uid: String) {
        hardware.defaultInputUID = uid
    }
}
