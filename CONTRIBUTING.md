# Contributing

Glad you are here. LidRelay is a small Swift package.

## Build and test

```sh
swift build      # compile
swift test       # the ordering rules, must stay green
make app         # build/LidRelay.app, with the Bluetooth helper inside
```

You need Xcode and macOS 14 or later.

## Ground rules

- Ordering logic lives in `LidRelayCore` and comes with a test. That split exists so the rules between sleep, wake and Bluetooth work stay testable without hardware.
- Anything that changes a pairing, a connection or the radio goes through `Bluetooth.change` with the ticket of the operation that asked for it. Reads go through `Bluetooth.query`.
- LidRelay never answers a pairing question for the user and never tries to take a device another Mac still holds.
- Honest copy only. The README never claims something that has not been tried on hardware. If your change adds a capability, update the Status table and `LIMITS.md` in the same pull request.
- `Vendor/blueutil` is an unchanged copy of upstream. Update it only as described in `Vendor/blueutil/SOURCE.md`.

## Hardware reports

The most useful thing you can send is a report from hardware nobody has tried yet, such as a Magic Trackpad, a Magic Keyboard with Touch ID or an Intel Mac. Say which devices, which macOS, and what `~/Library/Logs/LidRelay.log` shows around the switch.

Open an issue first for anything bigger than a fix, so nobody builds twice.
