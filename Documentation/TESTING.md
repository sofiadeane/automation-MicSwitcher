# Testing

```bash
cd ~/Developer/MicSwitch
swift test            # or Scripts/build.sh, which runs them too
```

All behaviour tests run against `DryRunHardwareClient` (a fake audio system) and
`ManualScheduler` (fake time), so they're instant and never change a real setting.
The CoreAudio integration tests are **read-only**.

## Automated results

Last run: 20 Dec 2026, macOS 26.7.2 (25G332), arm64, Swift 6.2.4. **49 tests, 0 failures.**

| # | Requirement | Test |
|---|---|---|
| 1 | New Bluetooth headset → built-in mic | `testNewBluetoothHeadsetSelectsBuiltInMicrophone` |
| 2 | Regardless of previous mic | `testSwitchHappensWhateverWasSelectedBefore` |
| 3 | Bluetooth mouse ignored | `testBluetoothMouseAndKeyboardAreIgnored` |
| 4 | Bluetooth keyboard ignored | same |
| 5 | Output-only speaker ignored | `testOutputOnlyBluetoothSpeakerIsIgnored` |
| 6 | USB headset doesn't trigger | `testUSBHeadsetDoesNotTriggerBluetoothRule` |
| 7 | Manual choice respected afterwards | `testManualSelectionIsRespectedAfterCorrection` |
| 8 | Disconnect changes nothing | `testDisconnectDoesNothing` |
| 9 | Reconnect (same UID) corrects again | `testReconnectingSameHeadsetCorrectsAgain` |
| 10 | Startup: correct only if headset mic is default | `testStartupCorrectsWhenHeadsetMicIsDefault`, `testHeadsetPresentAtStartupIsNotTreatedAsNew` |
| 11 | Startup: other mic respected | `testStartupRespectsOtherMicrophone` |
| 12 | Built-in mic unavailable → safe no-op | `testMissingBuiltInMicrophoneIsASafeNoOp`, `testAmbiguousBuiltInMicrophoneIsASafeNoOp` |
| 13 | Duplicate callbacks → one switch | `testDuplicateDeviceListCallbacksSwitchOnlyOnce`, `testEndpointsArrivingWellApartStillTriggerOnce` |
| 14 | Output never modified | `testDefaultOutputIsNeverModified` (and the hardware protocol has no output setter) |
| 15 | Allowlist | `testAllowlistOnlyMatchesListedHeadsets`, `testAllowlistMatchesByEndpointUIDAndByName` |
| 16 | Invalid config fails safe | `testInvalidConfigurationsAreRejected`, `testInvalidConfigurationMakesNoChanges`, `testManagerCreatesDefaultsAndReportsInvalidFiles` |
| 17 | Denied notifications don't block | `testDeniedNotificationsDoNotStopAutomation` |
| 18 | Disabled → no changes | `testDisabledAutomationMakesNoChanges` |
| 19 | Config reload | `testConfigurationReloadTakesEffectWithoutRestart`, `testWatcherPicksUpEditsWithoutRestart`, `testWatcherPicksUpInPlaceOverwrites` |
| 20 | Listener cleanup | `testStopRemovesListenerAndCancelsPendingWork`, `testListenerRegistersAndUnregisters` |

Extras: late macOS override caught once with a single notification, bounded retries on
a failed switch, no notification when nothing changed, notification preferences, specific
target UID, JBL endpoint grouping, two identical headsets kept apart, name-independent
built-in detection, shipped default config = code defaults, log rotation.

**Read-only integration tests** (`CoreAudioIntegrationTests`, real HAL): enumeration is
well-formed, built-in mic is unambiguous, defaults are readable, the connected JBL is
classified as a headset, and the listener registers and unregisters.

## Verified on the real Mac (not simulated)

- CoreAudio enumeration matches the expected inventory. The JBL is two devices
  (`…:input`, `…:output`) and is grouped into one headset, `AA-BB-CC-11-22-33`.
- Setting the built-in mic as default input through the HAL succeeds (OSStatus 0) with no
  permission prompt. This was a same-value write, since it was already selected, so nothing
  audibly changed. The output device was unchanged.
- The installed agent runs as a `UIElement` process (no Dock or menu bar), at 0.0 % CPU
  with 0 idle wakeups over a 5 s sample.
- `SMAppService.mainApp` status: enabled.
- Notifications: authorized after the one-time prompt, and a test notification was delivered.
- Live config reload in the running agent: enable/disable/log-level changes picked up
  without a restart. An in-place broken JSON paused automation and logged an error, and
  restoring the file resumed it.
- `install.sh` run twice, `uninstall.sh` run twice (second run a clean no-op), then a
  reinstall. Uninstall verified that no app, process or runtime files were left.
- Dry runs (`micswitchctl simulate`) against the real device list in both matching modes.

## Not tested automatically: manual acceptance test

A physical Bluetooth disconnect/reconnect can't be scripted without private APIs, so
it **hasn't been run**. Please do this once:

1. `micswitchctl log-level debug`
2. Play some audio through the JBL. Run `micswitchctl status` and check that the default input is the MacBook mic.
3. Turn the JBL **off**. Expect: no notification, input unchanged. (`micswitchctl logs` shows "Disconnected".)
4. Turn it back **on**. Within about 2 seconds, expect the notification
   "New Bluetooth headset connected. Input switched to MacBook Pro Microphone." if macOS
   had grabbed the JBL mic (or no notification if it hadn't). `micswitchctl status` should
   show the MacBook mic as input and the JBL as output.
5. In System Settings → Sound → Input, pick the JBL mic by hand and wait 10 seconds. It should stay selected.
6. Log out and back in. `micswitchctl status` should say *Agent: running*.
7. `micswitchctl log-level error` to turn diagnostic logging back off.
