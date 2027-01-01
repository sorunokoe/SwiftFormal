import SFBV
import SFCNF
import SFSIL

extension Verifier {
    /// Plan item L3: a function with loops, proved with the invariant `true` at every loop header (and, for `for-in`, the
    /// iterator's well-formedness, plan item L4), then if needed also with the relations to each loop's entry state that
    /// its body keeps (`SILLoopRelations.swift`). Values the loop
    /// changes are unknown at the header (any value), values from before the loop stay exact. A proof says: every run
    /// that ends does not trap and meets the contract (partial correctness); termination is not proved (owner
    /// decision 5). A failed proof is `undecided`, never `mayTrap`: its counterexample may start from a header state no
    /// run reaches.
    static func verifyLoops(_ report: inout FunctionReport, _ subject: RefutedFunction, options: VerifyOptions) throws {
        let (info, function, module, specs) = (subject.info, subject.function, subject.module, subject.specs)
        if specs.ensures != nil, info.isMethod || !function.conventions.allSatisfy({ $0 == .value }) {
            throw SILError.unsupported("loops in a function whose ensures takes self or inout values")
        }
        // A requires that cannot be encoded assumes nothing, and an ensures that cannot be encoded fails: both only make
        // the claim stronger, never weaker.
        let requires: (CNFBuilder, [BV]) -> Int32 = { c, inputs in
            guard let spec = specs.requires,
                let e = try? SILEncoder(module: module, builder: c).encode(symbol: spec.symbol, arguments: inputs),
                e.result.width == 1
            else { return c.trueLit }
            return c.and(e.result.bits[0], c.and(-e.trap, -e.undefined))
        }
        let ensures: (CNFBuilder, [BV], [BV]) -> Int32 = { c, inputs, results in
            guard let spec = specs.ensures else { return c.trueLit }
            guard let e = try? SILEncoder(module: module, builder: c).encode(symbol: spec.symbol, arguments: inputs + results),
                e.result.width == 1
            else { return c.falseLit }
            return c.and(e.result.bits[0], c.and(-e.trap, -e.undefined))
        }
        let result = try proveInvariants(
            info.symbol, in: module, conflictBudget: options.conflictBudget, requires: requires, ensures: ensures)
        if result.partialCorrectnessProved {
            report.status = report.hasContract ? .contractHolds : .safe
            report.detail = "has loops: proved for every run that ends (termination is not proved)"
            report.proofScope = FunctionReport.partialCorrectness
        } else if specs.ensures == nil,
            try SILVerifier.proveByTwoInduction(info.symbol, in: module, conflictBudget: options.conflictBudget, requires: requires)
        {
            report.status = report.hasContract ? .contractHolds : .safe
            report.detail = "has a loop: proved by 2-induction for every run that ends (termination is not proved)"
            report.proofScope = FunctionReport.partialCorrectness
        } else {
            let search =
                options.unwind > 0
                ? try SILVerifier.unwind(
                    info.symbol, in: module, times: options.unwind, conflictBudget: options.conflictBudget, requires: requires)
                : nil
            reportUnproved(&report, subject, header: result.summary, search: search, within: options.unwind)
        }
    }

    /// The loop proof with the iterators' well-formedness at each header (plan item L4), and if that fails, once more
    /// with what each loop keeps from its entry (its range's bounds, an array's count, a counter's steps), which a solver
    /// chooses and this proof checks like any invariant.
    private static func proveInvariants(
        _ symbol: String, in module: SILModule, conflictBudget: Int,
        requires: @escaping (CNFBuilder, [BV]) -> Int32, ensures: (CNFBuilder, [BV], [BV]) -> Int32
    ) throws -> LoopProofResult {
        func prove(_ invariants: [LoopInvariant]) throws -> LoopProofResult {
            try SILVerifier.proveLoopFunction(
                symbol, in: module, loopInvariants: invariants, conflictBudget: conflictBudget,
                requires: requires, ensures: ensures)
        }
        let invariants = try SILVerifier.iteratorInvariants(of: symbol, in: module)
        let plain = try prove(invariants)
        guard !plain.partialCorrectnessProved else { return plain }
        let retried = try prove(
            SILVerifier.strengthenedLoopInvariants(
                of: symbol, in: module, from: invariants, conflictBudget: conflictBudget, requires: requires))
        return retried.partialCorrectnessProved ? retried : plain
    }

    private static func reportUnproved(
        _ report: inout FunctionReport, _ subject: RefutedFunction, header: String, search: UnwindResult?, within bound: Int
    ) {
        if case .traps(let values) = search {
            report.status = report.hasContract ? .contractFails : .mayTrap
            report.counterexample = unrolledCounterexample(values, info: subject.info, function: subject.function, bound: bound)
            return
        }
        report.status = .undecided
        report.category = "loops"
        report.detail = "has loops: not proved with what logic knows at each loop header (\(header))" + note(on: search, within: bound)
    }

    /// What the search for a failing input adds to an unproved loop. Only `noneWithin` may say that nothing traps.
    private static func note(on search: UnwindResult?, within bound: Int) -> String {
        switch search {
        case .noneWithin: "; no input traps within \(bound) iterations"
        case .unknown: "; a search for a failing input within \(bound) iterations gave no answer"
        case .traps, nil: ""
        }
    }

    /// A trap found by unrolling the loops (plan item L3): the inputs, as a call when they are plain values.
    private static func unrolledCounterexample(_ values: [UInt64], info: FunctionInfo, function: SILFunction, bound: Int)
        -> ScanCounterexample
    {
        var example = ScanCounterexample(
            inputs: [], result: nil, failure: "traps within \(bound) iterations of its loops", at: nil, replay: nil)
        let types = leafTypes(info, function)
        ValueRenderer.StandIns.$current.withValue(ValueRenderer.StandIns()) {
            example.inputs = renderInputs(values, info: info, function: function, types: types)
            example.replay = replay(values, info: info, function: function, types: types)
        }
        return example
    }
}
