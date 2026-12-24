import AppKit
import CoreGraphics
import Foundation

/// Multi-display CoreGraphics gamma LUT controller with smooth 60fps cubic interpolation,
/// sleep/wake recovery, display hot-plug handling, and safe restoration on exit or signals.
@MainActor
public final class ColorEngine {
    public private(set) var currentTarget: DisplayTarget = .neutral
    public private(set) var destinationTarget: DisplayTarget = .neutral

    /// Invoked whenever connected displays change so companion overlays can update.
    public var onDisplaysChanged: (() -> Void)?

    private var fromTarget: DisplayTarget = .neutral
    private var animationStartTime: CFTimeInterval = 0
    private var animationDuration: TimeInterval = 0
    private var restoreColorSyncOnComplete: Bool = true
    private var displayTimer: Timer?
    private var wakeReapplyWorkItem: DispatchWorkItem?

    private var sigintSource: DispatchSourceSignal?
    private var sigtermSource: DispatchSourceSignal?
    private var wakeObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?

    private static var didRegisterAtExit = false

    public init() {
        registerSignalAndExitHandlers()
        registerSystemObservers()
    }

    deinit {
        displayTimer?.invalidate()
        wakeReapplyWorkItem?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        sigintSource?.cancel()
        sigtermSource?.cancel()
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
                Self.restoreSystemDisplays()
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
                Self.restoreSystemDisplays()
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
        Self.restoreSystemDisplays()
    }

    /// Restores default ColorSync gamma tables across all displays.
    public static func restoreSystemDisplays() {
        CGDisplayRestoreColorSyncSettings()
    }

    private func stepAnimation() {
        let elapsed = CACurrentMediaTime() - animationStartTime
        let rawProgress = animationDuration > 0 ? elapsed / animationDuration : 1.0
        let clampedProgress = ColorMath.clamp(rawProgress, min: 0.0, max: 1.0)
        let eased = ColorMath.cubicEaseInOut(clampedProgress)

        let next = DisplayTarget(
            kelvin: ColorMath.lerp(fromTarget.kelvin, destinationTarget.kelvin, eased),
            brightness: ColorMath.lerp(fromTarget.brightness, destinationTarget.brightness, eased)
        ).clamped

        currentTarget = next

        if clampedProgress >= 1.0 {
            stopTimer()
            currentTarget = destinationTarget
            if destinationTarget.isNeutral && restoreColorSyncOnComplete {
                Self.restoreSystemDisplays()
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
        let maxDisplays: UInt32 = 32
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(maxDisplays))
        var displayCount: UInt32 = 0

        let listResult = CGGetActiveDisplayList(maxDisplays, &displayIDs, &displayCount)
        guard listResult == .success, displayCount > 0 else {
            return
        }

        let lut = ColorMath.buildLUT(kelvin: target.kelvin, brightness: target.brightness)
        let count = UInt32(ColorMath.lutSize)

        for index in 0..<Int(displayCount) {
            let displayID = displayIDs[index]
            lut.red.withUnsafeBufferPointer { redBuf in
                lut.green.withUnsafeBufferPointer { greenBuf in
                    lut.blue.withUnsafeBufferPointer { blueBuf in
                        guard let rBase = redBuf.baseAddress,
                              let gBase = greenBuf.baseAddress,
                              let bBase = blueBuf.baseAddress
                        else { return }
                        _ = CGSetDisplayTransferByTable(displayID, count, rBase, gBase, bBase)
                    }
                }
            }
        }
    }

    private func registerSignalAndExitHandlers() {
        if !Self.didRegisterAtExit {
            Self.didRegisterAtExit = true
            atexit {
                CGDisplayRestoreColorSyncSettings()
            }
        }

        signal(SIGINT, SIG_IGN)
        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler { [weak self] in
            self?.stopTimer()
            CGDisplayRestoreColorSyncSettings()
            exit(0)
        }
        intSource.resume()
        sigintSource = intSource

        signal(SIGTERM, SIG_IGN)
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler { [weak self] in
            self?.stopTimer()
            CGDisplayRestoreColorSyncSettings()
            exit(0)
        }
        termSource.resume()
        sigtermSource = termSource
    }

    private func registerSystemObservers() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.reapplyCurrentState()
                self.wakeReapplyWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.reapplyCurrentState()
                    }
                }
                self.wakeReapplyWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.reapplyCurrentState()
                self.onDisplaysChanged?()
            }
        }
    }
}
