import AppKit
import EmberCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var coordinator: EmberCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerSection
            curveSection
            presetPillsRow
            manualOverrideSection
            pauseButtonsRow
            autoPauseSection
            vignetteRow
            soundscapeMiniBar
            footerSection
        }
        .padding(14)
        .frame(width: 344)
        .background(EmberTheme.background.opacity(0.96))
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [EmberTheme.emberOrange, EmberTheme.emberAmber],
                            startPoint: .bottomLeading,
                            endPoint: .topTrailing
                        )
                    )
                    .frame(width: 24, height: 24)
                    .shadow(color: EmberTheme.emberOrange.opacity(coordinator.isEnabled ? 0.55 : 0.0), radius: 7)
                Image(systemName: "flame.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }

            Text("Ember")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(EmberTheme.textPrimary)

            Spacer(minLength: 6)

            Text(coordinator.statusText)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(coordinator.isEnabled ? EmberTheme.emberAmber : EmberTheme.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(EmberTheme.cardElevated)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(coordinator.isEnabled ? EmberTheme.emberOrange.opacity(0.32) : EmberTheme.hairline, lineWidth: 0.75)
                )

            Toggle("", isOn: $coordinator.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .tint(EmberTheme.emberOrange)
        }
    }

    // MARK: - Curve Editor

    private var curveSection: some View {
        CurveView(
            curve: coordinator.curve,
            currentNightHour: coordinator.currentNightHour,
            previewHour: coordinator.previewHour,
            isEnabled: coordinator.isEnabled,
            onUpdatePoint: { role, hour, kelvin in
                coordinator.updateControlPoint(role: role, nightHour: hour, kelvin: kelvin)
            },
            onPreviewChanged: { hour in
                coordinator.setPreviewHour(hour)
            },
            onPreviewEnded: {
                coordinator.clearPreview()
            }
        )
        .emberCard(padding: 10, cornerRadius: 12)
    }

    // MARK: - Preset Pills

    private var presetPillsRow: some View {
        HStack(spacing: 6) {
            ForEach(NightPreset.selectablePresets) { preset in
                let isSelected = coordinator.selectedPreset == preset
                Button {
                    coordinator.selectPreset(preset)
                } label: {
                    Text(preset.pillLabel)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.white : EmberTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(
                                    isSelected
                                        ? AnyShapeStyle(EmberTheme.emberGradient)
                                        : AnyShapeStyle(EmberTheme.card)
                                )
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(isSelected ? Color.clear : EmberTheme.hairline, lineWidth: 1)
                        )
                        .shadow(color: isSelected ? EmberTheme.emberOrange.opacity(0.35) : .clear, radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .help(preset.summary)
            }
        }
    }

    // MARK: - Manual Override Slider

    private var manualOverrideSection: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Warmth Override")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(EmberTheme.textPrimary)

                if coordinator.manualOverrideKelvin != nil {
                    Button {
                        coordinator.clearManualOverride()
                    } label: {
                        Text("Schedule")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(EmberTheme.emberAmber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(EmberTheme.emberOrange.opacity(0.16))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Text("\(Int(coordinator.sliderKelvin.rounded()))K")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(EmberTheme.textSecondary)
            }

            // Inverted mapping so dragging right increases warmth (6500K -> 1600K)
            Slider(
                value: Binding(
                    get: { ColorMath.warmthFraction(for: coordinator.sliderKelvin) },
                    set: { frac in
                        coordinator.setManualOverride(kelvin: ColorMath.kelvin(forWarmthFraction: frac))
                    }
                ),
                in: 0.0...1.0
            )
            .tint(EmberTheme.emberOrange)
            .controlSize(.small)
            .disabled(!coordinator.isEnabled)
        }
        .emberCard(padding: 10, cornerRadius: 11)
    }

    // MARK: - Pause Controls

    private var pauseButtonsRow: some View {
        HStack(spacing: 8) {
            pauseButton(
                title: coordinator.isPauseOneHourActive ? "Resume" : "Pause 1h",
                icon: coordinator.isPauseOneHourActive ? "play.fill" : "clock",
                isActive: coordinator.isPauseOneHourActive
            ) {
                coordinator.pauseForOneHour()
            }

            pauseButton(
                title: coordinator.isPauseUntilTomorrowActive ? "Resume" : "Until Tomorrow",
                icon: coordinator.isPauseUntilTomorrowActive ? "play.fill" : "sunrise.fill",
                isActive: coordinator.isPauseUntilTomorrowActive
            ) {
                coordinator.pauseUntilTomorrow()
            }
        }
    }

    private func pauseButton(title: String, icon: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(isActive ? EmberTheme.emberAmber : EmberTheme.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isActive ? EmberTheme.emberOrange.opacity(0.16) : EmberTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isActive ? EmberTheme.emberOrange.opacity(0.45) : EmberTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.isEnabled)
    }

    // MARK: - App-Aware Auto-Pause

    private var autoPauseSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                if let icon = coordinator.appWatcher.frontmostApp?.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 20, height: 20)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 14))
                        .foregroundStyle(EmberTheme.textMuted)
                        .frame(width: 20, height: 20)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(
                        coordinator.appWatcher.frontmostApp.map { "Auto-pause for \($0.name)" }
                            ?? "App-aware auto-pause"
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(EmberTheme.textPrimary)
                    .lineLimit(1)
                    Text(coordinator.appWatcher.isCurrentAppPaused ? "Smoothly fades to 6500K" : "Active app follows schedule")
                        .font(.system(size: 9.5))
                        .foregroundStyle(EmberTheme.textMuted)
                }

                Spacer()

                Toggle(
                    "",
                    isOn: Binding(
                        get: { coordinator.appWatcher.isCurrentAppPaused },
                        set: { _ in coordinator.appWatcher.togglePauseForCurrentApp() }
                    )
                )
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
                .tint(EmberTheme.emberOrange)
                .disabled(coordinator.appWatcher.frontmostApp == nil)
            }

            if !coordinator.appWatcher.pausedApps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(coordinator.appWatcher.pausedApps) { entry in
                            HStack(spacing: 4) {
                                Text(entry.displayName)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(EmberTheme.textSecondary)
                                Button {
                                    coordinator.appWatcher.removePausedApp(bundleIdentifier: entry.bundleIdentifier)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(EmberTheme.textMuted)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(EmberTheme.cardElevated)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(EmberTheme.hairline, lineWidth: 0.75)
                            )
                        }
                    }
                }
            }
        }
        .emberCard(padding: 9, cornerRadius: 11)
    }

    // MARK: - Desk-Lamp Vignette

    private var vignetteRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "lamp.desk.fill")
                .font(.system(size: 12))
                .foregroundStyle(coordinator.vignetteEnabled ? EmberTheme.emberAmber : EmberTheme.textMuted)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text("Desk-Lamp Vignette")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(EmberTheme.textPrimary)
                Text(
                    coordinator.vignetteEnabled
                        ? "Active edge shade: \(coordinator.vignetteOpacityPercent)% (max 35%)"
                        : "Warm edge falloff scaled with night warmth"
                )
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(EmberTheme.textMuted)
            }

            Spacer()

            Toggle("", isOn: $coordinator.vignetteEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
                .tint(EmberTheme.emberOrange)
        }
        .emberCard(padding: 9, cornerRadius: 11)
    }

    // MARK: - Ambient Soundscape Mini-Bar

    private var soundscapeMiniBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    coordinator.soundscapeEngine.toggle()
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                coordinator.soundscapeEngine.isPlaying
                                    ? AnyShapeStyle(EmberTheme.emberGradient)
                                    : AnyShapeStyle(EmberTheme.cardElevated)
                            )
                            .frame(width: 26, height: 26)
                        Image(systemName: coordinator.soundscapeEngine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(coordinator.soundscapeEngine.isPlaying ? .white : EmberTheme.textPrimary)
                            .offset(x: coordinator.soundscapeEngine.isPlaying ? 0 : 0.7)
                    }
                    .shadow(color: coordinator.soundscapeEngine.isPlaying ? EmberTheme.emberOrange.opacity(0.4) : .clear, radius: 5)
                }
                .buttonStyle(.plain)

                HStack(spacing: 4) {
                    ForEach(SoundscapeMode.allCases) { mode in
                        let isSelected = coordinator.soundscapeEngine.mode == mode
                        Button {
                            coordinator.soundscapeEngine.mode = mode
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: mode.symbolName)
                                    .font(.system(size: 9))
                                Text(mode.label)
                                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                            }
                            .foregroundStyle(isSelected ? EmberTheme.textPrimary : EmberTheme.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? EmberTheme.cardElevated : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(isSelected ? EmberTheme.hairlineStrong : Color.clear, lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(EmberTheme.textMuted)
                Slider(
                    value: Binding(
                        get: { coordinator.soundscapeEngine.volume },
                        set: { coordinator.soundscapeEngine.volume = $0 }
                    ),
                    in: 0.0...1.0
                )
                    .tint(EmberTheme.emberAmber)
                    .controlSize(.mini)
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(EmberTheme.textMuted)
            }
        }
        .emberCard(padding: 9, cornerRadius: 11)
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { coordinator.launchAtLogin },
                    set: { coordinator.setLaunchAtLogin($0) }
                )
            ) {
                Text("Launch at Login")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(EmberTheme.textSecondary)
            }
            .toggleStyle(.checkbox)
            .controlSize(.mini)

            Spacer()

            Button("Reset") {
                coordinator.resetDefaults()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(EmberTheme.textMuted)

            Text("·")
                .foregroundStyle(EmberTheme.textMuted)

            Button("Quit") {
                coordinator.shutdown()
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(EmberTheme.textSecondary)
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }
}
