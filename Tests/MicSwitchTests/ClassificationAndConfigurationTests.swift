import XCTest
@testable import MicSwitchCore

final class ClassifierTests: XCTestCase {
    func testJBLEndpointsAreGroupedIntoOneHeadset() {
        let groups = AudioDeviceClassifier.bluetoothDevices(in: Fixtures.baseline + Fixtures.jbl)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].id, Fixtures.jblID)
        XCTAssertEqual(groups[0].name, "JBL Tune 520BT")
        XCTAssertEqual(groups[0].inputUIDs, [Fixtures.jblInput.uid])
        XCTAssertEqual(groups[0].outputUIDs, [Fixtures.jblOutput.uid])
        XCTAssertTrue(groups[0].isHeadset)
    }

    func testSingleObjectHeadsetIsSupported() {
        let combined = AudioDevice(uid: "CC-CC-CC-CC-CC-CC", name: "Old-style Headset",
                                   transport: .bluetooth, inputChannelCount: 1, outputChannelCount: 2)
        let headsets = AudioDeviceClassifier.bluetoothHeadsets(in: [combined])
        XCTAssertEqual(headsets.map(\.id), ["CC-CC-CC-CC-CC-CC"])
    }

    func testEndpointsWithoutSuffixAreGroupedByNameAndModel() {
        let input = AudioDevice(uid: "vendor-in-1", name: "Buds", modelUID: "X1", transport: .bluetoothLE,
                                inputChannelCount: 1, outputChannelCount: 0)
        let output = AudioDevice(uid: "vendor-out-1", name: "Buds", modelUID: "X1", transport: .bluetoothLE,
                                 inputChannelCount: 0, outputChannelCount: 2)
        XCTAssertEqual(AudioDeviceClassifier.bluetoothHeadsets(in: [input, output]).count, 1)
    }

    func testTwoIdenticalHeadsetsStaySeparate() {
        let a = Fixtures.jbl
        let b = Fixtures.jbl.map { device -> AudioDevice in
            var copy = device
            copy.uid = copy.uid.replacingOccurrences(of: Fixtures.jblID, with: "AA-BB-CC-11-22-99")
            return copy
        }
        XCTAssertEqual(AudioDeviceClassifier.bluetoothHeadsets(in: a + b).count, 2)
    }

    func testNonHeadsetBluetoothDevicesAreNotHeadsets() {
        let devices = [Fixtures.bluetoothMouse, Fixtures.bluetoothKeyboard, Fixtures.bluetoothSpeaker, Fixtures.usbHeadset]
        XCTAssertTrue(AudioDeviceClassifier.bluetoothHeadsets(in: devices).isEmpty)
    }

    func testBuiltInMicrophoneIsFoundWithoutRelyingOnItsName() {
        var renamed = Fixtures.builtInMic
        renamed.name = "MacBook Air Microphone"
        let result = AudioDeviceClassifier.targetInput(in: [renamed, Fixtures.builtInSpeakers, Fixtures.aggregate] + Fixtures.jbl,
                                                       settings: .init())
        XCTAssertEqual(try result.get().uid, Fixtures.builtInMic.uid)
    }

    func testBuiltInMicrophoneMustBeSelectable() {
        var unselectable = Fixtures.builtInMic
        unselectable.canBeDefaultInput = false
        let result = AudioDeviceClassifier.targetInput(in: [unselectable], settings: .init())
        XCTAssertEqual(result, .failure(.noBuiltInMicrophone))
    }

    func testConfiguredTargetMissing() {
        let result = AudioDeviceClassifier.targetInput(in: Fixtures.baseline, settings: .init(mode: .deviceUID, deviceUID: "nope"))
        XCTAssertEqual(result, .failure(.configuredDeviceMissing(uid: "nope")))
    }
}

final class ConfigurationTests: XCTestCase {
    func testShippedDefaultConfigFileIsValidAndMatchesCodeDefaults() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Config/default-config.json")
        let configuration = try Configuration.decode(from: Data(contentsOf: url))
        XCTAssertEqual(configuration, .default)
    }

    func testRoundTrip() throws {
        var configuration = Configuration.default
        configuration.headsetMatching = .init(mode: .allowlist, allowedDevices: [.init(name: "JBL Tune 520BT", uid: Fixtures.jblID)])
        XCTAssertEqual(try Configuration.decode(from: configuration.encoded()), configuration)
    }

    // 16
    func testInvalidConfigurationsAreRejected() {
        let cases: [String: String] = [
            "not JSON": "{ nope",
            "empty allowlist": #"{"enabled":true,"headsetMatching":{"mode":"allowlist","allowedDevices":[]},"targetInput":{"mode":"builtIn","deviceUID":null},"behavior":{"onNewConnection":"forceBuiltInInput","onStartup":"correctOnlyIfHeadsetMicrophoneIsDefault","onDisconnect":"doNothing","onManualInputChange":"respect"},"notifications":{"enabled":true,"onSuccessfulSwitch":true,"onFailure":true},"logging":{"level":"error","maxFileSizeMB":1,"maxFiles":3}}"#,
            "unknown mode": #"{"enabled":true,"headsetMatching":{"mode":"everything","allowedDevices":[]},"targetInput":{"mode":"builtIn","deviceUID":null},"behavior":{"onNewConnection":"forceBuiltInInput","onStartup":"correctOnlyIfHeadsetMicrophoneIsDefault","onDisconnect":"doNothing","onManualInputChange":"respect"},"notifications":{"enabled":true,"onSuccessfulSwitch":true,"onFailure":true},"logging":{"level":"error","maxFileSizeMB":1,"maxFiles":3}}"#,
            "missing key": #"{"enabled":true}"#,
            "unsupported behaviour": #"{"enabled":true,"headsetMatching":{"mode":"anyBluetoothHeadset","allowedDevices":[]},"targetInput":{"mode":"builtIn","deviceUID":null},"behavior":{"onNewConnection":"forceBuiltInInput","onStartup":"correctOnlyIfHeadsetMicrophoneIsDefault","onDisconnect":"resetInput","onManualInputChange":"respect"},"notifications":{"enabled":true,"onSuccessfulSwitch":true,"onFailure":true},"logging":{"level":"error","maxFileSizeMB":1,"maxFiles":3}}"#,
            "deviceUID mode without UID": #"{"enabled":true,"headsetMatching":{"mode":"anyBluetoothHeadset","allowedDevices":[]},"targetInput":{"mode":"deviceUID","deviceUID":"  "},"behavior":{"onNewConnection":"forceBuiltInInput","onStartup":"correctOnlyIfHeadsetMicrophoneIsDefault","onDisconnect":"doNothing","onManualInputChange":"respect"},"notifications":{"enabled":true,"onSuccessfulSwitch":true,"onFailure":true},"logging":{"level":"error","maxFileSizeMB":1,"maxFiles":3}}"#
        ]
        for (label, json) in cases {
            XCTAssertThrowsError(try Configuration.decode(from: Data(json.utf8)), label) { error in
                XCTAssertTrue(error is ConfigurationError, "\(label): \(error)")
            }
        }
    }

    @MainActor
    func testManagerCreatesDefaultsAndReportsInvalidFiles() throws {
        let paths = try TemporaryPaths()
        let manager = ConfigurationManager(paths: paths.paths)
        XCTAssertEqual(manager.load(), .loaded(.default))
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.paths.configurationFile.path))

        try Data("{ broken".utf8).write(to: paths.paths.configurationFile)
        guard case .invalid = manager.load() else { return XCTFail("broken file should be reported as invalid") }
    }

    // 19 (file watcher side)
    @MainActor
    func testWatcherPicksUpEditsWithoutRestart() async throws {
        let paths = try TemporaryPaths()
        let manager = ConfigurationManager(paths: paths.paths)
        _ = manager.load()

        let reloaded = expectation(description: "config reloaded")
        var received: ConfigurationLoadResult?
        manager.startWatching { result in
            received = result
            reloaded.fulfill()
        }
        defer { manager.stopWatching() }

        var disabled = Configuration.default
        disabled.enabled = false
        try disabled.encoded().write(to: paths.paths.configurationFile, options: .atomic) // like an editor save

        await fulfillment(of: [reloaded], timeout: 5)
        XCTAssertEqual(received, .loaded(disabled))
    }
}

extension ConfigurationTests {
    /// `printf > config.json` and some editors overwrite in place, which the folder never notices.
    @MainActor
    func testWatcherPicksUpInPlaceOverwrites() async throws {
        let paths = try TemporaryPaths()
        let manager = ConfigurationManager(paths: paths.paths)
        _ = manager.load()

        let reloaded = expectation(description: "config reloaded")
        var received: ConfigurationLoadResult?
        manager.startWatching { result in
            received = result
            reloaded.fulfill()
        }
        defer { manager.stopWatching() }

        let handle = try FileHandle(forWritingTo: paths.paths.configurationFile)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(#"{ "enabled": tru"#.utf8))
        try handle.close()

        await fulfillment(of: [reloaded], timeout: 5)
        guard case .invalid = received else { return XCTFail("expected the broken file to be reported, got \(String(describing: received))") }
    }
}

@MainActor
final class ErrorLoggerTests: XCTestCase {
    func testOnlyErrorsAreWrittenByDefault() throws {
        let paths = try TemporaryPaths()
        let logger = ErrorLogger(file: paths.paths.logFile)
        logger.info("connected")
        logger.error("boom")
        let contents = try String(contentsOf: paths.paths.logFile, encoding: .utf8)
        XCTAssertTrue(contents.contains("boom"))
        XCTAssertFalse(contents.contains("connected"))
    }

    func testRotationKeepsAtMostMaxFiles() throws {
        let paths = try TemporaryPaths()
        let logger = ErrorLogger(file: paths.paths.logFile, settings: .init(level: .error, maxFileSizeMB: 0.05, maxFiles: 3))
        let line = String(repeating: "x", count: 1_000)
        for _ in 0..<500 { logger.error(line) }

        let files = try FileManager.default.contentsOfDirectory(atPath: paths.paths.logsDirectory.path)
        XCTAssertEqual(Set(files), ["micswitch.log", "micswitch.log.1", "micswitch.log.2"])
        for file in files {
            let size = try FileManager.default.attributesOfItem(atPath: paths.paths.logsDirectory.appendingPathComponent(file).path)[.size] as? Int
            XCTAssertLessThanOrEqual(size ?? .max, Int(0.05 * 1_048_576))
        }
    }
}

/// A throwaway support + logs folder, cleaned up automatically.
final class TemporaryPaths {
    let root: URL
    let paths: AppPaths

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MicSwitchTests-\(UUID().uuidString)")
        paths = AppPaths(supportDirectory: root.appendingPathComponent("Support"), logsDirectory: root.appendingPathComponent("Logs"))
        try FileManager.default.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}
