import Foundation

/// Procedural ambient audio modes synthesized in real time by `SoundscapeEngine`.
public enum SoundscapeMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case brownNoise
    case softRain
    case hearthCrackle

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .brownNoise: return "Brown"
        case .softRain: return "Rain"
        case .hearthCrackle: return "Hearth"
        }
    }

    public var symbolName: String {
        switch self {
        case .brownNoise: return "waveform"
        case .softRain: return "cloud.rain.fill"
        case .hearthCrackle: return "flame"
        }
    }
}

/// Persisted entry for an app where Ember automatically pauses.
public struct PausedAppEntry: Codable, Equatable, Identifiable, Sendable {
    public let bundleIdentifier: String
    public let displayName: String

    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, displayName: String) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
    }
}

/// `UserDefaults`-backed persistence layer for all Ember settings.
public final class EmberSettingsStore {
    private enum Keys {
        static let isEnabled = "ember.isEnabled"
        static let selectedPreset = "ember.selectedPreset"
        static let curve = "ember.curve"
        static let vignetteEnabled = "ember.vignetteEnabled"
        static let soundscapeMode = "ember.soundscapeMode"
        static let soundscapeVolume = "ember.soundscapeVolume"
        static let pausedApps = "ember.pausedApps"
        static let adaptiveModeEnabled = "ember.adaptiveModeEnabled"
        static let adaptiveStrength = "ember.adaptiveStrength"
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults
    }

    public var isEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.isEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.isEnabled)
        }
        set { defaults.set(newValue, forKey: Keys.isEnabled) }
    }

    public var selectedPreset: NightPreset {
        get {
            guard let raw = defaults.string(forKey: Keys.selectedPreset),
                  let preset = NightPreset(rawValue: raw)
            else {
                return .campfire
            }
            return preset
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.selectedPreset) }
    }

    public var curve: ScheduleCurve {
        get {
            guard let data = defaults.data(forKey: Keys.curve),
                  let decoded = try? decoder.decode(ScheduleCurve.self, from: data)
            else {
                return .preset(.campfire)
            }
            return decoded
        }
        set {
            if let data = try? encoder.encode(newValue) {
                defaults.set(data, forKey: Keys.curve)
            }
        }
    }

    public var vignetteEnabled: Bool {
        get { defaults.bool(forKey: Keys.vignetteEnabled) }
        set { defaults.set(newValue, forKey: Keys.vignetteEnabled) }
    }

    public var soundscapeMode: SoundscapeMode {
        get {
            guard let raw = defaults.string(forKey: Keys.soundscapeMode),
                  let mode = SoundscapeMode(rawValue: raw)
            else {
                return .brownNoise
            }
            return mode
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.soundscapeMode) }
    }

    public var soundscapeVolume: Double {
        get {
            if defaults.object(forKey: Keys.soundscapeVolume) == nil {
                return 0.45
            }
            return ColorMath.clamp(defaults.double(forKey: Keys.soundscapeVolume), min: 0.0, max: 1.0)
        }
        set {
            defaults.set(ColorMath.clamp(newValue, min: 0.0, max: 1.0), forKey: Keys.soundscapeVolume)
        }
    }

    public var pausedApps: [PausedAppEntry] {
        get {
            guard let data = defaults.data(forKey: Keys.pausedApps),
                  let entries = try? decoder.decode([PausedAppEntry].self, from: data)
            else {
                return []
            }
            return entries
        }
        set {
            if let data = try? encoder.encode(newValue) {
                defaults.set(data, forKey: Keys.pausedApps)
            }
        }
    }

    public var adaptiveModeEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.adaptiveModeEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.adaptiveModeEnabled)
        }
        set { defaults.set(newValue, forKey: Keys.adaptiveModeEnabled) }
    }

    public var adaptiveStrength: AdaptiveStrength {
        get {
            guard let raw = defaults.string(forKey: Keys.adaptiveStrength),
                  let strength = AdaptiveStrength(rawValue: raw)
            else {
                return .balanced
            }
            return strength
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.adaptiveStrength) }
    }

    public func resetToDefaults() {
        isEnabled = true
        selectedPreset = .campfire
        curve = .preset(.campfire)
        vignetteEnabled = false
        soundscapeMode = .brownNoise
        soundscapeVolume = 0.45
        pausedApps = []
        adaptiveModeEnabled = true
        adaptiveStrength = .balanced
    }
}
