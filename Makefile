APP = build/Splash Button.app
SOURCES = $(wildcard Sources/*.swift)
SWIFTC = swiftc -swift-version 5 -target arm64-apple-macos14.0
INSTALL_DIR = /Applications

.PHONY: app install test clean

app: build/SplashButton
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp build/SplashButton "$(APP)/Contents/MacOS/"
	cp Resources/Info.plist "$(APP)/Contents/"
	cp Resources/AppIcon.icns LICENSE NOTICE "$(APP)/Contents/Resources/"
	codesign --force --sign - "$(APP)"

build/SplashButton: $(SOURCES)
	mkdir -p build
	$(SWIFTC) -O -o $@ $(SOURCES)

install: app
	rm -rf "$(INSTALL_DIR)/Splash Button.app"
	cp -R "$(APP)" "$(INSTALL_DIR)/"

test: build/SplashButton build/unit
	build/unit
	python3 tests/switching.py build/SplashButton

build/unit: Sources/Settings.swift Sources/System.swift tests/unit/main.swift
	mkdir -p build
	$(SWIFTC) -o $@ $^

clean:
	rm -rf build
