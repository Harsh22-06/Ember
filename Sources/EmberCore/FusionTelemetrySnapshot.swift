import Foundation

/// Immutable telemetry record emitted on every evaluation tick of `CircadianFusionEngine`.
public struct FusionTelemetrySnapshot: Equatable, Codable, Sendable {
    public let timestamp: Date
    public let rawLux: Double
    public let filteredLux: Double
    public let darknessScore: Double
    public let circadianProgress: Double
    public let ambientDeltaKelvin: Double
    public let targetKelvin: Double
    public let appliedKelvin: Double
    public let sensorStatus: SensorStatus
    public let hysteresisSuppressed: Bool

    public var hasValidLux: Bool {
        sensorStatus.isUsable
    }

    public init(
        timestamp: Date,
        rawLux: Double,
        filteredLux: Double,
        darknessScore: Double,
        circadianProgress: Double,
        ambientDeltaKelvin: Double,
        targetKelvin: Double,
        appliedKelvin: Double,
        sensorStatus: SensorStatus,
        hysteresisSuppressed: Bool
    ) {
        self.timestamp = timestamp
        self.rawLux = rawLux
        self.filteredLux = filteredLux
        self.darknessScore = darknessScore
        self.circadianProgress = circadianProgress
        self.ambientDeltaKelvin = ambientDeltaKelvin
        self.targetKelvin = targetKelvin
        self.appliedKelvin = appliedKelvin
        self.sensorStatus = sensorStatus
        self.hysteresisSuppressed = hysteresisSuppressed
    }
}
