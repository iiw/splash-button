APP = build/Splash Button.app
SOURCES = $(wildcard Sources/*.swift)
SWIFTC = swiftc -swift-version 5 -target arm64-apple-macos14.0
INSTALL_DIR = /Applications
VERSION = $(shell plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
DMG = build/Splash-Button-$(VERSION).dmg

# Who signs: "-" is an ad hoc signature, for which macOS asks to allow the first start of a downloaded copy.
# A release is signed with a Developer ID certificate, given by its name or hash, and notarized after that.
IDENTITY = -
ifeq ($(IDENTITY),-)
CODESIGN = codesign --force --sign -
BACKGROUND = background.tiff
else
CODESIGN = codesign --force --timestamp --sign "$(IDENTITY)"
BACKGROUND = background-notarized.tiff
endif

.PHONY: app install dist notarize dmg-layout version test clean

app: build/SplashButton
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp build/SplashButton "$(APP)/Contents/MacOS/"
	cp Resources/Info.plist "$(APP)/Contents/"
	cp Resources/AppIcon.icns LICENSE NOTICE "$(APP)/Contents/Resources/"
	$(CODESIGN) --options runtime "$(APP)"

build/SplashButton: $(SOURCES)
	mkdir -p build
	$(SWIFTC) -O -o $@ $(SOURCES)

install: app
	rm -rf "$(INSTALL_DIR)/Splash Button.app"
	cp -R "$(APP)" "$(INSTALL_DIR)/"

# The disk image of a release: the app, a link to Applications, and how the window looks.
dist: app
	codesign --verify --strict "$(APP)"
	rm -rf build/dmg
	mkdir -p build/dmg/.background
	cp -R "$(APP)" build/dmg/
	ln -s /Applications build/dmg/Applications
	cp Resources/dmg/$(BACKGROUND) build/dmg/.background/background.tiff
	cp Resources/dmg/DS_Store build/dmg/.DS_Store
	hdiutil create -volname "Splash Button" -srcfolder build/dmg -fs HFS+ -format UDZO -ov "$(DMG)"
	$(if $(filter-out -,$(IDENTITY)),$(CODESIGN) "$(DMG)")
	hdiutil verify -quiet "$(DMG)"

# Needs a disk image signed with a Developer ID certificate, the key in the environment, and Xcode.
notarize:
	signing/notarize.sh "$(DMG)"

# After a change of the window: draws the backgrounds and has Finder save the layout again.
dmg-layout: app
	Resources/dmg/layout.sh "$(APP)"

version:
	@echo $(VERSION)

test: app build/unit
	build/unit
	python3 tests/switching.py "$(APP)/Contents/MacOS/SplashButton"

build/unit: Sources/Settings.swift Sources/System.swift tests/unit/main.swift
	mkdir -p build
	$(SWIFTC) -o $@ $^

clean:
	rm -rf build
