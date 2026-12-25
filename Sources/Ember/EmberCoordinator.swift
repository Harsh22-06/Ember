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
            updateSensorPollingState()
            applyEffectiveTarget(duration: 0.8, forceCommit: true)
        }
    }

    @Published var adaptiveModeEnabled: Bool {
        didSet {
            settings.adaptiveModeEnabled = adaptiveModeEnabled
            fusionEngine.reset()
            updateSensorPollingState()
            applyEffectiveTarget(duration: 0.8, forceCommit: true)
        }
    }

    @Published var adaptiveStrength: AdaptiveStrength {
        didSet {
            settings.adaptiveStrength = adaptiveStrength
            applyEffectiveTarget(duration: 0.6, forceCommit: true)
        }
    }

    @Published var selectedPreset: NightPreset
    @Published var curve: CircadianCurve
    @Published var vignetteEnabled: Bool {
        didSet {
            settings.vignetteEnabled = vignetteEnabled
            applyEffectiveTarget(duration: 0.8, forceCommit: true)
        }
    }

    @Published private(set) var now: Date = Date()
    @Published private(set) var previewHour: Double?
    @Published private(set) var pauseUntil: Date?
    @Published private(set) var manualOverrideKelvin: Double?
    @Published private(set) var activeTarget: DisplayTarget = .neutral
    @Published private(set) var latestSnapshot: FusionTelemetrySnapshot?
    @Published private(set) var telemetryHistory = RingBuffer<FusionTelemetrySnapshot>(capacity: 60)
    @Published private(set) var spikeSecondsRemaining: Int = 0
    @Published var launchAtLogin: Bool = false

    let settings: EmberSettingsStore
    let clock: ClockProvider
    let ambientLightSensor: IOKitAmbientLightSensor
    let colorEngine: ColorEngine
    let vignetteController: VignetteController
    let appWatcher: AppWatcher
    let soundscapeEngine: SoundscapeEngine
    let lifecycleObserver: DisplayLifecycleObserver
    let fusionEngine: CircadianFusionEngine

    private var scheduleTimer: Timer?
    private var lastAmbientReading: AmbientLightReading?
    private var spikeEndDate: Date?
    private var isSuspended: Bool = false
    private var cancellables = Set<AnyCancellable>()

    init(
        settings: EmberSettingsStore = EmberSettingsStore(),
        clock: ClockProvider = SystemClock(),
        ambientLightSensor: IOKitAmbientLightSensor = IOKitAmbientLightSensor(),
        displayDriver: DisplayDriver? = nil,
        vignetteController: VignetteController? = nil
    ) {
        self.settings = settings
        self.clock = clock
        self.ambientLightSensor = ambientLightSensor
        self.colorEngine = ColorEngine(driver: displayDriver ?? CoreGraphicsDisplayDriver())
        self.vignetteController = vignetteController ?? VignetteController()
        self.appWatcher = AppWatcher(settings: settings)
        self.soundscapeEngine = SoundscapeEngine(settings: settings)
        self.lifecycleObserver = DisplayLifecycleObserver()
        self.fusionEngine = CircadianFusionEngine()

        self.isEnabled = settings.isEnabled
        self.adaptiveModeEnabled = settings.adaptiveModeEnabled
        self.adaptiveStrength = settings.adaptiveStrength == .off ? .balanced : settings.adaptiveStrength
        self.selectedPreset = settings.selectedPreset
        self.curve = settings.curve
        self.vignetteEnabled = settings.vignetteEnabled
        self.now = clock.now
        self.launchAtLogin = Self.currentLaunchAtLoginStatus()

        // Forward nested ObservableObject changes so SwiftUI popover refreshes live
        appWatcher.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        soundscapeEngine.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        lifecycleObserver.onSuspend = { [weak self] in
            guard let self else { return }
            self.isSuspended = true
            self.ambientLightSensor.suspend()
        }

        lifecycleObserver.onResume = { [weak self] in
            guard let self else { return }
            self.isSuspended = false
            self.now = self.clock.now
            self.colorEngine.handleWake()
            self.updateSensorPollingState()
            if self.isEnabled && self.adaptiveModeEnabled {
                self.ambientLightSensor.resume()
            }
            self.applyEffectiveTarget(duration: 0.6, forceCommit: true)
        }

        lifecycleObserver.onDisplaysChanged = { [weak self] in
            guard let self else { return }
            self.colorEngine.reapplyCurrentState()
            self.vignetteController.rebuildScreens()
        }

        appWatcher.onAutoPauseStateChanged = { [weak self] _ in
            // Smooth ~1.0s fade on app-aware auto-pause & resume
            self?.applyEffectiveTarget(duration: 1.0, forceCommit: true)
        }

        startScheduleTimer()
        updateSensorPollingState()
        applyEffectiveTarget(duration: 0.8, forceCommit: true)
    }

    deinit {
        scheduleTimer?.invalidate()
        ambientLightSensor.stopPolling()
    }

    // MARK: - Derived UI State

    var currentNightHour: Double? {
        CircadianCurve.nightHour(for: now, calendar: clock.calendar)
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
        let warmth = KelvinColorMath.warmthPercentage(for: activeTarget.kelvin)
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
            return "Preview \(CircadianCurve.formatNightHour(previewHour)) • \(Int(previewTarget.kelvin.rounded()))K"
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
        if adaptiveModeEnabled, let snapshot = latestSnapshot, snapshot.hasValidLux {
            return "\(k)K • \(Int(snapshot.rawLux.rounded())) lux"
        }
        return "\(k)K • Schedule"
    }

    var sensorStatusNote: String? {
        guard adaptiveModeEnabled, let status = latestSnapshot?.sensorStatus else {
            return nil
        }
        switch status {
        case .fallbackClamshell:
            return "Clamshell fallback — using schedule"
        case .unavailable:
            return "Sensor unavailable — using schedule"
        case .simulated:
            return spikeSecondsRemaining > 0
                ? "Simulated 400 lux spike (\(spikeSecondsRemaining)s)"
                : "Simulated reading"
        case .active:
            return nil
        }
    }

    var vignetteOpacityPercent: Int {
        guard isEnabled, vignetteEnabled else { return 0 }
        let warmth = KelvinColorMath.warmthFraction(for: activeTarget.kelvin)
        return Int((warmth * VignetteController.maxEdgeOpacity * 100.0).rounded())
    }

    // MARK: - Actions

    func selectPreset(_ preset: NightPreset) {
        selectedPreset = preset
        curve = .preset(preset)
        settings.selectedPreset = preset
        settings.curve = curve
        manualOverrideKelvin = nil
        applyEffectiveTarget(duration: 0.8, forceCommit: true)
    }

    func updateControlPoint(role: ControlPointRole, nightHour: Double, kelvin: Double) {
        curve.updatePoint(role, nightHour: nightHour, kelvin: kelvin)
        selectedPreset = .custom
        settings.selectedPreset = .custom
        settings.curve = curve
        manualOverrideKelvin = nil
        applyEffectiveTarget(duration: 0.15, forceCommit: true)
    }

    func setPreviewHour(_ hour: Double) {
        previewHour = KelvinColorMath.clamp(hour, min: 0.0, max: CircadianCurve.totalNightHours)
        applyEffectiveTarget(duration: 0.12, forceCommit: true)
    }

    func clearPreview() {
        guard previewHour != nil else { return }
        previewHour = nil
        applyEffectiveTarget(duration: 0.8, forceCommit: true)
    }

    func setManualOverride(kelvin: Double) {
        manualOverrideKelvin = KelvinColorMath.clamp(kelvin, min: KelvinColorMath.minKelvin, max: KelvinColorMath.maxKelvin)
        applyEffectiveTarget(duration: 0.15, forceCommit: true)
    }

    func clearManualOverride() {
        guard manualOverrideKelvin != nil else { return }
        manualOverrideKelvin = nil
        applyEffectiveTarget(duration: 0.8, forceCommit: true)
    }

    func pauseForOneHour() {
        if isPauseOneHourActive {
            resumeFromPause()
            return
        }
        now = clock.now
        pauseUntil = now.addingTimeInterval(3600)
        applyEffectiveTarget(duration: 0.8, forceCommit: true)
    }

    func pauseUntilTomorrow() {
        if isPauseUntilTomorrowActive {
            resumeFromPause()
            return
        }
        now = clock.now
        pauseUntil = CircadianCurve.nextDawnDate(after: now, calendar: clock.calendar)
        applyEffectiveTarget(duration: 0.8, forceCommit: true)
    }

    func resumeFromPause() {
        pauseUntil = nil
        applyEffectiveTarget(duration: 0.8, forceCommit: true)
    }

    /// Injects a 5-second synthetic 400 lux lamp spike so users can watch the Kalman/EMA filter reject it live.
    func injectSpike() {
        let current = clock.now
        now = current
        spikeEndDate = current.addingTimeInterval(5.0)
        spikeSecondsRemaining = 5
        let syntheticReading = AmbientLightReading(lux: 400.0, status: .simulated, timestamp: current)
        handleSensorReading(syntheticReading)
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
        fusionEngine.reset()
        telemetryHistory.removeAll()
        latestSnapshot = nil
        spikeEndDate = nil
        spikeSecondsRemaining = 0

        isEnabled = settings.isEnabled
        adaptiveModeEnabled = settings.adaptiveModeEnabled
        adaptiveStrength = settings.adaptiveStrength == .off ? .balanced : settings.adaptiveStrength
        selectedPreset = settings.selectedPreset
        curve = settings.curve
        vignetteEnabled = settings.vignetteEnabled
        pauseUntil = nil
        previewHour = nil
        manualOverrideKelvin = nil
        updateSensorPollingState()
        applyEffectiveTarget(duration: 0.8, forceCommit: true)
    }

    func applyEffectiveTarget(duration: TimeInterval = 0.8, forceCommit: Bool = false) {
        now = clock.now
        let target = computeEffectiveTarget(forceCommit: forceCommit)
        activeTarget = target
        colorEngine.transition(to: target, duration: duration, restoreColorSyncIfNeutral: true)

        let warmth = KelvinColorMath.warmthFraction(for: target.kelvin)
        vignetteController.setTarget(
            enabled: isEnabled && vignetteEnabled && !target.isNeutral,
            warmthFraction: warmth,
            duration: duration
        )
    }

    func shutdown() {
        scheduleTimer?.invalidate()
        scheduleTimer = nil
        ambientLightSensor.stopPolling()
        soundscapeEngine.stop(immediate: true)
        vignetteController.teardown()
        colorEngine.restoreImmediately()
    }

    // MARK: - Private

    private func computeEffectiveTarget(forceCommit: Bool) -> DisplayTarget {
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
            let scheduledBrightness = curve.evaluate(date: now, calendar: clock.calendar).brightness
            return DisplayTarget(kelvin: manualOverrideKelvin, brightness: scheduledBrightness).clamped
        }

        // 6. Adaptive Circadian + ALS fusion
        let effectiveStrength: AdaptiveStrength = adaptiveModeEnabled ? adaptiveStrength : .off
        let reading = resolvedReading(at: now)
        let (fusedTarget, snapshot) = fusionEngine.evaluate(
            curve: curve,
            reading: reading,
            strength: effectiveStrength,
            calendar: clock.calendar,
            forceCommit: forceCommit
        )
        recordSnapshot(snapshot)
        return fusedTarget
    }

    private func resolvedReading(at date: Date) -> AmbientLightReading {
        if let spikeEndDate {
            let remaining = spikeEndDate.timeIntervalSince(date)
            if remaining > 0 {
                spikeSecondsRemaining = Int(ceil(remaining))
                return AmbientLightReading(lux: 400.0, status: .simulated, timestamp: date)
            } else {
                self.spikeEndDate = nil
                spikeSecondsRemaining = 0
            }
        } else if spikeSecondsRemaining != 0 {
            spikeSecondsRemaining = 0
        }

        if let lastAmbientReading {
            return AmbientLightReading(
                lux: lastAmbientReading.lux,
                status: lastAmbientReading.status,
                timestamp: date
            )
        }

        if adaptiveModeEnabled {
            let reading = ambientLightSensor.currentReading()
            lastAmbientReading = reading
            return AmbientLightReading(lux: reading.lux, status: reading.status, timestamp: date)
        }

        return AmbientLightReading(lux: nil, status: .unavailable, timestamp: date)
    }

    private func handleSensorReading(_ reading: AmbientLightReading) {
        guard !isSuspended else { return }
        now = clock.now

        if reading.status != .simulated {
            lastAmbientReading = reading
        }

        let effectiveReading: AmbientLightReading
        if let spikeEndDate {
            let remaining = spikeEndDate.timeIntervalSince(now)
            if remaining > 0 {
                spikeSecondsRemaining = Int(ceil(remaining))
                effectiveReading = AmbientLightReading(lux: 400.0, status: .simulated, timestamp: now)
            } else {
                self.spikeEndDate = nil
                spikeSecondsRemaining = 0
                effectiveReading = AmbientLightReading(lux: reading.lux, status: reading.status, timestamp: now)
            }
        } else {
            spikeSecondsRemaining = 0
            effectiveReading = AmbientLightReading(lux: reading.lux, status: reading.status, timestamp: now)
        }

        // Always record telemetry when adaptive mode is active (or during a simulated spike),
        // even if temporarily overridden or previewing, so the Signal Inspector stays live.
        let isOverriddenOrPaused = !isEnabled || previewHour != nil || isTimedPaused || appWatcher.isCurrentAppPaused || manualOverrideKelvin != nil
        if isOverriddenOrPaused {
            let (_, snapshot) = fusionEngine.evaluate(
                curve: curve,
                reading: effectiveReading,
                strength: adaptiveModeEnabled ? adaptiveStrength : .off,
                calendar: clock.calendar
            )
            recordSnapshot(snapshot)
            return
        }

        let (fusedTarget, snapshot) = fusionEngine.evaluate(
            curve: curve,
            reading: effectiveReading,
            strength: adaptiveModeEnabled ? adaptiveStrength : .off,
            calendar: clock.calendar
        )
        recordSnapshot(snapshot)

        if !snapshot.hysteresisSuppressed {
            activeTarget = fusedTarget
            colorEngine.transition(to: fusedTarget, duration: 0.85, restoreColorSyncIfNeutral: true)
            let warmth = KelvinColorMath.warmthFraction(for: fusedTarget.kelvin)
            vignetteController.setTarget(
                enabled: isEnabled && vignetteEnabled && !fusedTarget.isNeutral,
                warmthFraction: warmth,
                duration: 0.85
            )
        }
    }

    private func recordSnapshot(_ snapshot: FusionTelemetrySnapshot) {
        latestSnapshot = snapshot
        telemetryHistory.append(snapshot)
    }

    private func updateSensorPollingState() {
        let shouldPoll = isEnabled && adaptiveModeEnabled && !isSuspended
        if shouldPoll {
            ambientLightSensor.startPolling(interval: 1.0) { [weak self] reading in
                self?.handleSensorReading(reading)
            }
        } else {
            ambientLightSensor.stopPolling()
        }
    }

    private func startScheduleTimer() {
        let timer = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.now = self.clock.now
                if let pauseUntil = self.pauseUntil, pauseUntil <= self.now {
                    self.pauseUntil = nil
                }
                if self.previewHour == nil && !self.isSuspended {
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
