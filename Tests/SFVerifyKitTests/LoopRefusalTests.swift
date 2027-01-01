import SFVerifyKit
import Testing

/// Why a function with a loop is `unsupported`: the reason must name what Scan could not read, in the user's words.
@Suite struct LoopRefusalTests {
    static let source = """
        public func clampThenLoop(_ x: UInt8) -> Int {
            var total = Int(Int8(clamping: x))
            for i in 0..<3 { total &+= i }
            return total
        }

        func spin() -> Int {
            var total = 0
            for i in 0..<3 { total &+= i }
            return total
        }

        public func callsALoop() -> Int { spin() }
        """

    @Test func theReasonNamesWhatStoppedTheLoopProver() throws {
        let report = try ExplainTests.scan(Self.source)
        let f = try #require(report.functions.first { $0.name == "clampThenLoop(_:)" })
        #expect(f.status == .unsupported, "\(f.status) \(f.detail ?? "")")
        #expect(f.detail?.contains("init<A>(clamping:)") == true, "\(f.detail ?? "")")
    }

    @Test func aCallToALoopingFunctionNamesNoInternalAPI() throws {
        let report = try ExplainTests.scan(Self.source)
        let f = try #require(report.functions.first { $0.name == "callsALoop()" })
        #expect(f.status == .unsupported, "\(f.status) \(f.detail ?? "")")
        #expect(f.detail?.contains("a loop is read only in the function being checked") == true, "\(f.detail ?? "")")
        #expect(f.detail?.contains("proveLoopFunction") == false, "\(f.detail ?? "")")
    }
}
