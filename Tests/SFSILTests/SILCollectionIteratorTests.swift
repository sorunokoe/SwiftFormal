import SFBV
import SFCNF
import SFProve
import SFSIL
import Testing

/// `for-in` over `Set`, `Dictionary` and `zip` (`SILCollectionIterators.swift`): the number of passes follows the
/// count, elements are unknown.
enum CollectionIteratorFixture {
    static let source = """
        public func overSet(_ s: Set<Int>) -> Int { var n = 0; for _ in s { n &+= 1 }; return n }
        public func overDictionary(_ d: [String: Int]) -> Int { var n = 0; for (_, v) in d { n &+= v }; return n }
        public func overZip(_ a: [Int], _ b: [Int]) -> Int { var n = 0; for (x, y) in zip(a, b) { n &+= x &* y }; return n }
        public func overZippedSlice(_ a: [Int]) -> Int { var n = 0; for (x, y) in zip(a, a.dropFirst()) { n &+= x &- y }; return n }

        public func setCount(_ s: Set<Int>) {
            var it = s.makeIterator()
            if let _ = it.next() { precondition(!s.isEmpty) } else { precondition(s.isEmpty) }
        }
        public func setEnds(_ s: Set<Int>) {
            guard s.count == 1 else { return }
            var it = s.makeIterator()
            guard let _ = it.next() else { fatalError() }
            if let _ = it.next() { fatalError() }
        }
        public func dictionaryEnds(_ d: [Int: Int]) {
            guard d.count == 1 else { return }
            var it = d.makeIterator()
            guard let _ = it.next() else { fatalError() }
            if let _ = it.next() { fatalError() }
        }
        public func zipIsShortest(_ a: [Int], _ b: [Int]) {
            var it = zip(a, b).makeIterator()
            if let _ = it.next() { precondition(!a.isEmpty && !b.isEmpty) } else { precondition(a.isEmpty || b.isEmpty) }
        }
        public func zipStaysEnded(_ a: [Int], _ b: [Int]) {
            guard a.count == 1 else { return }
            var it = zip(a, b).makeIterator()
            _ = it.next()
            if let _ = it.next() { fatalError() }
            if let _ = it.next() { fatalError() }
        }

        public func setElement(_ x: Int) { let s: Set = [1]; for y in s { precondition(y == 1) } }
        public func dictionaryValue(_ x: Int) { var it = [1: 2].makeIterator(); if let p = it.next() { precondition(p.value == 2) } }
        public func zipElement(_ x: Int) { var it = zip([1], [2]).makeIterator(); if let p = it.next() { precondition(p.0 == 1) } }
        public func bodyRuns(_ s: Set<Int>) { for _ in s { fatalError() } }
        public func twice(_ a: [Int]) { var seen = false; for _ in zip(a, a) { precondition(!seen); seen = true } }
        public func overRange(_ a: [Int]) -> Int { var n = 0; for (i, x) in zip(0..<3, a) { n &+= i &+ x }; return n }
        public func zipped(_ a: [Int], _ b: [Int]) -> Zip2Sequence<[Int], [Int]> { zip(a, b) }
        """
    static let module = try! SILCompiler.module(source: source, name: "It", optimization: .none)

    static func verdict(_ name: String) throws -> ProofVerdict {
        try SILVerifier.proveAggregate(try module.symbol(module: "It", name: name), in: module)
    }

    static func loopProof(_ name: String) throws -> LoopProofResult {
        let symbol = try module.symbol(module: "It", name: name)
        return try SILVerifier.proveLoopFunction(
            symbol, in: module, loopInvariants: try SILVerifier.iteratorInvariants(of: symbol, in: module))
    }
}

@Suite(.tags(.slow)) struct SILCollectionIteratorTests {
    @Test func loopsAreRead() throws {
        for name in ["overSet", "overDictionary", "overZip", "overZippedSlice"] {
            let result = try CollectionIteratorFixture.loopProof(name)
            #expect(result.partialCorrectnessProved, "\(name): \(result.summary)")
        }
    }

    @Test func passesFollowTheCounts() throws {
        for name in ["setCount", "setEnds", "dictionaryEnds", "zipIsShortest", "zipStaysEnded"] {
            #expect(try CollectionIteratorFixture.verdict(name) == .proved, "\(name)")
        }
    }

    @Test func nothingElseIsClaimed() throws {
        for name in ["dictionaryValue", "zipElement"] {
            #expect(try CollectionIteratorFixture.verdict(name) != .proved, "\(name)")
        }
        for name in ["setElement", "bodyRuns", "twice"] {
            #expect(try !CollectionIteratorFixture.loopProof(name).partialCorrectnessProved, "\(name)")
        }
        #expect(throws: (any Error).self) { try CollectionIteratorFixture.verdict("overRange") }
    }

    /// Two `zip`s of equal counts may hold different elements: their leaves do not decide `==`.
    @Test func countsDoNotDecideEquality() throws {
        for type in ["Zip2Sequence<Array<Int>, Array<Int>>", "Set<Int>.Iterator", "Dictionary<Int, Int>.Iterator"] {
            let resolved = try CollectionIteratorFixture.module.resolve(type)
            let c = CNFBuilder()
            let leaves = resolved.leafWidths.map { c.input(width: $0) }
            #expect(resolved.equal(c, leaves[...], leaves[...]) == nil, "\(type)")
        }
    }
}
