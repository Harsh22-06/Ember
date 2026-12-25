import AppKit
import CoreGraphics
import EmberCore
import Foundation

/// Subtle warm darkened radial vignette overlay rendered in a borderless,
/// click-through `NSWindow` per connected display (strictly capped at 35% edge opacity).
@MainActor
public final class VignetteController {
    public static let maxEdgeOpacity: Double = 0.35

    private var windowsByDisplay: [CGDirectDisplayID: NSWindow] = [:]
    private var viewsByDisplay: [CGDirectDisplayID: VignetteView] = [:]

    private var isEnabled: Bool = false
    private var currentIntensity: Double = 0.0
    private var fromIntensity: Double = 0.0
    private var targetIntensity: Double = 0.0
    private var animationStartTime: CFTimeInterval = 0
    private var animationDuration: TimeInterval = 0
    private var animationTimer: Timer?

    public init() {}

    deinit {
        animationTimer?.invalidate()
    }

    /// Smoothly animates vignette edge opacity (`0.0...maxEdgeOpacity`) across all screens.
    public func setTarget(enabled: Bool, warmthFraction: Double, duration: TimeInterval = 0.8) {
        isEnabled = enabled
        let desired = enabled ? ColorMath.clamp(warmthFraction, min: 0.0, max: 1.0) : 0.0
        targetIntensity = desired

        if desired > 0.001 || currentIntensity > 0.001 {
            ensureWindowsExist()
            showWindows()
        }

        if duration <= 0.001 {
            stopTimer()
            currentIntensity = desired
            applyIntensity(desired)
            if desired <= 0.001 {
                hideWindows()
            }
            return
        }

        if abs(currentIntensity - desired) < 0.002 && animationTimer == nil {
            if desired <= 0.001 {
                hideWindows()
            }
            return
        }

        fromIntensity = currentIntensity
        animationStartTime = CACurrentMediaTime()
        animationDuration = duration

        if animationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            animationTimer = timer
        }
    }

    /// Synchronizes overlay windows when monitors are connected, disconnected, or resized.
    public func rebuildScreens() {
        let screens = NSScreen.screens
        var activeIDs = Set<CGDirectDisplayID>()

        for screen in screens {
            guard let id = displayID(for: screen) else { continue }
            activeIDs.insert(id)

            if let window = windowsByDisplay[id] {
                window.setFrame(screen.frame, display: true)
            } else {
                let (window, view) = makeOverlayWindow(for: screen)
                view.intensity = currentIntensity
                windowsByDisplay[id] = window
                viewsByDisplay[id] = view
                if currentIntensity > 0.001 || targetIntensity > 0.001 {
                    window.orderFrontRegardless()
                }
            }
        }

        let staleIDs = windowsByDisplay.keys.filter { !activeIDs.contains($0) }
        for id in staleIDs {
            windowsByDisplay[id]?.orderOut(nil)
            windowsByDisplay[id]?.close()
            windowsByDisplay.removeValue(forKey: id)
            viewsByDisplay.removeValue(forKey: id)
        }
    }

    /// Immediately hides and destroys all overlay windows.
    public func teardown() {
        stopTimer()
        for window in windowsByDisplay.values {
            window.orderOut(nil)
            window.close()
        }
        windowsByDisplay.removeAll()
        viewsByDisplay.removeAll()
        currentIntensity = 0.0
        targetIntensity = 0.0
    }

    private func stepAnimation() {
        let elapsed = CACurrentMediaTime() - animationStartTime
        let rawProgress = animationDuration > 0 ? elapsed / animationDuration : 1.0
        let clampedProgress = ColorMath.clamp(rawProgress, min: 0.0, max: 1.0)
        let eased = ColorMath.cubicEaseInOut(clampedProgress)

        currentIntensity = ColorMath.lerp(fromIntensity, targetIntensity, eased)
        applyIntensity(currentIntensity)

        if clampedProgress >= 1.0 {
            stopTimer()
            currentIntensity = targetIntensity
            applyIntensity(targetIntensity)
            if targetIntensity <= 0.001 {
                hideWindows()
            }
        }
    }

    private func stopTimer() {
        animationTimer?.invalidate()
        animationTimer = nil
    }

    private func ensureWindowsExist() {
        if windowsByDisplay.isEmpty {
            rebuildScreens()
        }
    }

    private func showWindows() {
        for window in windowsByDisplay.values where !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    private func hideWindows() {
        for window in windowsByDisplay.values {
            window.orderOut(nil)
        }
    }

    private func applyIntensity(_ intensity: Double) {
        let clamped = ColorMath.clamp(intensity, min: 0.0, max: 1.0)
        for view in viewsByDisplay.values {
            view.intensity = clamped
        }
    }

    private func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(number.uint32Value)
    }

    private func makeOverlayWindow(for screen: NSScreen) -> (NSWindow, VignetteView) {
        let window = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.setFrame(screen.frame, display: false)

        let view = VignetteView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        return (window, view)
    }
}

private final class VignetteView: NSView {
    var intensity: Double = 0.0 {
        didSet {
            if abs(oldValue - intensity) > 0.0005 {
                needsDisplay = true
            }
        }
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard intensity > 0.001,
              let context = NSGraphicsContext.current?.cgContext
        else { return }

        context.clear(bounds)

        let edgeOpacity = CGFloat(min(VignetteController.maxEdgeOpacity, max(0.0, intensity * VignetteController.maxEdgeOpacity)))
        let midOpacity = edgeOpacity * 0.40

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        // Warm dark espresso/amber shadow around the outer perimeter
        let colors: [CGColor] = [
            CGColor(colorSpace: colorSpace, components: [0.06, 0.025, 0.008, 0.0])!,
            CGColor(colorSpace: colorSpace, components: [0.06, 0.025, 0.008, 0.0])!,
            CGColor(colorSpace: colorSpace, components: [0.07, 0.028, 0.008, midOpacity])!,
            CGColor(colorSpace: colorSpace, components: [0.05, 0.018, 0.005, edgeOpacity])!
        ]
        let locations: [CGFloat] = [0.0, 0.52, 0.80, 1.0]

        guard let gradient = CGGradient(
            colorsSpace: colorSpace,
            colors: colors as CFArray,
            locations: locations
        ) else { return }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let maxRadius = hypot(bounds.width * 0.5, bounds.height * 0.5)

        context.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: maxRadius,
            options: [.drawsAfterEndLocation]
        )
    }
}
