import XCTest
@testable import MicSwitchCore

/// The behavioural rules from the spec, one scenario per test. All of these run
/// against a fake audio system; no real setting on the Mac is touched.
@MainActor
final class ConnectionPolicyTests: XCTestCase {
    private let builtIn = Fixtures.builtInMic.uid
    private let jblMic = Fixtures.jblInput.uid

    // 1
    func testNewBluetoothHeadsetSelectsBuiltInMicrophone() throws {
        let harness = try Harness()
        harness.userSelects(Fixtures.aggregate.uid) // something other than built-in, so a change is visible
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)

        XCTAssertEqual(harness.hardware.defaultInputUID, builtIn)
        XCTAssertEqual(harness.hardware.inputChanges, [builtIn])
        XCTAssertEqual(harness.notices.map(\.body), ["New Bluetooth headset connected. Input switched to MacBook Pro Microphone."])
    }

    // 2
    func testSwitchHappensWhateverWasSelectedBefore() throws {
        for previous in [Fixtures.aggregate.uid, Fixtures.usbHeadset.uid] {
            let harness = try Harness(devices: Fixtures.baseline + [Fixtures.usbHeadset], defaultInput: previous)
            harness.connect(Fixtures.jbl) // macOS leaves the input alone this time
            XCTAssertEqual(harness.hardware.defaultInputUID, builtIn, "previous input: \(previous)")
            XCTAssertEqual(harness.notices.count, 1)
        }
    }

    func testNoNotificationWhenBuiltInWasAlreadySelected() throws {
        let harness = try Harness(defaultInput: Fixtures.builtInMic.uid)
        harness.connect(Fixtures.jbl)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
        XCTAssertTrue(harness.notices.isEmpty, "only real corrections should notify")
    }

    // 3, 4
    func testBluetoothMouseAndKeyboardAreIgnored() throws {
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid)
        harness.connect([Fixtures.bluetoothMouse])
        harness.connect([Fixtures.bluetoothKeyboard])
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
        XCTAssertTrue(harness.notices.isEmpty)
    }

    // 5
    func testOutputOnlyBluetoothSpeakerIsIgnored() throws {
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid)
        harness.connect([Fixtures.bluetoothSpeaker])
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
    }

    // 6
    func testUSBHeadsetDoesNotTriggerBluetoothRule() throws {
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid)
        harness.connect([Fixtures.usbHeadset], macOSSelects: Fixtures.usbHeadset.uid)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
        XCTAssertEqual(harness.hardware.defaultInputUID, Fixtures.usbHeadset.uid)
    }

    // 7
    func testManualSelectionIsRespectedAfterCorrection() throws {
        let harness = try Harness()
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        XCTAssertEqual(harness.hardware.defaultInputUID, builtIn)

        harness.userSelects(jblMic) // e.g. for a call
        harness.hardware.fireDeviceListChanged() // unrelated churn shouldn't matter
        harness.scheduler.advance(by: Harness.fullEpisode)

        XCTAssertEqual(harness.hardware.defaultInputUID, jblMic)
        XCTAssertEqual(harness.hardware.inputChanges, [builtIn], "exactly one switch, no fighting the user")
    }

    // 8
    func testDisconnectDoesNothing() throws {
        let harness = try Harness(devices: Fixtures.baseline + Fixtures.jbl, defaultInput: Fixtures.aggregate.uid)
        let noticesBefore = harness.notices.count
        harness.disconnect(Fixtures.jbl)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
        XCTAssertEqual(harness.notices.count, noticesBefore)
        XCTAssertEqual(harness.hardware.defaultInputUID, Fixtures.aggregate.uid)
    }

    // 9
    func testReconnectingSameHeadsetCorrectsAgain() throws {
        let harness = try Harness()
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        harness.disconnect(Fixtures.jbl)
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)

        XCTAssertEqual(harness.hardware.inputChanges, [builtIn, builtIn])
        XCTAssertEqual(harness.notices.count, 2)
    }

    // 10
    func testStartupCorrectsWhenHeadsetMicIsDefault() throws {
        let harness = try Harness(devices: Fixtures.baseline + Fixtures.jbl, defaultInput: jblMic)
        XCTAssertEqual(harness.hardware.defaultInputUID, builtIn)
        XCTAssertEqual(harness.notices.count, 1)
    }

    // 11
    func testStartupRespectsOtherMicrophone() throws {
        let harness = try Harness(devices: Fixtures.baseline + Fixtures.jbl + [Fixtures.usbHeadset],
                                  defaultInput: Fixtures.usbHeadset.uid)
        XCTAssertEqual(harness.hardware.defaultInputUID, Fixtures.usbHeadset.uid)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
    }

    func testHeadsetPresentAtStartupIsNotTreatedAsNew() throws {
        let harness = try Harness(devices: Fixtures.baseline + Fixtures.jbl, defaultInput: Fixtures.aggregate.uid)
        harness.hardware.fireDeviceListChanged()
        harness.scheduler.advance(by: Harness.fullEpisode)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
    }

    // 12
    func testMissingBuiltInMicrophoneIsASafeNoOp() throws {
        let harness = try Harness(devices: [Fixtures.builtInSpeakers, Fixtures.aggregate], defaultInput: Fixtures.aggregate.uid)
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)

        XCTAssertTrue(harness.hardware.inputChanges.isEmpty, "no fallback microphone gets picked")
        XCTAssertEqual(harness.hardware.defaultInputUID, jblMic, "macOS stays in control")
        XCTAssertEqual(harness.logger.errors.count, 1, "one concise error, no retry storm")
        XCTAssertEqual(harness.notices.map(\.kind), [.failure])
    }

    func testAmbiguousBuiltInMicrophoneIsASafeNoOp() throws {
        var second = Fixtures.builtInMic
        second.uid = "BuiltInLineInput"
        second.name = "Line In"
        let harness = try Harness(devices: Fixtures.baseline + [second], defaultInput: Fixtures.aggregate.uid)
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
        XCTAssertTrue(harness.logger.errors.first?.contains("more than one") ?? false)
    }

    func testFailedSwitchIsReportedAndRetriesAreBounded() throws {
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid)
        harness.hardware.failSetDefaultInput = true
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        // One immediate attempt plus one per follow-up check, then it stops for good.
        XCTAssertEqual(harness.hardware.inputChanges.count, 1 + ConnectionPolicyEngine.followUpCheckDelays.count)
        XCTAssertEqual(harness.notices.count, 1, "only one failure notification per connection")
        XCTAssertEqual(harness.scheduler.pendingCount, 0)
    }

    // 13
    func testDuplicateDeviceListCallbacksSwitchOnlyOnce() throws {
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid)
        // Endpoints trickle in, plus a few redundant callbacks.
        harness.hardware.connect([Fixtures.jblOutput])
        harness.hardware.connect([Fixtures.jblInput], becomeDefaultInput: jblMic)
        for _ in 0..<5 { harness.hardware.fireDeviceListChanged() }
        harness.scheduler.advance(by: Harness.fullEpisode)
        for _ in 0..<5 { harness.hardware.fireDeviceListChanged() }
        harness.scheduler.advance(by: Harness.fullEpisode)

        XCTAssertEqual(harness.hardware.inputChanges, [builtIn])
        XCTAssertEqual(harness.notices.count, 1)
    }

    func testEndpointsArrivingWellApartStillTriggerOnce() throws {
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid)
        harness.connect([Fixtures.jblOutput]) // output alone looks like a speaker: ignored for now
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
        harness.connect([Fixtures.jblInput], macOSSelects: jblMic) // now it's a headset
        XCTAssertEqual(harness.hardware.inputChanges, [builtIn])
    }

    func testLateMacOSOverrideIsCaughtByFollowUpWithoutSecondNotification() throws {
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid)
        harness.hardware.inputAfterSet = jblMic // macOS sneaks the headset mic back in after our switch
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)

        XCTAssertEqual(harness.hardware.defaultInputUID, builtIn)
        XCTAssertEqual(harness.hardware.inputChanges, [builtIn, builtIn])
        XCTAssertEqual(harness.notices.count, 1)
    }

    // 14
    func testDefaultOutputIsNeverModified() throws {
        let harness = try Harness(defaultOutput: Fixtures.builtInSpeakers.uid)
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        harness.userSelects(jblMic)
        harness.connect(Fixtures.otherHeadset, macOSSelects: Fixtures.otherHeadsetInput.uid)
        XCTAssertEqual(harness.hardware.defaultOutputUID, Fixtures.builtInSpeakers.uid)
        XCTAssertTrue(harness.hardware.inputChanges.allSatisfy { $0 == builtIn }, "only ever the input, only ever the target")
    }

    // 15
    func testAllowlistOnlyMatchesListedHeadsets() throws {
        var configuration = Configuration.default
        configuration.headsetMatching = .init(mode: .allowlist, allowedDevices: [.init(name: "JBL Tune 520BT", uid: Fixtures.jblID)])
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid, configuration: .loaded(configuration))

        harness.connect(Fixtures.otherHeadset, macOSSelects: Fixtures.otherHeadsetInput.uid)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty, "unlisted headset must not trigger")

        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        XCTAssertEqual(harness.hardware.inputChanges, [builtIn])
    }

    func testAllowlistMatchesByEndpointUIDAndByName() {
        let jbl = AudioDeviceClassifier.bluetoothHeadsets(in: Fixtures.jbl)[0]
        XCTAssertTrue(DeviceMatcher.matches(jbl, entry: .init(uid: Fixtures.jblInput.uid)))
        XCTAssertTrue(DeviceMatcher.matches(jbl, entry: .init(name: "jbl tune 520bt")))
        XCTAssertFalse(DeviceMatcher.matches(jbl, entry: .init(name: "JBL Tune 520BT", uid: "11-22-33-44-55-66")),
                       "a UID, when given, wins over the name")
    }

    // 16
    func testInvalidConfigurationMakesNoChanges() throws {
        let error = ConfigurationError(problems: ["broken"])
        let harness = try Harness(devices: Fixtures.baseline + Fixtures.jbl, defaultInput: jblMic, configuration: .invalid(error))
        harness.connect(Fixtures.otherHeadset, macOSSelects: Fixtures.otherHeadsetInput.uid)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
        XCTAssertFalse(harness.logger.errors.isEmpty)
    }

    // 17
    func testDeniedNotificationsDoNotStopAutomation() throws {
        let denied = DeniedNotifier()
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid, notifier: denied)
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        XCTAssertEqual(harness.hardware.defaultInputUID, builtIn)
        XCTAssertEqual(denied.attempts, 1)
    }

    func testNotificationPreferencesAreHonoured() throws {
        var configuration = Configuration.default
        configuration.notifications.onSuccessfulSwitch = false
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid, configuration: .loaded(configuration))
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        XCTAssertEqual(harness.hardware.defaultInputUID, builtIn)
        XCTAssertTrue(harness.notices.isEmpty)
    }

    // 18
    func testDisabledAutomationMakesNoChanges() throws {
        var configuration = Configuration.default
        configuration.enabled = false
        let harness = try Harness(devices: Fixtures.baseline + Fixtures.otherHeadset, defaultInput: Fixtures.otherHeadsetInput.uid,
                                  configuration: .loaded(configuration))
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
        XCTAssertTrue(harness.notices.isEmpty)
    }

    // 19 (engine side; the file watcher has its own test)
    func testConfigurationReloadTakesEffectWithoutRestart() throws {
        var disabled = Configuration.default
        disabled.enabled = false
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid, configuration: .loaded(disabled))

        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)

        harness.coordinator.apply(.loaded(.default))
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty, "turning it on doesn't retroactively grab an existing headset")

        harness.connect(Fixtures.otherHeadset, macOSSelects: Fixtures.otherHeadsetInput.uid)
        XCTAssertEqual(harness.hardware.inputChanges, [builtIn])

        harness.coordinator.apply(.invalid(ConfigurationError(problems: ["oops"])))
        harness.disconnect(Fixtures.otherHeadset)
        harness.connect(Fixtures.otherHeadset, macOSSelects: Fixtures.otherHeadsetInput.uid)
        XCTAssertEqual(harness.hardware.inputChanges, [builtIn], "invalid config pauses everything")
    }

    func testSwitchingTargetToSpecificDevice() throws {
        var configuration = Configuration.default
        configuration.targetInput = .init(mode: .deviceUID, deviceUID: Fixtures.usbHeadset.uid)
        let harness = try Harness(devices: Fixtures.baseline + [Fixtures.usbHeadset], configuration: .loaded(configuration))
        harness.connect(Fixtures.jbl, macOSSelects: jblMic)
        XCTAssertEqual(harness.hardware.defaultInputUID, Fixtures.usbHeadset.uid)
    }

    // 20
    func testStopRemovesListenerAndCancelsPendingWork() throws {
        let harness = try Harness(defaultInput: Fixtures.aggregate.uid)
        XCTAssertTrue(harness.hardware.isObservingDeviceList)

        harness.hardware.connect(Fixtures.jbl, becomeDefaultInput: jblMic) // debounce now pending
        XCTAssertGreaterThan(harness.scheduler.pendingCount, 0)

        harness.coordinator.stop()
        XCTAssertFalse(harness.hardware.isObservingDeviceList)
        XCTAssertEqual(harness.scheduler.pendingCount, 0)
        harness.scheduler.advance(by: Harness.fullEpisode)
        XCTAssertTrue(harness.hardware.inputChanges.isEmpty)
    }
}
