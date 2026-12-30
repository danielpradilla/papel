APP = Papel.app
BIN = $(APP)/Contents/MacOS/Papel
SWIFT = xcrun swiftc -swift-version 5 -target $(shell uname -m)-apple-macosx14.0

$(BIN): $(wildcard *.swift) Info.plist Makefile
	mkdir -p $(@D)
	$(SWIFT) -O -parse-as-library *.swift -o $@
	cp Info.plist $(APP)/Contents/
	codesign --force --sign - $(APP)

.PHONY: check
check: $(BIN)
	codesign --verify --strict $(APP)
	$(SWIFT) Settings.swift Schedule.swift Renderer.swift Tests/main.swift -o .papel-check
	./.papel-check
	rm .papel-check
