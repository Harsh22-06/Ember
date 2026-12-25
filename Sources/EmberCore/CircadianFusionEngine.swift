import Foundation

/// Fuses the time-based `CircadianCurve` with filtered room darkness from `LuxSignalFilter`.
///
/// Behavioral invariants:
/// 1. Daytime Guard (`C == 0`): gentle tint only, never warmer than `5000K`.
/// 2. Early-Evening Dark-Room Boost (`0 < C <= 0.5`, `D > 0.65`): pulls warmth earlier.
/// 3. Bright-Room Evening Restraint (`0.2 <= C <= 0.7`, `D < 0.3`): moderates heavy amber shift.
/// 4. Late-Night Circadian Authority (`C > 0.75`): progressively decays ambient authority to `0`.
/// 5. Graceful Sensor Fallback: `.unavailable` / `.fallbackClamshell` smoothly converge delta to `0`.
public final class CircadianFusionEngine {
    public static let daytimeMinKelvin: Double = 5000.0
    /// Maximum slew rate for ambient delta transitions (K/sec = 120 K/min).
    public static let maxDeltaRatePerSec: Double = 2.0

    public private(set) var filter: LuxSignalFilter
    private var lastTimestamp: Date?
    private var smoothedAmbientDelta: Double = 0.0

    public init(filter: LuxSignalFilter = LuxSignalFilter()) {
        self.filter = filter
    }

    /// Evaluates one fusion tick and returns the clamped display target plus telemetry snapshot.
    public func evaluate(
        curve: CircadianCurve,
        reading: AmbientLightReading,
        strength: AdaptiveStrength,
        calendar: Calendar = .current,
        forceCommit: Bool = false
    ) -> (target: DisplayTarget, snapshot: FusionTelemetrySnapshot) {
        let scheduled = curve.evaluate(date: reading.timestamp, calendar: calendar)
        let circadianProgress = curve.circadianIntensity(at: reading.timestamp, calendar: calendar)

        let dt: TimeInterval
        if let lastTimestamp {
            dt = max(0.0, reading.timestamp.timeIntervalSince(lastTimestamp))
        } else {
            dt = 0.0
        }
        let isFirstTick = (lastTimestamp == nil)
        lastTimestamp = reading.timestamp

        let rawLux: Double
        let filteredLux: Double
        let darknessScore: Double

        if reading.status.isUsable {
            let safeLux = (reading.lux ?? 0.0).isFinite ? max(0.0, reading.lux ?? 0.0) : 0.0
            let filtered = filter.update(rawLux: safeLux, dt: isFirstTick ? 1.0 : max(0.001, dt))
            rawLux = filtered.rawLux
            filteredLux = filtered.filteredLux
            darknessScore = filtered.filteredDarkness
        } else {
            rawLux = 0.0
            filteredLux = filter.currentFilteredLux
            darknessScore = filter.currentDarknessScore
        }

        let desiredAmbientDelta: Double
        if strength == .off || !reading.status.isUsable {
            desiredAmbientDelta = 0.0
        } else {
            desiredAmbientDelta = Self.computeAmbientDelta(
                circadianProgress: circadianProgress,
                darkness: darknessScore,
                gain: strength.gain
            )
        }

        // Slew-limit ambient delta on subsequent ticks so lid-close / dropout transitions never jump.
        if isFirstTick || forceCommit || dt <= 0.0 {
            smoothedAmbientDelta = desiredAmbientDelta
        } else {
            let maxStep = Self.maxDeltaRatePerSec * dt
            let deltaDiff = desiredAmbientDelta - smoothedAmbientDelta
            smoothedAmbientDelta += KelvinColorMath.clamp(deltaDiff, min: -maxStep, max: maxStep)
        }

        var rawTargetKelvin = KelvinColorMath.clamp(
            scheduled.kelvin + smoothedAmbientDelta,
            min: KelvinColorMath.minKelvin,
            max: KelvinColorMath.maxKelvin
        )

        // Rule 1: Strict daytime guard floor (never shift below 5000K during peak daytime).
        if circadianProgress <= 1e-6 {
            rawTargetKelvin = max(Self.daytimeMinKelvin, rawTargetKelvin)
        }

        let effectiveAmbientDelta = rawTargetKelvin - scheduled.kelvin
        let hysteresis = filter.applyHysteresis(targetKelvin: rawTargetKelvin, forceCommit: forceCommit)

        let target = DisplayTarget(
            kelvin: hysteresis.appliedKelvin,
            brightness: scheduled.brightness
        ).clamped

        let snapshot = FusionTelemetrySnapshot(
            timestamp: reading.timestamp,
            rawLux: rawLux,
            filteredLux: filteredLux,
            darknessScore: darknessScore,
            circadianProgress: circadianProgress,
            ambientDeltaKelvin: effectiveAmbientDelta,
            targetKelvin: rawTargetKelvin,
            appliedKelvin: target.kelvin,
            sensorStatus: reading.status,
            hysteresisSuppressed: hysteresis.suppressed
        )

        return (target, snapshot)
    }

    /// Resets internal filter, slew state, and hysteresis memory.
    public func reset() {
        filter.reset()
        lastTimestamp = nil
        smoothedAmbientDelta = 0.0
    }

    /// Computes the desired ambient Kelvin offset (negative = warmer, positive = cooler restraint).
    private static func computeAmbientDelta(
        circadianProgress c: Double,
        darkness d: Double,
        gain g: Double
    ) -> Double {
        let clampedC = KelvinColorMath.clamp(c, min: 0.0, max: 1.0)
        let clampedD = KelvinColorMath.clamp(d, min: 0.0, max: 1.0)

        // Rule 4: Late-night circadian authority progressively suppresses ambient shift above C = 0.75.
        let circadianAuthority = KelvinColorMath.smoothstep(edge0: 0.75, edge1: 1.0, x: clampedC)
        let ambientAuthority = 1.0 - circadianAuthority

        // Rule 1: Gentle daytime comfort tint only in dim rooms.
        let daytimeWeight = 1.0 - KelvinColorMath.smoothstep(edge0: 0.0, edge1: 0.15, x: clampedC)
        let daytimeDark = KelvinColorMath.smoothstep(edge0: 0.45, edge1: 0.95, x: clampedD)
        let daytimeDelta = -950.0 * g * daytimeDark * daytimeWeight

        // Rule 2: Early-evening dark-room warmth boost (0 < C <= 0.5, D > 0.65).
        let earlyWindow = KelvinColorMath.smoothstep(edge0: 0.0, edge1: 0.12, x: clampedC)
            * (1.0 - KelvinColorMath.smoothstep(edge0: 0.45, edge1: 0.72, x: clampedC))
        let darkBoost = KelvinColorMath.smoothstep(edge0: 0.55, edge1: 0.90, x: clampedD)
        let earlyEveningDelta = -1200.0 * g * earlyWindow * darkBoost

        // Rule 3: Bright-room evening restraint (0.2 <= C <= 0.7, D < 0.3).
        let midEveningWindow = KelvinColorMath.smoothstep(edge0: 0.12, edge1: 0.25, x: clampedC)
            * (1.0 - KelvinColorMath.smoothstep(edge0: 0.65, edge1: 0.82, x: clampedC))
        let brightFactor = 1.0 - KelvinColorMath.smoothstep(edge0: 0.05, edge1: 0.35, x: clampedD)
        let restraintDelta = 750.0 * g * midEveningWindow * brightFactor

        return (daytimeDelta + earlyEveningDelta + restraintDelta) * ambientAuthority
    }
}
