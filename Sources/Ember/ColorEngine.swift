import AppKit
import CoreGraphics
import EmberCore
import Foundation

/// Multi-display gamma LUT controller with smooth 60fps cubic interpolation,
/// sleep/wake recovery, display hot-plug handling, and safe restoration via `DisplayDriver`.
@MainActor
public final class ColorEngine {
    public private(set) var currentTarget: DisplayTarget = .neutral
    public private(set) var destinationTarget: DisplayTarget = .neutral

    /// Invoked whenever connected displays change so companion overlays can update.
    public var onDisplaysChanged: (() -> Void)?

    private let driver: DisplayDriver
    private var fromTarget: DisplayTarget = .neutral
    private var animationStartTime: CFTimeInterval = 0
    private var animationDuration: TimeInterval = 0
    private var restoreColorSyncOnComplete: Bool = true
    private var displayTimer: Timer?
    private var wakeReapplyWorkItem: DispatchWorkItem?

    public init(driver: DisplayDriver = CoreGraphicsDisplayDriver()) {
        self.driver = driver
    }

    deinit {
        displayTimer?.invalidate()
        wakeReapplyWorkItem?.cancel()
    }

    /// Smoothly transitions all active displays to `target` over `duration` seconds
    /// using a cubic ease-in-out curve at 60fps.
    public func transition(
        to target: DisplayTarget,
        duration: TimeInterval = 0.8,
        restoreColorSyncIfNeutral: Bool = true
    ) {
        let clamped = target.clamped
        destinationTarget = clamped
        restoreColorSyncOnComplete = restoreColorSyncIfNeutral

        if duration <= 0.001 {
            stopTimer()
            currentTarget = clamped
            if clamped.isNeutral && restoreColorSyncIfNeutral {
                driver.restore()
            } else {
                applyLUT(for: clamped)
            }
            return
        }

        // Skip redundant animation when already resting at the target
        if displayTimer == nil
            && abs(currentTarget.kelvin - clamped.kelvin) < 0.5
            && abs(currentTarget.brightness - clamped.brightness) < 0.001
        {
            if clamped.isNeutral && restoreColorSyncIfNeutral {
                driver.restore()
            }
            return
        }

        fromTarget = currentTarget
        animationStartTime = CACurrentMediaTime()
        animationDuration = duration

        if displayTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepAnimation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            displayTimer = timer
        }
    }

    /// Immediately re-applies the active LUT across all currently connected displays.
    public func reapplyCurrentState() {
        if displayTimer == nil && currentTarget.isNeutral && destinationTarget.isNeutral {
            return
        }
        applyLUT(for: currentTarget)
    }

    /// Cancels any active animation and immediately restores macOS ColorSync settings.
    public func restoreImmediately() {
        stopTimer()
        wakeReapplyWorkItem?.cancel()
        currentTarget = .neutral
        destinationTarget = .neutral
        fromTarget = .neutral
        driver.restore()
    }

    /// Restores default ColorSync gamma tables across all displays.
    public static func restoreSystemDisplays() {
        CoreGraphicsDisplayDriver.restoreSystemDisplays()
    }

    /// Schedules a resilient immediate + delayed reapply after system or display wake.
    public func handleWake() {
        reapplyCurrentState()
        wakeReapplyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.reapplyCurrentState()
            }
        }
        wakeReapplyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func stepAnimation() {
        let elapsed = CACurrentMediaTime() - animationStartTime
        let rawProgress = animationDuration > 0 ? elapsed / animationDuration : 1.0
        let clampedProgress = KelvinColorMath.clamp(rawProgress, min: 0.0, max: 1.0)
        let eased = KelvinColorMath.cubicEaseInOut(clampedProgress)

        let next = DisplayTarget(
            kelvin: KelvinColorMath.lerp(fromTarget.kelvin, destinationTarget.kelvin, eased),
            brightness: KelvinColorMath.lerp(fromTarget.brightness, destinationTarget.brightness, eased)
        ).clamped

        currentTarget = next

        if clampedProgress >= 1.0 {
            stopTimer()
            currentTarget = destinationTarget
            if destinationTarget.isNeutral && restoreColorSyncOnComplete {
                driver.restore()
            } else {
                applyLUT(for: destinationTarget)
            }
        } else {
            applyLUT(for: next)
        }
    }

    private func stopTimer() {
        displayTimer?.invalidate()
        displayTimer = nil
    }

    private func applyLUT(for target: DisplayTarget) {
        let lut = KelvinColorMath.buildLUT(kelvin: target.kelvin, brightness: target.brightness)
        driver.apply(target: target, lut: lut)
    }
}
