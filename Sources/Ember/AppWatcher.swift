import AppKit
import Combine
import EmberCore
import Foundation

/// Tracks the currently active foreground application (ignoring Ember itself)
/// and manages a persisted whitelist of apps where Ember automatically pauses.
@MainActor
public final class AppWatcher: ObservableObject {
    public struct ActiveAppInfo: Equatable {
        public let bundleIdentifier: String
        public let name: String
        public let icon: NSImage?

        public init(bundleIdentifier: String, name: String, icon: NSImage?) {
            self.bundleIdentifier = bundleIdentifier
            self.name = name
            self.icon = icon
        }
    }

    @Published public private(set) var frontmostApp: ActiveAppInfo?
    @Published public private(set) var pausedApps: [PausedAppEntry]
    @Published public private(set) var isCurrentAppPaused: Bool = false

    public var onAutoPauseStateChanged: ((Bool) -> Void)?

    private let settings: EmberSettingsStore
    private let selfBundleIdentifier: String?
    private var activationObserver: NSObjectProtocol?

    public init(settings: EmberSettingsStore) {
        self.settings = settings
        self.selfBundleIdentifier = Bundle.main.bundleIdentifier
        self.pausedApps = settings.pausedApps

        if let app = NSWorkspace.shared.frontmostApplication {
            handleActivation(of: app, notify: false)
        }

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                guard let self, let app else { return }
                self.handleActivation(of: app, notify: true)
            }
        }
    }

    deinit {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
    }

    public func isPaused(bundleIdentifier: String) -> Bool {
        pausedApps.contains { $0.bundleIdentifier == bundleIdentifier }
    }

    public func togglePauseForCurrentApp() {
        guard let app = frontmostApp else { return }
        if isPaused(bundleIdentifier: app.bundleIdentifier) {
            pausedApps.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
        } else {
            pausedApps.append(PausedAppEntry(bundleIdentifier: app.bundleIdentifier, displayName: app.name))
            pausedApps.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
        settings.pausedApps = pausedApps
        refreshPausedState(notify: true)
    }

    public func removePausedApp(bundleIdentifier: String) {
        let before = pausedApps.count
        pausedApps.removeAll { $0.bundleIdentifier == bundleIdentifier }
        guard pausedApps.count != before else { return }
        settings.pausedApps = pausedApps
        refreshPausedState(notify: true)
    }

    public func reset() {
        pausedApps = []
        settings.pausedApps = []
        refreshPausedState(notify: true)
    }

    private func handleActivation(of app: NSRunningApplication, notify: Bool) {
        guard let bundleID = app.bundleIdentifier else { return }
        // Ignore Ember itself so opening the menu bar popover never hides the real active app
        if let selfID = selfBundleIdentifier, bundleID == selfID {
            return
        }

        let name = app.localizedName ?? bundleID
        frontmostApp = ActiveAppInfo(bundleIdentifier: bundleID, name: name, icon: app.icon)
        refreshPausedState(notify: notify)
    }

    private func refreshPausedState(notify: Bool) {
        let nowPaused = frontmostApp.map { isPaused(bundleIdentifier: $0.bundleIdentifier) } ?? false
        let changed = (nowPaused != isCurrentAppPaused)
        isCurrentAppPaused = nowPaused
        if notify && changed {
            onAutoPauseStateChanged?(nowPaused)
        }
    }
}
