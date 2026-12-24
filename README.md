# Ember

Progressive night-mode warmth and wind-down for your Mac's menu bar.

**macOS 14.0+** · **Apple Silicon (release)** & **Intel (source)** · **SwiftUI + CoreGraphics**

[**Download Latest Release**](https://github.com/Harsh22-06/Ember/releases/latest)

---

Ember replaces Night Shift's single flat tint with a smooth evening-to-late-night curve across all connected displays—easing from crisp daylight (`6500K`) down to deep crimson red-shift (`1600K`) while keeping late nights calm and readable.

## Highlights

- **Multi-display 60fps color engine** — Syncs built-in and external monitors via CoreGraphics LUTs, enforces a 30% minimum brightness safety floor, and restores ColorSync cleanly on quit, pause, sleep, or signals.
- **Interactive 6 PM – 6 AM curve** — Drag `Dusk Start`, `Night Peak`, and `Deep Ember` points directly on the graph, or scrub the timeline for live **Time-Travel Preview**.
- **Four curated presets** — One-click switching tailored to how you spend your night.
- **Desk-Lamp Vignette** — Optional click-through warm edge shading (capped at 35% opacity) that deepens with the night.
- **App-aware auto-pause** — Fades back to `6500K` for whitelisted apps (video, games, design) and glides back when you switch away.
- **Procedural ambient audio** — Zero-asset `AVAudioEngine` soundscapes: *Brown Noise*, *Soft Rain*, and *Hearth Crackle*.

## Presets

| Preset | Deepest Temp | Vibe |
| :--- | :--- | :--- |
| **Campfire** | `2400K` | Balanced, gradual amber warmth |
| **Darkroom** | `1600K` | Zero-blue deep crimson shift past midnight |
| **Late-Night Coder** | `3200K` | Gentle warmth with zero dimming for crisp syntax |
| **Wind-Down** | `2000K` | Deep warmth paired with progressive late-night dimming |

## Install

1. Download **`Ember-1.0.0-macOS-arm64.zip`** from [Releases](https://github.com/Harsh22-06/Ember/releases/latest).
2. Unzip and move **`Ember.app`** to `/Applications`.
3. Launch Ember—look for the flame icon in your menu bar.

> **First launch (Gatekeeper):** `Ember.app` is ad-hoc signed rather than notarized with an Apple Developer ID. If macOS blocks the first launch, right-click **`Ember.app`** → **Open**, or run:
> ```bash
> xattr -cr /Applications/Ember.app
> ```

## Build from Source

Requires macOS 14.0+ and Swift 5.9+.

```bash
swift test
./scripts/bundle.sh
open dist/Ember.app
```
