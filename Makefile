APP := build/LidRelay.app
BIN := .build/release/LidRelay
BLUEUTIL := $(shell command -v blueutil)

.PHONY: build app run render clean

build:
	swift build -c release

# Bundles the installed blueutil as a helper so the finished app needs nothing else on the Mac.
app: build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Helpers $(APP)/Contents/Resources
	cp $(BIN) $(APP)/Contents/MacOS/LidRelay
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	@if [ -n "$(BLUEUTIL)" ]; then \
		cp -L "$(BLUEUTIL)" $(APP)/Contents/Helpers/blueutil; \
		cp "$$(dirname "$$(readlink -f "$(BLUEUTIL)")")/../LICENSE.txt" $(APP)/Contents/Resources/blueutil-LICENSE.txt 2>/dev/null || true; \
	else \
		echo "blueutil not found: the app will look for it at run time (brew install blueutil)"; \
	fi
	codesign --force --deep --sign - $(APP)

run: app
	open $(APP)

# Draws every state of the notch display and the menu bar mark into docs/renders, without showing anything on screen.
render: build
	$(BIN) --render docs/renders

clean:
	rm -rf .build build
