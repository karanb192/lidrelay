# LidRelay: switch a Magic Keyboard, Mouse or Trackpad between two Macs

Close one MacBook lid, open the other, and your keyboard and mouse follow. No cable, no re-pairing in Bluetooth settings, no clicks.

![The arrival display: a black panel under the notch showing a keyboard and a mouse, with the words "Keyboard and mouse are here"](docs/arrival.png)

*Drawn by the app's own renderer (`make render`), not a screen capture.*

## The problem

An Apple Magic Keyboard, Magic Mouse or Magic Trackpad remembers one Mac at a time. If one set serves a work Mac and a personal Mac, every switch means plugging in the charging cable, or opening Bluetooth settings to forget the device on one Mac and pair it on the other.

## What LidRelay does

- **Close a lid:** as that Mac goes to sleep, LidRelay releases the keyboard and mouse.
- **Open the other lid:** when its screen wakes, LidRelay takes them. A small display drops from the notch when they arrive.
- **Menu bar mark:** each device is solid when it is on this Mac and an outline when it is away.
- **Manual override:** the first line of the menu, or Control-Option-Command-K, for when both Macs are open.

The two Macs never talk to each other. There is no network link, no account and no pairing code. Each Mac runs LidRelay and acts on its own lid.

![The menu bar mark in five states: on this Mac, away, split, Bluetooth off, and with a trackpad](docs/menu-bar-states.png)

## How it works

A Magic device answers only the Mac it is paired with, and a second Mac cannot pull it away. So the Mac you leave has to let go first. LidRelay removes the pairing as that Mac sleeps, and the Mac you open pairs again by the device's address.

LidRelay learns your devices by itself: the first time an Apple keyboard, mouse or trackpad is connected to a Mac that runs LidRelay, it remembers it. Nothing is typed in.

## Status

Pre-release. This table is the honest state on 1 December 2026, macOS 27.2.

| Claim | State |
|---|---|
| A released Magic Mouse can be taken with no cable | Tested: 4 of 4 runs, 5 to 11 seconds each |
| A Mac cannot take a device another Mac still holds | Tested: 5 tries over 94 seconds, no connection |
| The screen-wake trigger fires | Tested |
| The Magic Keyboard goes through release and take like the mouse | Not tested yet |
| Release finishes in the time macOS allows before sleep | Not tested yet |
| A full handover between two Macs | Not tested yet |
| Magic Trackpad | Not tested, no hardware here |
| Touch ID on a Magic Keyboard with Touch ID after a switch | Not tested |

## Build and run

LidRelay needs macOS 14 or later on Apple silicon. To build it you need the Xcode command line tools and [blueutil](https://github.com/toy/blueutil), which the build copies into the app as a helper.

```sh
brew install blueutil
make app
open build/LidRelay.app
```

Put LidRelay on both Macs. On each Mac:

1. Connect the keyboard and mouse once (the cable is the quick way) so LidRelay can learn them.
2. Allow Bluetooth when macOS asks.
3. Tick "Open at login" in the menu.

`scripts/release.sh` makes a signed and notarized build if you have a Developer ID.

## Limits

- A Mac that loses power or crashes never releases. Open it and release, or use the cable.
- A Mac that stays awake with its lid closed (an external display) does not sleep, so nothing is released. Use the menu or the hotkey.
- Reopening the same Mac waits a few seconds, because it released when it slept. Both automatic switches can be turned off in the menu.
- LidRelay drives a bundled copy of `blueutil` under the hood. Talking to Bluetooth directly is planned.
- Apple silicon only for now.

## Licence

[MIT](LICENSE)
