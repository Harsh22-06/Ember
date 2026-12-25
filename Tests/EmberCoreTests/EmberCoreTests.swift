import XCTest
@testable import EmberCore

final class EmberCoreTests: XCTestCase {
    func testKelvinToRGBNeutralAndMonotonicity() {
        let neutral = ColorMath.kelvinToRGB(6500)
        XCTAssertEqual(neutral.red, 1.0, accuracy: 1e-5)
        XCTAssertEqual(neutral.green, 1.0, accuracy: 1e-5)
        XCTAssertEqual(neutral.blue, 1.0, accuracy: 1e-5)

        var previous = ColorMath.kelvinToRGB(1600)
        XCTAssertEqual(previous.red, 1.0, accuracy: 1e-5)
        XCTAssertEqual(previous.blue, 0.0, accuracy: 1e-5)
        XCTAssertLessThan(previous.green, 0.35, "1600K should taper into deep crimson")

        var k = 1700.0
        while k <= 6500.0 {
            let current = ColorMath.kelvinToRGB(k)
            XCTAssertGreaterThanOrEqual(current.green, previous.green, "Green should be monotonic at \(k)K")
            XCTAssertGreaterThanOrEqual(current.blue, previous.blue, "Blue should be monotonic at \(k)K")
            XCTAssertEqual(current.red, 1.0, accuracy: 1e-5)
            previous = current
            k += 100.0
        }
    }

    func testLUTSafetyFloorAndLength() {
        let lutZero = ColorMath.buildLUT(kelvin: 6500, brightness: 0.0)
        let lutNegative = ColorMath.buildLUT(kelvin: 6500, brightness: -1.0)
        let lutFloor = ColorMath.buildLUT(kelvin: 6500, brightness: ColorMath.minBrightness)

        XCTAssertEqual(lutZero.red.count, ColorMath.lutSize)
        XCTAssertEqual(lutZero.green.count, ColorMath.lutSize)
        XCTAssertEqual(lutZero.blue.count, ColorMath.lutSize)

        // Zero and negative brightness must strictly clamp to the 30% safety floor
        XCTAssertEqual(lutZero, lutFloor)
        XCTAssertEqual(lutNegative, lutFloor)
        XCTAssertEqual(lutZero.red.last ?? 0, Float(ColorMath.minBrightness), accuracy: 1e-5)

        for value in lutZero.red + lutZero.green + lutZero.blue {
            XCTAssertGreaterThanOrEqual(value, 0.0)
            XCTAssertLessThanOrEqual(value, 1.0)
        }
    }

    func testCubicEaseInOut() {
        XCTAssertEqual(ColorMath.cubicEaseInOut(0.0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(ColorMath.cubicEaseInOut(0.5), 0.5, accuracy: 1e-6)
        XCTAssertEqual(ColorMath.cubicEaseInOut(1.0), 1.0, accuracy: 1e-6)
        XCTAssertEqual(ColorMath.cubicEaseInOut(-0.5), 0.0, accuracy: 1e-6)
        XCTAssertEqual(ColorMath.cubicEaseInOut(1.5), 1.0, accuracy: 1e-6)

        var prev = -1.0
        for step in 0...100 {
            let t = Double(step) / 100.0
            let eased = ColorMath.cubicEaseInOut(t)
            XCTAssertGreaterThanOrEqual(eased, prev)
            XCTAssertEqual(eased + ColorMath.cubicEaseInOut(1.0 - t), 1.0, accuracy: 1e-6)
            prev = eased
        }
    }

    func testScheduleCurvePresetsAndBounds() {
        let calendar = Calendar(identifier: .gregorian)
        let midday = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12, minute: 0))!
        let sixAM = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 6, minute: 0))!

        for preset in NightPreset.selectablePresets {
            let curve = ScheduleCurve.preset(preset)

            // Daytime and exact dawn must be neutral
            XCTAssertEqual(curve.evaluate(date: midday, calendar: calendar), .neutral)
            XCTAssertEqual(curve.evaluate(date: sixAM, calendar: calendar), .neutral)
            XCTAssertEqual(curve.evaluate(nightHour: 0.0), .neutral)
            XCTAssertEqual(curve.evaluate(nightHour: 12.0), .neutral)

            // Exact pass-through at all 3 control points
            for point in curve.points {
                let eval = curve.evaluate(nightHour: point.nightHour)
                XCTAssertEqual(eval.kelvin, point.kelvin, accuracy: 1e-3, "\(preset) \(point.role) Kelvin")
                XCTAssertEqual(eval.brightness, point.brightness, accuracy: 1e-3, "\(preset) \(point.role) brightness")
            }

            // No overshoot across 100 sampled points
            let minExpectedK = curve.points.map(\.kelvin).min()!
            let minExpectedB = curve.points.map(\.brightness).min()!
            for i in 0...100 {
                let h = Double(i) / 100.0 * ScheduleCurve.totalNightHours
                let val = curve.evaluate(nightHour: h)
                XCTAssertGreaterThanOrEqual(val.kelvin, minExpectedK - 1e-3)
                XCTAssertLessThanOrEqual(val.kelvin, ColorMath.maxKelvin + 1e-3)
                XCTAssertGreaterThanOrEqual(val.brightness, Swift.max(ColorMath.minBrightness, minExpectedB) - 1e-3)
                XCTAssertLessThanOrEqual(val.brightness, ColorMath.maxBrightness + 1e-3)
            }
        }

        // Preset-specific contracts
        let coder = ScheduleCurve.preset(.lateNightCoder)
        for i in 0...50 {
            let h = Double(i) / 50.0 * ScheduleCurve.totalNightHours
            XCTAssertEqual(coder.evaluate(nightHour: h).brightness, 1.0, accuracy: 1e-5)
        }

        let darkroom = ScheduleCurve.preset(.darkroom)
        XCTAssertEqual(darkroom.deepEmber.kelvin, 1600.0, accuracy: 1e-3)

        let windDown = ScheduleCurve.preset(.windDown)
        XCTAssertEqual(windDown.deepEmber.kelvin, 2000.0, accuracy: 1e-3)
        XCTAssertGreaterThanOrEqual(windDown.evaluate(nightHour: windDown.deepEmber.nightHour).brightness, ColorMath.minBrightness)
    }

    func testControlPointChronologicalClamping() {
        var curve = ScheduleCurve.preset(.campfire)

        // Attempt to drag Dusk Start past Night Peak
        curve.updatePoint(.duskStart, nightHour: 10.0, kelvin: 500.0)
        XCTAssertLessThanOrEqual(curve.duskStart.nightHour, curve.nightPeak.nightHour - ScheduleCurve.minPointSeparation)
        XCTAssertEqual(curve.duskStart.kelvin, ColorMath.minKelvin, accuracy: 1e-5)

        // Attempt to drag Night Peak before Dusk Start
        curve.updatePoint(.nightPeak, nightHour: 0.0, kelvin: 9000.0)
        XCTAssertGreaterThanOrEqual(curve.nightPeak.nightHour, curve.duskStart.nightHour + ScheduleCurve.minPointSeparation)
        XCTAssertEqual(curve.nightPeak.kelvin, ColorMath.maxKelvin, accuracy: 1e-5)

        // Attempt to drag Deep Ember past 6 AM
        curve.updatePoint(.deepEmber, nightHour: 15.0, kelvin: 1800.0)
        XCTAssertLessThanOrEqual(curve.deepEmber.nightHour, 11.25)
    }

    func testNextDawnDateAndFormatting() {
        let calendar = Calendar(identifier: .gregorian)
        let ninePM = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 21, minute: 0))!
        let nextAfterNinePM = ScheduleCurve.nextDawnDate(after: ninePM, calendar: calendar)
        XCTAssertEqual(calendar.component(.day, from: nextAfterNinePM), 26)
        XCTAssertEqual(calendar.component(.hour, from: nextAfterNinePM), 6)

        let twoAM = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 2, minute: 0))!
        let nextAfterTwoAM = ScheduleCurve.nextDawnDate(after: twoAM, calendar: calendar)
        XCTAssertEqual(calendar.component(.day, from: nextAfterTwoAM), 26)
        XCTAssertEqual(calendar.component(.hour, from: nextAfterTwoAM), 6)

        XCTAssertEqual(ScheduleCurve.formatNightHour(0.0), "6:00 PM")
        XCTAssertEqual(ScheduleCurve.formatNightHour(5.5), "11:30 PM")
        XCTAssertEqual(ScheduleCurve.formatNightHour(7.5), "1:30 AM")
        XCTAssertEqual(ScheduleCurve.formatNightHour(12.0), "6:00 AM")
    }

    func testSettingsPersistenceAndReset() {
        let suiteName = "com.ember.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = EmberSettingsStore(userDefaults: defaults)
        XCTAssertTrue(store.isEnabled)
        XCTAssertEqual(store.selectedPreset, .campfire)

        var customCurve = ScheduleCurve.preset(.darkroom)
        customCurve.updatePoint(.nightPeak, nightHour: 5.0, kelvin: 2200)

        store.isEnabled = false
        store.selectedPreset = .custom
        store.curve = customCurve
        store.vignetteEnabled = true
        store.soundscapeMode = .hearthCrackle
        store.soundscapeVolume = 0.72
        store.pausedApps = [PausedAppEntry(bundleIdentifier: "org.videolan.vlc", displayName: "VLC")]

        let reloaded = EmberSettingsStore(userDefaults: defaults)
        XCTAssertFalse(reloaded.isEnabled)
        XCTAssertEqual(reloaded.selectedPreset, .custom)
        XCTAssertEqual(reloaded.curve, customCurve)
        XCTAssertTrue(reloaded.vignetteEnabled)
        XCTAssertEqual(reloaded.soundscapeMode, .hearthCrackle)
        XCTAssertEqual(reloaded.soundscapeVolume, 0.72, accuracy: 1e-5)
        XCTAssertEqual(reloaded.pausedApps.count, 1)
        XCTAssertEqual(reloaded.pausedApps.first?.displayName, "VLC")

        reloaded.resetToDefaults()
        XCTAssertTrue(reloaded.isEnabled)
        XCTAssertEqual(reloaded.selectedPreset, .campfire)
        XCTAssertFalse(reloaded.vignetteEnabled)
        XCTAssertEqual(reloaded.soundscapeMode, .brownNoise)
        XCTAssertEqual(reloaded.soundscapeVolume, 0.45, accuracy: 1e-5)
        XCTAssertTrue(reloaded.pausedApps.isEmpty)
        XCTAssertTrue(reloaded.adaptiveModeEnabled)
        XCTAssertEqual(reloaded.adaptiveStrength, .balanced)
    }

    func testAdaptiveSettingsPersistence() {
        let suiteName = "com.ember.tests.adaptive.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = EmberSettingsStore(userDefaults: defaults)
        XCTAssertTrue(store.adaptiveModeEnabled)
        XCTAssertEqual(store.adaptiveStrength, .balanced)

        store.adaptiveModeEnabled = false
        store.adaptiveStrength = .dynamic

        let reloaded = EmberSettingsStore(userDefaults: defaults)
        XCTAssertFalse(reloaded.adaptiveModeEnabled)
        XCTAssertEqual(reloaded.adaptiveStrength, .dynamic)
    }

    func testRingBufferWrapAroundAndOrder() {
        var buffer = RingBuffer<Int>(capacity: 4)
        XCTAssertTrue(buffer.isEmpty)
        XCTAssertNil(buffer.latest)

        buffer.append(1)
        buffer.append(2)
        buffer.append(3)
        XCTAssertEqual(buffer.elements, [1, 2, 3])
        XCTAssertEqual(buffer.latest, 3)
        XCTAssertFalse(buffer.isFull)

        buffer.append(4)
        XCTAssertTrue(buffer.isFull)
        XCTAssertEqual(buffer.elements, [1, 2, 3, 4])

        buffer.append(5)
        buffer.append(6)
        XCTAssertEqual(buffer.count, 4)
        XCTAssertEqual(buffer.elements, [3, 4, 5, 6])
        XCTAssertEqual(buffer[0], 3)
        XCTAssertEqual(buffer[3], 6)
        XCTAssertEqual(buffer.latest, 6)

        buffer.removeAll()
        XCTAssertTrue(buffer.isEmpty)
        XCTAssertNil(buffer.latest)
    }
}
