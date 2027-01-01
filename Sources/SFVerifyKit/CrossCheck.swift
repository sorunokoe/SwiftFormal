import Foundation

/// What a second, independently written encoder says about one of Scan's proofs (ADR 0008).
package enum CrossCheckOutcome: String, Codable, Sendable {
    /// The two encodings of the function were proved equal.
    case agrees
    /// The two encodings differ on some input: the two readers, or the compiler's lowering, disagree.
    case disagrees
    /// The second reader does not support the function; `FunctionReport.crossCheckReason` says why.
    case unread
    /// The equivalence proof did not finish within its budget.
    case undecided
}

/// The second encoder's answer for one proved function.
package struct CrossCheckVerdict: Sendable, Equatable {
    package var outcome: CrossCheckOutcome
    /// With `unread`: why the second reader refused the function.
    package var reason: String?

    package init(_ outcome: CrossCheckOutcome, reason: String? = nil) {
        self.outcome = outcome
        self.reason = reason
    }
}

/// A second, independently written encoder that checks Scan's proofs (plan item V4, ADR 0008). `SFVerifyKit` links
/// none: `sfverify --cross-check` passes the LLVM IR reader (`SFCrossCheck`), so the shipped `swiftformal` carries no
/// second encoder.
package protocol ProofCrossChecker: Sendable {
    /// Reads the module once; the function it returns checks one proved function, by its symbol.
    func prepare(compiled: CompiledModule, compile: CompileOptions) -> (_ symbol: String) -> CrossCheckVerdict
}

/// An opt-in check of every `safe` or `contractHolds` by a second encoder.
package struct CrossCheck: Sendable {
    package var checker: any ProofCrossChecker
    /// When set, a verdict the second encoder does not confirm becomes `undecided`.
    package var strict: Bool

    package init(_ checker: any ProofCrossChecker, strict: Bool) {
        self.checker = checker
        self.strict = strict
    }
}

extension SFVerify {
    /// Asks `crossCheck`'s encoder about each proved function: `agrees`, `disagrees`, `unread` or `undecided`.
    /// With `strict`, anything but `agrees` turns the verdict into `undecided`.
    static func crossChecked(
        _ reports: [FunctionReport], compiled: CompiledModule, compile: CompileOptions, crossCheck: CrossCheck
    ) -> [FunctionReport] {
        guard reports.contains(where: \.status.isProved) else { return reports }
        let check = crossCheck.checker.prepare(compiled: compiled, compile: compile)
        return reports.map { report in
            guard report.status.isProved else { return report }
            var checked = report
            let verdict = check(report.symbol)
            checked.crossCheck = verdict.outcome
            checked.crossCheckReason = verdict.reason
            if crossCheck.strict {
                let why: String? =
                    switch verdict.outcome {
                    case .agrees: nil
                    case .disagrees: "disagrees with the SIL encoding"
                    case .unread: "could not read this function"
                    case .undecided: "was not shown equal in budget"
                    }
                if let why {
                    checked.status = .undecided
                    checked.category = "cross-check"
                    checked.detail = "--cross-check llvm-strict: the LLVM IR encoding \(why)"
                }
            }
            return checked
        }
    }
}

extension ModuleCompiler {
    /// The LLVM IR of the module, compiled with the same flags as its SIL (`frontendArguments`, without debug info).
    package static func emitIR(_ options: CompileOptions) throws -> String {
        var arguments = frontendArguments(options).filter { !["-g", "-Xllvm", "-sil-print-debuginfo"].contains($0) }
        arguments = arguments.map { $0 == "-emit-sil" ? "-emit-ir" : $0 }
        let sdk = try sdkArguments(options.extraArguments)
        arguments += sdk.arguments + (try macroPluginArguments(sdk: sdk.path))
        arguments += try withModuleCache(BuildConditions.arguments(options)) + options.files
        return try output(of: arguments, dependencies: options.dependencies, kind: "LLVM IR")
    }
}
