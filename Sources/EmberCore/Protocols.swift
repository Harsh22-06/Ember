import Foundation

/// Abstraction over wall-clock time for deterministic testing and simulation.
public protocol ClockProvider: Sendable {
    var now: Date { get }
    var calendar: Calendar { get }
}

public extension ClockProvider {
    var calendar: Calendar { .current }
}

/// Health and origin status of the ambient light sensor reading.
public enum SensorStatus: String, Codable, Equatable, Sendable {
    case active
    case unavailable
    case fallbackClamshell
    case simulated

    public var isUsable: Bool {
        self == .active || self == .simulated
    }

    public var displayLabel: String {
        switch self {
        case .active: return "Active"
        case .unavailable: return "No Sensor"
        case .fallbackClamshell: return "Clamshell"
        case .simulated: return "Simulated"
        }
    }
}

/// Single timestamped reading from an ambient light provider.
public struct AmbientLightReading: Equatable, Sendable {
    public let lux: Double?
    public let status: SensorStatus
    public let timestamp: Date

    public init(lux: Double?, status: SensorStatus, timestamp: Date) {
        self.lux = lux
        self.status = status
        self.timestamp = timestamp
    }
}

/// Hardware or mock source of room illuminance (lux).
public protocol AmbientLightProvider: AnyObject {
    func currentReading() -> AmbientLightReading
}

/// Hardware or mock display LUT sink.
public protocol DisplayDriver: AnyObject {
    func apply(target: DisplayTarget, lut: DisplayLUT)
    func restore()
}

/// How strongly ambient light shifts the scheduled circadian color temperature.
public enum AdaptiveStrength: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case subtle
    case balanced
    case dynamic

    public static let activeStrengths: [AdaptiveStrength] = [.subtle, .balanced, .dynamic]

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: return "Off"
        case .subtle: return "Subtle"
        case .balanced: return "Balanced"
        case .dynamic: return "Dynamic"
        }
    }

    public var gain: Double {
        switch self {
        case .off: return 0.0
        case .subtle: return 0.55
        case .balanced: return 1.0
        case .dynamic: return 1.45
        }
    }
}
