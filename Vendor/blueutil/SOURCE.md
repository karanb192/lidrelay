# blueutil (vendored)

`blueutil.m` and `LICENSE.txt` are copied unchanged from [toy/blueutil](https://github.com/toy/blueutil).

| | |
|---|---|
| Version | 2.14.0 (tag `v2.14.0`) |
| Commit | `60d8411fa3f9968ab6f05e198b486fe89961e18f` |
| sha256 of `blueutil.m` | `01a440077071620f50a773f57308385d3633f4a01bf9608ba8df7ba8c8cd2211` |
| Licence | MIT, see `LICENSE.txt` |

LidRelay compiles this file into the app as `Contents/Helpers/blueutil` (see the `Makefile`) and calls it to read the Bluetooth state and to pair, connect and unpair devices.

To update: replace both files with the ones from a newer upstream tag, update this table, and run a full release build. Do not edit `blueutil.m` here; send changes upstream.
