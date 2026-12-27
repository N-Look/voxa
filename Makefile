APP := build/Voxa.app
SIGN_IDENTITY ?= $(if $(wildcard .signing-identity),$(shell cat .signing-identity),-)
.PHONY: install app run test speech-test parakeet voice check-models
.NOTPARALLEL:

# Fetch the speech models, build, copy to Applications and open.
install: APP := /Applications/Voxa.app
install: parakeet voice app
	open "$(APP)"

app: build/AppIcon.icns
	swift build -c release
	@swift Packaging/Assemble.swift "$(APP)" "$(SIGN_IDENTITY)"

parakeet:
	sh Packaging/Parakeet.sh fetch

voice:
	sh Packaging/Voice.sh fetch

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
	FLOW_LOCAL_SPEECH_TEST=1 FLOW_PARAKEET_TEST=1 FLOW_DICTATION_TEST=1 FLOW_LAYOUT_TEST=1 FLOW_VOICE_TEST=1 swift test
