<p align="center">
  <img src="docs/icon.png" width="128" alt="Home Internet icon">
</p>

<h1 align="center">Home Internet</h1>

<p align="center">
  A small Mac menu bar app that shows your home internet speed, every device on your Wi-Fi,<br>
  and <b>who is using the most right now</b>, read straight from your TP-Link router.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-6-orange?logo=swift" alt="Swift 6">
  <img src="https://img.shields.io/badge/router-read--only-2ea44f" alt="Read-only">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT">
</p>

<p align="center">
  <img src="docs/panel.png" width="380" alt="Home Internet panel: whole-home speed, top user and device list">
  &nbsp;&nbsp;
  <img src="docs/settings.png" width="380" alt="Settings: router address, password, plan speed, open at login">
</p>

<p align="center"><sub>Screenshots use demo data (<code>--demo</code>).</sub></p>

---

## Why

The internet feels slow, a video call is stuttering, and someone in the house is clearly downloading something. Your router already knows who, but its web page is slow and hidden behind a login. Home Internet puts that answer one click away in your menu bar.

## What it shows

- **Whole home now.** Total speed of all devices together, plus how much of your plan it uses (the ring) and a 3-minute graph.
- **This Mac.** Your own download and upload speed, measured on the Mac itself (works even when the router doesn't answer).
- **Using the most.** The device taking the biggest share of traffic right now, and its share in %.
- **Every device.** Ranked by current speed, with its IP address and how much data it used since the router last restarted. Right-click a device to give it a friendly name.
- **Ping and status.** A green dot when the internet is up, with the latency to 1.1.1.1.
- **Router stuck?** Some routers' admin pages freeze while the internet keeps working. The app tells you plainly and retries quietly every 20 seconds instead of hammering the router.

## Safe by design

- **Read-only.** The app only reads status pages. It never changes a router setting.
- **Polite.** It talks to the router only while the panel is open (every 3 seconds), and logs out when you close it, so the router's own web page stays usable. (Most TP-Link routers allow one admin login at a time.)
- **Password in Keychain.** Your router password is stored in the macOS Keychain, never in a file, never logged.
- **No cloud.** Nothing leaves your home network. No analytics.

## Supported routers

Tested on the **TP-Link Archer C20 v5**. It should also work on other TP-Link routers that use the same older web interface: their admin page loads `/cgi/getParm` and `/cgi?...` URLs and the login only asks for a password (common on Archer C20/C50/C2 and many TL-WR models).

Tried it on another model? Please open an issue with the result, working or not.

## Install

Needs macOS 14 or newer and Xcode or the Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/abdulfatiraziz/home-internet.git
cd home-internet
./build.sh
open ~/Applications/"Home Internet.app"
```

`build.sh` builds a release, makes the app icon, signs the app locally (ad-hoc) and installs it to `~/Applications`.

**First run:**

1. Click the house icon in the menu bar.
2. Enter your router's address (usually `192.168.0.1` or `192.168.1.1`), its admin password and your plan speed, then click **Connect**.
3. macOS asks to let Home Internet find devices on your local network. Click **Allow** (the app needs this to reach the router).

The app turns on **Open at login** the first time it runs. You can switch it off with the gear button → Settings, or in System Settings → General → Login Items.

> **After rebuilding,** macOS may ask once whether Home Internet can use its saved Keychain password. That's because a locally signed app gets a new signature on every build. Click **Always Allow**, or enter the password again in Settings.

## Command line

`build.sh` also builds a small read-only CLI, `build/routerctl`:

```bash
export ROUTER_PASSWORD='your-router-password'   # or let it use the one the app saved
build/routerctl status           # devices online and data used since restart
build/routerctl usage 10         # who is using the most over the next 10 seconds
ROUTER_HOST=192.168.1.1 build/routerctl status
```

## How it works

TP-Link's older admin pages talk to the router through a small "cgi" API. Home Internet speaks it the same way the router's own web page does:

1. `POST /cgi/getParm` returns an RSA public key.
2. Logging in sends the password encrypted with that key; the home page then contains a session token.
3. Status is read with "get list" requests (`POST /cgi?5&5...`) for `LAN_HOST_ENTRY` (connected devices) and `STAT_ENTRY` (bytes per device).

Each device's speed is the change in its byte counter between two reads. Whole-home speed is the sum of all devices. (The router's own WAN counter misses a lot of traffic on this model, so the app doesn't use it.) Your Mac's speed comes from the Mac's network interface counters.

All of this lives in `Sources/RouterKit`, which has no UI code. You can reuse it in your own tools.

## Project layout

```
Sources/
  RouterKit/        router client: login, RSA, cgi requests, Keychain storage
  HomeInternet/     the menu bar app (SwiftUI + Swift Charts), logo drawn in code
  routerctl/        read-only command line tool
build.sh            build, icon, sign, install
```

Handy flags for development: `--demo` (fake data, no router needed) and `--preview` (shows the panel in a normal window).

## Limits

- Speeds come from the router's counters, so they update every few seconds, not instantly.
- Devices behind a second router or mesh unit in "router mode" show up as one device.
- "Data since restart" resets when the router restarts.

## License

[MIT](LICENSE)
