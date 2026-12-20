# Architecture

One Swift package, two targets, no dependencies.

```
Sources/
├── MicSwitchCore/            all the logic, fully unit-testable
│   ├── Audio/                CoreAudio access + the device model
│   ├── Detection/            grouping, classification, matching, connection events
│   ├── Policy/               the behaviour rules, switching, scheduling, wiring
│   ├── Configuration/        JSON model, validation, load/save/watch
│   ├── Notifications/        UserNotifications wrapper
│   └── Logging/              rotating error log
└── MicSwitch/                the thin app shell
    ├── App/                  main, agent lifecycle, login item, single-instance lock
    └── CLI/                  one-shot commands behind micswitchctl
```

## Components

| Component | File | Job |
|---|---|---|
| `AudioHardwareClient` | `Audio/AudioHardwareClient.swift` | Protocol: list devices, read default input/output, set default **input**, observe the device list. There's no output setter at all. |
| `CoreAudioHardwareClient` | `Audio/CoreAudioHardwareClient.swift` | Real HAL implementation. |
| `CoreAudioProperty` | `Audio/CoreAudioProperty.swift` | The only file with raw pointer work. Each helper reads or writes one property. |
| `DryRunHardwareClient` | `Audio/DryRunHardwareClient.swift` | In-memory fake used by tests and `micswitchctl simulate`. |
| `AudioDevice` | `Audio/AudioDevice.swift` | Plain value snapshot of a device. |
| `AudioDeviceClassifier` | `Detection/AudioDeviceClassifier.swift` | Groups Bluetooth endpoints into headsets; finds the target mic. |
| `DeviceMatcher` | `Detection/DeviceMatcher.swift` | Applies `anyBluetoothHeadset` or `allowlist`. |
| `DeviceConnectionMonitor` | `Detection/DeviceConnectionMonitor.swift` | Listens for device-list changes, debounces, emits "these headsets are new". |
| `ConnectionPolicyEngine` | `Policy/ConnectionPolicyEngine.swift` | The behaviour rules (startup, connect, disconnect, failure). |
| `MicrophoneSelectionService` | `Policy/MicrophoneSelectionService.swift` | Sets the default input and reads it back to confirm. |
| `AutomationCoordinator` | `Policy/AutomationCoordinator.swift` | Wires monitor + engine + config reloads. |
| `Scheduling` | `Policy/Scheduling.swift` | One-shot delays. `ManualScheduler` lets tests fast-forward time. |
| `ConfigurationManager` | `Configuration/ConfigurationManager.swift` | Loads, validates, saves and watches `config.json`. |
| `NotificationService` | `Notifications/NotificationService.swift` | Alert-only notifications, never blocking. |
| `ErrorLogger` | `Logging/ErrorLogger.swift` | App-owned rotating log in `~/Library/Logs/MicSwitch`. |
| `AgentAppDelegate` | `App/AgentAppDelegate.swift` | Startup, signal handling, clean shutdown. |
| `LoginItemManager` | `App/LoginItemManager.swift` | `SMAppService.mainApp` register/unregister/status. |

## How a headset is identified

What CoreAudio actually reports on the development Mac (macOS 26.7.2). The headset's real Bluetooth address is swapped for an example here:

| Name | UID | Transport | In | Out |
|---|---|---|---|---|
| MacBook Pro Microphone | `BuiltInMicrophoneDevice` | Built-in | 1 | 0 |
| MacBook Pro Speakers | `BuiltInSpeakerDevice` | Built-in | 0 | 2 |
| JBL Tune 520BT | `AA-BB-CC-11-22-33:input` | Bluetooth | 1 | 0 |
| JBL Tune 520BT | `AA-BB-CC-11-22-33:output` | Bluetooth | 0 | 2 |
| Aggregate Device | `~:AMS2_Aggregate:0` | Aggregate | 1 | 0 |

So the JBL is **two** CoreAudio devices, and `kAudioDevicePropertyRelatedDevices` does
*not* link them (each only lists itself). MicSwitch groups them like this:

1. Only Bluetooth / Bluetooth LE transports, and not hidden.
2. If the UID ends in `:input` or `:output`, strip it. Both halves share the address
   prefix, which becomes the headset ID (`AA-BB-CC-11-22-33`).
3. A single device with both directions is its own group (older or different stacks).
4. Otherwise fall back to name + model UID.

A group counts as a **headset** when it has at least one selectable input and at least one output.
Mice and keyboards never show up in CoreAudio, and output-only speakers fail the "has a mic" test.

The **target mic** is a device with built-in transport, input channels, `CanBeDefaultDevice`
for input, and not hidden. No name matching. Zero or several candidates means a safe no-op.
You can also pin any input by UID in the config.

## Event flow

```
CoreAudio: kAudioHardwarePropertyDevices changed
   │  (listener block on the main queue: just restarts a 1.5 s timer)
   ▼
DeviceConnectionMonitor.evaluate()
   │  snapshot → group → drop headsets whose endpoints are all gone (disconnect)
   │              → headsets not seen before = "connected"
   ▼
ConnectionPolicyEngine.handle(change)
   │  config enabled? matcher says yes?
   ▼
MicrophoneSelectionService.selectTarget()
   │  set default input → read back → switched / already / failed / target unavailable
   ▼
Notification (only on a real change or a failure) + follow-up checks at +2 s and +5 s
```

### State rules

- `knownHeadsetIDs` holds headsets present now that we've already handled (or that
  were there at launch). An ID only leaves the set when **every** endpoint of that device
  is gone. That makes a reconnect "new" again, and a burst of duplicate callbacks
  harmless (idempotent).
- If the output shows up first and the mic seconds later, the group isn't a headset
  until the mic arrives, so it triggers exactly once, at that point.
- The default input is **never observed**. The only reads of it happen right after a
  connection (the switch itself and the two follow-ups). That's how manual choices are
  respected without any "don't fight the user" bookkeeping.
- Follow-ups act only if the new headset's mic is selected. They're skipped entirely
  when the target mic is unavailable, so there's no retry loop.
- An invalid config sets the engine's configuration to `nil`: no device changes at
  all until a valid file appears.

## Concurrency

Swift 6 language mode, strict checking, zero warnings. All app logic is `@MainActor`.
The agent has no UI, so the main queue is effectively a private serial queue. The
CoreAudio listener, the file watchers and the scheduler all deliver on `.main`, so there
are no locks and no `@unchecked Sendable`. The listener callback does nothing slow: it
only resets a timer.

## Lifecycle

- **Agent mode** (no arguments, which is how login and `open` launch it): `NSApplication`
  with `LSUIElement` + `.accessory`, so there's no Dock or menu bar presence. A `flock` in
  `agent.lock` keeps it to one instance. SIGTERM/SIGINT/SIGHUP remove the CoreAudio
  listener and file watchers before exiting.
- **Command mode** (any arguments): runs one command and exits. That's what `micswitchctl` calls.
- **Login:** `SMAppService.mainApp`. No LaunchAgent plist, no daemon, no helper.
  If you switch it off in System Settings, `status` tells you, and MicSwitch never
  re-enables it by itself.
