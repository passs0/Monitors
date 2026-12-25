<p align="center">
  <img src="assets/icon_mac.png" width="160" height="160" alt="Monitors Icon" />
</p>

<h1 align="center">Monitors</h1>

<p align="center">
  Native macOS display utility for brightness, monitor controls, keep-awake, virtual screens, and picture-in-picture.
</p>

<p align="center">
  <a href="https://github.com/passs0/monitors/releases/latest"><img src="https://img.shields.io/github/v/release/passs0/monitors?label=Latest%20Release&color=007AFF" alt="Latest Release" /></a>
  <img src="https://img.shields.io/badge/macOS-15.0%2B%20%7C%20Apple%20Silicon-black?logo=apple" alt="macOS 15.0+" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="assets/preview.png" width="680" alt="Monitors" />
</p>

---

## What it does

- **Unified Brightness, Volume & Input Switching:** Control built-in and external display brightness, hardware monitor volume and mute, software dimming, and DDC/CI input sources (HDMI 1/2, DisplayPort 1/2, USB-C) from the menu bar or main window.
- **Resolution, Rotation & Arrangement:** Switch HiDPI and refresh-rate modes (including notch and no-notch options), rotate external monitors (0°, 90°, 180°, 270°), disconnect or reconnect external displays in software, snap layouts on a drag-and-drop canvas, and protect saved configurations across wake or reconnect.
- **Virtual Screens & External Subpixel HiDPI:** Create custom HiDPI virtual displays for headless setups, Sidecar, or streaming, or mirror a 2× Retina virtual screen onto standard external monitors for sharper subpixel HiDPI scaling.
- **Ambient & Sunrise–Sunset Sync:** Match external DDC/CI monitor brightness to your Mac's ambient light sensor, built-in display, or local sunrise–sunset schedule (automatic location or custom times) while preserving per-monitor manual offsets.
- **Automatic Dark & Light Mode:** Switch system appearance from ambient light using hysteresis and a sustain delay to prevent flicker.
- **Keep Awake & Closed-Display Mode:** Prevent display sleep and screensavers while open, or keep your Mac running with the lid closed and automatically restore normal sleep when stopped, when a timer expires, or when a watched app or process exits.
- **Picture-in-Picture & 3D LUTs:** Stream any display or window into a floating PiP window with real-time brightness, contrast, saturation, sharpness, and imported `.cube` 3D LUTs.
- **XDR / EDR Boost & Color Profiles:** Unlock extra peak brightness headroom on compatible Apple XDR and Mini-LED displays and switch ColorSync profiles per monitor.
- **Hotkeys, OSD & Apple Shortcuts:** Adjust external brightness (`⌥⌘↑` / `⌥⌘↓`, or `F1` / `F2` on external monitors with Accessibility permission) and DDC volume (`⌥⌘→` / `⌥⌘←`) with a Liquid Glass or classic HUD, or automate displays and Keep Awake from Apple Shortcuts.

## How it compares

| | Monitors | BetterDisplay | MonitorControl | Lunar |
|---|---|---|---|---|
| Price | Free | Free / Pro | Free | Free / Pro |
| Open source | Yes | No | Yes | Partly |
| DDC brightness and volume | Yes | Yes | Yes | Yes |
| Ambient-light auto brightness | Yes | No | No | Yes |
| Auto dark / light mode | Yes | No | No | No |
| Virtual HiDPI screens | Yes | Yes | No | No |
| PiP streaming with LUTs | Yes | Partly | No | No |
| Display arrangement | Yes | Yes | No | No |

**Where Monitors falls short:**
- No per-app or scheduled display profiles.
- No EDID overrides.
- Smaller community than BetterDisplay or MonitorControl.

## Install

Download **`monitors-v1.3.0.dmg`** from [Releases](https://github.com/passs0/monitors/releases/latest) and drag `Monitors.app` to `/Applications`.

Or build from source:
```zsh
git clone https://github.com/passs0/monitors.git && cd monitors
./scripts/build_app.sh
```

## Credits

- Virtual screen workflow inspired by [DeskPad](https://github.com/Stengo/DeskPad) by Stengo.
- Auto-appearance ambient light logic inspired by [DarkModeBuddy](https://github.com/insidegui/DarkModeBuddy) by Guilherme Rambo.
- Built with [Google Antigravity](https://antigravity.google) — 100% AI-written code and UI, steered and tested by hand.

## License

[MIT](LICENSE)
