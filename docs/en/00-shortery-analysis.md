# Plan — recreate Shortery's "device connected/disconnected" trigger in my own app

Basis: static analysis of `base/Shortery.app` v10.1 (2134), universal binary (arm64 + x86_64), no Swift symbols.

## 1. What Shortery does (evidence)

### 1.1 Architecture
- `ShortcutDaemon` (Swift) holds ~25 observers plus a `shortcutRunner`, `scriptRunner`, `pendingTriggers` and `model`.
- Devices are handled by `DeviceConnectionObserver` (`Classes/Observer/DeviceConnectionObserver.swift`), which aggregates watchers:
  - `HIDDevicesWatcher` — `IOHIDManager*` (`IOHIDManagerCreate`, `IOHIDManagerSetDeviceMatching`, `IOHIDManagerRegisterDeviceMatchingCallback`, `IOHIDManagerRegisterDeviceRemovalCallback`, `IOHIDManagerScheduleWithRunLoop`, `IOHIDDeviceGetProperty`).
  - `USBWatcher` (2 instances) — `IOServiceMatching` / `IOServiceAddMatchingNotification`; strings `IOSerialBSDClient`, `kUSBProductString`, `kUSBSerialNumberString`.
  - `NetworkVolumesWatcher` — `NSMetadataQuery` / `NSWorkspaceDidMount/DidUnmountNotification`.
  - `ICDeviceWatcher` — `ICDeviceBrowser` (ImageCaptureCore: cameras/scanners).
  - `AudioRouteMonitor` — CoreAudio (Bluetooth headphones that are not HID show up through the audio route).
- **Neither CoreBluetooth nor IOBluetooth is linked** (`otool -L`). So "Bluetooth" here is detected because the HID keyboard/mouse appears in or disappears from `IOHIDManager` (works for classic HID and BLE HID).
- Central callback: `deviceConnectionChanged(deviceName:deviceID:connected:deviceType:)` (string in the binary).
- State: ivars `pendingConnectionStates`, `connectedDevices`, `ignoreFirstTriggerEvent`, `delayedAction`, `previousAudioRouteDeviceName`, `connectedDevicesChangedHandler`.

### 1.2 Properties read from each HID device
The function at `0x10007f77c` decodes `IOHIDDeviceGetProperty` with strings built from ARM64 immediates:
`Product`, `SerialNumber`, `UniqueID`, `LocationID`, `VendorID`, `ProductID`.
Matching is open: `IOHIDManagerSetDeviceMatching(manager, nil)` (every HID device), filtered in software.

### 1.3 Debounce and startup suppression
- Strings in the observer/daemon: `"initializing, ignoring: "`, `"calling all pending triggers: "`, `"swallowsTrigger(childTrigger:input:)"`, `"useDeviceIDAsInput"`, `"ShortcutCooldown"`, `"Device Connected?"`.
- `ignoreFirstTriggerEvent` suppresses the connection events produced by the initial enumeration (so opening the app doesn't fire everything).
- `pendingConnectionStates` + `delayedAction` = per-device grouping/debounce before deciding connected/disconnected.
- Combined triggers (AND/OR, time window) and cooldown exist in the product (localization `en.lproj/Localizable.strings`: `ShortcutCombinedHint`, `ShortcutCombinedWindowLabel`, `ShortcutCooldownHint`).

### 1.4 How the shortcut is run
- `ShortcutRunner.swift` (package `ToolKit_macOS`) uses **ScriptingBridge**: `SBApplication` with bundle id `com.apple.shortcuts.events` (`0x1001a9118`: `alloc` of `SBApplication` + `"com.apple.shortcuts.events"`), `SBShortcut`, selector `runWithInput:` (selref `0x1002b8dc0`, used at `0x1001bcd0c` and `0x1001bd2e4`).
- Alternative script action: `NSUserAppleScriptTask` / `NSUserUnixTask` (`runAppleScript(url:fileName:input:)`, `runUnixTask(url:fileName:input:)`).
- Entitlements: sandbox; `com.apple.security.device.bluetooth`, `com.apple.security.automation.apple-events`, `com.apple.security.scripting-targets` → `com.apple.shortcuts.events` → `com.apple.shortcuts.run`.
- Shortcut input: the device name or its ID (key `useDeviceIDAsInput`).
- `ShortcutDaemon.run(trigger:input:userInitiated:)` applies trial/cooldown before calling the runner.

### 1.5 Not confirmed (limitation)
- Hopper/REA was unusable (Python unavailable); the analysis used `otool`, `nm`, `strings`, `dyld_info` and manual reading of the disassembly. Without Swift symbols, the exact `delayedAction` delay and the exact identity comparison (name vs ID vs type) were not extracted byte by byte.

## 2. Recreation plan (small Swift app, just for my case)

### 2.1 Target and assumptions
- Menu bar app (`LSUIElement = true`), Swift/SwiftUI, **no sandbox** (simpler; HID + ScriptingBridge/Apple Events work directly). For a sandbox, replicate the 3 entitlements above.
- Launch at login: `SMAppService.mainApp.register()` (same framework Shortery already uses).
- No CoreBluetooth or custom pairing needed: macOS already connects the K860/Lift; the app only observes HID.

### 2.2 Components
1. **HIDWatcher** (~80 lines)
   - `IOHIDManagerCreate`, `IOHIDManagerSetDeviceMatching(nil)`, `matching`/`removal` callbacks, `schedule` on the main run loop.
   - In each callback read `VendorID` (Int), `ProductID` (Int), `Product` (String), `SerialNumber`, `UniqueID`, `LocationID`, `Transport`, `PrimaryUsagePage/PrimaryUsage`.
   - Stable identity `DeviceKey`: `vendorID + productID + (serialNumber ?? uniqueID)`; never use `LocationID` (changes on every connection/USB port). Fall back to `product` when there is no serial (some BLE HID devices don't expose one — check with Logi).
2. **Debounce / state machine** (~60 lines)
   - Set `connected: Set<DeviceKey>`; at startup, fill it from `IOHIDManagerCopyDevices` **without firing** (equivalent to `ignoreFirstTriggerEvent`).
   - On add/remove: keep a pending state per device (or a cancellable `DispatchWorkItem`) with a ~1.0–1.5 s window; when the window expires with no further change, compare with `connected` and only then fire `onConnect`/`onDisconnect`.
   - Ignore events for the first ~5–10 s after `NSWorkspace.didWakeNotification` (keyboard reconnecting on wake) — reconcile state without firing; optionally ignore while the screen is locked.
   - Per-rule cooldown (e.g. 2–3 s) so the same shortcut doesn't repeat.
3. **Rule engine + settings UI** (~150 lines)
   - Live list of connected HID devices (name, vendor:product, serial) for the user to pick from — like Shortery's "Selected Device".
   - Per device: shortcut on **connect**, shortcut on **disconnect**, "pass device ID as input" option (equivalent to `useDeviceIDAsInput`), cooldown.
   - Optional combined rule: "all of devices X, Y disconnected" (AND) or "any of them" (OR) with a time window — covers K860 + Lift.
   - Persist rules as JSON/UserDefaults.
4. **Runner** (~50 lines)
   - Run the shortcut: ScriptingBridge `SBApplication(bundleIdentifier: "com.apple.shortcuts.events")` → `shortcuts` → `runWithInput:` (what Shortery does; accepts plain text as input).
   - Without ScriptingBridge: `Process("/usr/bin/shortcuts", ["run", name])` (but `shortcuts run` only takes input via stdin/file, not a direct string; to pass the device ID as text the events API is cleaner), or `NSAppleScript`/`NSAppleUserScriptTask` with `tell application "Shortcuts Events" to run shortcut "..." with input "..."`.
   - Without a sandbox it only needs the Automation (Apple Events) permission for "Shortcuts" — the system asks on first run; `NSAppleEventsUsageDescription` in Info.plist.
5. **Menu bar + logging**
   - Status icon; `os.Logger` recording add/remove/ignored/fired; a "Recent Events" view for debugging.

Estimate: one Swift file of ~350–450 lines + a small SwiftUI UI.

### 2.3 Configuration for my hardware (two machines, one monitor)
Rule on the **Mac mini M4** (monitor on DP) — handles both directions by itself:
- K860 (and/or Lift) **disconnected** → shortcut "Monitor → HDMI" (the keyboard went to the MacBook).
- K860 (and/or Lift) **reconnected** → shortcut "Monitor → DP" (back to the mini).

On the **MacBook Pro M1 Pro** (HDMI), a mirrored rule, if it should also switch the monitor when the keyboard leaves/returns:
- disconnected → shortcut "Monitor → DP"
- reconnected → shortcut "Monitor → HDMI"

Shortcuts: each one runs the Lunar recipe that switches the monitor input (the app only calls the shortcut by name).

Caveats:
- **Two devices**: K860 and Lift generate two near-simultaneous events. Two independent rules calling the same shortcut are harmless with a cooldown; or use an AND rule ("both disconnected") for a single fire. Recommended to start with a **K860**-only rule and use the Lift only if the keyboard gets turned off first.
- **Identity**: find the real vendor/product/serial with `ioreg -r -c IOHIDDevice -l | grep -E "Product|VendorID|ProductID|Serial"` or `system_profiler SPBluetoothDataType`; Logitech vendor = `0x046D`. If the serial doesn't show up over Bluetooth, use `vendorID+productID` (K860 and Lift have different productIDs).
- **Display/DDC**: the Lunar shortcut only switches the input if the video output is active; test with the MacBook in clamshell or with the display off. The Mac mini receives the HID disconnect even while the display is on another input (the app keeps running).
- **Sleep/wake**: on wake the keyboard reconnects and may produce a spurious "connect" — the post-wake reconciliation window avoids switching the monitor by accident.
- **Off-the-shelf alternative**: Shortery itself (trial/paid) already does exactly this with "Devices" + Combined trigger + cooldown; and macOS has the `shortcuts` CLI. A custom app is only worth it for something lightweight and specific.

## 3. Tests
1. Log every add/remove with its properties; check that opening the app fires nothing.
2. Easy-Switch mini→MacBook: measure the delay (expected ~1–2 s after the debounce) and confirm a single shortcut run.
3. Back MacBook→mini: same.
4. Sleep/wake each Mac and reconnect the keyboard: must not switch.
5. Lock/unlock the screen, restart the login item (`SMAppService`).
6. Test with only the K860, only the Lift, and the AND rule.
