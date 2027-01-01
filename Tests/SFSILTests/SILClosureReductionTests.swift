import Foundation
import SFProve
import SFSIL
import Testing

/// `reduce`, `reduce(into:)` and `forEach` with a closure literal, and closures that capture variables
/// (`SILClosureCollections.swift`, `SILClosureCaptures.swift`). Every function that is proved here was also run: the
/// values its preconditions check are the ones Swift computes.
enum ClosureReductionFixture {
    static let source = """
        public struct Oops: Error {}
        public func thrower(_ x: Int) throws -> Int { if x > 5 { throw Oops() }; return x }

        public func summed(_ x: Int8) -> Int { let s = [1, 2, 3].reduce(0, +); precondition(s == 6); return s }
        public func summedWrong(_ x: Int8) -> Int { let s = [1, 2, 3].reduce(0, +); precondition(s == 7); return s }
        public func inOrder(_ x: Int8) -> Int { let s = [1, 2, 3].reduce(0) { $0 * 10 + $1 }; precondition(s == 123); return s }
        public func emptyIsInitial(_ x: Int) -> Int { let e: [Int] = []; let s = e.reduce(x) { $0 + $1 }; precondition(s == x); return s }
        public func capturedLet(_ k: Int8) -> Int { let s = [1, 2, 3].reduce(0) { $0 + $1 * Int(k) }; precondition(s == 6 * Int(k)); return s }
        public func into(_ x: Int8) -> Int { let s = [1, 2, 3].reduce(into: 0) { $0 = $0 * 10 + $1 }; precondition(s == 123); return s }
        public func intoWrong(_ x: Int8) -> Int { let s = [1, 2, 3].reduce(into: 0) { $0 += $1 }; precondition(s == 5); return s }
        public func reduceTraps(_ x: Int8) -> Int { [1, 0].reduce(0) { $0 + 10 / $1 } }
        public func eachInOrder(_ x: Int8) -> Int { var n = 0; [1, 2, 3].forEach { n = n * 10 + $0 }; precondition(n == 123); return n }
        public func eachWrong(_ x: Int8) -> Int { var n = 0; [1, 2, 3].forEach { n += $0 }; precondition(n == 5); return n }
        public func eachTraps(_ x: Int8) { [1, 2].forEach { precondition($0 < 2) } }
        public func readsVariable(_ x: Int8) -> Int8 { var limit: Int8 = 2; limit += 1; [Int8(1), 2].forEach { precondition($0 < limit) }; return limit }
        public func appends(_ x: Int8) -> Int { var out: [Int] = []; [1, 2, 3].forEach { out.append($0) }; precondition(out.count == 3); return out.count }
        public func inMap(_ x: Int8) -> Int { var calls = 0; let a = [1, 2, 3].map { v in calls += 1; return v * calls }; precondition(calls == 3 && a[2] == 9); return calls }
        public func stopsEarly(_ x: Int8) -> Int { var calls = 0; _ = [1, 5, 7].contains(where: { v in calls += 1; return v > 4 }); precondition(calls == 2); return calls }

        public func largest(_ a: [Int]) -> Int { a.reduce(0) { $1 > $0 ? $1 : $0 } }
        public func unknownTraps(_ a: [Int8]) -> Int8 { a.reduce(0, +) }
        public func fixed(_ a: [Int8]) -> Int { guard a.count == 2 else { return 0 }; return a.reduce(0) { $0 + Int($1) } }
        public func fixedCount(_ a: [Int8]) -> Int { guard a.count == 3 else { return 0 }; var n = 0; a.forEach { _ in n += 1 }; precondition(n == 3); return n }

        public func throwing(_ a: [Int]) -> Int { (try? a.reduce(0) { try thrower($0 &+ $1) }) ?? 0 }
        public func forced(_ x: Int) -> Int { try! thrower(x) }
        public func forcedSafe(_ x: Int) -> Int { try! thrower(x > 5 ? 5 : x) }
        public func sortedBy(_ a: [Int]) -> Int { a.sorted(by: >).count }
        public func userRethrows(_ f: (Int) throws -> Int) rethrows -> Int { try f(1) }
        public func callsRethrows() -> Int { userRethrows { $0 &+ 1 } }
        """
    static let module = try! SILCompiler.module(source: source, name: "Cr", optimization: .none)

    static func verdict(_ name: String, _ bounds: CollectionBounds? = nil) throws -> ProofVerdict {
        try CollectionBounds.$current.withValue(bounds) {
            try SILVerifier.proveAggregate(try module.symbol(module: "Cr", name: name), in: module)
        }
    }

    static func traps(_ name: String) throws -> Bool {
        if case .counterexample = try verdict(name) { return true }
        return false
    }
}

@Suite(.tags(.slow)) struct SILClosureReductionTests {
    @Test func overALiteralReduceAndForEachRunEveryElementInOrder() throws {
        for name in [
            "summed", "inOrder", "emptyIsInitial", "capturedLet", "into", "eachInOrder", "readsVariable", "appends", "inMap",
            "stopsEarly",
        ] {
            #expect(try ClosureReductionFixture.verdict(name) == .proved, "\(name)")
        }
        for name in ["summedWrong", "intoWrong", "reduceTraps", "eachWrong", "eachTraps"] {
            #expect(try ClosureReductionFixture.traps(name), "\(name) traps")
        }
    }

    @Test func anArrayOfUnknownLengthIsReadInPasses() throws {
        for name in ["largest", "unknownTraps"] {
            #expect(throws: SILError.self, "\(name)") { try ClosureReductionFixture.verdict(name) }
            #expect(try ClosureReductionFixture.verdict(name, CollectionBounds(.exact)) == .unknown, "\(name)")
        }
        #expect(try ClosureReductionFixture.verdict("largest", CollectionBounds(.bounded)) == .proved)
        #expect(try ClosureReductionFixture.verdict("unknownTraps", CollectionBounds(.bounded)) != .proved)
        for name in ["fixed", "fixedCount"] {
            #expect(try ClosureReductionFixture.verdict(name, CollectionBounds(.exact)) == .proved, "\(name)")
        }
    }

    @Test func aForcedTryTrapsExactlyWhenTheCalleeThrows() throws {
        #expect(try ClosureReductionFixture.traps("forced"))
        #expect(try ClosureReductionFixture.verdict("forcedSafe") == .proved)
    }

    @Test func aThrowingOrRethrowingCallThatIsNotReadSaysWhichCall() throws {
        for (name, call) in [("sortedBy", "Sequence.sorted(by:)"), ("callsRethrows", "userRethrows(_:)")] {
            let error = #expect(throws: SILError.self) { try ClosureReductionFixture.verdict(name) }
            let text = error?.description ?? ""
            #expect(text.contains(call), "\(text)")
            #expect(!text.contains("unreachable without"), "\(text)")
        }
        // A closure that can throw is not read, whatever the caller does with the error.
        #expect(throws: SILError.self) { try ClosureReductionFixture.verdict("throwing", CollectionBounds(.bounded)) }
    }
}
