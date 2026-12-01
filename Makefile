APP := build/LidRelay.app
MIN_MACOS := 14.0
ARCHS := arm64 x86_64
SWIFT_BUILD := swift build -c release $(foreach arch,$(ARCHS),--arch $(arch))
HELPER := build/blueutil

.PHONY: build app run render clean

build:
	$(SWIFT_BUILD)

# The Bluetooth helper is compiled from the vendored source, so it carries the same
# minimum macOS and architectures as the app. See Vendor/blueutil/SOURCE.md.
$(HELPER): Vendor/blueutil/blueutil.m
	mkdir -p build
	clang -O2 -mmacosx-version-min=$(MIN_MACOS) $(foreach arch,$(ARCHS),-arch $(arch)) \
		-framework Foundation -framework IOBluetooth -o $@ $<

app: build $(HELPER)
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Helpers $(APP)/Contents/Resources
	cp "$$($(SWIFT_BUILD) --show-bin-path)/LidRelay" $(APP)/Contents/MacOS/LidRelay
	cp $(HELPER) $(APP)/Contents/Helpers/blueutil
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp LICENSE $(APP)/Contents/Resources/LICENSE.txt
	cp Vendor/blueutil/LICENSE.txt $(APP)/Contents/Resources/blueutil-LICENSE.txt
	codesign --force --deep --sign - $(APP)

run: app
	open $(APP)

# Draws every state of the notch display and the menu bar mark into docs/renders, without showing anything on screen.
render: build
	"$$($(SWIFT_BUILD) --show-bin-path)/LidRelay" --render docs/renders

clean:
	rm -rf .build build
