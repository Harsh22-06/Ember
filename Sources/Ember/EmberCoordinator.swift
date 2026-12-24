import AppKit
import Combine
import EmberCore
import Foundation
import ServiceManagement

@MainActor
final class EmberCoordinator: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            settings.isEnabled = isEnabled
            if !isEnabled {
                pauseUntil = nil
            }
            applyEffectiveTarget(duration: 0.8)
        }
    }

    @Published var selectedPreset: NightPreset
    @Published var curve: ScheduleCurve
    @Published var vignetteEnabled: Bool {
        didSet {
            settings.vignetteEnabled = vignetteEnabled
            applyEffectiveTarget(duration: 0.8)
        }
    }

    @Published private(set) var now: Date = Date()
    @Published private(set) var previewHour: Double?
    @Published private(set) var pauseUntil: Date?
    @Published private(set) var manualOverrideKelvin: Double?
    @Published private(set) var activeTarget: DisplayTarget = .neutral
    @Published var launchAtLogin: Bool = false

    let settings: EmberSettingsStore
    let colorEngine: ColorEngine
    let vignetteController: VignetteController
    let appWatcher: AppWatcher
    let soundscapeEngine: SoundscapeEngine

    private var scheduleTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    init(
        settings: EmberSettingsStore = EmberSettingsStore(),
        colorEngine: ColorEngine? = nil,
        vignetteController: VignetteController? = nil
    ) {
        self.settings = settings
        let engine = colorEngine ?? ColorEngine()
        let vignette = vignetteController ?? VignetteController()
        self.colorEngine = engine
        self.vignetteController = vignette
        self.appWatcher = AppWatcher(settings: settings)
        self.soundscapeEngine = SoundscapeEngine(settings: settings)

        self.isEnabled = settings.isEnabled
        self.selectedPreset = settings.selectedPreset
        self.curve = settings.curve
        self.vignetteEnabled = settings.vignetteEnabled
        self.launchAtLogin = Self.currentLaunchAtLoginStatus()

        // Forward nested ObservableObject changes so SwiftUI popover refreshes live
        appWatcher.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        soundscapeEngine.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        engine.onDisplaysChanged = { [weak self] in
            self?.vignetteController.rebuildScreens()
        }

        appWatcher.onAutoPauseStateChanged = { [weak self] _ in
            // Smooth ~1.0s fade on app-aware auto-pause & resume
            self?.applyEffectiveTarget(duration: 1.0)
        }

        startScheduleTimer()
        applyEffectiveTarget(duration: 0.8)
    }

    deinit {
        scheduleTimer?.invalidate()
    }

    // MARK: - Derived UI State

    var currentNightHour: Double? {
        ScheduleCurve.nightHour(for: now)
    }

    var isTimedPaused: Bool {
        guard let pauseUntil else { return false }
        return pauseUntil > now
    }

    var isPauseOneHourActive: Bool {
        guard let pauseUntil else { return false }
        let remaining = pauseUntil.timeIntervalSince(now)
        return remaining > 0 && remaining <= 3700
    }

    var isPauseUntilTomorrowActive: Bool {
        guard let pauseUntil else { return false }
        return pauseUntil.timeIntervalSince(now) > 3700
    }

    var isAutoPaused: Bool {
        isEnabled && previewHour == nil && !isTimedPaused && appWatcher.isCurrentAppPaused
    }

    var sliderKelvin: Double {
        if let previewHour {
            return curve.evaluate(nightHour: previewHour).kelvin
        }
        return manualOverrideKelvin ?? activeTarget.kelvin
    }

    var menuBarSymbolName: String {
        if !isEnabled || isTimedPaused || isAutoPaused {
            return "pause.circle"
        }
        let warmth = ColorMath.warmthPercentage(for: activeTarget.kelvin)
        if warmth < 5 { return "sun.max" }
        if warmth < 55 { return "sunset.fill" }
        return "flame.fill"
    }

    var statusText: String {
        if !isEnabled {
            return "Off"
        }
        if let previewHour {
            let previewTarget = curve.evaluate(nightHour: previewHour)
            return "Preview \(ScheduleCurve.formatNightHour(previewHour)) • \(Int(previewTarget.kelvin.rounded()))K"
        }
        if let pauseUntil, pauseUntil > now {
            let mins = max(1, Int(ceil(pauseUntil.timeIntervalSince(now) / 60.0)))
            if mins >= 60 {
                let hrs = mins / 60
                let rem = mins % 60
                return rem == 0 ? "Paused • \(hrs)h left" : "Paused • \(hrs)h \(rem)m"
            }
            return "Paused • \(mins)m left"
        }
        if isAutoPaused, let app = appWatcher.frontmostApp {
            return "Auto-paused • \(app.name)"
        }
        let k = Int(activeTarget.kelvin.rounded())
        let warmth = ColorMath.warmthPercentage(for: activeTarget.kelvin)
        return "\(k)K • \(warmth)% Warmth"
    }

    var vignetteOpacityPercent: Int {
        guard isEnabled, vignetteEnabled else { return 0 }
        let warmth = ColorMath.warmthFraction(for: activeTarget.kelvin)
        return Int((warmth * VignetteController.maxEdgeOpacity * 100.0).rounded())
    }

    // MARK: - Actions

    func selectPreset(_ preset: NightPreset) {
        selectedPreset = preset
        curve = .preset(preset)
        settings.selectedPreset = preset
        settings.curve = curve
        manualOverrideKelvin = nil
        applyEffectiveTarget(duration: 0.8)
    }

    func updateControlPoint(role: ControlPointRole, nightHour: Double, kelvin: Double) {
        curve.updatePoint(role, nightHour: nightHour, kelvin: kelvin)
        selectedPreset = .custom
        settings.selectedPreset = .custom
        settings.curve = curve
        manualOverrideKelvin = nil
        applyEffectiveTarget(duration: 0.15)
    }

    func setPreviewHour(_ hour: Double) {
        previewHour = ColorMath.clamp(hour, min: 0.0, max: ScheduleCurve.totalNightHours)
        applyEffectiveTarget(duration: 0.12)
    }

    func clearPreview() {
        guard previewHour != nil else { return }
        previewHour = nil
        applyEffectiveTarget(duration: 0.8)
    }

    func setManualOverride(kelvin: Double) {
        manualOverrideKelvin = ColorMath.clamp(kelvin, min: ColorMath.minKelvin, max: ColorMath.maxKelvin)
        applyEffectiveTarget(duration: 0.15)
    }

    func clearManualOverride() {
        guard manualOverrideKelvin != nil else { return }
        manualOverrideKelvin = nil
        applyEffectiveTarget(duration: 0.8)
    }

    func pauseForOneHour() {
        if isPauseOneHourActive {
            resumeFromPause()
            return
        }
        now = Date()
        pauseUntil = now.addingTimeInterval(3600)
        applyEffectiveTarget(duration: 0.8)
    }

    func pauseUntilTomorrow() {
        if isPauseUntilTomorrowActive {
            resumeFromPause()
            return
        }
        now = Date()
        pauseUntil = ScheduleCurve.nextDawnDate(after: now)
        applyEffectiveTarget(duration: 0.8)
    }

    func resumeFromPause() {
        pauseUntil = nil
        applyEffectiveTarget(duration: 0.8)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = Self.currentLaunchAtLoginStatus()
        } catch {
            // Gracefully stay truthful when running unbundled (e.g., via `swift run`)
            launchAtLogin = Self.currentLaunchAtLoginStatus()
        }
    }

    func resetDefaults() {
        settings.resetToDefaults()
        soundscapeEngine.stop(immediate: false)
        soundscapeEngine.syncFromSettings()
        appWatcher.reset()

        isEnabled = settings.isEnabled
        selectedPreset = settings.selectedPreset
        curve = settings.curve
        vignetteEnabled = settings.vignetteEnabled
        pauseUntil = nil
        previewHour = nil
        manualOverrideKelvin = nil
        applyEffectiveTarget(duration: 0.8)
    }

    func applyEffectiveTarget(duration: TimeInterval = 0.8) {
        let target = computeEffectiveTarget()
        activeTarget = target
        colorEngine.transition(to: target, duration: duration, restoreColorSyncIfNeutral: true)

        let warmth = ColorMath.warmthFraction(for: target.kelvin)
        vignetteController.setTarget(
            enabled: isEnabled && vignetteEnabled && !target.isNeutral,
            warmthFraction: warmth,
            duration: duration
        )
    }

    func shutdown() {
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        soundscapeEngine.stop(immediate: true)
        vignetteController.teardown()
        colorEngine.restoreImmediately()
    }

    // MARK: - Private

    private func computeEffectiveTarget() -> DisplayTarget {
        // 1. Master power off
        guard isEnabled else { return .neutral }

        // 2. Time-Travel preview overrides schedule & pauses while scrubbing
        if let previewHour {
            return curve.evaluate(nightHour: previewHour)
        }

        // 3. Timed manual pause
        if let pauseUntil, pauseUntil > now {
            return .neutral
        }

        // 4. App-aware auto-pause
        if appWatcher.isCurrentAppPaused {
            return .neutral
        }

        // 5. Manual Kelvin override (preserves scheduled brightness floor when dimming)
        if let manualOverrideKelvin {
            let scheduledBrightness = curve.evaluate(date: now).brightness
            return DisplayTarget(kelvin: manualOverrideKelvin, brightness: scheduledBrightness).clamped
        }

        // 6. Live scheduled curve
        return curve.evaluate(date: now)
    }

    private func startScheduleTimer() {
        let timer = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = Date()
                if let pauseUntil = self.pauseUntil, pauseUntil <= self.now {
                    self.pauseUntil = nil
                }
                if self.previewHour == nil {
                    self.applyEffectiveTarget(duration: 0.8)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scheduleTimer = timer
    }

    private static func currentLaunchAtLoginStatus() -> Bool {
        SMAppService.mainApp.status == .enabled
    }
}
