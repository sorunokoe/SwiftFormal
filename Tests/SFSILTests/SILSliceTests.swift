import Foundation
import SFBV
import SFCNF
import SFProve
import SFSIL
import Testing

/// `dropFirst`, `dropLast`, `prefix`, `suffix` and `ArraySlice` (`SILSlices.swift`): counts and indices exact,
/// elements unknown.
enum SliceFixture {
    static let source = """
        public struct Loud: CustomStringConvertible {
            public var x: Int
            public var description: String { "\\(100 / x)" }
        }

        public func counts(_ a: [Int], _ k: Int) {
            guard k >= 0 else { return }
            precondition(a.dropFirst(k).count == max(a.count - k, 0))
            precondition(a.dropLast(k).count == max(a.count - k, 0))
            precondition(a.prefix(k).count == min(a.count, k))
            precondition(a.suffix(k).count == min(a.count, k))
        }
        public func indicesAreKept(_ a: [Int], _ k: Int) {
            guard k >= 0, k < a.count else { return }
            let s = a.dropFirst(k)
            precondition(s.startIndex == k && s.endIndex == a.count)
            precondition(a.suffix(k).endIndex == a.count && a.suffix(k).startIndex == a.count - k)
            precondition(a.prefix(k).startIndex == 0 && a.dropLast(k).endIndex == a.count - k)
            _ = s[k]
        }
        public func sliceOfSlice(_ a: [Int]) {
            guard a.count >= 3 else { return }
            let s = a.dropFirst().dropLast()
            precondition(s.startIndex == 1 && s.endIndex == a.count - 1 && s.count == a.count - 2)
            precondition(s.suffix(1).startIndex == a.count - 2)
            _ = s[1]
        }
        public func emptiness(_ a: [Int]) {
            precondition(a.dropFirst().isEmpty == (a.count < 2))
            precondition((a.dropFirst().first == nil) == (a.count < 2))
            precondition(a.prefix(0).last == nil)
        }
        public func copyCount(_ a: [Int]) { precondition(Array(a.dropFirst()).count == max(a.count - 1, 0)) }
        public func parameter(_ s: ArraySlice<Int>) -> Int { s.isEmpty ? 0 : s[s.startIndex] }
        public func startOfEmpty(_ a: [Int]) -> Int {
            let s = a.dropFirst()
            guard !s.isEmpty else { return 0 }
            return s[s.startIndex]
        }
        public func sum(_ a: [Int]) -> Int { var n = 0; for x in a.dropFirst() { n &+= x }; return n }

        public func negativeDropFirst(_ a: [Int], _ k: Int) -> Int { a.dropFirst(k).count }
        public func negativeDropLast(_ a: [Int], _ k: Int) -> Int { a.dropLast(k).count }
        public func negativePrefix(_ a: [Int], _ k: Int) -> Int { a.prefix(k).count }
        public func negativeSuffix(_ a: [Int], _ k: Int) -> Int { a.suffix(k).count }
        public func indexZero(_ a: [Int]) -> Int { a.dropFirst()[0] }
        public func parameterZero(_ s: ArraySlice<Int>) -> Int { s.isEmpty ? 0 : s[0] }

        public func elementsUnknown(_ x: Int) { precondition(Array([3, 1].dropFirst())[0] == 1) }
        public func sliceElementUnknown(_ x: Int) { precondition([3, 1].dropFirst().first == 3) }
        public func elementInLoop(_ x: Int) { for y in [3, 1].prefix(2) { precondition(y == 3) } }
        public func printsElements(_ a: [Loud]) -> String { "\\(a.dropFirst())" }
        """
    static let module = try! SILCompiler.module(source: source, name: "Sl", optimization: .none)

    static func verdict(_ name: String) throws -> ProofVerdict {
        try SILVerifier.proveAggregate(try module.symbol(module: "Sl", name: name), in: module)
    }

    static func loopProof(_ name: String) throws -> LoopProofResult {
        let symbol = try module.symbol(module: "Sl", name: name)
        return try SILVerifier.proveLoopFunction(
            symbol, in: module, loopInvariants: try SILVerifier.iteratorInvariants(of: symbol, in: module))
    }
}

@Suite(.tags(.slow)) struct SILSliceTests {
    @Test func countsAndIndicesAreExact() throws {
        for name in ["counts", "indicesAreKept", "sliceOfSlice", "emptiness", "copyCount", "parameter", "startOfEmpty"] {
            #expect(try SliceFixture.verdict(name) == .proved, "\(name)")
        }
        let result = try SliceFixture.loopProof("sum")
        #expect(result.partialCorrectnessProved, "\(result.summary)")
    }

    @Test func trapsAreFound() throws {
        for name in ["negativeDropFirst", "negativeDropLast", "negativePrefix", "negativeSuffix", "indexZero", "parameterZero"] {
            guard case .counterexample = try SliceFixture.verdict(name) else {
                Issue.record("\(name) does not trap")
                continue
            }
        }
    }

    @Test func elementsAreNotClaimed() throws {
        for name in ["elementsUnknown", "sliceElementUnknown", "printsElements"] {
            #expect(try SliceFixture.verdict(name) != .proved, "\(name)")
        }
        #expect(try !SliceFixture.loopProof("elementInLoop").partialCorrectnessProved)
    }

    /// Two slices with the same indices may hold different elements: their leaves do not decide `==`.
    @Test func boundsDoNotDecideEquality() throws {
        let slice = try SliceFixture.module.resolve("ArraySlice<Int>")
        let c = CNFBuilder()
        let leaves = slice.leafWidths.map { c.input(width: $0) }
        #expect(slice.equal(c, leaves[...], leaves[...]) == nil)
    }
}
