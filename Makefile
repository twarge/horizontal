# Horizontal — the single build entry point.
#
# Every target here drives `xcodebuild` against Horizontal.xcodeproj, so
# `make build` produces exactly what Build & Run in Xcode produces: the same
# targets, the same build settings, the same DerivedData. There is deliberately
# no second way to assemble the app — the old scripts/build-app.sh compiled the
# package with SwiftPM and hand-linked the QuickLook extensions, which could
# (and did) drift from what Xcode shipped.
#
# Package.swift stays: the Xcode project consumes it as a local package
# (XCLocalSwiftPackageReference ".") for HorizontalProjectIO, HorizontalStepImporter
# and HorizontalPlaneClipper. It is the dependency
# manifest Xcode reads, not a rival build system.
#
#   make            Debug build of the macOS app
#   make run        build it, then launch it
#   make release    Release build
#   make ios        build for the iOS Simulator
#   make visionos   build for the visionOS Simulator
#   make test       run the test suite (see the note on `test` below)
#   make native     release build of the headless dylib and CLI
#   make python     set up the Python package and MCP server
#   make python-test run the Python package tests
#   make lint       check the source invariants (no try!, no fatalError)
#   make screenshots retake the README's screenshots (iPhone simulator, then the Mac)
#   make deps       build the vendored dependencies (OpenCascade)
#   make clean      remove build products
#   make help       list targets

PROJECT     := Horizontal.xcodeproj
SCHEME      := Horizontal
CONFIG      ?= Debug
DESTINATION ?= platform=macOS
# Extra xcodebuild settings, e.g. CI passing CODE_SIGNING_ALLOWED=NO.
XCODE_FLAGS ?=

XCODEBUILD := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIG)

# OpenCascade is gitignored and built from the Vendor/OCCT submodule, so it is a
# real prerequisite and the only vendored dependency that has to be built.
OCCT_XCFRAMEWORK := Vendor/OpenCascadeStatic/OpenCascadeStairs.xcframework
OCCT_LIB         := $(OCCT_XCFRAMEWORK)/macos-arm64/libOpenCascadeStairs-macos-arm64.a

.PHONY: all build run release ios visionos test deps clean help app-path archive upload native python python-test lint python-lint screenshots

all: build

## deps: build the vendored OpenCascade xcframework if it is missing
deps: $(OCCT_LIB)

# Order matters: the macOS and iOS static installs are built first, then merged
# into one xcframework. The iOS slices are what let `make ios` link, and the
# visionOS ones `make visionos`.
$(OCCT_LIB):
	@echo "==> Building OpenCascade — one-time and slow (tens of minutes)"
	git submodule update --init --recursive Vendor/OCCT Vendor/RapidJSON
	scripts/build-occt.sh
	scripts/build-occt-ios.sh
	scripts/build-occt-visionos.sh
	scripts/build-occt-xcframework.sh

## build: build the macOS app exactly as Xcode's Build & Run does
build: deps
	$(XCODEBUILD) -destination '$(DESTINATION)' $(XCODE_FLAGS) build

## release: Release-configuration build
release:
	$(MAKE) build CONFIG=Release

## ios: build for the iOS Simulator
ios: deps
	$(XCODEBUILD) -destination 'generic/platform=iOS Simulator' $(XCODE_FLAGS) build

## visionos: build for the visionOS Simulator
visionos: deps
	$(XCODEBUILD) -destination 'generic/platform=visionOS Simulator' $(XCODE_FLAGS) build

## app-path: print the path of the built .app (inside Xcode's DerivedData)
app-path:
	@$(XCODEBUILD) -destination '$(DESTINATION)' -showBuildSettings 2>/dev/null \
		| awk -F' = ' '/ BUILT_PRODUCTS_DIR = /{print $$2 "/Horizontal.app"; exit}'

## run: build the app and launch it
run: build
	@app="$$($(MAKE) --no-print-directory app-path)"; \
		echo "==> Launching $$app"; \
		open "$$app"

# The test suite lives in the Swift package (three test targets, in Swift
# Testing but for two AppKit suites still in XCTest), and Xcode does
# not currently surface those targets to the Horizontal scheme — its <Testables>
# list is empty, so Cmd-U runs nothing. Until they are added there (Edit Scheme ▸
# Test ▸ +, which makes Xcode write the correct target references), this runs
# them through SwiftPM's test runner over the very same package Xcode compiles.
# It builds no app and produces no bundle, so it is not a second way to ship.
## test: run the package test suite
test: deps
	swift test

# The headless front ends over the app's model (docs/automation.md): the
# dynamic library the Python package loads and the `horizontal` command line
# tool. Release builds so the Python package prefers them over debug ones.
## native: release build of libHorizontalPy.dylib and the horizontal CLI
# One --product per invocation: SwiftPM keeps only the last one given.
native: deps
	swift build -c release --product HorizontalPy
	swift build -c release --product horizontal

## python: set up python/ (the bindings and the MCP server) with uv
python: native
	cd python && uv sync

## python-test: run the Python package's tests against the release dylib and CLI that `native` builds
python-test: python
	cd python && uv run python -m unittest discover -s tests -v

# The app's sources hold to two rules a formatter can't check: nothing crashes
# on purpose (`try!`, `fatalError`). swift-format is not used: its layout rules
# disagree with the aligned continuation lines the code is written in, in some
# nineteen thousand places, and it cannot lint without them.
## lint: fail if app sources use try! or fatalError
lint:
	@if git grep -nE 'try!|fatalError\(' -- 'Sources/*.swift'; then \
		echo "error: try! and fatalError are not used in Sources/ (throw, or return a failure)"; exit 1; \
	else echo "lint: ok"; fi

## python-lint: ruff over python/ (configured in python/pyproject.toml)
python-lint:
	cd python && uvx ruff check .

# The README's screenshots, light and dark, of the demo project in
# scripts/screenshots/demo; the script's header says what it needs. The Mac
# shots take over the screen for a few minutes and need it unlocked.
## screenshots: retake the screenshots and install them in docs/screenshots
screenshots: deps
	scripts/screenshots.sh --install

# ---------------------------------------------------------------------------
# App Store distribution
#
# `make archive` then `make upload` is exactly what the release workflow runs,
# so a release can be reproduced locally with the same flags. Signing uses
# Xcode's cloud signing: with -allowProvisioningUpdates and an App Store Connect
# API key, Xcode creates and refreshes the distribution certificate and the
# App Store provisioning profiles itself, so no .p12 or .mobileprovision has to
# be stored anywhere.
#
# The API key is passed through XCODE_FLAGS, e.g.
#   make archive upload PLATFORM=macOS \
#     XCODE_FLAGS='-authenticationKeyPath /path/AuthKey.p8 \
#                  -authenticationKeyID ABC123 \
#                  -authenticationKeyIssuerID 1234-...'
PLATFORM       ?= macOS
ARCHIVE_PATH   ?= build/release/Horizontal-$(PLATFORM).xcarchive
EXPORT_PATH    ?= build/release/export-$(PLATFORM)
EXPORT_OPTIONS ?= App/ExportOptions-AppStore.plist

## archive: Release .xcarchive for PLATFORM (macOS or iOS)
archive: deps
	xcodebuild archive \
		-project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-destination 'generic/platform=$(PLATFORM)' \
		-archivePath '$(ARCHIVE_PATH)' \
		-allowProvisioningUpdates \
		$(XCODE_FLAGS)

## upload: export the archive and send it to App Store Connect
upload:
	xcodebuild -exportArchive \
		-archivePath '$(ARCHIVE_PATH)' \
		-exportOptionsPlist '$(EXPORT_OPTIONS)' \
		-exportPath '$(EXPORT_PATH)' \
		-allowProvisioningUpdates \
		$(XCODE_FLAGS)

# Cleans Xcode's products and the SwiftPM directory `make test` uses. It leaves
# build/ alone: that holds release artifacts and archives, not build output.
## clean: remove build products
clean:
	$(XCODEBUILD) -destination '$(DESTINATION)' clean
	rm -rf .build

## help: list targets
help:
	@grep -E '^## ' $(MAKEFILE_LIST) | sed 's/^## /  /'
