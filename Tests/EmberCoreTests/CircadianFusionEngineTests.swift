import XCTest
@testable import EmberCore

final class CircadianFusionEngineTests: XCTestCase {
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    private func date(hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: hour, minute: minute))!
    }

    func testDaytimeGuardCapsDarkRoomShiftAt5000K() {
        let curve = CircadianCurve.preset(.campfire)
        let twoPM = date(hour: 14)

        for strength in AdaptiveStrength.allCases {
            let engine = CircadianFusionEngine()
            let reading = AmbientLightReading(lux: 0.0, status: .active, timestamp: twoPM)
            let (target, snapshot) = engine.evaluate(
                curve: curve,
                reading: reading,
                strength: strength,
                calendar: calendar,
                forceCommit: true
            )

            XCTAssertEqual(snapshot.circadianProgress, 0.0, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(
                target.kelvin,
                CircadianFusionEngine.daytimeMinKelvin,
                "Strength \(strength) must not go below 5000K at 2 PM even in a dark room"
            )
            XCTAssertGreaterThanOrEqual(snapshot.targetKelvin, CircadianFusionEngine.daytimeMinKelvin)
        }
    }

    func testEarlyEveningDarkRoomBoost() {
        let curve = CircadianCurve.preset(.campfire)
        let eightPM = date(hour: 20) // Dusk Start = 5200K, C ~ 0.32
        let scheduled = curve.evaluate(date: eightPM, calendar: calendar)

        let engine = CircadianFusionEngine()
        let reading = AmbientLightReading(lux: 5.0, status: .active, timestamp: eightPM)
        let (target, snapshot) = engine.evaluate(
            curve: curve,
            reading: reading,
            strength: .balanced,
            calendar: calendar,
            forceCommit: true
        )

        XCTAssertGreaterThan(snapshot.circadianProgress, 0.0)
        XCTAssertLessThanOrEqual(snapshot.circadianProgress, 0.5)
        XCTAssertGreaterThan(snapshot.darknessScore, 0.65)
        XCTAssertLessThan(snapshot.ambientDeltaKelvin, -150.0, "Early evening dark room should pull warmth earlier")
        XCTAssertLessThan(target.kelvin, scheduled.kelvin - 150.0)
    }

    func testBrightRoomEveningRestraint() {
        let curve = CircadianCurve.preset(.campfire)
        let nineThirtyPM = date(hour: 21, minute: 30) // Mid evening, C ~ 0.56
        let scheduled = curve.evaluate(date: nineThirtyPM, calendar: calendar)

        let engine = CircadianFusionEngine()
        let reading = AmbientLightReading(lux: 400.0, status: .active, timestamp: nineThirtyPM)
        let (target, snapshot) = engine.evaluate(
            curve: curve,
            reading: reading,
            strength: .balanced,
            calendar: calendar,
            forceCommit: true
        )

        XCTAssertGreaterThanOrEqual(snapshot.circadianProgress, 0.2)
        XCTAssertLessThanOrEqual(snapshot.circadianProgress, 0.7)
        XCTAssertLessThan(snapshot.darknessScore, 0.3)
        XCTAssertGreaterThan(snapshot.ambientDeltaKelvin, 150.0, "Bright evening room should moderate extreme amber")
        XCTAssertGreaterThan(target.kelvin, scheduled.kelvin + 150.0)
        XCTAssertLessThanOrEqual(target.kelvin, KelvinColorMath.maxKelvin)
    }

    func testLateNightCircadianAuthority() {
        let curve = CircadianCurve.preset(.campfire)
        let oneThirtyAM = date(hour: 1, minute: 30) // Deep Ember = 2400K, C = 1.0
        let scheduled = curve.evaluate(date: oneThirtyAM, calendar: calendar)

        let engine = CircadianFusionEngine()
        let reading = AmbientLightReading(lux: 500.0, status: .active, timestamp: oneThirtyAM)
        let (target, snapshot) = engine.evaluate(
            curve: curve,
            reading: reading,
            strength: .dynamic,
            calendar: calendar,
            forceCommit: true
        )

        XCTAssertGreaterThan(snapshot.circadianProgress, 0.99)
        XCTAssertEqual(snapshot.ambientDeltaKelvin, 0.0, accuracy: 1.0, "Deep night circadian authority must ignore bright lamp")
        XCTAssertEqual(target.kelvin, scheduled.kelvin, accuracy: 1.0)
    }

    func testGracefulFallbackForUnavailableClamshellAndOff() {
        let curve = CircadianCurve.preset(.campfire)
        let eightPM = date(hour: 20)
        let scheduled = curve.evaluate(date: eightPM, calendar: calendar)

        let cases: [(SensorStatus, AdaptiveStrength)] = [
            (.unavailable, .balanced),
            (.fallbackClamshell, .dynamic),
            (.active, .off)
        ]

        for (status, strength) in cases {
            let engine = CircadianFusionEngine()
            let reading = AmbientLightReading(lux: status.isUsable ? 5.0 : nil, status: status, timestamp: eightPM)
            let (target, snapshot) = engine.evaluate(
                curve: curve,
                reading: reading,
                strength: strength,
                calendar: calendar,
                forceCommit: true
            )

            XCTAssertEqual(snapshot.ambientDeltaKelvin, 0.0, accuracy: 1e-6, "\(status) / \(strength)")
            XCTAssertEqual(target.kelvin, scheduled.kelvin, accuracy: 1e-5, "\(status) / \(strength)")
        }
    }
}
