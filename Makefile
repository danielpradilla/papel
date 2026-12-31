APP = Papel.app
BIN = $(APP)/Contents/MacOS/Papel
SWIFT = xcrun swiftc -swift-version 5
TARGET = -target $(shell uname -m)-apple-macosx14.0

$(BIN): $(wildcard *.swift) Info.plist Papel.icns Makefile
	mkdir -p $(@D) $(APP)/Contents/Resources
	$(SWIFT) $(TARGET) -O -parse-as-library *.swift -o $@
	cp Info.plist $(APP)/Contents/
	cp Papel.icns $(APP)/Contents/Resources/
	codesign --force --sign - $(APP)

Papel.icns: Papel.png Makefile
	@set -eu; \
	tmp=$$(mktemp -d); \
	trap 'rm -rf "$$tmp"' EXIT; \
	icons="$$tmp/Papel.iconset"; mkdir "$$icons"; \
	for size in 16 32 128 256 512; do \
		name="$$icons/icon_$${size}x$$size"; \
		sips -Z "$$size" "$<" --out "$$name.png" >/dev/null; \
		sips -Z $$((size * 2)) "$<" --out "$$name@2x.png" >/dev/null; \
	done; \
	iconutil -c icns "$$icons" -o "$@"

.PHONY: check
check: $(BIN)
	codesign --verify --strict $(APP)
	$(SWIFT) $(TARGET) Settings.swift Schedule.swift Renderer.swift Tests/main.swift -o .papel-check
	./.papel-check
	rm .papel-check

.PHONY: dmg
dmg: Papel.icns
	@set -eu; \
	tmp=$$(mktemp -d); \
	trap 'rm -rf "$$tmp"' EXIT; \
	mkdir -p "$$tmp/image/$(dir $(BIN))" "$$tmp/image/$(APP)/Contents/Resources"; \
	cp Papel.icns "$$tmp/image/$(APP)/Contents/Resources/"; \
	for arch in arm64 x86_64; do \
		$(SWIFT) -target "$$arch-apple-macosx14.0" -O -parse-as-library *.swift -o "$$tmp/$$arch"; \
	done; \
	xcrun lipo -create "$$tmp/arm64" "$$tmp/x86_64" -output "$$tmp/image/$(BIN)"; \
	cp Info.plist "$$tmp/image/$(APP)/Contents/"; \
	codesign --force --sign - "$$tmp/image/$(APP)"; \
	codesign --verify --strict --all-architectures "$$tmp/image/$(APP)"; \
	ln -s /Applications "$$tmp/image/Applications"; \
	hdiutil create -srcfolder "$$tmp/image" -volname Papel -fs HFS+ -format UDZO -ov Papel.dmg
