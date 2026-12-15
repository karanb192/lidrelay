# Limits

What LidRelay does not do, and why. If one of these bites you, the cable still works exactly as before.

## A Mac that never sleeps cleanly never releases

LidRelay releases inside the notice macOS sends before sleep. A Mac that loses power, crashes or is forced off sends no notice, so it keeps the pairing. The other Mac will show "Couldn't reach your keyboard and mouse". Open the first Mac and click "Release to the other Mac", or plug in the cable.

## A closed lid is not always sleep

With an external display and power attached, a MacBook stays awake with its lid closed. No sleep, no release. Click "Release to the other Mac" in the menu before you switch.

## The Mac you open cannot take by force

A Magic device answers only the Mac it is paired with. LidRelay cannot pull a device away from a Mac that still holds it, and it does not try to trick the device into it.

## Reopening the same Mac takes a few seconds

It released when it slept, so it has to pair again when it wakes. Turn off "Release when this Mac sleeps" on a Mac that never shares its devices.

## One device of each kind

LidRelay manages one keyboard, one mouse and one trackpad per Mac. It keeps the first one of each kind it sees. Devices > Forget drops it, and Devices > Find connected devices enrols whatever is connected now.

## A device that asks for a code

If pairing asks for a PIN or for a number to be confirmed, LidRelay stops and says so. It never answers that question for you. Pair the device once in Bluetooth settings on that Mac.

## Apple devices only

Only keyboards, mice and trackpads that report Apple as their vendor are enrolled.

## Private API underneath

Removing a pairing has no public macOS API. LidRelay does it through [blueutil](https://github.com/toy/blueutil), which calls a private method, so a macOS update can break it.

## One request for a star

After the fifth arrival on a Mac, LidRelay shows one line that asks for a star on GitHub. Click it to open the page, or leave it and it goes away after 9 seconds. It shows once for each user account on a Mac. Deleting the app's preferences starts the count again. If you quit LidRelay before the line appears, it may never show.

## What the tests cover

The ordering rules are covered by unit tests in `Tests/LidRelayCoreTests`. Nothing started before a sleep may change a pairing after it, a wake queued behind an interrupted take does not replay, every tool call ends by its deadline, a release is read again before a device is called still paired, and the star request falls due once. The Bluetooth behaviour itself needs real hardware, and the [Status](README.md#status) table says what has been tried.
