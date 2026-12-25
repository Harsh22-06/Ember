import Foundation

/// Curated night warmth & dimming presets plus `.custom` when control points are edited.
public enum NightPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case campfire
    case darkroom
    case lateNightCoder
    case windDown
    case custom

    public static let selectablePresets: [NightPreset] = [
        .campfire, .darkroom, .lateNightCoder, .windDown
    ]

    public var id: String { rawValue }

    /// Compact label for preset segments.
    public var pillLabel: String {
        switch self {
        case .campfire: return "Campfire"
        case .darkroom: return "Darkroom"
        case .lateNightCoder: return "Coder"
        case .windDown: return "Wind-Down"
        case .custom: return "Custom"
        }
    }

    /// Full human-readable name.
    public var displayName: String {
        switch self {
        case .campfire: return "Campfire"
        case .darkroom: return "Darkroom"
        case .lateNightCoder: return "Late-Night Coder"
        case .windDown: return "Wind-Down"
        case .custom: return "Custom"
        }
    }

    public var summary: String {
        switch self {
        case .campfire: return "Gradual cozy amber down to 2400K"
        case .darkroom: return "Deep zero-blue crimson shift to 1600K"
        case .lateNightCoder: return "Gentle 3200K warmth, zero dimming"
        case .windDown: return "2000K warmth with progressive dimming"
        case .custom: return "Custom curve points"
        }
    }

    public var defaultCurve: CircadianCurve {
        switch self {
        case .campfire, .custom:
            return CircadianCurve(
                duskStart: CurveControlPoint(role: .duskStart, nightHour: 2.0, kelvin: 5200, brightness: 1.0),
                nightPeak: CurveControlPoint(role: .nightPeak, nightHour: 5.5, kelvin: 3200, brightness: 1.0),
                deepEmber: CurveControlPoint(role: .deepEmber, nightHour: 7.5, kelvin: 2400, brightness: 0.92)
            )
        case .darkroom:
            return CircadianCurve(
                duskStart: CurveControlPoint(role: .duskStart, nightHour: 1.5, kelvin: 4400, brightness: 1.0),
                nightPeak: CurveControlPoint(role: .nightPeak, nightHour: 4.5, kelvin: 2400, brightness: 0.90),
                deepEmber: CurveControlPoint(role: .deepEmber, nightHour: 6.5, kelvin: 1600, brightness: 0.72)
            )
        case .lateNightCoder:
            return CircadianCurve(
                duskStart: CurveControlPoint(role: .duskStart, nightHour: 2.5, kelvin: 5400, brightness: 1.0),
                nightPeak: CurveControlPoint(role: .nightPeak, nightHour: 5.5, kelvin: 3800, brightness: 1.0),
                deepEmber: CurveControlPoint(role: .deepEmber, nightHour: 7.5, kelvin: 3200, brightness: 1.0)
            )
        case .windDown:
            return CircadianCurve(
                duskStart: CurveControlPoint(role: .duskStart, nightHour: 2.0, kelvin: 4800, brightness: 1.0),
                nightPeak: CurveControlPoint(role: .nightPeak, nightHour: 5.0, kelvin: 2700, brightness: 0.85),
                deepEmber: CurveControlPoint(role: .deepEmber, nightHour: 7.0, kelvin: 2000, brightness: 0.50)
            )
        }
    }
}

/// Identifies the three draggable control points along the 6 PM – 6 AM curve.
public enum ControlPointRole: String, Codable, CaseIterable, Sendable {
    case duskStart
    case nightPeak
    case deepEmber

    public var label: String {
        switch self {
        case .duskStart: return "Dusk Start"
        case .nightPeak: return "Night Peak"
        case .deepEmber: return "Deep Ember"
        }
    }
}

/// A draggable control point on the evening-to-morning schedule curve.
/// `nightHour` spans `0.0` (6:00 PM) through `6.0` (12:00 AM) to `12.0` (6:00 AM).
public struct CurveControlPoint: Codable, Equatable, Identifiable, Sendable {
    public let role: ControlPointRole
    public var nightHour: Double
    public var kelvin: Double
    public var brightness: Double

    public var id: ControlPointRole { role }

    public init(role: ControlPointRole, nightHour: Double, kelvin: Double, brightness: Double = 1.0) {
        self.role = role
        self.nightHour = nightHour
        self.kelvin = kelvin
        self.brightness = brightness
    }
}

/// Progressive 6 PM – 6 AM color temperature and dimming curve evaluated with
/// Fritsch-Carlson monotone cubic Hermite interpolation (C1 smooth, exact pass-through, zero overshoot).
public struct CircadianCurve: Codable, Equatable, Sendable {
    public static let totalNightHours: Double = 12.0
    public static let minPointSeparation: Double = 0.5

    public var duskStart: CurveControlPoint
    public var nightPeak: CurveControlPoint
    public var deepEmber: CurveControlPoint

    public init(
        duskStart: CurveControlPoint,
        nightPeak: CurveControlPoint,
        deepEmber: CurveControlPoint
    ) {
        self.duskStart = duskStart
        self.nightPeak = nightPeak
        self.deepEmber = deepEmber
    }

    public static func preset(_ preset: NightPreset) -> CircadianCurve {
        preset.defaultCurve
    }

    public var points: [CurveControlPoint] {
        [duskStart, nightPeak, deepEmber]
    }

    public func point(for role: ControlPointRole) -> CurveControlPoint {
        switch role {
        case .duskStart: return duskStart
        case .nightPeak: return nightPeak
        case .deepEmber: return deepEmber
        }
    }

    /// Updates a control point while clamping Kelvin and preserving strict chronological ordering.
    public mutating func updatePoint(_ role: ControlPointRole, nightHour: Double, kelvin: Double) {
        let clampedK = KelvinColorMath.clamp(kelvin, min: KelvinColorMath.minKelvin, max: KelvinColorMath.maxKelvin)
        let sep = Self.minPointSeparation

        switch role {
        case .duskStart:
            let upper = Swift.max(sep, nightPeak.nightHour - sep)
            duskStart.nightHour = KelvinColorMath.clamp(nightHour, min: sep, max: upper)
            duskStart.kelvin = clampedK

        case .nightPeak:
            let lower = duskStart.nightHour + sep
            let upper = Swift.max(lower, deepEmber.nightHour - sep)
            nightPeak.nightHour = KelvinColorMath.clamp(nightHour, min: lower, max: upper)
            nightPeak.kelvin = clampedK

        case .deepEmber:
            let lower = nightPeak.nightHour + sep
            deepEmber.nightHour = KelvinColorMath.clamp(nightHour, min: lower, max: 11.25)
            deepEmber.kelvin = clampedK
        }
    }

    /// Evaluates color temperature and brightness at a `nightHour` in `0.0...12.0` (`6 PM...6 AM`).
    public func evaluate(nightHour: Double) -> DisplayTarget {
        guard nightHour > 0.0 && nightHour < Self.totalNightHours else {
            return .neutral
        }

        let knots = buildKnots()
        let xs = knots.map(\.x)
        let ks = knots.map(\.kelvin)
        let bs = knots.map(\.brightness)

        let kelvin = Self.evaluateMonotoneCubicHermite(x: nightHour, xs: xs, ys: ks)
        let brightness = Self.evaluateMonotoneCubicHermite(x: nightHour, xs: xs, ys: bs)

        return DisplayTarget(kelvin: kelvin, brightness: brightness).clamped
    }

    /// Evaluates color temperature and brightness for a real clock date (neutral during 6 AM – 6 PM).
    public func evaluate(date: Date, calendar: Calendar = .current) -> DisplayTarget {
        guard let nightHour = Self.nightHour(for: date, calendar: calendar) else {
            return .neutral
        }
        return evaluate(nightHour: nightHour)
    }

    /// Normalized circadian progression `C(t)` in `[0.0, 1.0]` relative to this curve's warmest point.
    /// Returns `0.0` during daytime and ramps smoothly to `1.0` at deep night for every preset.
    public func circadianIntensity(nightHour: Double) -> Double {
        guard nightHour > 0.0 && nightHour < Self.totalNightHours else {
            return 0.0
        }
        let minK = Swift.min(duskStart.kelvin, Swift.min(nightPeak.kelvin, deepEmber.kelvin))
        let span = Swift.max(1.0, KelvinColorMath.maxKelvin - minK)
        let currentK = evaluate(nightHour: nightHour).kelvin
        return KelvinColorMath.clamp((KelvinColorMath.maxKelvin - currentK) / span, min: 0.0, max: 1.0)
    }

    /// Normalized circadian progression `C(t)` in `[0.0, 1.0]` for a real clock date.
    public func circadianIntensity(at date: Date, calendar: Calendar = .current) -> Double {
        guard let nightHour = Self.nightHour(for: date, calendar: calendar) else {
            return 0.0
        }
        return circadianIntensity(nightHour: nightHour)
    }

    /// Maps a date into `0.0..<12.0` for `18:00..<06:00`, or `nil` during daytime (`06:00..<18:00`).
    public static func nightHour(for date: Date, calendar: Calendar = .current) -> Double? {
        let components = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hour = Double(components.hour ?? 0)
        let minute = Double(components.minute ?? 0)
        let second = Double(components.second ?? 0)
        let clockHour = hour + minute / 60.0 + second / 3600.0

        if clockHour >= 18.0 {
            return clockHour - 18.0
        } else if clockHour < 6.0 {
            return clockHour + 6.0
        } else {
            return nil
        }
    }

    /// Formats a `nightHour` (`0.0...12.0`) into a friendly 12-hour clock label such as `"11:30 PM"`.
    public static func formatNightHour(_ nightHour: Double) -> String {
        let clamped = KelvinColorMath.clamp(nightHour, min: 0.0, max: totalNightHours)
        let totalMinutes = Int((clamped * 60.0).rounded())
        let clockMinutes = (18 * 60 + totalMinutes) % (24 * 60)
        let hour24 = clockMinutes / 60
        let minute = clockMinutes % 60
        let suffix = hour24 >= 12 ? "PM" : "AM"
        let hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12
        return String(format: "%d:%02d %@", hour12, minute, suffix)
    }

    /// Returns the next 6:00 AM strictly after `date`.
    public static func nextDawnDate(after date: Date, calendar: Calendar = .current) -> Date {
        let startOfDay = calendar.startOfDay(for: date)
        let todaySixAM = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: startOfDay)
            ?? startOfDay.addingTimeInterval(6 * 3600)
        if date < todaySixAM {
            return todaySixAM
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfDay)
            ?? startOfDay.addingTimeInterval(24 * 3600)
        return calendar.date(bySettingHour: 6, minute: 0, second: 0, of: tomorrow)
            ?? tomorrow.addingTimeInterval(6 * 3600)
    }

    // MARK: - Private Monotone Cubic Hermite (Fritsch-Carlson)

    private struct Knot {
        let x: Double
        let kelvin: Double
        let brightness: Double
    }

    private func buildKnots() -> [Knot] {
        var knots: [Knot] = [
            Knot(x: 0.0, kelvin: KelvinColorMath.maxKelvin, brightness: KelvinColorMath.maxBrightness)
        ]

        // Keep early evening neutral daylight until ~1h before Dusk Start when space allows
        if duskStart.nightHour > 1.25 {
            knots.append(
                Knot(x: duskStart.nightHour - 1.0, kelvin: KelvinColorMath.maxKelvin, brightness: KelvinColorMath.maxBrightness)
            )
        }

        knots.append(Knot(x: duskStart.nightHour, kelvin: duskStart.kelvin, brightness: duskStart.brightness))
        knots.append(Knot(x: nightPeak.nightHour, kelvin: nightPeak.kelvin, brightness: nightPeak.brightness))
        knots.append(Knot(x: deepEmber.nightHour, kelvin: deepEmber.kelvin, brightness: deepEmber.brightness))

        // Hold deep ember warmth until ~4:30 AM before ramping smoothly back to daylight at 6:00 AM
        if deepEmber.nightHour < 10.5 {
            knots.append(Knot(x: 10.5, kelvin: deepEmber.kelvin, brightness: deepEmber.brightness))
        }

        knots.append(Knot(x: Self.totalNightHours, kelvin: KelvinColorMath.maxKelvin, brightness: KelvinColorMath.maxBrightness))
        return knots
    }

    private static func evaluateMonotoneCubicHermite(x: Double, xs: [Double], ys: [Double]) -> Double {
        let count = xs.count
        guard count >= 2 else { return ys.first ?? 0.0 }
        if x <= xs[0] { return ys[0] }
        if x >= xs[count - 1] { return ys[count - 1] }

        let segCount = count - 1
        var hs = [Double](repeating: 0, count: segCount)
        var ds = [Double](repeating: 0, count: segCount)

        for i in 0..<segCount {
            let h = xs[i + 1] - xs[i]
            hs[i] = h
            ds[i] = h > 1e-12 ? (ys[i + 1] - ys[i]) / h : 0.0
        }

        var ms = [Double](repeating: 0, count: count)
        ms[0] = ds[0]
        ms[count - 1] = ds[segCount - 1]

        for i in 1..<segCount {
            let dPrev = ds[i - 1]
            let dNext = ds[i]
            if dPrev * dNext <= 0.0 {
                ms[i] = 0.0
            } else {
                let w1 = 2.0 * hs[i] + hs[i - 1]
                let w2 = hs[i] + 2.0 * hs[i - 1]
                ms[i] = (w1 + w2) / (w1 / dPrev + w2 / dNext)
            }
        }

        // Fritsch-Carlson monotonicity clamp
        for i in 0..<segCount {
            let d = ds[i]
            if abs(d) < 1e-12 {
                ms[i] = 0.0
                ms[i + 1] = 0.0
            } else {
                let alpha = ms[i] / d
                let beta = ms[i + 1] / d
                let s = alpha * alpha + beta * beta
                if s > 9.0 {
                    let tau = 3.0 / sqrt(s)
                    ms[i] = tau * alpha * d
                    ms[i + 1] = tau * beta * d
                }
            }
        }

        // Locate segment
        var idx = 0
        for i in 0..<segCount {
            if x >= xs[i] && x <= xs[i + 1] {
                idx = i
                break
            }
        }

        let h = hs[idx]
        guard h > 1e-12 else { return ys[idx] }
        let t = (x - xs[idx]) / h
        let t2 = t * t
        let t3 = t2 * t

        let h00 = 2.0 * t3 - 3.0 * t2 + 1.0
        let h10 = t3 - 2.0 * t2 + t
        let h01 = -2.0 * t3 + 3.0 * t2
        let h11 = t3 - t2

        let value = h00 * ys[idx] + h10 * h * ms[idx] + h01 * ys[idx + 1] + h11 * h * ms[idx + 1]
        let lower = Swift.min(ys[idx], ys[idx + 1])
        let upper = Swift.max(ys[idx], ys[idx + 1])
        return KelvinColorMath.clamp(value, min: lower, max: upper)
    }
}

public typealias ScheduleCurve = CircadianCurve
