SHELL := /bin/bash
HOST := $(shell uname -m)
ARCHS ?= $(HOST)
SWIFTC = xcrun swiftc -swift-version 6 -target $(1)-apple-macosx14.0 -parse-as-library -module-cache-path .build/modules
SOURCES := $(wildcard Sources/*.swift)
BUNDLE ?= Glide.app
CONTENTS := $(BUNDLE)/Contents
INSTALL_DIR ?= $(HOME)/Applications

.PHONY: app install run test package
app: $(CONTENTS)/_CodeSignature/CodeResources
APPS := $(foreach a,$(ARCHS),.build/$(a)/Glide)
HELPERS := $(foreach a,$(ARCHS),.build/$(a)/GlideTraceExpiry)
$(CONTENTS)/_CodeSignature/CodeResources: $(APPS) $(HELPERS) Info.plist LICENSE .build/Glide.icns Makefile
	@mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources $(CONTENTS)/Helpers
	@plutil -lint Info.plist
	@cp Info.plist $(CONTENTS)/
	@cp .build/Glide.icns LICENSE $(CONTENTS)/Resources/
	@xcrun lipo -create $(APPS) -output $(CONTENTS)/MacOS/Glide
	@xcrun lipo -create $(HELPERS) -output $(CONTENTS)/Helpers/GlideTraceExpiry
	@codesign --force --sign - --identifier local.glide.trace-expiry --timestamp=none $(CONTENTS)/Helpers/GlideTraceExpiry
	@codesign --force --sign - --identifier local.glide.pilot --timestamp=none $(BUNDLE)
	@codesign --verify --strict --deep $(BUNDLE)

.build/%/Glide: $(SOURCES) Makefile
	@mkdir -p $(@D)
	$(call SWIFTC,$*) -O $(SOURCES) -o $@

.build/%/GlideTraceExpiry: Sources/TraceFiles.swift Makefile
	@mkdir -p $(@D)
	$(call SWIFTC,$*) -O -D TRACE_EXPIRY $< -o $@

.build/GlideTraceExpiry: .build/$(HOST)/GlideTraceExpiry
	@cp $< $@
	@codesign --force --sign - --identifier local.glide.trace-expiry --timestamp=none $@

package:
	@$(MAKE) BUNDLE=.build/package/Glide.app ARCHS="arm64 x86_64" app
	@ditto -c -k --norsrc --noextattr --noacl --keepParent .build/package/Glide.app .build/Glide-macOS.zip
	@cd .build && shasum -a 256 Glide-macOS.zip > Glide-macOS.zip.sha256
	@echo "Built .build/Glide-macOS.zip for Apple silicon and Intel"

.build/Glide.icns: Icon.swift
	@mkdir -p .build/Glide.iconset
	xcrun swift -module-cache-path .build/modules Icon.swift
	iconutil -c icns .build/Glide.iconset -o $@

run: app
	open ./$(BUNDLE)

install:
	@if test -e "$(INSTALL_DIR)/Glide.app" || test -L "$(INSTALL_DIR)/Glide.app"; then \
		echo "Glide.app already exists in $(INSTALL_DIR). Quit and move that copy before installing an update."; \
		exit 1; \
	fi
	@$(MAKE) BUNDLE=.build/Glide.app app
	@mkdir -p "$(INSTALL_DIR)"
	@mv -n .build/Glide.app "$(INSTALL_DIR)/Glide.app"
	@codesign --verify --strict --deep "$(INSTALL_DIR)/Glide.app"
	@echo "Installed $(INSTALL_DIR)/Glide.app"

test: .build/check .build/Glide.icns .build/GlideTraceExpiry
	@.build/check
.build/check: $(SOURCES) $(wildcard Tests/*.swift) Makefile
	@mkdir -p .build
	$(call SWIFTC,$(HOST)) -D CHECKS $(SOURCES) $(wildcard Tests/*.swift) -o $@
