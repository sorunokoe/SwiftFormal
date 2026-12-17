import Testing

@testable import SFVerifyKit

/// Plan item S5: a build check passes or fails by each diagnostic's severity, never by searching its text.
@Suite struct DiagnosticSeverityTests {
    private static let error = CompilerDiagnostic.diagnostic(
        SourceLocation(file: "A.swift", line: 3, column: 1), .error, "f may trap", fallback: "swiftformal")
    /// A note that quotes a compiler error, as a replay or an assumption may.
    private static let noteQuotingAnError = CompilerDiagnostic.diagnostic(
        nil, .note, "replay: B.swift:1:1: error: cannot find 'x'", fallback: "swiftformal")

    @Test func aNoteThatQuotesAnErrorDoesNotFailTheBuild() {
        var result = BuildCheckResult()
        result.findings = [Self.noteQuotingAnError]
        #expect(result.passed)
        var gate = GateResult(findings: [Self.noteQuotingAnError], gated: 1, proved: 1)
        #expect(gate.passed)
        gate.findings.append(Self.error)
        #expect(!gate.passed)
    }

    @Test func anErrorFailsTheBuildWhateverItsText() {
        var result = BuildCheckResult()
        result.findings = [Diagnostic(severity: .error, text: "no colon-error marker in this text")]
        #expect(!result.passed)
        #expect(result.diagnostics == ["no colon-error marker in this text"])
    }
}
