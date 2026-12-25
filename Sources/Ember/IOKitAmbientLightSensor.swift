import CoreGraphics
import EmberCore
import Foundation
import IOKit

/// Resilient macOS Ambient Light Sensor reader backed by IOKit with zero Mach-port leaks.
///
/// Fallback chain:
/// 1. Clamshell lid-closed check (`IOPMrootDomain` -> `AppleClamshellState`).
/// 2. Apple Silicon IORegistry (`IOHIDEventService` -> `CurrentLux`, matching `AppleSPUVD6286` etc.).
/// 3. Legacy Intel `AppleLMUController` user-client fallback.
/// 4. External-only display detection (`CGDisplayIsBuiltin`) -> `.fallbackClamshell`, else `.unavailable`.
final class IOKitAmbientLightSensor: AmbientLightProvider, @unchecked Sendable {
    private let pollQueue = DispatchQueue(label: "com.ember.als.poll", qos: .utility)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var isSuspended: Bool = false
    private var pollInterval: TimeInterval = 1.0
    private var readingHandler: (@MainActor (AmbientLightReading) -> Void)?

    deinit {
        stopPolling()
    }

    /// Reads the current ambient light sample synchronously.
    func currentReading() -> AmbientLightReading {
        let now = Date()

        // 1. Check lid-closed state before querying CurrentLux so a closed lid isn't misread as pitch black.
        if isClamshellClosed() {
            return AmbientLightReading(lux: nil, status: .fallbackClamshell, timestamp: now)
        }

        // 2. Primary: Apple Silicon SPU HID ALS (`CurrentLux` CFNumber property).
        if let lux = readAppleSiliconCurrentLux() {
            return AmbientLightReading(lux: max(0.0, lux), status: .active, timestamp: now)
        }

        // 3. Secondary: Legacy Intel `AppleLMUController`.
        if let lux = readLegacyIntelLMULux() {
            return AmbientLightReading(lux: max(0.0, lux), status: .active, timestamp: now)
        }

        // 4. External-only setup without an active built-in display gracefully falls back to schedule.
        if !hasActiveBuiltinDisplay() {
            return AmbientLightReading(lux: nil, status: .fallbackClamshell, timestamp: now)
        }

        return AmbientLightReading(lux: nil, status: .unavailable, timestamp: now)
    }

    /// Starts adaptive background polling at `interval` seconds with timer coalescing leeway.
    func startPolling(interval: TimeInterval = 1.0, onReading: @escaping @MainActor (AmbientLightReading) -> Void) {
        lock.lock()
        let wasSuspended = isSuspended
        pollInterval = max(0.25, interval)
        readingHandler = onReading
        timer?.cancel()
        timer = nil

        if !wasSuspended {
            let source = makeTimerLocked(interval: pollInterval)
            timer = source
            source.resume()
        }
        lock.unlock()

        if !wasSuspended {
            sampleAndDispatch()
        }
    }

    /// Stops polling completely and releases the dispatch timer.
    func stopPolling() {
        lock.lock()
        timer?.cancel()
        timer = nil
        readingHandler = nil
        lock.unlock()
    }

    /// Immediately suspends polling (e.g., on display sleep, system sleep, or screen lock).
    func suspend() {
        lock.lock()
        isSuspended = true
        timer?.cancel()
        timer = nil
        lock.unlock()
    }

    /// Resumes polling (if a handler is registered) and triggers an immediate sample.
    func resume() {
        lock.lock()
        isSuspended = false
        let shouldPoll = readingHandler != nil
        if shouldPoll && timer == nil {
            let source = makeTimerLocked(interval: pollInterval)
            timer = source
            source.resume()
        }
        lock.unlock()

        if shouldPoll {
            sampleAndDispatch()
        }
    }

    // MARK: - Private Polling

    private func makeTimerLocked(interval: TimeInterval) -> DispatchSourceTimer {
        let source = DispatchSource.makeTimerSource(queue: pollQueue)
        source.schedule(
            deadline: .now() + interval,
            repeating: interval,
            leeway: .milliseconds(150)
        )
        source.setEventHandler { [weak self] in
            self?.sampleAndDispatch()
        }
        return source
    }

    private func sampleAndDispatch() {
        lock.lock()
        let handler = isSuspended ? nil : readingHandler
        lock.unlock()
        guard let handler else { return }

        let reading = currentReading()
        Task { @MainActor in
            handler(reading)
        }
    }

    // MARK: - Private IORegistry Queries

    private func isClamshellClosed() -> Bool {
        guard let matching = IOServiceMatching("IOPMrootDomain") else {
            return false
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return false
        }
        defer { IOObjectRelease(service) }

        guard let cfValue = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }

        if let boolValue = cfValue as? Bool {
            return boolValue
        }
        if let number = cfValue as? NSNumber {
            return number.boolValue
        }
        return false
    }

    private func readAppleSiliconCurrentLux() -> Double? {
        guard let matching = IOServiceMatching("IOHIDEventService") else {
            return nil
        }

        var iterator: io_iterator_t = IO_OBJECT_NULL
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard result == KERN_SUCCESS, iterator != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != IO_OBJECT_NULL else {
                break
            }
            defer { IOObjectRelease(service) }

            guard let cfValue = IORegistryEntryCreateCFProperty(
                service,
                "CurrentLux" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() else {
                continue
            }

            if let number = cfValue as? NSNumber {
                let value = number.doubleValue
                if value.isFinite {
                    return max(0.0, value)
                }
            }
        }

        return nil
    }

    private func readLegacyIntelLMULux() -> Double? {
        guard let matching = IOServiceMatching("AppleLMUController") else {
            return nil
        }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        var connect: io_connect_t = IO_OBJECT_NULL
        let openResult = IOServiceOpen(service, mach_task_self_, 0, &connect)
        guard openResult == KERN_SUCCESS, connect != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOServiceClose(connect) }

        var outputs: [UInt64] = [0, 0]
        var outputCount: UInt32 = 2
        let callResult = IOConnectCallMethod(
            connect,
            0,
            nil,
            0,
            nil,
            0,
            &outputs,
            &outputCount,
            nil,
            nil
        )
        guard callResult == KERN_SUCCESS, outputCount >= 1 else {
            return nil
        }

        let avg = outputCount >= 2
            ? Double(outputs[0] + outputs[1]) * 0.5
            : Double(outputs[0])

        // AppleLMU raw counts roughly map onto lux via empirical linear scaling.
        let estimatedLux = avg * 0.0025
        return estimatedLux.isFinite ? max(0.0, estimatedLux) : nil
    }

    private func hasActiveBuiltinDisplay() -> Bool {
        let maxDisplays: UInt32 = 32
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(maxDisplays))
        var displayCount: UInt32 = 0

        guard CGGetActiveDisplayList(maxDisplays, &displayIDs, &displayCount) == .success,
              displayCount > 0
        else {
            return false
        }

        for index in 0..<Int(displayCount) {
            if CGDisplayIsBuiltin(displayIDs[index]) != 0 {
                return true
            }
        }
        return false
    }
}
