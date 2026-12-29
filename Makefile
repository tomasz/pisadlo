# make pisadlo | brudnopis     release bundle in build/ (Pisadło.app, Brudnopis.app)
# make <app> CONFIG=debug       debug bundle in build/debug/ (with the automation hook, for e2e)
# make check | bench | e2e      both apps; check-<app>, bench-<app>, e2e-<app> for one
# make install-<app>            into $(PREFIX), its command into $(BINDIR); uninstall-<app>
CONFIG ?= release
PREFIX ?= /Applications
BINDIR ?= /usr/local/bin
RUNS ?= 20

# The two apps. Per app: the bundle's name, its SwiftPM product, and the executable's
# name in the bundle. The make target is also the command's name and the last part of
# the bundle id; everything else is shared.
APPS := pisadlo brudnopis
name-pisadlo := Pisadło
product-pisadlo := PisadloAppKit
executable-pisadlo := Pisadlo
name-brudnopis := Brudnopis
product-brudnopis := Brudnopis
executable-brudnopis := Brudnopis

OUT := build$(if $(filter debug,$(CONFIG)),/debug)
VERSION := $(shell sed -n 's/.*productVersion = "\(.*\)"/\1/p' Sources/PisadloWire/Wire.swift)
# In the rules below $* is the app.
bundle = $(OUT)/$(name-$*).app
# The CLI's stable place in the bundle. Not Contents/MacOS: `pisadlo` and the app's
# `Pisadlo` would be one name on a case-insensitive volume.
cli = Contents/Helpers/$*

.PHONY: build test check no-swiftui bench e2e clean $(APPS) $(foreach t,check bench e2e install uninstall,$(APPS:%=$t-%))

build:
	swift build -c release

test:
	swift test

# One CLI product, copied under the app's name: it serves the app it is named after.
$(APPS): %:
	swift build -c $(CONFIG) --product $(product-$*)
	swift build -c $(CONFIG) --product pisadlo
	rm -rf "$(bundle)"
	mkdir -p "$(bundle)/Contents/MacOS" "$(bundle)/Contents/Helpers"
	bin=$$(swift build -c $(CONFIG) --show-bin-path) && \
		cp "$$bin/$(product-$*)" "$(bundle)/Contents/MacOS/$(executable-$*)" && \
		cp "$$bin/pisadlo" "$(bundle)/$(cli)"
	sed -e 's/@VERSION@/$(VERSION)/' -e 's/@NAME@/$(name-$*)/' -e 's/@ID@/io.cudz.$*/' \
		-e 's/@EXECUTABLE@/$(executable-$*)/' Support/Info.plist > "$(bundle)/Contents/Info.plist"
	codesign --force --sign - "$(bundle)/$(cli)"
	codesign --force --sign - "$(bundle)"

# The link rules of docs/ARCHITECTURE.md: the command loads nothing but libSystem and
# the Swift runtime, Pisadło no SwiftUI. An otool that fails fails the check.
check: $(APPS:%=check-%)
$(APPS:%=check-%): check-%: %
	@libs=$$(otool -L "$(bundle)/$(cli)" | tail -n +2) && \
		! echo "$$libs" | grep -Ev 'libSystem|libswiftCore|libswift_Builtin_float'
check-pisadlo: no-swiftui
no-swiftui: pisadlo
	@libs=$$(otool -L "$(OUT)/$(name-pisadlo).app/Contents/MacOS/$(executable-pisadlo)") && \
		! echo "$$libs" | grep SwiftUI

$(APPS:%=install-%): install-%: %
	rm -rf "$(PREFIX)/$(name-$*).app"
	cp -R "$(bundle)" "$(PREFIX)/"
	mkdir -p "$(BINDIR)"
	ln -sf "$(PREFIX)/$(name-$*).app/$(cli)" "$(BINDIR)/$*"

$(APPS:%=uninstall-%): uninstall-%:
	rm -rf "$(PREFIX)/$(name-$*).app"
	rm -f "$(BINDIR)/$*"

# Process start to first window on screen; the windows appear without taking focus.
bench: $(APPS:%=bench-%)
$(APPS:%=bench-%): bench-%: %
	@echo "$(name-$*):"
	@Support/bench.sh "$(bundle)/Contents/MacOS/$(executable-$*)" $(RUNS)

# Drives the debug bundle (it has the automation hook) through its real CLI.
e2e: $(APPS:%=e2e-%)
$(APPS:%=e2e-%): e2e-%:
	$(MAKE) $* CONFIG=debug
	PISADLO_E2E=$* swift test --filter PisadloE2ETests

clean:
	rm -rf .build build dist
