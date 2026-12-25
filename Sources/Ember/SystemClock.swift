import EmberCore
import Foundation

/// Production `ClockProvider` backed by the system clock.
final class SystemClock: ClockProvider, Sendable {
    var now: Date { Date() }
    var calendar: Calendar { .current }
}
