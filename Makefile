SWIFT_SRC := macos/dsi-server.swift
MACOS_BIN := macos/dsi-server
FLATPAK   := linux/RNDS-Stream-aarch64.flatpak

.PHONY: help build run clean linux-install

help:
	@echo "Targets:"
	@echo "  make build          Compile the macOS Swift server ($(MACOS_BIN))"
	@echo "  make run            Build and run the macOS Swift server"
	@echo "  make clean          Remove compiled macOS binary"
	@echo "  make linux-install  Install the ARM64 Linux Flatpak bundle for the current user"

build:
	swiftc -O -swift-version 5 $(SWIFT_SRC) -o $(MACOS_BIN)

run: build
	./$(MACOS_BIN)

clean:
	rm -f $(MACOS_BIN)

linux-install:
	flatpak install --user $(FLATPAK)
