APP := build/floe Widget.app

.PHONY: app test install changelog clean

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

# Replaces the old widget: quits it wherever it was opened from, and moves the
# new one into place so that no second copy is left in build.
install: app
	@pkill -x FloeWidget || true
	@for i in $$(seq 50); do pgrep -x FloeWidget >/dev/null || exit 0; sleep 0.1; done; \
		echo "the old widget did not quit" >&2; exit 1
	mkdir -p ~/Applications
	rm -rf ~/Applications/"floe Widget.app"
	mv "$(APP)" ~/Applications/
	open ~/Applications/"floe Widget.app"

# Needs gh, signed in, and jq. The Changelog workflow runs it after a release.
changelog:
	./scripts/changelog.sh

clean:
	rm -rf .build build
