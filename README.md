# MicSwitch

A tiny, invisible macOS helper. When a Bluetooth headset connects, it switches the
**input** back to your Mac's built-in microphone, so the headset can stay on the
high-quality playback profile instead of dropping to "call quality".

- Event-driven: it sleeps until CoreAudio says the device list changed. No polling.
- Invisible: no Dock icon, no menu bar icon, no windows.
- Polite: it switches once per new connection and then leaves you alone. Pick a
  different mic afterwards and it stays picked.
- Private: it never opens the microphone, never records, and never touches the network.
- It only ever changes the default **input**. Output, volume, sample rates and
  Bluetooth pairings are never modified.

Built and tested on a MacBook Pro running macOS Tahoe 26.7.2 (arm64) with a JBL Tune 520BT.
Minimum supported: macOS 13 Ventura.

---

## Install

1. **Open Terminal in the project folder.**
   ```bash
   cd ~/Developer/MicSwitch
   ```

2. **Build it.** This compiles, runs all tests, packages `build/MicSwitch.app` and signs it ad-hoc.
   ```bash
   Scripts/build.sh
   ```
   Success ends with `Built …/build/MicSwitch.app`. Test results are in `build/test.log`.

3. **Install it.** No `sudo`, nothing outside your home folder.
   ```bash
   Scripts/install.sh
   ```
   This copies the app to `~/Applications/MicSwitch.app`, links `micswitchctl` into
   `~/.local/bin`, registers it to start at login, starts it, and runs a read-only check.
   Success ends with `All checks passed.`

4. **Answer the notification prompt once** (first install only). macOS asks whether
   MicSwitch may show notifications. Either answer is fine. Switching works without them.

5. **Optional: check it any time.**
   ```bash
   micswitchctl status
   ```

Running `install.sh` again is safe. It replaces the app and keeps your settings.

## Uninstall

```bash
~/Developer/MicSwitch/Scripts/uninstall.sh
```

This unregisters the login item, stops the agent, and deletes the app, its config,
logs, caches, preferences and the `micswitchctl` link. It then verifies nothing is
left and prints a report. Your source code stays in `~/Developer/MicSwitch`.

To also move the source folder to the Trash (it asks you to type `DELETE` first):

```bash
~/Developer/MicSwitch/Scripts/uninstall.sh --remove-source
```

It doesn't touch Bluetooth pairings, audio settings, or anything macOS manages
itself (Notification Center history, System Settings' background-item records).

## Everyday commands

| Command | What it does |
|---|---|
| `micswitchctl status` | Running? Start at login? Notifications? Current input/output. |
| `micswitchctl devices` | Every audio device with its UID, plus grouped Bluetooth headset IDs. |
| `micswitchctl diagnose` | Read-only health check. Exit code 0 means all good. |
| `micswitchctl simulate` | Dry-runs a headset connection against your real device list. Changes nothing. |
| `micswitchctl enable` / `disable` | Turns the automation on or off. |
| `micswitchctl edit-config` | Opens `config.json`. Changes apply as soon as you save. |
| `micswitchctl test-notification` | Sends a test alert. |
| `micswitchctl start` / `stop` / `restart` | Controls the background agent. |
| `micswitchctl logs` | Shows the error log. |

`micswitchctl help` lists everything.

## How it behaves

| Situation | What MicSwitch does |
|---|---|
| A Bluetooth headset (mic + output) connects | Selects the built-in mic, confirms it stuck, and notifies you if something actually changed. |
| You then pick another mic yourself | Nothing. Your choice wins. |
| The headset disconnects | Nothing. |
| The same headset reconnects later | Treated as a new connection, so it switches again. |
| MicSwitch starts with a headset already connected | Switches only if that headset's mic is the current input. |
| Bluetooth mouse, keyboard, speaker without a mic, or a USB headset | Ignored. |
| Built-in mic missing or ambiguous | Does nothing, logs one error, and notifies you once if failure notifications are on. |

One detail: macOS sometimes grabs the headset mic a moment *after* we switch. To catch
that, MicSwitch re-checks once at 2 s and once at 5 s after a connection, and only acts
if the new headset's mic is selected. After that it stops looking.

## Customizing

Everything lives in `~/Library/Application Support/MicSwitch/config.json`. You can edit it by hand
(`micswitchctl edit-config`) or use the commands below. The running agent reloads it live,
with no restart needed. Full reference: [Documentation/CONFIGURATION.md](Documentation/CONFIGURATION.md).

- **Another Bluetooth headset:** nothing to do. The default mode reacts to any Bluetooth
  headset with a mic and an output.
- **Only specific headsets (allowlist):**
  ```bash
  micswitchctl devices                     # find the headset's ID, e.g. AA-BB-CC-11-22-33
  micswitchctl allow AA-BB-CC-11-22-33     # add it (or: micswitchctl allow "JBL Tune 520BT")
  micswitchctl mode allowlist              # react to listed headsets only
  micswitchctl mode any                    # back to "any headset"
  ```
- **A different Mac model:** nothing to do. The built-in mic is found by hardware metadata
  (built-in transport + input channels + selectable), not by its name.
- **A different built-in mic, or several built-in inputs:** if MicSwitch finds more than one,
  it refuses to guess. Pick one explicitly:
  ```bash
  micswitchctl devices                          # copy the UID you want
  micswitchctl target BuiltInMicrophoneDevice   # or any input's UID
  micswitchctl target builtin                   # back to automatic
  ```
- **Another target input (e.g. a USB mic):** same `micswitchctl target <UID>` command.
- **Notifications:** `micswitchctl notifications off`, or fine-tune with
  `notify-success on|off` and `notify-failure on|off`.
- **Diagnostic logging:** `micswitchctl log-level debug` records every connection
  event. Set it back with `micswitchctl log-level error` when you're done.
- **Other macOS versions:** anything from 13 Ventura up should work (that's what
  `Package.swift` and `LSMinimumSystemVersion` declare). It has only been tested on 26.7.2.
  If your macOS names Bluetooth endpoints differently, `micswitchctl devices` shows
  how they were grouped.
- **Another dev setup:** you only need Xcode or the Command Line Tools with Swift 6.
  To install the app somewhere else for testing, use `MICSWITCH_APP=/path/MicSwitch.app micswitchctl …`.
  Start at login only works for the copy that registered itself.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `micswitchctl: command not found` | `~/.local/bin` isn't on your PATH. Add `export PATH="$HOME/.local/bin:$PATH"` to `~/.zshrc`, or run `~/Applications/MicSwitch.app/Contents/Resources/micswitchctl`. |
| `status` says *switched off in System Settings* | You (or macOS) disabled the background item. Go to System Settings → General → Login Items & Extensions and turn MicSwitch on. MicSwitch won't override this by itself. |
| No notifications | System Settings → Notifications → MicSwitch → Allow Notifications. Then `micswitchctl test-notification`. |
| It didn't switch | Run `micswitchctl diagnose`. Is the config valid and enabled? Does the headset say *WOULD trigger*? Then `micswitchctl log-level debug`, reconnect, and check `micswitchctl logs`. |
| Config changes ignored | `micswitchctl config validate`. An invalid file pauses automation until it's fixed. |
| Agent not running | `micswitchctl start`, then `micswitchctl diagnose`. |

## More

- [Documentation/ARCHITECTURE.md](Documentation/ARCHITECTURE.md): how the pieces fit together.
- [Documentation/CONFIGURATION.md](Documentation/CONFIGURATION.md): every setting.
- [Documentation/SECURITY.md](Documentation/SECURITY.md): privacy, permissions, signing.
- [Documentation/TESTING.md](Documentation/TESTING.md): what's tested, what isn't, and the manual acceptance test.
