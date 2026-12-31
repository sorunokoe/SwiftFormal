import Foundation
import SFProve
import SFSIL
import Testing

/// `random(in:)` and `Bool.random()` (`SILRandom.swift`): any value of the range, and the two traps.
enum RandomFixture {
    static let source = """
        public func halfOpen(_ x: Int) { let r = Int.random(in: 0..<3); precondition(r >= 0 && r < 3) }
        public func closed(_ x: Int) { let r = Int8.random(in: -3...4); precondition(r >= -3 && r <= 4) }
        public func wholeType(_ x: Int) { _ = UInt8.random(in: 0...255); _ = Int.random(in: Int.min..<Int.max) }
        public func upperExcluded(_ x: Int) { precondition(Int.random(in: 0..<3) != 3) }
        public func upperIncluded(_ x: Int) { precondition(Int.random(in: 0...3) != 3) }
        public func lowerIncluded(_ x: Int) { precondition(UInt.random(in: 1..<3) != 1) }
        public func emptyTraps(_ x: Int) -> Int { Int.random(in: 0..<0) }
        public func emptyForZero(_ a: Int) -> Int { guard a >= 0 else { return 0 }; return Int.random(in: 0..<a) }
        public func ordered(_ a: Int, _ b: Int) { guard a < b else { return }; let r = Int.random(in: a..<b); precondition(r >= a && r < b) }
        public func closedNeverTraps(_ a: Int, _ b: Int) { guard a <= b else { return }; _ = Int.random(in: a...b) }
        public func twoDraws(_ x: Int) { let a = Int.random(in: 0...1); let b = Int.random(in: 0...1); precondition(a == b) }
        public func coin(_ x: Int) { let b = Bool.random(); precondition(b || !b) }
        public func coinWrong(_ x: Int) { precondition(Bool.random()) }

        public func unit(_ x: Int) { let r = Double.random(in: 0..<1); precondition(r >= 0 && r < 1) }
        public func symmetric(_ x: Int) { let r = Float.random(in: -1...1); precondition(r >= -1 && r <= 1) }
        public func doubleUpper(_ x: Int) { precondition(Double.random(in: 0...1) != 1) }
        public func emptyDouble(_ x: Int) -> Double { Double.random(in: 1..<1) }
        public func wide(_ x: Double) -> Double { guard x >= 0 else { return 0 }; return Double.random(in: -x...x) }
        public func narrow(_ x: Double) -> Double { guard x > 0, x < 1e300 else { return 0 }; return Double.random(in: -x...x) }
        public func doubleParameter(_ r: Range<Double>) -> Double {
            guard r.lowerBound < r.upperBound, (r.upperBound - r.lowerBound).isFinite else { return 0 }
            return Double.random(in: r)
        }
        """
    static let module = try! SILCompiler.module(source: source, name: "Rn", optimization: .none)

    static func verdict(_ name: String) throws -> ProofVerdict {
        try SILVerifier.proveAggregate(try module.symbol(module: "Rn", name: name), in: module)
    }
}

@Suite(.tags(.slow)) struct SILRandomTests {
    @Test func aDrawStaysInItsRange() throws {
        for name in ["halfOpen", "closed", "wholeType", "upperExcluded", "ordered", "closedNeverTraps", "coin"] {
            #expect(try RandomFixture.verdict(name) == .proved, "\(name)")
        }
        for name in ["unit", "symmetric", "narrow", "doubleParameter"] {
            #expect(try RandomFixture.verdict(name) == .proved, "\(name)")
        }
    }

    /// Every value of the range is possible, so a claim that excludes one is never proved; it is not reported as a bug,
    /// since a test cannot force the draw.
    @Test func anyValueOfTheRangeCanBeDrawn() throws {
        for name in ["upperIncluded", "lowerIncluded", "twoDraws", "coinWrong", "doubleUpper"] {
            #expect(try RandomFixture.verdict(name) == .unknown, "\(name)")
        }
    }

    @Test func anEmptyOrInfiniteRangeTraps() throws {
        for name in ["emptyTraps", "emptyForZero", "emptyDouble", "wide"] {
            guard case .counterexample = try RandomFixture.verdict(name) else {
                Issue.record("\(name) does not trap")
                continue
            }
        }
    }
}
