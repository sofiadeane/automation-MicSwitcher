import XCTest
@testable import MicSwitchCore

/// Read-only checks against the real CoreAudio HAL on this Mac.
/// Nothing here changes a setting. Registering a listener doesn't change anything either.
@MainActor
final class CoreAudioIntegrationTests: XCTestCase {
    private let client = CoreAudioHardwareClient()

    private func devicesOrSkip() throws -> [AudioDevice] {
        let devices = try client.currentDevices()
        try XCTSkipIf(devices.isEmpty, "No audio devices visible (headless runner?)")
        return devices
    }

    func testEnumerationReturnsWellFormedDevices() throws {
        let devices = try devicesOrSkip()
        XCTAssertEqual(Set(devices.map(\.uid)).count, devices.count, "UIDs should be unique")
        XCTAssertTrue(devices.allSatisfy { !$0.uid.isEmpty && !$0.name.isEmpty })
    }

    func testBuiltInMicrophoneIsUnambiguous() throws {
        let devices = try devicesOrSkip()
        let target = try AudioDeviceClassifier.targetInput(in: devices, settings: .init()).get()
        XCTAssertEqual(target.transport, .builtIn)
        XCTAssertTrue(target.hasInput)
    }

    func testDefaultDevicesAreReadable() throws {
        let devices = try devicesOrSkip()
        let uids = Set(devices.map(\.uid))
        if let input = try client.defaultInputDeviceUID() { XCTAssertTrue(uids.contains(input)) }
        if let output = try client.defaultOutputDeviceUID() { XCTAssertTrue(uids.contains(output)) }
    }

    /// Only meaningful while the JBL is connected; skipped otherwise.
    func testConnectedJBLIsRecognisedAsHeadset() throws {
        let devices = try devicesOrSkip()
        let jbl = AudioDeviceClassifier.bluetoothDevices(in: devices).first { $0.name.contains("JBL Tune 520BT") }
        try XCTSkipIf(jbl == nil, "JBL Tune 520BT isn't connected right now")
        XCTAssertEqual(jbl?.isHeadset, true)
        XCTAssertEqual(jbl?.inputUIDs.count, 1)
        XCTAssertEqual(jbl?.outputUIDs.count, 1)
        XCTAssertTrue(DeviceMatcher.matches(try XCTUnwrap(jbl), settings: .init()))
    }

    func testListenerRegistersAndUnregisters() throws {
        try client.startObservingDeviceList {}
        XCTAssertTrue(client.isObservingDeviceList)
        client.stopObservingDeviceList()
        XCTAssertFalse(client.isObservingDeviceList)
    }
}
