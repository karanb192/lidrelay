# LidRelay

Switch a Magic Keyboard, Magic Mouse or Magic Trackpad between two Macs by closing one lid and opening the other. No cable, no trip to Bluetooth settings, no clicks.

> Pre-release. A handover by hand worked with a Magic Keyboard and a Magic Mouse on version 0.1.0. The lid doing it on its own has worked on some days and failed on others, so it is not reliable yet. The changes in 0.1.2 are not tried on hardware. [Status](#status) has the full list.

<p align="center">
  <img src="docs/arrival.png" width="440" alt="The arrival display, a black panel that drops from the notch, showing a keyboard and a mouse with the words Keyboard and mouse are here">
  <br>
  <em>This image comes from <code>make render</code>, not from a screen capture.</em>
</p>

## The problem

An Apple Magic Keyboard, Magic Mouse or Magic Trackpad stays paired with one Mac. Share one set between a work Mac and a personal Mac and every switch costs you the charging cable, or a visit to Bluetooth settings to forget the device on one Mac and pair it on the other.

## What it does

- Close a lid. As that Mac goes to sleep, LidRelay releases the keyboard and mouse.
- Open the other lid. When its screen wakes, LidRelay takes them, and a small display drops from the notch when they arrive.
- Glance at the menu bar. Each device is solid when it is on this Mac and an outline when it is away.
- Both Macs open? Click "Release to the other Mac" on the one you are leaving, then "Take to this Mac" on the one you are using. Control-Option-Command-K does the same as that first menu line.

The two Macs never talk to each other. No network link, no account, no pairing code. Each Mac runs LidRelay and acts on its own lid.

![The menu bar mark in five states. On this Mac, away, split between the two, Bluetooth off, and with a trackpad](docs/menu-bar-states.png)

## How it works

A Magic device answers only the Mac it is paired with, and a second Mac cannot pull it away. In a test, 5 attempts over 94 seconds got no connection. So the Mac you leave has to let go first. LidRelay removes the pairing as that Mac sleeps, and the Mac you open pairs again by the device's address.

LidRelay learns your devices itself. The first time an Apple keyboard, mouse or trackpad is connected to a Mac that runs it, it remembers that device and keeps it until you choose Devices > Forget in the menu. A visitor's keyboard never replaces yours.

## Install

With Homebrew

```sh
brew install --cask karanb192/tap/lidrelay
```

Or download the zip from [Releases](https://github.com/karanb192/lidrelay/releases), unzip it and drag LidRelay to Applications. Both give you the same build. It is signed and notarized by Apple, runs on Apple silicon and Intel, and needs macOS 14 or later.

Then, on each Mac

1. Open LidRelay and allow Bluetooth when macOS asks. It does nothing until you do.
2. Connect the keyboard and mouse to that Mac once. The charging cable is the quick way.
3. Tick "Open at login" in the menu.

To build it yourself you need Xcode.

```sh
make app
open build/LidRelay.app
```

## Status

Hardware results with one Magic Keyboard and one Magic Mouse on macOS 27.2. Each row names the version and the date it comes from. The current version is 0.1.2.

| What | State |
|---|---|
| Release and take by hand between two Macs, keyboard and mouse | Works, with 0.1.0 on 1 December 2026. Both connected on the first try |
| A Mac cannot take a device another Mac still holds | Confirmed with 0.1.0 on 1 December 2026. 5 attempts over 94 seconds, no connection |
| Release when the lid closes | Worked with 0.1.1 on 6 and 15 December 2026: one sleep each day left this Mac holding neither device. Not tried with 0.1.2 |
| Take when the screen wakes | Worked with 0.1.1 on 6 and 15 December 2026: three wakes connected both devices. Not tried with 0.1.2 |
| The whole handover, lid to lid | Not reliable yet. On 15 December 2026 a keyboard and a mouse answered neither Mac for about ten minutes after a release, and a cable brought them back. Cause not found. It also fails when "Release when this Mac sleeps" is off on the Mac being left |
| Touch ID on a Magic Keyboard after a switch | Not tested yet |
| Magic Trackpad | Not tested yet |
| What 0.1.1 changed. Take for a device paired here but not connected, a take through a pairing this Mac still holds, the star request | Unit tests cover when the star request falls due. Not checked on hardware one by one |
| What 0.1.2 changed. The release check reads the pairing list again before it calls a device still paired, and the log says the version, the settings and what a sleep or a take did | Unit tests cover the repeated check. Not tried on hardware yet |

## Limits

- A Mac that loses power or crashes never releases. Open it and release, or use the cable.
- A Mac that stays awake with its lid closed, as with an external display, does not sleep, so nothing is released.
- Reopening the same Mac waits a few seconds, because it released when it slept.
- One keyboard, one mouse and one trackpad per Mac.

[LIMITS.md](LIMITS.md) has the reasons and the rest.

## Credits

Pairing and unpairing go through [blueutil](https://github.com/toy/blueutil) by Ivan Kuchin, compiled into the app from the copy in `Vendor/blueutil`.

## Licence

[MIT](LICENSE)
