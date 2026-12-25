import XCTest
@testable import EmberCore

final class LuxSignalFilterTests: XCTestCase {
    func testWeberFechnerLogNormalizationKeyPoints() {
        let ceiling = 500.0
        let b0 = LuxSignalFilter.normalizeBrightness(lux: 0, ceiling: ceiling)
        let b10 = LuxSignalFilter.normalizeBrightness(lux: 10, ceiling: ceiling)
        let b50 = LuxSignalFilter.normalizeBrightness(lux: 50, ceiling: ceiling)
        let b500 = LuxSignalFilter.normalizeBrightness(lux: 500, ceiling: ceiling)
        let b5000 = LuxSignalFilter.normalizeBrightness(lux: 5000, ceiling: ceiling)

        XCTAssertEqual(b0, 0.0, accuracy: 1e-6)
        XCTAssertEqual(b10, log10(11.0) / log10(501.0), accuracy: 1e-6)
        XCTAssertEqual(b50, log10(51.0) / log10(501.0), accuracy: 1e-6)
        XCTAssertEqual(b500, 1.0, accuracy: 1e-6)
        XCTAssertEqual(b5000, 1.0, accuracy: 1e-6)

        // Strictly monotonic across key points, darkness complements brightness
        XCTAssertLessThan(b0, b10)
        XCTAssertLessThan(b10, b50)
        XCTAssertLessThan(b50, b500)
        XCTAssertEqual(LuxSignalFilter.rawDarkness(lux: 0, ceiling: ceiling), 1.0, accuracy: 1e-6)
        XCTAssertEqual(LuxSignalFilter.rawDarkness(lux: 500, ceiling: ceiling), 0.0, accuracy: 1e-6)

        // NaN, Infinity, and negative values sanitize cleanly to 0 lux (darkness 1.0)
        XCTAssertEqual(LuxSignalFilter.normalizeBrightness(lux: -42), 0.0, accuracy: 1e-6)
        XCTAssertEqual(LuxSignalFilter.normalizeBrightness(lux: .nan), 0.0, accuracy: 1e-6)
        XCTAssertEqual(LuxSignalFilter.normalizeBrightness(lux: .infinity), 0.0, accuracy: 1e-6)
    }

    func testThreeSecondBrightSpikeRejection() {
        var filter = LuxSignalFilter()

        // Settle in a steady dark room (15 lux) for 10 seconds
        var baseline = filter.update(rawLux: 15.0, dt: 1.0)
        for _ in 0..<9 {
            baseline = filter.update(rawLux: 15.0, dt: 1.0)
        }
        XCTAssertGreaterThan(baseline.filteredDarkness, 0.50)

        // Inject a 3-second 400 lux lamp spike
        var lowestDarknessDuringSpike = baseline.filteredDarkness
        var peakFilteredLuxDuringSpike = baseline.filteredLux
        for _ in 0..<3 {
            let out = filter.update(rawLux: 400.0, dt: 1.0)
            lowestDarknessDuringSpike = min(lowestDarknessDuringSpike, out.filteredDarkness)
            peakFilteredLuxDuringSpike = max(peakFilteredLuxDuringSpike, out.filteredLux)
        }

        // Filter must crush the spike: darkness must not collapse and lux stays well below 400
        XCTAssertGreaterThan(
            lowestDarknessDuringSpike,
            baseline.filteredDarkness - 0.12,
            "3s lamp spike should not cause darkness score to crash"
        )
        XCTAssertLessThan(
            peakFilteredLuxDuringSpike,
            80.0,
            "3s 400-lux spike should not cause a cold flash"
        )

        // Return to 15 lux and verify quick recovery
        var recovered = filter.update(rawLux: 15.0, dt: 1.0)
        for _ in 0..<9 {
            recovered = filter.update(rawLux: 15.0, dt: 1.0)
        }
        XCTAssertEqual(recovered.filteredDarkness, baseline.filteredDarkness, accuracy: 0.08)
    }

    func testAsymmetricDarkeningFasterThanBrightening() {
        var darkeningFilter = LuxSignalFilter()
        var brighteningFilter = LuxSignalFilter()

        // Seed at opposite extremes
        let startBright = darkeningFilter.update(rawLux: 500.0, dt: 1.0)
        let startDark = brighteningFilter.update(rawLux: 0.0, dt: 1.0)
        XCTAssertEqual(startBright.filteredDarkness, 0.0, accuracy: 1e-6)
        XCTAssertEqual(startDark.filteredDarkness, 1.0, accuracy: 1e-6)

        // Step both across the full range for 10 seconds
        var darkenOut = startBright
        var brightenOut = startDark
        for _ in 0..<10 {
            darkenOut = darkeningFilter.update(rawLux: 0.0, dt: 1.0)
            brightenOut = brighteningFilter.update(rawLux: 500.0, dt: 1.0)
        }

        let darkeningProgress = darkenOut.filteredDarkness - startBright.filteredDarkness
        let brighteningProgress = startDark.filteredDarkness - brightenOut.filteredDarkness

        XCTAssertGreaterThan(
            darkeningProgress,
            brighteningProgress,
            "Darkening (tau=8s) must converge faster than brightening (tau=18s)"
        )
    }

    func testHysteresisDeadbandAndForceCommit() {
        var filter = LuxSignalFilter()

        let first = filter.applyHysteresis(targetKelvin: 3000.0)
        XCTAssertEqual(first.appliedKelvin, 3000.0, accuracy: 1e-5)
        XCTAssertFalse(first.suppressed)

        // Small +/- 15K oscillations stay suppressed
        let plus15 = filter.applyHysteresis(targetKelvin: 3015.0)
        XCTAssertEqual(plus15.appliedKelvin, 3000.0, accuracy: 1e-5)
        XCTAssertTrue(plus15.suppressed)

        let minus15 = filter.applyHysteresis(targetKelvin: 2985.0)
        XCTAssertEqual(minus15.appliedKelvin, 3000.0, accuracy: 1e-5)
        XCTAssertTrue(minus15.suppressed)

        // Genuine >= 40K shift passes through
        let plus45 = filter.applyHysteresis(targetKelvin: 3045.0)
        XCTAssertEqual(plus45.appliedKelvin, 3045.0, accuracy: 1e-5)
        XCTAssertFalse(plus45.suppressed)

        // forceCommit bypasses the deadband
        let forced = filter.applyHysteresis(targetKelvin: 3055.0, forceCommit: true)
        XCTAssertEqual(forced.appliedKelvin, 3055.0, accuracy: 1e-5)
        XCTAssertFalse(forced.suppressed)
    }
}
