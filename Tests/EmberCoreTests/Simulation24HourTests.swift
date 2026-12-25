import XCTest
@testable import EmberCore

final class Simulation24HourTests: XCTestCase {
    func testFull24HourDeterministicSimulation() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let startDate = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 6, minute: 0))!

        let clock = MockClock(startDate: startDate, calendar: calendar)
        let sensor = MockAmbientLightProvider(clock: clock, lux: 250.0, status: .active)
        let driver = MockDisplayDriver()
        let engine = CircadianFusionEngine()
        let curve = CircadianCurve.preset(.campfire)

        // Deterministic LCG PRNG for reproducible noise bursts
        var rngState: UInt64 = 0xDEADBEEFCAFEBABE
        func nextRandom01() -> Double {
            rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
            return Double(rngState >> 11) / Double(1 << 53)
        }

        let totalMinutes = 24 * 60
        var previousAppliedKelvin: Double?
        var maxMinuteSlew: Double = 0.0

        for minute in 0..<totalMinutes {
            let hour = Double(clock.calendar.component(.hour, from: clock.now))
                + Double(clock.calendar.component(.minute, from: clock.now)) / 60.0

            // Realistic ambient lux profile
            let baseLux: Double
            if hour >= 8.0 && hour < 17.5 {
                baseLux = 380.0
            } else if hour >= 17.5 && hour < 21.0 {
                baseLux = 25.0
            } else if hour >= 21.0 || hour < 6.0 {
                baseLux = 8.0
            } else {
                baseLux = 180.0
            }

            // Simulate lid-close clamshell (12:00-12:30 -> min 360..<390), lid-open after,
            // and a brief sensor dropout (21:15-21:20 -> min 915..<920).
            if minute >= 360 && minute < 390 {
                sensor.nextStatus = .fallbackClamshell
                sensor.nextLux = nil
            } else if minute >= 915 && minute < 920 {
                sensor.nextStatus = .unavailable
                sensor.nextLux = nil
            } else {
                sensor.nextStatus = .active
                let injectBurst = nextRandom01() < 0.05
                let noise = injectBurst ? 420.0 : (nextRandom01() - 0.5) * 12.0
                sensor.nextLux = max(0.0, baseLux + noise)
            }

            let reading = sensor.currentReading()
            let (target, snapshot) = engine.evaluate(
                curve: curve,
                reading: reading,
                strength: .balanced,
                calendar: clock.calendar
            )

            // Assert finite values everywhere
            XCTAssertTrue(snapshot.rawLux.isFinite)
            XCTAssertTrue(snapshot.filteredLux.isFinite)
            XCTAssertTrue(snapshot.darknessScore.isFinite)
            XCTAssertTrue(snapshot.circadianProgress.isFinite)
            XCTAssertTrue(snapshot.ambientDeltaKelvin.isFinite)
            XCTAssertTrue(snapshot.targetKelvin.isFinite)
            XCTAssertTrue(snapshot.appliedKelvin.isFinite)
            XCTAssertTrue(target.kelvin.isFinite)
            XCTAssertTrue(target.brightness.isFinite)

            // Assert strict Kelvin and brightness bounds
            XCTAssertGreaterThanOrEqual(target.kelvin, KelvinColorMath.minKelvin)
            XCTAssertLessThanOrEqual(target.kelvin, KelvinColorMath.maxKelvin)
            XCTAssertGreaterThanOrEqual(target.brightness, KelvinColorMath.minBrightness)
            XCTAssertLessThanOrEqual(target.brightness, KelvinColorMath.maxBrightness)

            // Track maximum tick-to-tick slew (K/min)
            if let prev = previousAppliedKelvin {
                let slew = abs(target.kelvin - prev)
                maxMinuteSlew = max(maxMinuteSlew, slew)
            }
            previousAppliedKelvin = target.kelvin

            if !snapshot.hysteresisSuppressed {
                let lut = KelvinColorMath.buildLUT(kelvin: target.kelvin, brightness: target.brightness)
                driver.apply(target: target, lut: lut)
            }

            clock.advance(by: 60.0)
        }

        // Smooth slew across the entire 24h day including noise spikes & clamshell transitions
        XCTAssertLessThanOrEqual(maxMinuteSlew, 240.0, "Max tick-to-tick slew \(maxMinuteSlew)K/min exceeded 240K/min")
        XCTAssertFalse(driver.appliedTargets.isEmpty)

        // Verify teardown always calls restore()
        defer {
            XCTAssertEqual(driver.restoreCount, 1)
        }
        driver.restore()
    }
}
