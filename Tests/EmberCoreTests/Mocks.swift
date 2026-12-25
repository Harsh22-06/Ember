import Foundation
@testable import EmberCore

/// Deterministic clock mock whose time only moves when tests advance it.
final class MockClock: ClockProvider, @unchecked Sendable {
    private var currentDate: Date
    let calendar: Calendar

    init(startDate: Date, calendar: Calendar = Calendar(identifier: .gregorian)) {
        self.currentDate = startDate
        self.calendar = calendar
    }

    var now: Date {
        currentDate
    }

    func advance(by seconds: TimeInterval) {
        currentDate = currentDate.addingTimeInterval(seconds)
    }
}

/// Scriptable ambient light provider mock for deterministic fusion and simulation tests.
final class MockAmbientLightProvider: AmbientLightProvider {
    var nextLux: Double? = 100.0
    var nextStatus: SensorStatus = .active
    private let clock: ClockProvider

    init(clock: ClockProvider, lux: Double? = 100.0, status: SensorStatus = .active) {
        self.clock = clock
        self.nextLux = lux
        self.nextStatus = status
    }

    func currentReading() -> AmbientLightReading {
        AmbientLightReading(lux: nextLux, status: nextStatus, timestamp: clock.now)
    }
}

/// Records every LUT write and `restore()` call without touching display hardware.
final class MockDisplayDriver: DisplayDriver {
    private(set) var appliedTargets: [DisplayTarget] = []
    private(set) var appliedLUTs: [DisplayLUT] = []
    private(set) var restoreCount: Int = 0

    func apply(target: DisplayTarget, lut: DisplayLUT) {
        appliedTargets.append(target)
        appliedLUTs.append(lut)
    }

    func restore() {
        restoreCount += 1
    }
}
