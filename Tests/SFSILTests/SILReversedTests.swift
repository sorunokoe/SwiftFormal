import Foundation
import SFProve
import SFSIL
import Testing

/// `reversed()` of an array and `Array(sequence)` (`SILSequenceViews.swift`): counts exact, elements unknown.
enum ReversedFixture {
    static let source = """
        public func count(_ a: [Int]) { precondition(a.reversed().count == a.count) }
        public func arrayCount(_ a: [Int]) { precondition(Array(a.reversed()).count == a.count) }
        public func copyCount(_ a: [Int]) { precondition(Array(a).count == a.count) }
        public func setCount(_ s: Set<Int>) { precondition(Array(s).count == s.count) }
        public func emptiness(_ a: [Int]) { precondition(a.reversed().isEmpty == a.isEmpty) }
        public func loop(_ a: [String]) { for x in a.reversed() { _ = x.count } }
        public func loopCount(_ x: Int) { var n = 0; for y in [1, 2, 3].reversed() { n &+= y }; precondition(n == n) }

        public func firstReversed(_ a: [Int]) -> Int { a.reversed().first! }
        public func indexReversed(_ a: [Int]) -> Int { Array(a.reversed())[0] }

        public func notTheLiteralOrder(_ x: Int) { precondition(Array([3, 1].reversed())[0] == 3) }
        public func reversedElement(_ x: Int) { precondition(Array([3, 1].reversed())[0] == 1) }
        public func elementInLoop(_ x: Int) { for y in [3, 1].reversed() { precondition(y == 1) } }
        """
    static let module = try! SILCompiler.module(source: source, name: "Rv", optimization: .none)

    static func verdict(_ name: String) throws -> ProofVerdict {
        try SILVerifier.proveAggregate(try module.symbol(module: "Rv", name: name), in: module)
    }

    static func loopProof(_ name: String) throws -> LoopProofResult {
        let symbol = try module.symbol(module: "Rv", name: name)
        return try SILVerifier.proveLoopFunction(
            symbol, in: module, loopInvariants: try SILVerifier.iteratorInvariants(of: symbol, in: module))
    }
}

@Suite(.tags(.slow)) struct SILReversedTests {
    @Test func countsAreExact() throws {
        for name in ["count", "arrayCount", "copyCount", "setCount", "emptiness"] {
            #expect(try ReversedFixture.verdict(name) == .proved, "\(name)")
        }
        for name in ["loop", "loopCount"] {
            let result = try ReversedFixture.loopProof(name)
            #expect(result.partialCorrectnessProved, "\(name): \(result.summary)")
        }
    }

    @Test func emptyTraps() throws {
        for name in ["firstReversed", "indexReversed"] {
            guard case .counterexample = try ReversedFixture.verdict(name) else {
                Issue.record("\(name) does not trap")
                continue
            }
        }
    }

    @Test func elementsAreNotClaimed() throws {
        for name in ["notTheLiteralOrder", "reversedElement"] {
            #expect(try ReversedFixture.verdict(name) != .proved, "\(name)")
        }
        #expect(try !ReversedFixture.loopProof("elementInLoop").partialCorrectnessProved)
    }
}
