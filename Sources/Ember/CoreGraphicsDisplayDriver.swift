import CoreGraphics
import EmberCore
import Foundation

/// CoreGraphics hardware `DisplayDriver` writing 256-entry RGB transfer LUTs
/// across all active displays with safe ColorSync restoration on exit and POSIX signals.
public final class CoreGraphicsDisplayDriver: DisplayDriver {
    private var sigintSource: DispatchSourceSignal?
    private var sigtermSource: DispatchSourceSignal?
    private static var didRegisterAtExit = false

    public init() {
        registerSignalAndExitHandlers()
    }

    deinit {
        sigintSource?.cancel()
        sigtermSource?.cancel()
    }

    public func apply(target: DisplayTarget, lut: DisplayLUT) {
        let maxDisplays: UInt32 = 32
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(maxDisplays))
        var displayCount: UInt32 = 0

        let listResult = CGGetActiveDisplayList(maxDisplays, &displayIDs, &displayCount)
        guard listResult == .success, displayCount > 0 else {
            return
        }

        let count = UInt32(min(lut.red.count, min(lut.green.count, lut.blue.count)))
        guard count > 0 else { return }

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

    public func restore() {
        Self.restoreSystemDisplays()
    }

    static func restoreSystemDisplays() {
        CGDisplayRestoreColorSyncSettings()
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
        intSource.setEventHandler {
            CGDisplayRestoreColorSyncSettings()
            exit(0)
        }
        intSource.resume()
        sigintSource = intSource

        signal(SIGTERM, SIG_IGN)
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler {
            CGDisplayRestoreColorSyncSettings()
            exit(0)
        }
        termSource.resume()
        sigtermSource = termSource
    }
}
