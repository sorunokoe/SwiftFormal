import SFVerifyKit
import Testing

/// Why a function with a loop is `unsupported`: the reason must name what Scan could not read, in the user's words.
@Suite struct LoopRefusalTests {
    static let source = """
        public func splitThenLoop(_ x: UInt8) -> Int {
            var total = String(x).split(separator: "1").count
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
        let f = try #require(report.functions.first { $0.name == "splitThenLoop(_:)" })
        #expect(f.status == .unsupported, "\(f.status) \(f.detail ?? "")")
        #expect(f.detail?.contains("split(separator:") == true, "\(f.detail ?? "")")
    }

    @Test func aCallToALoopingFunctionNamesNoInternalAPI() throws {
        let report = try ExplainTests.scan(Self.source)
        let f = try #require(report.functions.first { $0.name == "callsALoop()" })
        #expect(f.status == .unsupported, "\(f.status) \(f.detail ?? "")")
        #expect(f.detail?.contains("a loop is read only in the function being checked") == true, "\(f.detail ?? "")")
        #expect(f.detail?.contains("proveLoopFunction") == false, "\(f.detail ?? "")")
    }
}
