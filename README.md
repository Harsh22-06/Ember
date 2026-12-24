# Ember

A native macOS 14.0+ menu bar app for progressive night-mode warmth transitions and wind-down.

## Features

- **Multi-Display Color & Dimming Engine:** Syncs all connected displays via CoreGraphics 256-entry RGB LUTs (`6500K` daylight down to `1600K` deep crimson shift) with smooth 60fps cubic ease-in-out interpolation, a strict **30% minimum brightness safety floor**, sleep/wake & display hot-plug recovery, and automatic ColorSync restoration on quit, pause, `SIGINT`, and `SIGTERM`.
- **Interactive 6 PM – 6 AM Curve Editor:** SwiftUI `Canvas` graph with three draggable control points (`Dusk Start`, `Night Peak`, `Deep Ember`), a pulsing current-time indicator, and a live **Time-Travel Preview** scrubber.
- **Curated Night Presets:** One-click switching between **Campfire**, **Darkroom**, **Late-Night Coder**, and **Wind-Down**.
- **Desk-Lamp Vignette:** Optional borderless, click-through radial warm vignette overlay per screen (capped at 35% edge opacity).
- **App-Aware Auto-Pause:** Automatically fades back to `6500K` when whitelisted apps become active and resumes smoothly when switching away.
- **Procedural Ambient Soundscape:** Zero-asset real-time `AVAudioEngine` synthesis for **Brown Noise**, **Soft Rain**, and **Hearth Crackle** with smooth fade-in/fade-out.

## Requirements

- macOS 14.0+ (Apple Silicon & Intel compatible)
- Swift 5.9+ (Xcode Command Line Tools or Xcode)

## Build, Test & Run

```bash
# Build
swift build

# Run unit tests
swift test

# Build and ad-hoc sign dist/Ember.app
./scripts/bundle.sh

# Launch the menu bar app
open dist/Ember.app
```

## Project Layout

```text
Package.swift
Sources/
  EmberCore/    # Color math, CoreGraphics LUT engine, curves, settings, vignette, app watcher, audio DSP
  Ember/        # MenuBarExtra app, coordinator, theme, interactive curve editor, popover UI
Tests/
  EmberTests/   # XCTest suite for color math, curves, presets, safety floor, and persistence
scripts/
  bundle.sh     # Release build + .app bundle script (LSUIElement = true)
```
