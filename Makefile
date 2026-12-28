# make app                 release bundle in build/Pisadło.app
# make app CONFIG=debug    debug bundle in build/debug/ (with the automation hook, for e2e)
# make app-swiftui          the comparison front end, build/Pisadło SwiftUI.app
CONFIG ?= release
PREFIX ?= /Applications
BINDIR ?= /usr/local/bin
RUNS ?= 20

NAME := Pisadło
OUT := build$(if $(filter debug,$(CONFIG)),/debug)
APP := $(OUT)/$(NAME).app
SWIFTUI_APP := $(OUT)/$(NAME) SwiftUI.app
# The CLI's stable place in the bundle. Not Contents/MacOS: `pisadlo` and the app's
# `Pisadlo` would be one name on a case-insensitive volume.
CLI := Contents/Helpers/pisadlo
VERSION := $(shell sed -n 's/.*productVersion = "\(.*\)"/\1/p' Sources/PisadloWire/Wire.swift)

.PHONY: build test app app-swiftui check install uninstall bench e2e clean

build:
	swift build -c release

test:
	swift test

# $(call bundle,<bundle>,<product>,<executable>,<name>,<bundle id>)
define bundle
	swift build -c $(CONFIG) --product $(2)
	swift build -c $(CONFIG) --product pisadlo
	rm -rf "$(1)"
	mkdir -p "$(1)/Contents/MacOS" "$(1)/Contents/Helpers"
	bin=$$(swift build -c $(CONFIG) --show-bin-path) && \
		cp "$$bin/$(2)" "$(1)/Contents/MacOS/$(3)" && \
		cp "$$bin/pisadlo" "$(1)/$(CLI)"
	sed -e 's/@VERSION@/$(VERSION)/' -e 's/@NAME@/$(4)/' -e 's/@ID@/$(5)/' -e 's/@EXECUTABLE@/$(3)/' \
		Support/Info.plist > "$(1)/Contents/Info.plist"
	codesign --force --sign - "$(1)/$(CLI)"
	codesign --force --sign - "$(1)"
endef

app:
	$(call bundle,$(APP),PisadloAppKit,Pisadlo,$(NAME),io.cudz.pisadlo)

# The comparison front end. Its bundled CLI reaches it with PISADLO_SOCKET set to
# the app's own socket (docs/ARCHITECTURE.md, "SwiftUI front end").
app-swiftui:
	$(call bundle,$(SWIFTUI_APP),PisadloSwiftUI,PisadloSwiftUI,$(NAME) SwiftUI,io.cudz.pisadlo.swiftui)

# The link rules of docs/ARCHITECTURE.md: the command loads nothing but libSystem and
# the Swift runtime, the shipped app no SwiftUI. An otool that fails fails the check.
check: app
	@libs=$$(otool -L "$(APP)/$(CLI)" | tail -n +2) && \
		! echo "$$libs" | grep -Ev 'libSystem|libswiftCore|libswift_Builtin_float'
	@libs=$$(otool -L "$(APP)/Contents/MacOS/Pisadlo") && ! echo "$$libs" | grep SwiftUI

install: app
	rm -rf "$(PREFIX)/$(NAME).app"
	cp -R "$(APP)" "$(PREFIX)/"
	mkdir -p "$(BINDIR)"
	ln -sf "$(PREFIX)/$(NAME).app/$(CLI)" "$(BINDIR)/pisadlo"

uninstall:
	rm -rf "$(PREFIX)/$(NAME).app"
	rm -f "$(BINDIR)/pisadlo"

# Process start to first window on screen; the windows appear without taking focus.
bench: app app-swiftui
	@echo "AppKit:"
	@Support/bench.sh "$(APP)/Contents/MacOS/Pisadlo" $(RUNS)
	@echo "SwiftUI:"
	@Support/bench.sh "$(SWIFTUI_APP)/Contents/MacOS/PisadloSwiftUI" $(RUNS)

# Drives both debug bundles (they have the automation hook) through the real CLI.
e2e:
	$(MAKE) app app-swiftui CONFIG=debug
	PISADLO_E2E=1 swift test --filter PisadloE2ETests

clean:
	rm -rf .build build dist
