# Configuration

**File:** `~/Library/Application Support/MicSwitch/config.json`
(created with defaults on first run; the template is `Config/default-config.json`)

Edit it with `micswitchctl edit-config` or by hand. The agent watches the file and
applies changes within about a second. If the file is invalid, automation **pauses**
(no device changes at all) and an error is logged. Check it with:

```bash
micswitchctl config validate
```

Note: when `micswitchctl` saves the file, keys come out in alphabetical order. That's cosmetic.

## Default

```json
{
  "enabled": true,
  "headsetMatching": {
    "mode": "anyBluetoothHeadset",
    "allowedDevices": []
  },
  "targetInput": {
    "mode": "builtIn",
    "deviceUID": null
  },
  "behavior": {
    "onNewConnection": "forceBuiltInInput",
    "onStartup": "correctOnlyIfHeadsetMicrophoneIsDefault",
    "onDisconnect": "doNothing",
    "onManualInputChange": "respect"
  },
  "notifications": {
    "enabled": true,
    "onSuccessfulSwitch": true,
    "onFailure": true
  },
  "logging": {
    "level": "error",
    "maxFileSizeMB": 1,
    "maxFiles": 3
  }
}
```

## Settings

| Key | Values | Meaning | Command |
|---|---|---|---|
| `enabled` | `true` / `false` | Master switch. When off, the agent keeps running but changes nothing. | `micswitchctl enable` / `disable` |
| `headsetMatching.mode` | `anyBluetoothHeadset`, `allowlist` | React to any Bluetooth headset with a mic + output, or only to listed ones. | `micswitchctl mode any\|allowlist` |
| `headsetMatching.allowedDevices` | list of `{ "name": …, "uid": … }` | Allowlist entries. `uid` can be the headset ID (`AA-BB-CC-11-22-33`) or either endpoint UID. If `uid` is set, `name` is just a label. With no `uid`, the name is matched case-insensitively. | `micswitchctl allow <ID or name>`, `allow-name <name>`, `disallow <ID or name>` |
| `targetInput.mode` | `builtIn`, `deviceUID` | Find the built-in mic automatically, or use the exact device in `deviceUID`. | `micswitchctl target builtin` / `target <UID>` |
| `targetInput.deviceUID` | string or `null` | Required when mode is `deviceUID`. | same |
| `behavior.*` | fixed values | Spelled out for transparency. Only the values shown are supported. Anything else is rejected, so a typo can't silently change behaviour. | n/a |
| `notifications.enabled` | bool | All notifications on or off. | `micswitchctl notifications on\|off` |
| `notifications.onSuccessfulSwitch` | bool | "Input switched to …" alert. | `micswitchctl notify-success on\|off` |
| `notifications.onFailure` | bool | Alert when the target mic is missing or the switch fails. | `micswitchctl notify-failure on\|off` |
| `logging.level` | `error`, `info`, `debug` | `error` is the default. `debug` is the temporary diagnostic mode and records connection events. | `micswitchctl log-level …` |
| `logging.maxFileSizeMB` | 0.05–100 | Size before the log rotates. | edit file |
| `logging.maxFiles` | 1–10 | Total log files kept, current one included. | edit file |

To start over: `micswitchctl config reset`.

## Examples

**Only the JBL triggers a switch:**
```json
"headsetMatching": {
  "mode": "allowlist",
  "allowedDevices": [
    { "name": "JBL Tune 520BT", "uid": "AA-BB-CC-11-22-33" }
  ]
}
```

**Several headsets, one added by name only:**
```json
"allowedDevices": [
  { "name": "JBL Tune 520BT", "uid": "AA-BB-CC-11-22-33" },
  { "name": "AirPods Pro" }
]
```

**Switch to a USB mic instead of the built-in one:**
```json
"targetInput": { "mode": "deviceUID", "deviceUID": "AppleUSBAudioEngine:…" }
```
(Copy the exact UID from `micswitchctl devices`.)

**Silent mode, still switching:**
```json
"notifications": { "enabled": false, "onSuccessfulSwitch": true, "onFailure": true }
```

## Files MicSwitch owns

| Path | What |
|---|---|
| `~/Applications/MicSwitch.app` | The app. |
| `~/Library/Application Support/MicSwitch/config.json` | Settings. |
| `~/Library/Application Support/MicSwitch/agent.lock` | Single-instance lock and the agent's PID. |
| `~/Library/Logs/MicSwitch/micswitch.log` (+ `.1`, `.2`) | Error log. Doesn't exist until something is logged. |
| `~/.local/bin/micswitchctl` | Symlink into the app bundle. |

`uninstall.sh` removes all of these, plus the standard cache, preferences and
saved-state locations for the bundle ID `local.micswitch.MicSwitch` in case macOS created any.
