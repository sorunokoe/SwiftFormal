import Foundation

/// Results that concurrent work fills in, each at its own position.
final class Slots<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value?]

    init(count: Int) {
        stored = Array(repeating: nil, count: count)
    }

    subscript(index: Int) -> Value? {
        get { lock.withLock { stored[index] } }
        set { lock.withLock { stored[index] = newValue } }
    }

    var values: [Value?] { lock.withLock { stored } }
}
