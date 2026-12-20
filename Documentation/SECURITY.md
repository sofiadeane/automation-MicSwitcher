# Security and privacy

## What MicSwitch can and can't do

**It reads:** the list of audio devices (names, UIDs, transport type, channel counts),
and the current default input and output device.

**It writes:** exactly one system setting, the default **input** device
(`kAudioHardwarePropertyDefaultInputDevice`), and only right after a new headset
connects or at launch under the startup rule. The hardware protocol in the code has
no way to set the output at all.

**It never:**
- opens, captures, records, processes or stores microphone audio (no AudioUnit,
  AVAudioEngine, AudioQueue or IOProc anywhere in the code)
- makes network requests, sends telemetry or analytics, or uploads crash reports
- uses private Apple APIs or IOBluetooth, or touches Bluetooth pairing or profiles
- changes output device, volume, sample rate or sound-effects device
- runs as root, installs a daemon, kext or system extension, or uses `sudo`

You can check this yourself:

```bash
cd ~/Developer/MicSwitch
grep -rnE "URLSession|NWConnection|AVAudioEngine|AVCapture|AudioUnit|AudioQueueNewInput|IOBluetooth" Sources/   # → nothing
grep -rn "AudioObjectSetPropertyData" Sources/   # → one hit: the default-input setter
```

## Permissions

| Permission | Requested? | Why |
|---|---|---|
| Notifications (alerts only) | Once, on first launch | Optional. Denying it changes nothing else. No sounds, no badges. |
| Microphone | **No** | Changing which device is the default input doesn't open it. Verified on macOS 26.7.2: the switch succeeds with no TCC prompt. |
| Bluetooth | **No** | Devices are seen through CoreAudio, not Bluetooth APIs. |
| Accessibility / Input Monitoring / Automation | **No** | |
| Background item (Login Items) | Registered via `SMAppService.mainApp` | Visible and switchable in System Settings → General → Login Items & Extensions. MicSwitch never re-enables it if you turn it off. |

The app has **no entitlements** and no `Info.plist` usage descriptions, because it doesn't use any protected resource.

## Signing

- Built locally from source with the installed Xcode toolchain. No downloaded binaries,
  no package dependencies.
- **Ad-hoc signed** (`codesign --sign -`) with the hardened runtime. There's no Developer
  ID on this machine, and none is needed to run a self-built app.
- It is **not notarized** by Apple and hasn't been independently audited. Don't take
  "it's signed" to mean more than "the bundle hasn't been modified since it was built".
- Gatekeeper, SIP and quarantine were not touched or bypassed during installation. A
  locally built app has no quarantine attribute in the first place.

Verify it:

```bash
codesign --verify --strict --verbose=2 ~/Applications/MicSwitch.app
codesign --display --verbose=2 ~/Applications/MicSwitch.app     # Signature=adhoc, flags=…runtime
codesign --display --entitlements - ~/Applications/MicSwitch.app  # empty
```

## Data on disk

Only inside your home folder: the config, a lock file, and an error log (errors only,
capped at 3 × 1 MB by default). No device history is recorded unless you turn on
`debug` logging. `uninstall.sh` removes all of it.

What uninstall can't remove: macOS keeps its own records of notifications that were shown
(Notification Center) and of background items that existed. Those are managed by the system.
