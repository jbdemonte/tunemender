APP_NAME = TuneMender
VERSION = 0.1
OUTPUT_DIR = output
VOLUME_NAME = TuneMender

.PHONY: build test release dmg clean ffmpeg

# The application for this Mac, in build/, tied to Homebrew's TagLib.
build:
	@./scripts/build-app.sh

ffmpeg:
	@./scripts/build-ffmpeg.sh

test:
	swift test

# One build, three files named after the version: a zip (ditto keeps the bundle and its signature
# intact), a DMG to install by hand, and the complete source of the free software inside it, to publish
# with them (scripts/third-party-sources.sh). TagLib and ffmpeg are built by the project for macOS 14
# and embedded, so the application runs on a Mac without Homebrew.
# The build number is the commit count of the checkout.
# The application is signed ad hoc, not notarized: on another Mac, macOS blocks its first opening
# until the user allows it in System Settings > Privacy & Security.
release:
	@command -v create-dmg >/dev/null || { echo "❌ create-dmg missing: brew install create-dmg" >&2; exit 1; }
	@set -eu; \
	if [ "$$(git rev-parse --is-shallow-repository)" != false ]; then \
		echo "❌ Use a full Git checkout: the build number is the commit count." >&2; exit 1; \
	fi; \
	number=$$(git rev-list --count HEAD); \
	id=$$(git describe --always --abbrev=9) || id=unknown; \
	echo "Build $$number ($$id)"; \
	rm -rf "$(OUTPUT_DIR)"; mkdir -p "$(OUTPUT_DIR)"; \
	OUT="$(OUTPUT_DIR)" VERSION="$(VERSION)" BUILD="$$number" STANDALONE=1 ./scripts/build-app.sh >/dev/null; \
	ditto -c -k --keepParent "$(OUTPUT_DIR)/$(APP_NAME).app" "$(OUTPUT_DIR)/$(APP_NAME)-$(VERSION).zip"; \
	stage=$$(mktemp -d); trap 'rm -rf "$$stage"' EXIT; \
	cp -a "$(OUTPUT_DIR)/$(APP_NAME).app" "$$stage/"; \
	create-dmg \
		--volname "$(VOLUME_NAME)" \
		--volicon assets/AppIcon.icns \
		--window-pos 200 120 \
		--window-size 660 400 \
		--icon-size 100 \
		--icon "$(APP_NAME).app" 170 190 \
		--app-drop-link 490 190 \
		--hide-extension "$(APP_NAME).app" \
		--no-internet-enable \
		"$(OUTPUT_DIR)/$(APP_NAME)-$(VERSION).dmg" "$$stage"; \
	./scripts/third-party-sources.sh "$(OUTPUT_DIR)/$(APP_NAME)-$(VERSION)-third-party-sources.zip" >/dev/null; \
	echo "Release: $(OUTPUT_DIR)/$(APP_NAME)-$(VERSION).zip, .dmg and -third-party-sources.zip"

# The DMG is built by make release, next to the zip, from the same build.
dmg: release

clean:
	rm -rf .build build "$(OUTPUT_DIR)"

# Optional distribution tasks. No target publishes anything.
.PHONY: developer-id test-updates appcast
developer-id:
	@OUTPUT_DIR="$(OUTPUT_DIR)" VERSION="$(VERSION)" ./scripts/distribute.sh

test-updates:
	@python3 -B scripts/test-updates.py

# Run after publishing the archive and companion sources, with a key file
# outside the checkout. The signed XML remains local for manual release.
appcast:
	@set -eu; \
	: "$${UPDATE_PRIVATE_KEY_FILE:?}" "$${RELEASE_TAG:?}" "$${RELEASE_NOTES:?}" "$${PREVIOUS_BUILD:?}"; \
	sparkle=$$(./scripts/prepare-sparkle.sh); \
	python3 -B scripts/updates.py appcast --tool "$$sparkle/bin/sign_update" \
	    --key "$$UPDATE_PRIVATE_KEY_FILE" --tag "$$RELEASE_TAG" --notes "$$RELEASE_NOTES" \
	    --archive "$(OUTPUT_DIR)/TuneMender-$(VERSION).zip" \
	    --sources "$(OUTPUT_DIR)/TuneMender-$(VERSION)-third-party-sources.zip" \
	    --output "$(OUTPUT_DIR)/appcast.xml" --previous-build "$$PREVIOUS_BUILD"
