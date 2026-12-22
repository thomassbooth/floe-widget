APP := build/floe Widget.app

.PHONY: app test install clean

app:
	swift build -c release
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS"
	cp Info.plist "$(APP)/Contents/Info.plist"
	cp .build/release/FloeWidget "$(APP)/Contents/MacOS/FloeWidget"
	codesign --force --sign - "$(APP)"

# The Command Line Tools ship Swift Testing where swift does not look for it;
# with Xcode selected it needs no help.
CLT := /Library/Developer/CommandLineTools/Library/Developer
ifeq ($(shell xcode-select -p),/Library/Developer/CommandLineTools)
TESTFLAGS := -Xswiftc -F$(CLT)/Frameworks -Xlinker -F$(CLT)/Frameworks \
	-Xlinker -rpath -Xlinker $(CLT)/Frameworks -Xlinker -rpath -Xlinker $(CLT)/usr/lib
endif

test:
	swift test $(TESTFLAGS)

# Quit the widget before installing over a running one.
install: app
	mkdir -p ~/Applications
	rm -rf ~/Applications/"floe Widget.app"
	cp -R "$(APP)" ~/Applications/

clean:
	rm -rf .build build
