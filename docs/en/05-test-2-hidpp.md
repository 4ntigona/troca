# Test 2 — switching the Easy-Switch channel over HID++ (Swift, without OpenLogi)

Goal: confirm that `troca` can send a Logitech peripheral to another Easy-Switch channel. This is the basis of sibling peripherals (item 2 of the [plan](02-improvement-plan.md)).

## Tool
A Swift test script (outside the repository):
- `IOHIDManager` matching `DeviceUsagePage 0xFF43`, `DeviceUsage 0x0202`, `VendorID 1133`. This is Logitech's HID++ interface, which the K860 and Lift expose over Bluetooth LE.
- `IOHIDDeviceOpen` and `IOHIDDeviceRegisterInputReportCallback` for the replies.
- HID++ 2.0 "long" request: 20 bytes `[0x11, 0xFF, featureIndex, (function<<4)|0x0A, parameters…]`, sent with `IOHIDDeviceSetReport(…, kIOHIDReportTypeOutput, 0x11, …)`. `0xFF` is the index used for directly connected Bluetooth devices; `0x0A` is the software ID.
- Sequence:
  1. `IRoot(0x0000).getFeature(id)` → feature index.
  2. `ChangeHost(0x1814).getHostInfo` (function 0) → number of channels and current channel.
  3. `HostsInfo(0x1815).getHostInfo(h)` (function 1) and `getHostFriendlyName(h, offset)` (function 3) → each channel's name.
  4. `ChangeHost.setCurrentHost(n)` (function 1, `n` starts at 0) → switches channel; there's no reply, because the device leaves the Mac.

## Results (Mac mini M4)

| | LIFT | ERGO K860 |
|---|---|---|
| `IOHIDDeviceOpen` | success | success |
| Protocol | HID++ 4.5 | HID++ 4.5 |
| Index of `0x1814` | 10 | 8 |
| Channels / current | 3 / channel 1 | 3 / channel 1 |
| Channel 1 | "Mac mini de Pedro" (BLE) | "Mac mini de Pedro" (BLE) |
| Channel 2 | "MacBook Pro de Pedro" (BLE) | "MacBook Pro de Pedro" (BLE) |
| Channel 3 | "Logitech Bolt receiver" | "DESKTOP-PQSN65F" (USB) |

- macOS didn't ask for permission (Input Monitoring) to open the HID++ interface or to write to it.
  - Caveat: the test ran from the terminal. The installed `troca` app needs to confirm this on its own.
- `setCurrentHost(1)` on the LIFT: the mouse **disappeared from the Mac mini** in under 4 s (0 "LIFT" entries in `ioreg`).
- The LIFT **appeared and worked on the MacBook Pro** (confirmed by the user). To bring it back, the user pressed the mouse's Easy-Switch button.

## Conclusions
- Siblings can be implemented directly in Swift, without depending on OpenLogi.
- Channel names come from the device itself (`0x1815`). The settings can show "MacBook Pro de Pedro" instead of "channel 2", and find the other Mac's channel on their own.
- Feature indexes differ between devices (10 on the Lift, 8 on the K860). So the app always asks for the index with `getFeature` instead of hard-coding it.
- `troca` must run on both Macs. Example: when the keyboard goes from the MBP back to the mini, the mouse is still on the MBP, and only the MBP can tell it to switch channel.
