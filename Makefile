APP = Papel.app
BIN = $(APP)/Contents/MacOS/Papel
SWIFT = xcrun swiftc -swift-version 5
TARGET = -target $(shell uname -m)-apple-macosx14.0

$(BIN): $(wildcard *.swift) Info.plist Makefile
	mkdir -p $(@D)
	$(SWIFT) $(TARGET) -O -parse-as-library *.swift -o $@
	cp Info.plist $(APP)/Contents/
	codesign --force --sign - $(APP)

.PHONY: check
check: $(BIN)
	codesign --verify --strict $(APP)
	$(SWIFT) $(TARGET) Settings.swift Schedule.swift Renderer.swift Tests/main.swift -o .papel-check
	./.papel-check
	rm .papel-check

.PHONY: dmg
dmg:
	@set -eu; \
	tmp=$$(mktemp -d); \
	trap 'rm -rf "$$tmp"' EXIT; \
	mkdir -p "$$tmp/image/$(dir $(BIN))"; \
	for arch in arm64 x86_64; do \
		$(SWIFT) -target "$$arch-apple-macosx14.0" -O -parse-as-library *.swift -o "$$tmp/$$arch"; \
	done; \
	xcrun lipo -create "$$tmp/arm64" "$$tmp/x86_64" -output "$$tmp/image/$(BIN)"; \
	cp Info.plist "$$tmp/image/$(APP)/Contents/"; \
	codesign --force --sign - "$$tmp/image/$(APP)"; \
	codesign --verify --strict --all-architectures "$$tmp/image/$(APP)"; \
	ln -s /Applications "$$tmp/image/Applications"; \
	hdiutil create -srcfolder "$$tmp/image" -volname Papel -fs HFS+ -format UDZO -ov Papel.dmg
