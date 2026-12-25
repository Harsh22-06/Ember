import Foundation

/// Tuning parameters for the ambient-light signal processing pipeline.
public struct LuxSignalFilterConfig: Equatable, Sendable {
    /// Reference indoor ceiling lux for Weber-Fechner logarithmic normalization.
    public var luxCeiling: Double
    /// 1D Kalman process variance (`Q`, per second).
    public var processVarianceQ: Double
    /// 1D Kalman measurement variance (`R`).
    public var measurementVarianceR: Double
    /// Asymmetric EMA time constant when the room grows darker (seconds).
    public var darkenTimeConstant: Double
    /// Asymmetric EMA time constant when the room grows brighter (seconds).
    public var brightenTimeConstant: Double
    /// Minimum Kelvin delta required before committing a new hardware LUT update.
    public var hysteresisDeadbandKelvin: Double

    public static let `default` = LuxSignalFilterConfig(
        luxCeiling: 500.0,
        processVarianceQ: 0.01,
        measurementVarianceR: 0.12,
        darkenTimeConstant: 8.0,
        brightenTimeConstant: 18.0,
        hysteresisDeadbandKelvin: 35.0
    )

    public init(
        luxCeiling: Double = 500.0,
        processVarianceQ: Double = 0.01,
        measurementVarianceR: Double = 0.12,
        darkenTimeConstant: Double = 8.0,
        brightenTimeConstant: Double = 18.0,
        hysteresisDeadbandKelvin: Double = 35.0
    ) {
        self.luxCeiling = max(1.0, luxCeiling)
        self.processVarianceQ = max(1e-6, processVarianceQ)
        self.measurementVarianceR = max(1e-6, measurementVarianceR)
        self.darkenTimeConstant = max(0.1, darkenTimeConstant)
        self.brightenTimeConstant = max(0.1, brightenTimeConstant)
        self.hysteresisDeadbandKelvin = max(0.0, hysteresisDeadbandKelvin)
    }
}

/// Output of a single `LuxSignalFilter` update step.
public struct LuxFilterOutput: Equatable, Sendable {
    public let rawLux: Double
    public let filteredLux: Double
    public let rawDarkness: Double
    public let filteredDarkness: Double

    public init(rawLux: Double, filteredLux: Double, rawDarkness: Double, filteredDarkness: Double) {
        self.rawLux = rawLux
        self.filteredLux = filteredLux
        self.rawDarkness = rawDarkness
        self.filteredDarkness = filteredDarkness
    }
}

/// Deterministic ambient light filter combining:
/// 1. Weber-Fechner logarithmic normalization.
/// 2. 1D Kalman estimator.
/// 3. Asymmetric EMA smoothing (`~8s` darkening vs `~18s` brightening).
/// 4. Hysteresis deadband (`35K`) to eliminate hardware LUT micro-oscillations.
public struct LuxSignalFilter: Sendable {
    public let config: LuxSignalFilterConfig

    private var hasSeed: Bool = false
    private var kalmanDarkness: Double = 0.0
    private var smoothedDarkness: Double = 0.0
    private var kalmanLogLux: Double = 0.0
    private var smoothedLogLux: Double = 0.0
    private var errorCovariance: Double = 0.1
    private var lastAppliedKelvin: Double?

    public init(config: LuxSignalFilterConfig = .default) {
        self.config = config
    }

    /// Weber-Fechner perceived brightness in `[0.0, 1.0]`:
    /// `clamp(log10(L + 1) / log10(ceiling + 1), 0.0, 1.0)`.
    public static func normalizeBrightness(lux: Double, ceiling: Double = 500.0) -> Double {
        let safeLux = sanitizeLux(lux)
        let safeCeiling = max(1.0, ceiling.isFinite ? ceiling : 500.0)
        let normalized = log10(safeLux + 1.0) / log10(safeCeiling + 1.0)
        return KelvinColorMath.clamp(normalized, min: 0.0, max: 1.0)
    }

    /// Perceived room darkness score `D_raw = 1.0 - b` in `[0.0, 1.0]`.
    public static func rawDarkness(lux: Double, ceiling: Double = 500.0) -> Double {
        1.0 - normalizeBrightness(lux: lux, ceiling: ceiling)
    }

    /// Most recently filtered lux reading, or `0.0` before the first sample.
    public var currentFilteredLux: Double {
        hasSeed ? max(0.0, pow(10.0, smoothedLogLux) - 1.0) : 0.0
    }

    /// Most recently filtered room darkness score in `[0.0, 1.0]`.
    public var currentDarknessScore: Double {
        hasSeed ? KelvinColorMath.clamp(smoothedDarkness, min: 0.0, max: 1.0) : 0.0
    }

    /// Most recently committed Kelvin output after hysteresis.
    public var currentAppliedKelvin: Double? {
        lastAppliedKelvin
    }

    /// Ingests a raw lux sample separated by `dt` seconds and returns filtered estimates.
    public mutating func update(rawLux: Double, dt: TimeInterval) -> LuxFilterOutput {
        let safeLux = Self.sanitizeLux(rawLux)
        let measuredDarkness = Self.rawDarkness(lux: safeLux, ceiling: config.luxCeiling)
        let measuredLogLux = log10(safeLux + 1.0)

        if !hasSeed {
            hasSeed = true
            kalmanDarkness = measuredDarkness
            smoothedDarkness = measuredDarkness
            kalmanLogLux = measuredLogLux
            smoothedLogLux = measuredLogLux
            errorCovariance = 0.1
            return LuxFilterOutput(
                rawLux: safeLux,
                filteredLux: safeLux,
                rawDarkness: measuredDarkness,
                filteredDarkness: measuredDarkness
            )
        }

        let clampedDt = KelvinColorMath.clamp(dt.isFinite ? dt : 1.0, min: 0.001, max: 60.0)

        // 1. 1D Kalman predict + update
        let predictedCovariance = errorCovariance + config.processVarianceQ * clampedDt
        let kalmanGain = predictedCovariance / (predictedCovariance + config.measurementVarianceR)
        kalmanDarkness += kalmanGain * (measuredDarkness - kalmanDarkness)
        kalmanLogLux += kalmanGain * (measuredLogLux - kalmanLogLux)
        errorCovariance = (1.0 - kalmanGain) * predictedCovariance

        // 2. Asymmetric EMA smoothing (faster darkening, slower brightening to reject spikes)
        let isDarkening = kalmanDarkness >= smoothedDarkness
        let tau = isDarkening ? config.darkenTimeConstant : config.brightenTimeConstant
        let alpha = 1.0 - exp(-clampedDt / tau)

        smoothedDarkness = KelvinColorMath.clamp(
            smoothedDarkness + alpha * (kalmanDarkness - smoothedDarkness),
            min: 0.0,
            max: 1.0
        )
        smoothedLogLux = max(0.0, smoothedLogLux + alpha * (kalmanLogLux - smoothedLogLux))

        let filteredLux = max(0.0, pow(10.0, smoothedLogLux) - 1.0)
        return LuxFilterOutput(
            rawLux: safeLux,
            filteredLux: filteredLux,
            rawDarkness: measuredDarkness,
            filteredDarkness: smoothedDarkness
        )
    }

    /// Applies the hysteresis deadband to avoid micro-oscillations and redundant LUT writes.
    public mutating func applyHysteresis(
        targetKelvin: Double,
        forceCommit: Bool = false
    ) -> (appliedKelvin: Double, suppressed: Bool) {
        let clampedTarget = KelvinColorMath.clamp(
            targetKelvin.isFinite ? targetKelvin : KelvinColorMath.maxKelvin,
            min: KelvinColorMath.minKelvin,
            max: KelvinColorMath.maxKelvin
        )

        guard let previous = lastAppliedKelvin else {
            lastAppliedKelvin = clampedTarget
            return (clampedTarget, false)
        }

        if forceCommit || abs(clampedTarget - previous) >= config.hysteresisDeadbandKelvin {
            lastAppliedKelvin = clampedTarget
            return (clampedTarget, false)
        }

        return (previous, true)
    }

    /// Explicitly commits an applied Kelvin value (e.g., on manual slider drag or preset switch).
    public mutating func commitAppliedKelvin(_ kelvin: Double) {
        lastAppliedKelvin = KelvinColorMath.clamp(
            kelvin.isFinite ? kelvin : KelvinColorMath.maxKelvin,
            min: KelvinColorMath.minKelvin,
            max: KelvinColorMath.maxKelvin
        )
    }

    /// Resets filter state and hysteresis memory.
    public mutating func reset() {
        hasSeed = false
        kalmanDarkness = 0.0
        smoothedDarkness = 0.0
        kalmanLogLux = 0.0
        smoothedLogLux = 0.0
        errorCovariance = 0.1
        lastAppliedKelvin = nil
    }

    private static func sanitizeLux(_ lux: Double) -> Double {
        guard lux.isFinite else { return 0.0 }
        return max(0.0, lux)
    }
}
