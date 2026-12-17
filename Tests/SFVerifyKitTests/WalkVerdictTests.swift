import Foundation
import Testing

@testable import SFVerifyKit

/// Walk verdicts are an enum, not strings compared in thirty places: a record with any other value does not decode, so
/// it can never pass as "not failed".
@Suite struct WalkVerdictTests {
    private func record(verdict: String) throws -> WalkRecord {
        let json = """
            {"subject": "f", "verdict": "\(verdict)", "evaluated": 2, "domainSize": 2, "domainComplete": true,
             "properties": [], "file": "/w/T.swift", "line": 3}
            """
        return try JSONDecoder().decode(WalkRecord.self, from: Data(json.utf8))
    }

    @Test func theThreeVerdictsDecodeAndEncodeAsBefore() throws {
        for verdict in ["proved", "bounded", "failed"] {
            let decoded = try record(verdict: verdict)
            #expect(decoded.verdict.rawValue == verdict)
            let encoded = try #require(String(bytes: try JSONEncoder().encode(decoded), encoding: .utf8))
            #expect(encoded.contains("\"verdict\":\"\(verdict)\""))
        }
    }

    @Test func anUnknownVerdictDoesNotDecode() {
        #expect(throws: DecodingError.self) { try record(verdict: "passed") }
        #expect(throws: DecodingError.self) { try record(verdict: "Failed") }
    }
}
