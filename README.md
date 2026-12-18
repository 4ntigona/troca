# troca

[Português](README.pt-BR.md)

<img src="docs/img/v0.4.0-icon-light.png" width="128" alt="troca icon">

A small macOS menu bar app that switches your monitor's input when your keyboard or mouse moves to another computer.

Two Macs, one monitor and Logitech Easy-Switch peripherals: press the Easy-Switch button on the keyboard and the monitor follows, and so does the mouse. No Lunar, no Shortcuts, no Logi Options+.

## What it does
- **Watches keyboards and mice** (USB, Bluetooth and Bluetooth LE) through `IOHIDManager`, with a debounce, startup and sleep/wake silence, and a cooldown so one switch fires one action.
- **Switches the monitor input over DDC/CI** on Apple Silicon, writing straight to the monitor (DisplayPort 1/2, HDMI 1/2). Has an LG mode (VCP `0xF4`) for LG monitors that ignore the standard input command.
- **Sibling peripherals:** when one Logitech device switches Easy-Switch channel, troca sends the others to the same channel over HID++ 2.0. Channel names are read from the devices themselves, so the destination is found automatically.
- **Companion mode:** installed fresh on the second Mac, troca needs no setup: it treats every Logitech Easy-Switch device as a sibling and brings it back along with the keyboard.
- Can also run a **Shortcuts** shortcut instead of a native input switch.
- Native SwiftUI menu and settings (Liquid Glass on macOS 26), English and Brazilian Portuguese, with an in-app language selector.

## Example setup
- Mac mini on DisplayPort, MacBook Pro on HDMI, one monitor.
- Logitech keyboard and mouse paired with both Macs on Easy-Switch channels 1 and 2.
- On the Mac mini: keyboard **disconnects** → monitor to **HDMI 1**; keyboard **connects** → **DisplayPort 1**; keyboard and mouse are siblings.
- On the MacBook Pro: a fresh install (companion mode), with no monitor action.

Press the keyboard's Easy-Switch button for the MacBook: the mini sees the keyboard leave, sends the mouse to the MacBook and puts the monitor on HDMI. Press it again to come back: the MacBook sends the mouse back and the mini returns the monitor to DisplayPort.

## Requirements
- macOS 14 or later, Apple Silicon.
- A monitor that accepts DDC/CI over the connection used by the Mac running the monitor action. Some Macs' built-in HDMI ports don't pass DDC.
- For siblings: Logitech peripherals with HID++ 2.0 connected **directly over Bluetooth** (not through a Bolt/Unifying receiver), and troca running on every Mac involved.
- To build: Xcode 26 command line tools (`swift`, `actool`, `xcstringstool`).

## Build and install
```sh
./build.sh                      # builds build/troca.app and runs the self-test
cp -R build/troca.app /Applications/
open /Applications/troca.app
```
`build.sh` signs with your "Apple Development" certificate if you have one, and ad-hoc otherwise. With ad-hoc signing, macOS forgets the Input Monitoring permission on every build.

The app is not notarized. To move a build to another Mac, zip it with `ditto -c -k --keepParent build/troca.app troca.zip`, unzip it into `/Applications` there and run `xattr -cr /Applications/troca.app`.

## Permissions
- **Input Monitoring** is needed to talk HID++ to Logitech devices (siblings and channel names). troca asks for it on first launch; grant it in System Settings → Privacy & Security → Input Monitoring and reopen the app.
- Detecting connections and switching the monitor work without it.

## Settings
- **Devices:** every keyboard and mouse, with its Easy-Switch channels. *Switches display* makes the device trigger the monitor action; *Sibling* adds it to the group that switches together.
- **Display:** the action on disconnect and on connect (a monitor input, a shortcut or nothing), LG codes, and buttons to test each input.
- **General:** enabled, launch at login, language, permission status.
- **Events:** the event log, also written to `~/Library/Logs/troca.log`.

## Limitations
- One external monitor (the first one found).
- The input codes for DisplayPort 2 and HDMI 2 in LG mode are untested.
- Many monitors (LG included) don't report the active input, so troca can't confirm the switch happened.
- Uses the private `IOAVService` API, so it can't be on the Mac App Store.
- The sibling destination is one per Mac, which suits two computers. With three or more, choose the destination by hand.

## How it was built
The [`docs/en`](docs/en) folder records every step, from the analysis of the app that inspired it to each version and hardware test:

0. [Analysis of Shortery's device trigger](docs/en/00-shortery-analysis.md)
1. [v0.0.1 — proof of concept](docs/en/01-v0.0.1.md)
2. [Improvement plan](docs/en/02-improvement-plan.md)
3. [Test 1 — DDC without Lunar](docs/en/03-test-1-ddc.md)
4. [v0.1.0 — native input switching](docs/en/04-v0.1.0.md)
5. [Test 2 — Easy-Switch over HID++](docs/en/05-test-2-hidpp.md)
6. [v0.2.0 — sibling peripherals](docs/en/06-v0.2.0.md)
7. [v0.2.1 — companion mode](docs/en/07-v0.2.1.md)
8. [v0.3.0 — settings panel](docs/en/08-v0.3.0.md)
9. [v0.4.0 — English and icon](docs/en/09-v0.4.0.md)
10. [v0.4.1 — language selector](docs/en/10-v0.4.1.md)
11. [Publishing](docs/en/11-publishing.md)
12. [v0.4.2 — the mouse that stayed behind](docs/en/12-v0.4.2.md)
13. [v0.4.3 — the nameless channel, and the idle rule undone](docs/en/13-v0.4.3.md)

The original notes, in Portuguese, are in [`docs`](docs).

## Credits
- [Shortery](https://www.numberfive.co/shortery) inspired the device trigger.
- [Lunar](https://lunar.fyi) and [MonitorControl](https://github.com/MonitorControl/MonitorControl) showed the DDC path on Apple Silicon.
- [OpenLogi](https://github.com/aprilnea/openlogi) was the reference for HID++ Change Host and Hosts Info.

troca contains no code from these projects.

## License
[MIT](LICENSE).
