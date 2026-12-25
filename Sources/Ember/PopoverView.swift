import AppKit
import EmberCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var coordinator: EmberCoordinator
    @State private var isInspectorExpanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            headerSection
            curveSection
            presetSegmentedBar
            adaptiveLightSection
            manualOverrideSection
            pauseButtonsRow
            autoPauseSection
            vignetteRow
            soundscapeMiniBar
            footerSection
        }
        .padding(14)
        .frame(width: 352)
        .background(EmberTheme.background.opacity(0.96))
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [EmberTheme.emberOrange, EmberTheme.emberAmber],
                            startPoint: .bottomLeading,
                            endPoint: .topTrailing
                        )
                    )
                    .frame(width: 22, height: 22)
                Image(systemName: "flame.fill")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white)
            }

            Text("Ember")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(EmberTheme.textPrimary)

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Circle()
                    .fill(coordinator.isEnabled ? EmberTheme.emberOrange : EmberTheme.textMuted)
                    .frame(width: 5, height: 5)
                Text(coordinator.statusText)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(coordinator.isEnabled ? EmberTheme.emberAmber : EmberTheme.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(EmberTheme.cardElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(
                        coordinator.isEnabled ? EmberTheme.emberOrange.opacity(0.28) : EmberTheme.hairline,
                        lineWidth: 0.75
                    )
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
        .emberCard(padding: 9, cornerRadius: 9)
    }

    // MARK: - Preset Segmented Bar

    private var presetSegmentedBar: some View {
        HStack(spacing: 3) {
            ForEach(NightPreset.selectablePresets) { preset in
                let isSelected = coordinator.selectedPreset == preset
                Button {
                    coordinator.selectPreset(preset)
                } label: {
                    Text(preset.pillLabel)
                        .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? EmberTheme.textPrimary : EmberTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isSelected ? EmberTheme.cardElevated : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(
                                    isSelected ? EmberTheme.emberOrange.opacity(0.55) : Color.clear,
                                    lineWidth: 1
                                )
                        )
                }
                .buttonStyle(.plain)
                .help(preset.summary)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(EmberTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(EmberTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: - Adaptive Ambient Light & Signal Inspector

    private var adaptiveLightSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "light.beacon.max")
                    .font(.system(size: 11.5))
                    .foregroundStyle(coordinator.adaptiveModeEnabled ? EmberTheme.emberAmber : EmberTheme.textMuted)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Adaptive Light")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(EmberTheme.textPrimary)
                    Text(coordinator.sensorStatusNote ?? (coordinator.adaptiveModeEnabled ? "Fuses room lux with circadian curve" : "Pure time-of-day schedule"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(EmberTheme.textMuted)
                        .lineLimit(1)
                }

                Spacer()

                Toggle("", isOn: $coordinator.adaptiveModeEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                    .tint(EmberTheme.emberOrange)
                    .disabled(!coordinator.isEnabled)
            }

            if coordinator.adaptiveModeEnabled {
                HStack(spacing: 3) {
                    ForEach(AdaptiveStrength.activeStrengths) { strength in
                        let isSelected = coordinator.adaptiveStrength == strength
                        Button {
                            coordinator.adaptiveStrength = strength
                        } label: {
                            Text(strength.label)
                                .font(.system(size: 9.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? EmberTheme.textPrimary : EmberTheme.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(isSelected ? EmberTheme.cardElevated : Color.clear)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? EmberTheme.hairlineStrong : Color.clear,
                                            lineWidth: 0.75
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!coordinator.isEnabled)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.black.opacity(0.24))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(EmberTheme.hairline, lineWidth: 0.75)
                )
            }

            Divider()
                .overlay(EmberTheme.hairline)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isInspectorExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isInspectorExpanded ? EmberTheme.emberAmber : EmberTheme.textMuted)
                    Text("Signal Inspector")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isInspectorExpanded ? EmberTheme.textPrimary : EmberTheme.textSecondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(EmberTheme.textMuted)
                        .rotationEffect(.degrees(isInspectorExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isInspectorExpanded {
                SignalInspectorView(
                    history: coordinator.telemetryHistory,
                    latest: coordinator.latestSnapshot,
                    spikeSecondsRemaining: coordinator.spikeSecondsRemaining,
                    onInjectSpike: {
                        coordinator.injectSpike()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .emberCard(padding: 9, cornerRadius: 9)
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
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(EmberTheme.emberOrange.opacity(0.14))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(EmberTheme.emberOrange.opacity(0.35), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Text("\(Int(coordinator.sliderKelvin.rounded()))K")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(EmberTheme.textSecondary)
            }

            // Inverted mapping so dragging right increases warmth (6500K -> 1600K)
            Slider(
                value: Binding(
                    get: { KelvinColorMath.warmthFraction(for: coordinator.sliderKelvin) },
                    set: { frac in
                        coordinator.setManualOverride(kelvin: KelvinColorMath.kelvin(forWarmthFraction: frac))
                    }
                ),
                in: 0.0...1.0
            )
            .tint(EmberTheme.emberOrange)
            .controlSize(.small)
            .disabled(!coordinator.isEnabled)
        }
        .emberCard(padding: 9, cornerRadius: 9)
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
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? EmberTheme.emberOrange.opacity(0.14) : EmberTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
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
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(EmberTheme.cardElevated)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(EmberTheme.hairline, lineWidth: 0.75)
                            )
                        }
                    }
                }
            }
        }
        .emberCard(padding: 9, cornerRadius: 9)
    }

    // MARK: - Desk-Lamp Vignette

    private var vignetteRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "lamp.desk.fill")
                .font(.system(size: 12))
                .foregroundStyle(coordinator.vignetteEnabled ? EmberTheme.emberAmber : EmberTheme.textMuted)
                .frame(width: 18)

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
        .emberCard(padding: 9, cornerRadius: 9)
    }

    // MARK: - Ambient Soundscape Mini-Bar

    private var soundscapeMiniBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                Button {
                    coordinator.soundscapeEngine.toggle()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                coordinator.soundscapeEngine.isPlaying
                                    ? EmberTheme.emberOrange
                                    : EmberTheme.cardElevated
                            )
                            .frame(width: 24, height: 24)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        coordinator.soundscapeEngine.isPlaying ? EmberTheme.emberAmber.opacity(0.6) : EmberTheme.hairlineStrong,
                                        lineWidth: 0.75
                                    )
                            )
                        Image(systemName: coordinator.soundscapeEngine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(coordinator.soundscapeEngine.isPlaying ? .white : EmberTheme.textPrimary)
                            .offset(x: coordinator.soundscapeEngine.isPlaying ? 0 : 0.6)
                    }
                }
                .buttonStyle(.plain)

                HStack(spacing: 3) {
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
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(isSelected ? EmberTheme.cardElevated : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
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
        .emberCard(padding: 9, cornerRadius: 9)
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
