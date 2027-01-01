import SFBV
import SFCNF

/// The circuit of one loop obligation: the function run from its entry, with the state of each header in `assumed`
/// unconstrained, so that each arrival at a header is computed from the states around it.
struct LoopCircuit {
    let plan: LoopPlan
    let c: CNFBuilder
    let arguments: [BV]
    let assumed: [Int]
    /// The unconstrained state of each assumed header.
    let states: [Int: [BV]]
    let out: RunOutput
    /// For each assumed header, its state when its loop was last entered from outside: the values of the forward arrival
    /// taken (a real visit follows exactly one). Unconstrained when the circuit has no forward arrival.
    private(set) var entries: [Int: [BV]] = [:]

    /// `inputs` are the arguments, then the leaves of each assumed header's state, in `assumed` order.
    init(plan: LoopPlan, module: SILModule, builder c: CNFBuilder, assumed: [Int], inputs: [BV]) throws {
        self.plan = plan
        self.c = c
        self.assumed = assumed
        let argumentCount = plan.function.parameterWidths.count
        arguments = Array(inputs[0..<argumentCount])
        var states: [Int: [BV]] = [:]
        var offset = argumentCount
        for g in assumed {
            let n = try plan.shape(g).widths.count
            states[g] = Array(inputs[offset..<(offset + n)])
            offset += n
        }
        self.states = states
        out = try SILEncoder(module: module, builder: c).run(
            plan.function, cfg: plan.cfg, arguments: arguments, assumed: Set(assumed),
            makeState: { h, _ in
                guard let s = states[h] else { throw SILError.invalid("no state for \(plan.name(h))") }
                return plan.headerState(s, header: h)
            }, stack: [])
        for g in assumed {
            var entry: [BV]?
            for a in out.arrivals where !a.isBackEdge && a.target == g {
                let values = try variables(of: a)
                entry = entry.map { other in zip(values, other).map { c.select(a.condition, $0, $1) } } ?? values
            }
            entries[g] = try entry ?? plan.shape(g).widths.map { c.input(width: $0) }
        }
    }

    func variables(of a: Arrival) throws -> [BV] {
        try LoopPlan.flatten(a.parameters, a.cells, shape: plan.shape(a.target), name: plan.name(a.target))
    }

    private func state(_ h: Int, _ variables: [BV], entry: [BV]) throws -> LoopState {
        var outer: [String: [BV]] = [:]
        for g in plan.enclosing[h] ?? [] {
            guard let s = states[g] else {
                throw SILError.unsupported("state of enclosing loop \(plan.name(g)) is not available at \(plan.name(h))")
            }
            outer[plan.name(g)] = s
        }
        return LoopState(arguments: arguments, variables: variables, enclosing: outer, entry: entry)
    }

    /// The unconstrained state of an assumed header.
    func state(at h: Int) throws -> LoopState {
        guard let variables = states[h], let entry = entries[h] else {
            throw SILError.unsupported("state of loop \(plan.name(h)) is not available")
        }
        return try state(h, variables, entry: entry)
    }

    /// The state an arrival brings to its header: one from outside the loop is the loop's entry state.
    func state(arriving a: Arrival) throws -> LoopState {
        let values = try variables(of: a)
        guard a.isBackEdge else { return try state(a.target, values, entry: values) }
        guard let entry = entries[a.target] else {
            throw SILError.unsupported("state of loop \(plan.name(a.target)) is not available")
        }
        return try state(a.target, values, entry: entry)
    }

    /// The claim of an arrival: when it is taken, the state it brings satisfies its loop's invariant.
    func establishes(_ a: Arrival, invariants: [Int: (CNFBuilder, LoopState) -> Int32]) throws -> Int32 {
        guard let invariant = invariants[a.target] else { throw SILError.invalid("no invariant for \(plan.name(a.target))") }
        return c.or(-a.condition, invariant(c, try state(arriving: a)))
    }

    /// What every real visit of the assumed headers satisfies: `requires`, each header's invariant, and that a forward
    /// edge (whose condition does not depend on the header's own state) entered it.
    func assumption(
        invariants: [Int: (CNFBuilder, LoopState) -> Int32], requires: (CNFBuilder, [BV]) -> Int32
    ) throws -> Int32 {
        var assumption = c.and(plan.function.inputAssumption(c, arguments), requires(c, arguments))
        for g in assumed {
            if let invariant = invariants[g] { assumption = c.and(assumption, invariant(c, try state(at: g))) }
            if let entered = out.entryConditions[g] { assumption = c.and(assumption, entered) }
        }
        return assumption
    }
}
