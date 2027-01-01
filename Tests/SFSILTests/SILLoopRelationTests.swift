import SFSIL
import Testing

/// Loop bounds: relations between a header's state and its state on entry into the loop (`SILLoopRelations.swift`),
/// checked by the loop proof like any invariant.
enum LoopRelationFixture {
    static let source = """
        public func literalBound() { for i in 0..<10 { precondition(i < 10) } }
        public func closedLiteral() { for i in 0...9 { precondition(i < 10) } }
        public func fill(_ a: inout [Int]) { for i in 0..<a.count { a[i] = 0 } }
        public func sumRead(_ a: inout [Int]) -> Int { var s = 0; for i in 0..<a.count { s &+= a[i] }; return s }
        public func indicesFill(_ a: inout [Int]) { for i in a.indices { a[i] = i } }
        public func nested(_ a: inout [Int]) { for i in 0..<a.count { for j in i..<a.count { a[j] = a[i] } } }
        public func bubble(_ a: inout [Int]) {
            guard a.count > 1 else { return }
            for i in 0..<a.count - 1 { for j in 0..<a.count - 1 - i { a[j] = a[j + 1] } }
        }
        public func indexed(_ a: [Int]) -> Int { var i = 0; var s = 0; for _ in a { s &+= a[i]; i += 1 }; return s }
        public func backwards(_ a: inout [Int]) { var j = a.count - 1; for _ in a.indices { a[j] = 0; j -= 1 } }
        public func positives(_ a: [Int]) -> Int { var n = 0; for x in a { if x > 0 { n += 1 } }; return n }
        public func growing(_ a: inout [Int]) { for i in a.indices { if a.count < 100 { a.append(0) }; _ = a[i] } }
        public func whileNested(_ a: inout [Int]) {
            var i = 0
            while i < a.count { var j = i; while j < a.count { a[j] = 0; j += 1 }; i += 1 }
        }

        public func closedPastEnd(_ a: [Int]) { for i in 0...a.count { _ = a[i] } }
        public func nextIndex(_ a: inout [Int]) { for i in 0..<a.count { a[i + 1] = 0 } }
        public func shrinking(_ a: inout [Int]) { for i in 0..<a.count { a.removeLast(); _ = a[i] } }
        public func lastPair(_ a: [Int]) { for i in 0..<a.count - 1 { _ = a[i + 1] } }
        public func rebound(_ k: Int) { var m = k; for i in 0..<5 { precondition(i < m); m = 2 } }
        public func reassigned(_ c: Bool) {
            var first = true
            var it = (0..<10).makeIterator()
            while let i = it.next() { precondition(i < 10); if first && c { it = (0..<100).makeIterator() }; first = false }
        }
        public func literalTooFar() { for i in 0..<20 { precondition(i < 10) } }
        public func startsAtOne(_ a: [Int]) { var i = 1; for _ in a { _ = a[i]; i += 1 } }
        public func narrowCounter(_ a: [Int]) -> Int8 { var n: Int8 = 0; for _ in a { n += 1 }; return n }
        public func countDownTooFar(_ a: [Int]) { var i = a.count - 1; while i >= -1 { _ = a[i]; i -= 1 } }
        public func innerOffByOne(_ a: inout [Int]) { for i in 0..<a.count { for j in i...a.count { a[j] = 0 } } }
        """
    static let onone = try! SILCompiler.module(source: source, name: "Lr", optimization: .none)

    static func proof(_ name: String) throws -> LoopProofResult {
        let symbol = try onone.symbol(module: "Lr", name: name)
        let invariants = try SILVerifier.strengthenedLoopInvariants(
            of: symbol, in: onone, from: try SILVerifier.iteratorInvariants(of: symbol, in: onone))
        return try SILVerifier.proveLoopFunction(symbol, in: onone, loopInvariants: invariants)
    }
}

@Suite struct SILLoopRelationTests {
    @Test(arguments: [
        "literalBound", "closedLiteral", "fill", "sumRead", "indicesFill", "nested", "bubble", "indexed", "backwards", "positives",
        "growing", "whileNested",
    ])
    func loopsWithinTheirBoundsAreProved(_ name: String) throws {
        let result = try LoopRelationFixture.proof(name)
        #expect(result.partialCorrectnessProved, "\(name): \(result.summary)")
    }

    /// Each traps for some input: a relation the body breaks is dropped, never assumed.
    @Test(arguments: [
        "closedPastEnd", "nextIndex", "shrinking", "lastPair", "rebound", "reassigned", "literalTooFar", "startsAtOne",
        "narrowCounter", "countDownTooFar", "innerOffByOne",
    ])
    func loopsThatCanTrapAreNeverProved(_ name: String) throws {
        let result = try LoopRelationFixture.proof(name)
        #expect(!result.partialCorrectnessProved, "\(name): \(result.summary)")
    }
}
