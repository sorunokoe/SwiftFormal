import SFLLVM
import SFProve
import SFSIL
package import SFVerifyKit

/// The LLVM IR reader as Scan's second encoder (`sfverify --cross-check llvm`, ADR 0008). It reads the IR of the same
/// compilation and shares no encoder with the SIL reader, so a `safe` it agrees with would need both to be wrong in
/// the same way.
package struct LLVMCrossChecker: ProofCrossChecker {
    /// Solver conflicts per equivalence proof. Small on purpose: the check is extra assurance, and a proof it cannot
    /// finish is reported as `undecided`, never counted as agreement (proving two multiplier circuits equal is hard).
    static let conflictBudget = 20_000

    package init() {}

    package func prepare(compiled: CompiledModule, compile: CompileOptions) -> (_ symbol: String) -> CrossCheckVerdict {
        let ir = Result { try LLVMModule(text: try ModuleCompiler.emitIR(compile)) }
        return { symbol in
            do {
                let verdict = try LLVMVerifier.proveEquivalentToSIL(
                    symbol: symbol, silModule: compiled.module, llvmModule: try ir.get(), conflictBudget: Self.conflictBudget)
                switch verdict {
                case .proved: return CrossCheckVerdict(.agrees)
                case .counterexample: return CrossCheckVerdict(.disagrees)
                case .unknown: return CrossCheckVerdict(.undecided)
                }
            } catch {
                return CrossCheckVerdict(.unread, reason: String(String(describing: error).prefix(300)))
            }
        }
    }
}

extension CrossCheck {
    /// `--cross-check llvm` (`strict`: `llvm-strict`): the LLVM IR reader checks each proved verdict.
    package static func llvm(strict: Bool = false) -> CrossCheck { CrossCheck(LLVMCrossChecker(), strict: strict) }
}
