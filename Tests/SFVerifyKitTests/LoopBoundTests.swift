import SFVerifyKit
import Testing

/// Simple `for-in` loops are proved from what the loop keeps; an off-by-one one gets a real counterexample.
@Suite struct LoopBoundTests {
    static let source = """
        public func literalBound() { for i in 0..<10 { precondition(i < 10) } }
        public func fill(_ a: inout [Int]) { for i in 0..<a.count { a[i] = 0 } }
        public func pastEnd(_ a: [Int]) { for i in 0...a.count { _ = a[i] } }
        public func nextIndex(_ a: inout [Int]) { for i in 0..<a.count { a[i + 1] = 0 } }
        public func farBound(_ n: Int) { guard n >= 0 else { return }; for i in 0..<n { precondition(i < 10) } }
        public func someElements(_ a: [Int]) { for i in 0..<a.count { precondition(a[i] == 0) } }
        """

    @Test func boundsAreProvedAndOffByOneIsRefuted() throws {
        let report = try ExplainTests.scan(Self.source)
        func function(_ name: String) throws -> FunctionReport {
            try #require(report.functions.first { $0.name.hasPrefix(name + "(") })
        }
        for name in ["literalBound", "fill"] {
            let f = try function(name)
            #expect(f.status == .safe, "\(name): \(f.status) \(f.detail ?? "")")
            #expect(f.proofScope == FunctionReport.partialCorrectness)
        }
        for name in ["pastEnd", "nextIndex"] {
            let f = try function(name)
            #expect(f.status == .mayTrap, "\(name): \(f.status) \(f.detail ?? "")")
            #expect(f.counterexample != nil, "\(name)")
        }
        let far = try function("farBound")
        #expect(far.status == .undecided, "\(far.status) \(far.detail ?? "")")
        // Traps only for some element values, which logic does not know: no input is reported.
        let some = try function("someElements")
        #expect(some.status == .undecided && some.counterexample == nil, "\(some.status) \(some.detail ?? "")")
    }
}
