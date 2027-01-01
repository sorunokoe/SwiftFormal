import SFProve
import SFSIL
import Testing

/// `#available` and `#unavailable` (`SILAvailability.swift`): the answer depends on the machine the code runs on, so
/// logic checks both branches. Also `Date`'s `<=`/`>=`, whose answer for a NaN date depends on the dispatch and the OS.
@Suite(.tags(.slow)) struct SILAvailabilityTests {
    static let source = """
        import Foundation

        public func bothSafe(_ x: Int8) -> Int8 { if #available(macOS 99, *) { return x } else { return x } }
        public func newTraps(_ x: Int8) -> Int8 { if #available(macOS 99, *) { return x + 1 } else { return x } }
        public func oldTraps(_ x: Int8) -> Int8 { if #unavailable(macOS 99) { return x + 1 } else { return x } }

        func atMost<T: Comparable>(_ a: T, _ b: T) -> Bool { a <= b }
        func nanDate() -> Date { Date(timeIntervalSinceReferenceDate: Double(bitPattern: 0x7ff8_0000_0000_0000)) }
        public func nanDirect(_ x: Int8) -> Int8 { let d = nanDate(); return d <= d || d >= d ? x + 1 : x }
        public func nanGeneric(_ x: Int8) -> Int8 { let d = nanDate(); return atMost(d, d) ? x + 1 : x }
        public func datesGeneric(_ x: Int8) -> Int8 {
            let d = Date(timeIntervalSinceReferenceDate: 1)
            return atMost(d, d) ? x : x + 1
        }
        """

    static func verdict(_ name: String) throws -> ProofVerdict {
        var module = try SILCompiler.module(source: source, name: "Avail", optimization: .none)
        module.confirmPackageTypes(["Date"])
        return try SILVerifier.prove(try module.symbol(module: "Avail", name: name), in: module)
    }

    @Test(arguments: ["bothSafe", "nanDirect", "datesGeneric"])
    func provedWhateverTheCheckAnswers(_ name: String) throws {
        #expect(try Self.verdict(name) == .proved)
    }

    /// Never `proved`: one possible answer traps. Never a counterexample either: this machine may not give it.
    @Test(arguments: ["newTraps", "oldTraps", "nanGeneric"])
    func unknownWhenOneAnswerTraps(_ name: String) throws {
        #expect(try Self.verdict(name) == .unknown)
    }
}
