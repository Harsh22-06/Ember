import Foundation

/// RGB channel multipliers in `[0.0, 1.0]`.
public struct RGBMultipliers: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double

    public static let identity = RGBMultipliers(red: 1.0, green: 1.0, blue: 1.0)

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// Target color temperature and software dimming state for displays.
public struct DisplayTarget: Equatable, Codable, Sendable {
    public var kelvin: Double
    public var brightness: Double

    public static let neutral = DisplayTarget(
        kelvin: KelvinColorMath.maxKelvin,
        brightness: KelvinColorMath.maxBrightness
    )

    public init(kelvin: Double, brightness: Double = KelvinColorMath.maxBrightness) {
        self.kelvin = kelvin
        self.brightness = brightness
    }

    public var clamped: DisplayTarget {
        DisplayTarget(
            kelvin: KelvinColorMath.clamp(kelvin, min: KelvinColorMath.minKelvin, max: KelvinColorMath.maxKelvin),
            brightness: KelvinColorMath.clamp(brightness, min: KelvinColorMath.minBrightness, max: KelvinColorMath.maxBrightness)
        )
    }

    public var isNeutral: Bool {
        abs(kelvin - KelvinColorMath.maxKelvin) < 0.5 && abs(brightness - KelvinColorMath.maxBrightness) < 0.001
    }
}

/// 256-entry RGB gamma transfer lookup table for `CGSetDisplayTransferByTable`.
public struct DisplayLUT: Equatable, Sendable {
    public let red: [Float]
    public let green: [Float]
    public let blue: [Float]

    public init(red: [Float], green: [Float], blue: [Float]) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// Pure color temperature, LUT generation, and easing math utilities.
public enum KelvinColorMath {
    public static let minKelvin: Double = 1600.0
    public static let maxKelvin: Double = 6500.0
    public static let minBrightness: Double = 0.30
    public static let maxBrightness: Double = 1.0
    public static let lutSize: Int = 256

    private static let raw6500Green: Double = rawTannerHellandGreen(temp: maxKelvin / 100.0)
    private static let raw6500Blue: Double = rawTannerHellandBlue(temp: maxKelvin / 100.0)

    /// Converts a color temperature in Kelvin (`1600...6500`) to normalized RGB multipliers
    /// using a Planckian/Tanner Helland approximation normalized to exact `(1, 1, 1)` at `6500K`,
    /// with a C1-smooth crimson taper below `1900K`.
    public static func kelvinToRGB(_ kelvin: Double) -> RGBMultipliers {
        let clampedK = clamp(kelvin, min: minKelvin, max: maxKelvin)
        let temp = clampedK / 100.0

        let red = 1.0
        var green = rawTannerHellandGreen(temp: temp) / raw6500Green
        var blue = rawTannerHellandBlue(temp: temp) / raw6500Blue

        // C1-smooth taper below 1900K for deep zero-blue crimson wind-down
        if clampedK < 1900.0 {
            let t = (1900.0 - clampedK) / 300.0
            green *= (1.0 - 0.35 * t * t)
        }

        green = clamp(green, min: 0.0, max: 1.0)
        blue = clamp(blue, min: 0.0, max: 1.0)

        return RGBMultipliers(red: red, green: green, blue: blue)
    }

    /// Builds a 256-entry RGB transfer LUT scaled by color temperature and software dimming,
    /// strictly enforcing the `30%` minimum brightness safety floor.
    public static func buildLUT(kelvin: Double, brightness: Double) -> DisplayLUT {
        let safeBrightness = clamp(brightness, min: minBrightness, max: maxBrightness)
        let rgb = kelvinToRGB(kelvin)

        let rScale = Float(rgb.red * safeBrightness)
        let gScale = Float(rgb.green * safeBrightness)
        let bScale = Float(rgb.blue * safeBrightness)

        var red = [Float](repeating: 0, count: lutSize)
        var green = [Float](repeating: 0, count: lutSize)
        var blue = [Float](repeating: 0, count: lutSize)

        let denom = Float(lutSize - 1)
        for i in 0..<lutSize {
            let x = Float(i) / denom
            red[i] = min(1.0, max(0.0, x * rScale))
            green[i] = min(1.0, max(0.0, x * gScale))
            blue[i] = min(1.0, max(0.0, x * bScale))
        }

        return DisplayLUT(red: red, green: green, blue: blue)
    }

    /// Normalized warmth fraction where `6500K -> 0.0` and `1600K -> 1.0`.
    public static func warmthFraction(for kelvin: Double) -> Double {
        let clampedK = clamp(kelvin, min: minKelvin, max: maxKelvin)
        return clamp((maxKelvin - clampedK) / (maxKelvin - minKelvin), min: 0.0, max: 1.0)
    }

    /// Integer warmth percentage (`0...100`) where `6500K -> 0%` and `1600K -> 100%`.
    public static func warmthPercentage(for kelvin: Double) -> Int {
        Int((warmthFraction(for: kelvin) * 100.0).rounded())
    }

    /// Converts a warmth fraction (`0.0...1.0`) back to Kelvin (`6500...1600`).
    public static func kelvin(forWarmthFraction warmth: Double) -> Double {
        let clamped = clamp(warmth, min: 0.0, max: 1.0)
        return maxKelvin - clamped * (maxKelvin - minKelvin)
    }

    /// Cubic ease-in-out curve mapping `[0, 1] -> [0, 1]`.
    public static func cubicEaseInOut(_ t: Double) -> Double {
        let x = clamp(t, min: 0.0, max: 1.0)
        if x < 0.5 {
            return 4.0 * x * x * x
        } else {
            return 1.0 - pow(-2.0 * x + 2.0, 3.0) / 2.0
        }
    }

    /// C1-smooth Hermite interpolation between `edge0` and `edge1`.
    public static func smoothstep(edge0: Double, edge1: Double, x: Double) -> Double {
        let span = edge1 - edge0
        guard abs(span) > 1e-12 else { return x >= edge1 ? 1.0 : 0.0 }
        let t = clamp((x - edge0) / span, min: 0.0, max: 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    public static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    public static func clamp(_ value: Double, min lower: Double, max upper: Double) -> Double {
        Swift.min(upper, Swift.max(lower, value))
    }

    private static func rawTannerHellandGreen(temp: Double) -> Double {
        clamp((99.4708025861 * log(temp) - 161.1195681661) / 255.0, min: 0.0, max: 1.0)
    }

    private static func rawTannerHellandBlue(temp: Double) -> Double {
        if temp <= 19.0 {
            return 0.0
        }
        return clamp((138.5177312231 * log(temp - 10.0) - 305.0447927307) / 255.0, min: 0.0, max: 1.0)
    }
}

public typealias ColorMath = KelvinColorMath
