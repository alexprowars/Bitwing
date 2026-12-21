ifneq ($(wildcard /Applications/Xcode.app/Contents/Developer),)
export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
endif

MIN_MACOS := $(shell plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
TARGET := --triple arm64-apple-macosx$(MIN_MACOS)
# SwiftPM can otherwise report the deployment target as the linked SDK.
LINK_FLAGS = -Xlinker -platform_version -Xlinker macos -Xlinker $(MIN_MACOS) -Xlinker "$$(xcrun --sdk macosx --show-sdk-version)"

.PHONY: app test check engine test-engine dmg release
app:
	swift build $(TARGET) -c release $(LINK_FLAGS)
	bash Scripts/bundle.sh "$$(swift build $(TARGET) -c release --show-bin-path)"

check:
	swift build $(TARGET) $(LINK_FLAGS)

test:
	swift test $(TARGET)

# Separate, on-demand download. Normal SwiftPM development stays offline.
engine:
	bash Scripts/Engine/download.sh
	bash Scripts/Engine/build.sh
	bash Scripts/Engine/package.sh

test-engine: engine
	BITWING_TEST_ENGINE=1 swift test $(TARGET) --filter localEngineEndToEnd

# The distribution build has its own SwiftPM graph, output path and signature.
DIST_TARGET := $(TARGET) --scratch-path .build/distribution/swiftpm -c release
dmg: export BITWING_DISTRIBUTION = 1
dmg: export CODE_SIGN_IDENTITY = -
dmg: engine
	bash Scripts/Release/tools.sh
	swift build $(DIST_TARGET) $(LINK_FLAGS)
	bash Scripts/Release/dmg.sh "$$(swift build $(DIST_TARGET) --show-bin-path)"

# Sign locally. No upload or git operations.
release: dmg
	bash Scripts/Release/appcast.sh
