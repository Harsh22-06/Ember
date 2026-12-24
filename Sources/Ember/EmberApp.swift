import AppKit
import EmberCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var coordinator: EmberCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        coordinator?.applyEffectiveTarget(duration: 0.8)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let coordinator {
            coordinator.shutdown()
        } else {
            ColorEngine.restoreSystemDisplays()
        }
    }
}

@main
struct EmberApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator: EmberCoordinator

    init() {
        let coordinator = EmberCoordinator()
        _coordinator = StateObject(wrappedValue: coordinator)
        appDelegate.coordinator = coordinator
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView(coordinator: coordinator)
        } label: {
            Image(systemName: coordinator.menuBarSymbolName)
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)
    }
}
