APP := build/Flow Local.app
SIGN_IDENTITY ?= $(if $(wildcard .signing-identity),$(shell cat .signing-identity),-)
.PHONY: app run test speech-test parakeet check-models

app: build/AppIcon.icns
	swift build -c release
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	install -m 755 .build/release/FlowLocal "$(APP)/Contents/MacOS/FlowLocal"
	cp Packaging/Info.plist "$(APP)/Contents/"
	cp build/AppIcon.icns "$(APP)/Contents/Resources/"
	sh Packaging/Parakeet.sh embed "$(APP)/Contents/Resources/Parakeet"
	codesign --force --options runtime --sign "$(SIGN_IDENTITY)" --entitlements Packaging/FlowLocal.entitlements "$(APP)"
	codesign --verify --strict "$(APP)"

parakeet:
	sh Packaging/Parakeet.sh fetch

build/AppIcon.icns: Packaging/Icon.swift
	mkdir -p build/AppIcon.iconset
	swift Packaging/Icon.swift build/AppIcon.iconset
	iconutil -c icns build/AppIcon.iconset -o $@

run: app
	open "$(APP)"

test:
	swift test

speech-test:
	FLOW_LOCAL_SPEECH_TEST=1 swift test --filter SpeechFixtureTests

check-models:
	FLOW_LOCAL_SPEECH_TEST=1 FLOW_PARAKEET_TEST=1 FLOW_DICTATION_TEST=1 FLOW_LAYOUT_TEST=1 swift test
