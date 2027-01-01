import SFVerifyKit
import Testing

/// When a loop proof fails, `--unwind` looks for a failing input. "None found" and "could not answer" are different: only
/// the first may say that no input traps within the bound.
@Suite struct LoopSearchMessageTests {
    static let source = """
        public func unread(_ x: Int8) -> Int8 {
            var total: Int8 = 100
            for value in [x, x].dropFirst() { total += value }
            return total
        }

        public func lateTrap(_ n: UInt8) -> UInt8 {
            var total: UInt8 = 0
            var i: UInt8 = 0
            while i < n {
                i += 1
                total += 3
            }
            return total
        }
        """

    @Test func aSearchThatCouldNotAnswerDoesNotSayNothingTraps() throws {
        let report = try ExplainTests.scan(Self.source)
        let f = try #require(report.functions.first { $0.name == "unread(_:)" })
        #expect(f.status == .undecided, "\(f.status) \(f.detail ?? "")")
        let detail = try #require(f.detail)
        #expect(!detail.contains("no input traps"), "\(detail)")
        #expect(detail.contains("within 8 iterations gave no answer"), "\(detail)")
    }

    @Test func aSearchThatFoundNothingStillSaysSo() throws {
        let report = try ExplainTests.scan(Self.source)
        let f = try #require(report.functions.first { $0.name == "lateTrap(_:)" })
        #expect(f.status == .undecided, "\(f.status) \(f.detail ?? "")")
        #expect(f.detail?.contains("no input traps within 8 iterations") == true, "\(f.detail ?? "")")
    }
}
