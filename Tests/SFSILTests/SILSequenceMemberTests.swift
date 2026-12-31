import Foundation
import SFProve
import SFSIL
import Testing

/// `min()`, `max()` and `sorted()` (`SILSequenceMembers.swift`): nil exactly when empty, the count kept, element
/// values only when known.
enum SequenceMemberFixture {
    static let source = """
        public struct Pair: Comparable {
            let x: Int
            public static func < (a: Pair, b: Pair) -> Bool { precondition(a.x >= 0); return a.x < b.x }
        }
        public func nilWhenEmpty(_ x: Int) { let a: [Int] = []; precondition((a.min() ?? 7) == 7 && (a.max() ?? 7) == 7) }
        public func someWhenNot(_ a: [Int]) { guard !a.isEmpty else { return }; _ = a.min()!; _ = a.max()! }
        public func forcedMin(_ a: [Int]) -> Int { a.min()! }
        public func literalMin(_ x: Int) { precondition([3, x, 2].min()! <= 2) }
        public func literalMax(_ x: Int) { precondition([3, 1, 2].max()! == 3) }
        public func signedMin(_ x: Int) { precondition([Int8(1), -1].min()! == -1) }
        public func unsignedMax(_ x: Int) { precondition([UInt8(100), 200].max()! == 200) }
        public func stringMin(_ x: Int) { precondition(["b", "a"].min() != nil) }
        public func unknownValue(_ a: [Int]) { precondition((a.min() ?? 0) >= 0) }
        public func unorderedDoubles(_ x: Int) { precondition([2.0, 1.0].min()! == 1.0) }

        public func sortedCount(_ a: [Int]) { precondition(a.sorted().count == a.count) }
        public func sortedStrings(_ a: [String]) { precondition(a.sorted().count == a.count) }
        public func sortedSet(_ a: Set<Int>) { precondition(a.sorted().count == a.count) }
        public func sortedKeepsNoElements(_ x: Int) { precondition([3, 1].sorted()[0] == 3) }
        public func sortedFirst(_ x: Int) { precondition([3, 1].sorted()[0] == 1) }
        public func sortedIndex(_ a: [Int]) -> Int { a.sorted()[0] }

        public func userMin(_ a: [Pair]) { _ = a.min() }
        public func userSorted(_ a: [Pair]) { _ = a.sorted() }
        """
    static let module = try! SILCompiler.module(source: source, name: "Sq", optimization: .none)

    static func verdict(_ name: String) throws -> ProofVerdict {
        try SILVerifier.proveAggregate(try module.symbol(module: "Sq", name: name), in: module)
    }
}

@Suite(.tags(.slow)) struct SILSequenceMemberTests {
    @Test func minAndMaxAreNilExactlyWhenEmpty() throws {
        for name in ["nilWhenEmpty", "someWhenNot", "literalMin", "literalMax", "signedMin", "unsignedMax", "stringMin"] {
            #expect(try SequenceMemberFixture.verdict(name) == .proved, "\(name)")
        }
        guard case .counterexample = try SequenceMemberFixture.verdict("forcedMin") else {
            Issue.record("forcedMin does not trap")
            return
        }
    }

    @Test func unknownValuesAreNotClaimed() throws {
        for name in ["unknownValue", "unorderedDoubles", "sortedKeepsNoElements", "sortedFirst"] {
            #expect(try SequenceMemberFixture.verdict(name) == .unknown, "\(name)")
        }
    }

    @Test func sortedKeepsTheCount() throws {
        for name in ["sortedCount", "sortedStrings", "sortedSet"] {
            #expect(try SequenceMemberFixture.verdict(name) == .proved, "\(name)")
        }
        guard case .counterexample = try SequenceMemberFixture.verdict("sortedIndex") else {
            Issue.record("sortedIndex does not trap")
            return
        }
    }

    /// Their `<` is code of this module, which may trap: not read.
    @Test func aModuleComparisonIsNotAssumedSafe() throws {
        for name in ["userMin", "userSorted"] {
            #expect(throws: (any Error).self, "\(name)") { try SequenceMemberFixture.verdict(name) }
        }
    }
}
