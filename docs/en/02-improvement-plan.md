# troca — improvement plan (starting from v0.0.1)

Current state: a menu bar app, one Swift file. When the K860/Lift connect or disconnect, it runs a Shortcuts shortcut, and the shortcut runs a Lunar recipe. Switching works.

Requested improvements:
1. Switch the monitor input on its own, without Lunar and without Shortcuts.
2. "Sibling peripherals": when one peripheral switches channel, the other follows.
3. A settings panel, beyond the menu.
4. English translation.
5. An app icon.

---

## 0. Evidence gathered on this Mac mini (M4)

| Fact | Source |
|---|---|
| Lunar switches the input over DDC, using the private `IOAVService` API (`IOAVServiceCreateWithService`, `IOAVServiceWriteI2C`, `IOAVServiceReadI2C`) | `nm -u` on the Lunar binary |
| The monitor is an **LG ULTRAFINE** (6720×3780) | `system_profiler SPDisplaysDataType` |
| Lunar stores inputs `208` (`0xD0`) and `144` (`0x90`) for this monitor. These are **LG-specific codes**: `0xD0` = DisplayPort 1, `0x90` = HDMI 1 (Lunar shows "DisplayPort 1 (LG specific)" and "HDMI 1 (LG specific)") | `defaults read fyi.lunar.Lunar` + Lunar strings |
| Over Bluetooth LE, the K860 and Lift expose the HID collection **`0xFF43 / 0x0202`**, which is Logitech's HID++ 2.0 channel ("long" report, ID `0x11`) | `ioreg` (`DeviceUsagePairs`) |
| OpenLogi (Rust, Apache-2.0/MIT) switches the Easy-Switch channel through the HID++ feature **`0x1814` Change Host** and lists channels through **`0x1815` Hosts Info**. The CLI is `openlogi diag host-switch --device … --host N`. The app asks for Accessibility and Input Monitoring | repository README/USAGE |
| Today the Mac mini switches the monitor in both directions, including back to DP while the monitor is showing HDMI. So DDC over DP works even with the input inactive | real use of v0.0.1 |

**Not yet confirmed**:
- The exact LG command. LG usually uses VCP `0xF4` instead of the standard `0x60`, sent to I²C address `0x50` instead of `0x51`.
- Whether macOS requires Input Monitoring to write HID++ to a keyboard.
- Whether the K860 has feature `0x1815`.

Each of these is settled by a short spike (marked below).

---

## 1. Native input switching (no Lunar, no Shortcuts)

**Goal:** `troca` writes the DDC command straight to the monitor. Shortcuts remains available as an optional action.

**How:**
- New `DDC.swift` (~120 lines), using the same functions Lunar and MonitorControl already use on Apple Silicon:
  - Find the service: walk the IORegistry to `DCPAVServiceProxy` (the node attached to the monitor's `AppleCLCD2`) and call `IOAVServiceCreateWithService`.
  - Write: `IOAVServiceWriteI2C(service, 0x37, 0x51, packet)`. The packet is `[0x84, 0x03, vcp, value>>8, value&0xFF, checksum]`. The checksum is the XOR of `0x6E ^ 0x51 ^ bytes`.
  - Read (to find the current input): send `[0x82, 0x01, vcp, checksum]`, wait ~50 ms and call `IOAVServiceReadI2C`.
  - Repeat 2–3 times with a short interval, because DDC drops commands.
  - The private functions are declared with `@_silgen_name`. No extra framework needed, but this rules out the Mac App Store (which isn't the goal).
- **LG mode** (on by default when the monitor's EDID says LG): VCP `0xF4`, address `0x50`, values `0xD0` (DP1) and `0x90` (HDMI1). Standard mode: VCP `0x60`, with MCCS values `0x0F` (DP1) and `0x11` (HDMI1).
- **Per-rule action** becomes one of:
  - `input(monitor, value)` (native);
  - `shortcut(name)` (as today).
- Monitor identified by EDID manufacturer + product + serial, with the name as a fallback if the identifier changes.
- **"Learn input" button**: the app reads the current VCP and saves the value as "this Mac's input". Useful as a tweak for monitors that don't follow the standard.

**Spike 1 (do first, ~1 h):**
1. A Swift test script that lists the AV services.
2. Read `0x60` and `0xF4` from the LG.
3. Write `0xF4 = 0x90` and confirm the monitor goes to HDMI.
4. Write `0xD0` and confirm it goes back to DP.

If writing `0xF4` doesn't work, try `0x60` at address `0x51`.

**Risks:**
- Some Macs' built-in HDMI port doesn't support DDC. Doesn't affect this case, because the Mac mini drives the monitor over DP.
- A MacBook with the lid closed is no problem: it doesn't need to send anything to the monitor.

---

## 2. Sibling peripherals (grouped Easy-Switch)

**Goal:** in a K860 + Lift group, when one of them leaves the Mac (disconnected), `troca` sends the others in the group to the same channel. The monitor follows through the rule from item 1.

**How (native HID++ 2.0 in Swift, without depending on OpenLogi):**
- New `HIDPP.swift` (~150 lines). The existing `IOHIDManager` also keeps the interface with `UsagePage 0xFF43`.
- Long report format (20 bytes): `[0x11, 0xFF, featureIndex, (function<<4)|swID, parameters…]`. `0xFF` is the index used for directly connected Bluetooth devices. The reply arrives through the input report callback (`IOHIDDeviceRegisterInputReportCallback`).
- Steps:
  1. `IRoot (0x0000).getFeature(0x1814)` → feature index.
  2. `ChangeHost.getHostInfo()` (function 0) → how many channels exist and which one is current.
  3. `ChangeHost.setCurrentHost(n)` (function 1, `n` starts at 0) → the device switches channel and disconnects from this Mac.
  4. Optional: `0x1815 HostsInfo` → each channel's name, to show "Channel 2 — MacBook Pro" in the UI.
- **Each Mac's channel:**
  - *This* Mac's channel is learned automatically with `getHostInfo` while the device is connected.
  - The *other* Mac's channel is chosen once in the settings (list from `0x1815`, or "Channel 1/2/3").
  - With only two Macs, the default is "the other paired channel".
- **Symmetry:** `troca` must run **on both Macs**. Reason: when you switch the keyboard from the MBP back to the mini, the mouse is still connected to the MBP. Only the MBP can tell it to switch channel.
  - On the MBP, the rule is "siblings" only, with no monitor action.
  - The mini handles the monitor, since it sees the keyboard disconnect and reconnect.
- **Avoid loops:** when `troca` tells the mouse to switch channel, the mouse disconnect that follows is marked as "caused by us" and fires no rules (~5 s window per device). The existing cooldown covers the monitor.
- **Fallback:** if direct HID++ runs into permissions or instability, use the OpenLogi CLI (`openlogi diag host-switch`) as an action. The cost is depending on its agent running and on the Accessibility and Input Monitoring permissions.

**Spike 2 (~2 h):**
1. A Swift test script: open the Lift's `0xFF43` interface.
2. Ask for the index of feature `0x1814` and read `getHostInfo`.
3. Call `setCurrentHost` with the MBP's channel and confirm the mouse appears on the MBP.
4. Repeat with the K860 and note whether macOS asks for Input Monitoring.

If it does, the permission goes into the first-run flow.

---

## 3. Settings panel

**Goal:** a real window; the menu keeps only status and quick actions.

**How:**
- SwiftUI window hosted in an `NSWindow` (`NSHostingController`), opened by "Settings…" (⌘,) in the menu. Still a menu bar app (`LSUIElement`).
- Tabs:
  - **Devices:** live list with state and current channel; mark as watched; build sibling groups.
  - **Monitor:** detected monitor; this Mac's input and the other Mac's; "Learn" and "Test" buttons.
  - **Rules:** on disconnect / on connect → action (native input, shortcut or nothing); cooldown and settle time as advanced settings, with today's values as defaults.
  - **General:** launch at login, language, event log (same as the menu, with a copy button).
- **Configuration:** moves from loose `UserDefaults` keys to a single `Config: Codable`, stored as JSON in `UserDefaults`. On first run, migrates the v0.0.1 keys (`devices`, `onConnect`, `onDisconnect`, `enabled`).
- **Menu:** enabled/paused, latest events, "Switch now to…" (DP/HDMI), Settings…, Quit.

---

## 4. English translation

- English as the base language, Brazilian Portuguese as the second.
- Strings via `String(localized:)` and a `Localizable.xcstrings`. `build.sh` compiles the catalog with `xcrun xcstringstool compile` into `en.lproj` / `pt-BR.lproj` inside the `.app` (the tool exists in this Xcode install).
- The internal log stays plain text, untranslated.

---

## 5. App icon

- Made in **Icon Composer**: a `.icon` file in the macOS 26+ Liquid Glass style. Suggested design: two screens with a switch arrow, consistent with the menu bar symbol.
- `build.sh` generates `Assets.car` + `AppIcon.icns` with `xcrun actool`. `Info.plist` gets `CFBundleIconName`/`CFBundleIconFile`.
- The menu bar keeps using an SF Symbol (template). Optional: a custom symbol showing which input is active.

---

## 6. Structure and build

- The single file becomes `Package.swift` (executable) + `Sources/troca/` split into:
  - `App.swift`
  - `Engine.swift` (the current debounce, unchanged)
  - `HIDWatcher.swift`
  - `DDC.swift`
  - `HIDPP.swift`
  - `Config.swift`
  - `Settings/*.swift`
- `swift build` for development; `build.sh` still assembles the `.app` (Info.plist, icon, translations, ad-hoc `codesign`).
- An Xcode project only if Developer ID signing and notarization become necessary to take the app to the MBP without `xattr -cr`. In that case, automatic updates (Sparkle) and a universal binary come along.
- `--selftest` stays, with more checks:
  - DDC packet assembly and checksum;
  - HID++ report assembly and parsing;
  - configuration migration.

---

## Suggested order

| Version | Content | Why |
|---|---|---|
| **0.1.0** | Spike 1 → native DDC + package restructure + `Config` | Biggest gain (drops Lunar and Shortcuts); the restructure is needed for the rest |
| **0.2.0** | Spike 2 → sibling peripherals (HID++), app on both Macs | Highest technical risk; gets a version of its own |
| **0.3.0** | Settings panel | With everything it needs to configure already in place |
| **0.4.0** | English + icon | Polish; strings only settle after the panel |

## Out of scope for now
- Network communication between the two `troca` instances (Bonjour). Useful if the MBP also had to drive the monitor; today the mini handles it alone.
- Brightness, volume and other DDC commands (Lunar stays for that).
- Manufacturers other than Logitech for siblings (HID++ is Logitech-only).
