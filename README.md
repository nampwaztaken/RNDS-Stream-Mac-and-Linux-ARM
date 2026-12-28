# RNDS-Stream (macOS Swift & ARM64 Linux)

Stream a desktop window over your local network to a **Nintendo DSi** using the **RubyNDS / RNDS-Stream** protocol.

This repository packages:
- A native **macOS Swift server** (`macos/dsi-server.swift`) built on `ScreenCaptureKit` and `CoreGraphics`
- A prebuilt **ARM64 Linux Flatpak** (`linux/RNDS-Stream-aarch64.flatpak`)
- The **Nintendo DSi / NDS client ROM** (`nds/RNDS-Stream.nds`)

Credit to **gavff64** for the original RubyNDS / RNDS-Stream protocol and Linux server (MIT License).

---

## Repository Contents

| Path | Description | SHA-256 |
| --- | --- | --- |
| `macos/dsi-server.swift` | Standalone Swift server for macOS (Apple Silicon & Intel) | — |
| `linux/RNDS-Stream-aarch64.flatpak` | Prebuilt `aarch64` (ARM64) Flatpak bundle for Linux | `fa63f22aa0b07d191f141adb2248c7caa74c88b20d109f9e9dbcd08c25178b63` |
| `nds/RNDS-Stream.nds` | DSi-enhanced homebrew client ROM | `589b0ba794d4abc29e462c9b4c0efda71d6930744c5ade6fd775d8c914d38809` |
| `Makefile` | Convenience commands for building, running, and installing | — |

---

## Quick Start

### 1. Set Up the Nintendo DSi Client

1. Copy `nds/RNDS-Stream.nds` to your DSi SD card (e.g., for **TWiLight Menu++**, place it in `_nds/` or your ROMs folder) or flashcart.
2. Make sure your DSi is connected to the **same local Wi-Fi network** as your Mac or ARM64 Linux host.
   - Note: Standard DS Wi-Fi only supports **Open** or **WEP** networks; **DSi-enhanced** mode supports **WPA/WPA2** if configured in DSi System Settings.
3. Find your host machine's local IP address (see platform sections below) — the server listens on **TCP port `8080`**.

---

### 2. macOS Server Setup (Swift)

#### Requirements
- macOS with `ScreenCaptureKit` support (macOS 12.3+; macOS 13+ recommended)
- Xcode Command Line Tools (`swiftc`):
  ```bash
  xcode-select --install
  ```

#### Build & Run
Using `make`:
```bash
make run
```

Or directly with `swiftc`:
```bash
swiftc -O -swift-version 5 macos/dsi-server.swift -o macos/dsi-server
./macos/dsi-server
```

#### Required Permissions
On first run, macOS will prompt you for two permissions. Enable your terminal app (e.g., Terminal, iTerm2, Ghostty) under:

- **System Settings → Privacy & Security → Accessibility** (for keyboard & mouse input injection)
- **System Settings → Privacy & Security → Screen & System Audio Recording** (for capturing the target window)

After toggling them on, **quit and reopen your terminal**, then run `./macos/dsi-server` again.

#### Find Your Mac's Local IP
```bash
ipconfig getifaddr en0
```
If you're using Ethernet or a different interface, check `System Settings → Network` or run `ipconfig getifaddr en1`.

When the server starts, you'll see:
```text
Waiting for the DS...
```
Connect from the DSi to `<YOUR_MAC_IP>:8080`, select a window from the list, and press `Control + C` in the terminal to stop streaming.

#### Configuration
You can tweak these constants at the top of `macos/dsi-server.swift` and rebuild:

| Constant | Default | Notes |
| --- | --- | --- |
| `width`, `height` | `205`, `154` | **Do not change** — the DSi client expects this exact resolution |
| `quality` | `0.65` | JPEG quality (`0.3` = faster/blurrier, `0.8` = sharper/slower) |
| `mouseSpeed` | `2` | Touch/pointer movement multiplier |

---

### 3. ARM64 Linux Server Setup (Flatpak)

#### Requirements
- An `aarch64` (ARM64) Linux system (e.g., Raspberry Pi, Apple Silicon Linux VM, ARM64 laptop/SBC)
- `flatpak` installed:
  ```bash
  # Debian / Ubuntu / Raspberry Pi OS
  sudo apt install flatpak

  # Fedora
  sudo dnf install flatpak

  # Arch Linux
  sudo pacman -S flatpak
  ```

#### Install
```bash
make linux-install
```
Or directly:
```bash
flatpak install --user linux/RNDS-Stream-aarch64.flatpak
```

#### Find Your Linux Host's Local IP
```bash
hostname -I
```

#### Firewall (Optional)
If your firewall blocks incoming local connections, allow TCP port `8080`:
```bash
# UFW (Ubuntu / Debian)
sudo ufw allow 8080/tcp

# firewalld (Fedora)
sudo firewall-cmd --add-port=8080/tcp --permanent && sudo firewall-cmd --reload
```

#### Run
Launch **RNDS-Stream** from your application menu or run it via `flatpak list --app` to check its app ID and start it with:
```bash
flatpak run <APP_ID>
```
> **Note:** On Wayland desktops, window capture typically works best with **X11 / XWayland** windows depending on the Flatpak permissions granted by your desktop environment.

---

## DSi → Host Controls (macOS Server)

| DSi Input | Host Action |
| --- | --- |
| D-Pad Up / Down / Left / Right | `W` / `S` / `A` / `D` |
| `A` | `Space` |
| `B` | `Left Shift` |
| `X` | `E` |
| `Y` | `Left Control` |
| `Start` | `Escape` |
| `Select` | `Tab` |
| `L` | Left Mouse Button |
| `R` | Right Mouse Button |
| Touch / Pointer (`dx, dy`) | Mouse move / drag |

Key codes can be customized in the `keys` array in `macos/dsi-server.swift`.

---

## Protocol Overview

The server listens on **TCP `0.0.0.0:8080`** and serves one client at a time:

1. Client connects and sends an HTTP-style request (headers ending with a blank line).
2. Server responds with an `HTTP/1.1 200 OK` header followed by:
   ```text
   <window_count>\n
   <App Name>: <Window Title>\n
   ...
   ```
3. Client sends `play <index>\n` to choose a window.
4. Loop until disconnect:
   - Client sends `<buttons_bitmask>,<dx>,<dy>\n`.
   - Server applies input state and responds with a raw `205×154` JPEG frame (EXIF/ICC `0xE1`/`0xE2` segments stripped).

---

## Troubleshooting

- **`Port 8080 is already in use.`**
  Another instance of the server (or another app) is bound to port `8080`. Stop it or find it with:
  ```bash
  lsof -i :8080
  ```
- **Permissions message on macOS**
  Ensure both **Accessibility** and **Screen & System Audio Recording** are enabled for your terminal app, then fully quit (`Cmd + Q`) and reopen it.
- **DSi can't connect**
  - Verify both devices are on the same subnet (no guest network / AP client isolation).
  - Check that macOS / Linux firewall allows incoming TCP on port `8080`.
  - Confirm you entered the right LAN IP address.
- **Target window doesn't appear in the list (macOS)**
  The server filters to normal-layer windows larger than `200×150` with a non-empty title. Make sure the window is open and not hidden/minimized.

---

## Known Limitations

- No audio streaming.
- Single connected client at a time.
- Unencrypted local-network protocol — only run on a trusted LAN.
- Resolution is fixed at `205×154` to match the DSi client.

---

## License

MIT License — see [LICENSE](LICENSE).
