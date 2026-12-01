# Security

LidRelay runs entirely on your Mac and makes no network calls of any kind.

It reads Bluetooth state and removes or creates the pairing for the keyboard, mouse and trackpad it has enrolled, and for no other device. It does that through a helper compiled from `Vendor/blueutil`, which runs only after you have granted LidRelay Bluetooth access. It never answers a pairing code or confirmation on your behalf.

Found a vulnerability anyway? Email karan@karanbansal.in with the details. You will get a reply within a few days, and a fix before any disclosure.
