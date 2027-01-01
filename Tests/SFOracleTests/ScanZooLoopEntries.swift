/// The loop-bound and Apple API set of the Scan zoo, run by `ScanZooTests` like every other entry.
extension ScanZoo {
    static let loopSource = """
        public func loopFill(_ n: UInt8) -> Int {
            var a = [Int](repeating: 1, count: Int(n))
            for i in 0..<a.count { a[i] = i }
            var s = 0
            for i in a.indices { s &+= a[i] }
            return s
        }
        public func loopNested(_ n: UInt8) {
            var a = [Int8](repeating: 0, count: Int(n))
            for i in 0..<a.count { for j in i..<a.count { a[j] = a[i] } }
        }
        public func loopCounter(_ n: UInt8) {
            let a = [Int8](repeating: 0, count: Int(n))
            var i = 0
            for _ in a { _ = a[i]; i += 1 }
            for _ in 0..<10 { precondition(i == a.count) }
        }
        public func loopOffByOne(_ n: UInt8) { let a = [Int8](repeating: 0, count: Int(n)); for i in 0...a.count { _ = a[i] } }
        public func loopOffByOneIndex(_ n: UInt8) { var a = [Int8](repeating: 0, count: Int(n)); for i in 0..<a.count { a[i + 1] = 0 } }
        public func loopShrink(_ n: UInt8) { var a = [Int8](repeating: 0, count: Int(n)); for i in a.indices { a.removeLast(); _ = a[i] } }
        public func loopRebound(_ k: UInt8) { var m = Int(k % 8); for i in 0..<m { m = 2; precondition(i < m) } }
        public func loopReassigned(_ c: UInt8) {
            var first = true
            var it = (0..<10).makeIterator()
            while let i = it.next() { precondition(i < 10); if first && c != 0 { it = (0..<100).makeIterator() }; first = false }
        }
        public func loopTooFar() { for i in 0..<20 { precondition(i < 10) } }
        public func appleSubstring(_ s: NSString) -> String { s.substring(from: 4) }
        public func appleRemoveAt(_ a: NSMutableArray) { a.removeObject(at: 4) }
        public func appleDivide(_ n: NSDecimalNumber) -> NSDecimalNumber { n.dividing(by: .zero) }
        public func applePort(_ p: Int) -> URLComponents { var c = URLComponents(); c.port = p; return c }
        public func appleDecimal(_ x: Double) -> Decimal { Decimal(x) }
        """

    static let loopEntries: [Entry] = [
        // Loop bounds (`SILLoopRelations.swift`): what a loop keeps from its entry proves in-bounds loops; an off-by-one
        // one, or one whose body breaks the relation, is never safe.
        Entry(name: "loopFill", parameterTypes: ["UInt8"], expectation: .safe),
        Entry(name: "loopNested", parameterTypes: ["UInt8"], expectation: .safe),
        Entry(name: "loopCounter", parameterTypes: ["UInt8"], expectation: .safe),
        Entry(name: "loopOffByOne", parameterTypes: ["UInt8"], expectation: .traps),
        Entry(name: "loopOffByOneIndex", parameterTypes: ["UInt8"], expectation: .traps),
        Entry(name: "loopShrink", parameterTypes: ["UInt8"], expectation: .traps),
        Entry(name: "loopRebound", parameterTypes: ["UInt8"], expectation: .traps),
        Entry(name: "loopReassigned", parameterTypes: ["UInt8"], expectation: .undecided, trapsAt: ["1"]),
        Entry(name: "loopTooFar", parameterTypes: [], expectation: .undecided, trapsAt: []),
        // Apple APIs that raise or trap (`SILRaisingCalls.swift`) are refused, never assumed to return.
        Entry(name: "appleSubstring", parameterTypes: ["NSString"], expectation: .unsupported),
        Entry(name: "appleRemoveAt", parameterTypes: ["NSMutableArray"], expectation: .unsupported),
        Entry(name: "appleDivide", parameterTypes: ["NSDecimalNumber"], expectation: .unsupported),
        Entry(name: "applePort", parameterTypes: ["Int"], expectation: .unsupported),
        Entry(name: "appleDecimal", parameterTypes: ["Double"], expectation: .unsupported),
    ]
}
