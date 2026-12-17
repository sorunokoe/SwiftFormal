/// What `BuildCheck.evaluate` found for one target: the counts and the diagnostics, by severity.
package struct BuildCheckResult: Sendable {
    /// What the check found, in order; `passed` reads only their severities.
    package var findings: [Diagnostic] = []
    package var checked = 0
    package var proved = 0
    /// Of `proved`: proofs that rest on assumptions about calls with no body (`FunctionReport.assumptions`).
    package var provedAssuming = 0
    package var broken = 0
    /// Not proved by logic: unsupported, undecided, prover error, or not found.
    package var unproved = 0
    /// The printed lines of `findings`.
    package var diagnostics: [String] { findings.map(\.text) }
    package var passed: Bool { !findings.contains { $0.severity == .error } }
}
