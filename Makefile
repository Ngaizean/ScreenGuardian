APP     = ScreenGuardian
BUNDLE  = $(APP).app
BUILD   = build
SRC     = Sources
RES     = Resources
RELEASE = release

ARCH   := $(shell uname -m)
SDK    := $(shell xcrun --show-sdk-path)
SOURCES := $(shell find $(SRC) -name '*.swift')

.PHONY: all clean run install uninstall dmg package verify

all: $(BUILD)/$(BUNDLE)

$(BUILD)/$(BUNDLE): $(SOURCES) $(RES)/Info.plist
	@mkdir -p $(BUILD)/$(BUNDLE)/Contents/MacOS
	@mkdir -p $(BUILD)/$(BUNDLE)/Contents/Resources
	swiftc \
		-target $(ARCH)-apple-macosx13.0 \
		-sdk $(SDK) \
		-O \
		-module-name ScreenGuardian \
		-framework Cocoa \
		-framework Carbon \
		-framework IOKit \
		-framework Security \
		-framework UserNotifications \
		-framework CoreGraphics \
		-o $(BUILD)/$(BUNDLE)/Contents/MacOS/$(APP) \
		$(SOURCES)
	cp $(RES)/Info.plist $(BUILD)/$(BUNDLE)/Contents/
	@echo "Build complete: $(BUILD)/$(BUNDLE)"

clean:
	rm -rf $(BUILD) $(RELEASE)

run: all
	open $(BUILD)/$(BUNDLE)

install: all
	cp -R $(BUILD)/$(BUNDLE) /Applications/
	@echo "Installed to /Applications/$(BUNDLE)"

uninstall:
	rm -rf /Applications/$(BUNDLE)
	@echo "Uninstalled"

package: all
	@echo "Creating DMG..."
	@mkdir -p $(RELEASE)
	@rm -f $(RELEASE)/$(APP).dmg
	@hdiutil create -volname "$(APP)" -srcfolder $(BUILD)/$(BUNDLE) -ov -format UDRW $(RELEASE)/$(APP).dmg >/dev/null 2>&1
	@echo "DMG created: $(RELEASE)/$(APP).dmg"
	@open $(RELEASE)

dmg:
	@bash scripts/package.sh --skip-sign

release:
	@bash scripts/package.sh

verify:
	@bash scripts/verify.sh
