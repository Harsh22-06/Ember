import Foundation

/// Fixed-capacity FIFO circular buffer with O(1) append and chronological iteration.
public struct RingBuffer<Element>: Sequence {
    public let capacity: Int
    private var storage: [Element?]
    private var writeIndex: Int = 0
    public private(set) var count: Int = 0

    public init(capacity: Int) {
        precondition(capacity > 0, "RingBuffer capacity must be positive")
        self.capacity = capacity
        self.storage = [Element?](repeating: nil, count: capacity)
    }

    public var isEmpty: Bool {
        count == 0
    }

    public var isFull: Bool {
        count == capacity
    }

    public var latest: Element? {
        guard count > 0 else { return nil }
        let idx = (writeIndex - 1 + capacity) % capacity
        return storage[idx]
    }

    /// Chronological elements from oldest to newest.
    public var elements: [Element] {
        guard count > 0 else { return [] }
        var result: [Element] = []
        result.reserveCapacity(count)
        let start = isFull ? writeIndex : 0
        for offset in 0..<count {
            let idx = (start + offset) % capacity
            if let value = storage[idx] {
                result.append(value)
            }
        }
        return result
    }

    public mutating func append(_ element: Element) {
        storage[writeIndex] = element
        writeIndex = (writeIndex + 1) % capacity
        if count < capacity {
            count += 1
        }
    }

    public mutating func removeAll(keepingCapacity: Bool = true) {
        if keepingCapacity {
            for i in 0..<capacity {
                storage[i] = nil
            }
        } else {
            storage = [Element?](repeating: nil, count: capacity)
        }
        writeIndex = 0
        count = 0
    }

    /// Chronological subscript where `0` is oldest and `count - 1` is newest.
    public subscript(index: Int) -> Element {
        precondition(index >= 0 && index < count, "RingBuffer index out of bounds")
        let start = isFull ? writeIndex : 0
        let actual = (start + index) % capacity
        return storage[actual]!
    }

    public func makeIterator() -> IndexingIterator<[Element]> {
        elements.makeIterator()
    }
}

extension RingBuffer: Sendable where Element: Sendable {}
extension RingBuffer: Equatable where Element: Equatable {
    public static func == (lhs: RingBuffer<Element>, rhs: RingBuffer<Element>) -> Bool {
        lhs.capacity == rhs.capacity && lhs.elements == rhs.elements
    }
}
