SHELL := /bin/bash
SWIFTC = xcrun swiftc -swift-version 6 -target $(shell uname -m)-apple-macosx14.0 -parse-as-library -module-cache-path .build/modules
SOURCES := $(wildcard Sources/*.swift)
BUNDLE ?= Glide.app
CONTENTS := $(BUNDLE)/Contents
INSTALL_DIR ?= $(HOME)/Applications

.PHONY: app install run test
app: $(CONTENTS)/_CodeSignature/CodeResources
$(CONTENTS)/_CodeSignature/CodeResources: $(SOURCES) Info.plist .build/Glide.icns .build/GlideTraceExpiry Makefile
	@mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources $(CONTENTS)/Helpers
	@cp .build/GlideTraceExpiry $(CONTENTS)/Helpers/
	$(SWIFTC) -O $(SOURCES) -o .build/Glide
	@plutil -lint Info.plist
	@cp Info.plist $(CONTENTS)/
	@cp .build/Glide.icns $(CONTENTS)/Resources
	@cp .build/Glide $(CONTENTS)/MacOS/
	@codesign --force --sign - --identifier local.glide.pilot --timestamp=none $(BUNDLE)
	@codesign --verify --strict $(BUNDLE)

.build/GlideTraceExpiry: Sources/TraceFiles.swift Makefile
	@mkdir -p .build
	$(SWIFTC) -O -D TRACE_EXPIRY $< -o $@
	@codesign --force --sign - --identifier local.glide.trace-expiry --timestamp=none $@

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
	$(SWIFTC) -D CHECKS $(SOURCES) $(wildcard Tests/*.swift) -o $@
