package import SFBV
import SFCNF
import SFProve

/// How far a `for-in` iterator has moved since its loop was entered: its leaves in the header state.
enum IteratorProgress {
    /// A position that counts up (`Range`, array, slice, `enumerated()`).
    case up(Int)
    /// A position that counts down (`reversed()`).
    case down(Int)
    /// A `ClosedRange`'s `.inRange(x)` or `.pastEnd`: the steps in `x`, plus one once past the end.
    case closed(inRange: Int, x: Int)

    func steps(_ c: CNFBuilder, _ state: LoopState) -> BV {
        func moved(_ from: BV, _ to: BV) -> BV { c.zeroExtend(c.sub(to, from).difference, to: 64) }
        switch self {
        case .up(let i): return moved(state.entry[i], state.variables[i])
        case .down(let i): return moved(state.variables[i], state.entry[i])
        case .closed(let inRange, let x):
            let pastEnd = BV(bits: [-state.variables[inRange].bits[0]])
            return c.add(moved(state.entry[x], state.variables[x]), c.zeroExtend(pastEnd, to: 64)).sum
        }
    }
}

extension IteratorWellFormedness {
    /// The ways this iterator's progress can be counted, `leaves` being its positions in the header state.
    func progress(_ leaves: [Int]) -> [IteratorProgress] { Self.progress(kind, leaves[...]) }

    private static func progress(_ kind: Kind, _ leaves: ArraySlice<Int>) -> [IteratorProgress] {
        let l = Array(leaves)
        switch kind {
        case .range, .slice: return [.up(l[2])]
        case .closedRange: return [.closed(inRange: l[2], x: l[3])]
        case .array, .enumerated: return [.up(l[1])]
        case .reversedArray: return [.down(l[1])]
        case .zip(let first, let second):
            let n = first.leafCount
            return progress(first, leaves.prefix(n)) + progress(second, leaves.dropFirst(n).prefix(second.leafCount))
        }
    }
}

/// A candidate relation between a header state and the state on entry into its loop (`LoopState.entry`): what the
/// invariant `true` forgets, such as a range's bounds or an array's count staying what they were when the loop began,
/// or a counter moving with the iterator. Only a candidate: `strengthenedLoopInvariants` keeps those the body preserves
/// and the loop proof checks them like any invariant.
struct LoopRelation {
    enum Form {
        /// The leaf is what it was on entry.
        case unchanged
        /// Signed: the leaf is at least, or at most, what it was on entry.
        case atLeastEntry, atMostEntry
        /// The leaf moved up (or down) by exactly, or at most (unsigned), the iterator's steps.
        case follows(IteratorProgress, down: Bool, atMost: Bool)
    }

    let leaf: Int
    let form: Form

    func holds(_ c: CNFBuilder, _ state: LoopState) -> Int32 {
        let (now, before) = (state.variables[leaf], state.entry[leaf])
        switch form {
        case .unchanged: return c.eq(now, before)
        case .atLeastEntry: return c.sle(before, now)
        case .atMostEntry: return c.sle(now, before)
        case .follows(let progress, let down, let atMost):
            let moved = down ? c.sub(before, now).difference : c.sub(now, before).difference
            let steps = progress.steps(c, state)
            return atMost ? c.ule(moved, steps) : c.eq(moved, steps)
        }
    }

    /// Every candidate of a header: each leaf unchanged; and each 64-bit leaf outside the iterators moving one way, or
    /// following an iterator.
    static func candidates(
        widths: [Int], iterators: [(wellFormed: IteratorWellFormedness, leaves: [Int])]
    ) -> [Self] {
        let iteratorLeaves = Set(iterators.flatMap(\.leaves))
        let progress = iterators.flatMap { $0.wellFormed.progress($0.leaves) }
        return widths.indices.flatMap { leaf in
            var forms: [Form] = [.unchanged]
            if widths[leaf] == 64, !iteratorLeaves.contains(leaf) {
                forms += [.atLeastEntry, .atMostEntry]
                for p in progress {
                    for down in [false, true] {
                        forms += [.follows(p, down: down, atMost: false), .follows(p, down: down, atMost: true)]
                    }
                }
            }
            return forms.map { Self(leaf: leaf, form: $0) }
        }
    }
}

extension SILVerifier {
    /// `invariants`, each strengthened with the relations to its loop's entry state that the loop keeps: candidates are
    /// dropped until the rest hold on entry and are kept by every pass, together with `invariants` (the Houdini
    /// method). A solver that cannot answer drops every candidate of that header. This only chooses what to check:
    /// `proveLoopFunction` checks the result again, so a wrong choice can only fail a proof.
    package static func strengthenedLoopInvariants(
        of symbol: String, in module: SILModule, from invariants: [LoopInvariant], conflictBudget: Int = 1_000_000,
        requires: @escaping (CNFBuilder, [BV]) -> Int32 = { c, _ in c.trueLit }
    ) throws -> [LoopInvariant] {
        let plan = try LoopPlan(symbol: symbol, module: module)
        let cfg = plan.cfg
        var houdini = LoopHoudini(
            plan: plan, module: module, conflictBudget: conflictBudget, requires: requires,
            base: Dictionary(
                invariants.compactMap { invariant in cfg.index[invariant.header].map { ($0, invariant.holds) } },
                uniquingKeysWith: { first, _ in first }))
        for (info, slots) in try iteratorSlots(of: symbol, in: module) {
            guard let h = cfg.index[info.header] else { continue }
            houdini.kept[h] = LoopRelation.candidates(widths: info.variables.map(\.width), iterators: slots)
        }
        try houdini.run()
        return cfg.headers.map { LoopInvariant(header: plan.name($0), holds: houdini.strengthened($0)) }
    }
}

private struct LoopHoudini {
    let plan: LoopPlan
    let module: SILModule
    let conflictBudget: Int
    let requires: (CNFBuilder, [BV]) -> Int32
    let base: [Int: (CNFBuilder, LoopState) -> Int32]
    /// The candidates of each header not yet dropped.
    var kept: [Int: [LoopRelation]] = [:]

    func strengthened(_ h: Int) -> (CNFBuilder, LoopState) -> Int32 {
        let (original, relations) = (base[h], kept[h] ?? [])
        return { c, state in
            relations.reduce(original?(c, state) ?? c.trueLit) { holds, relation in c.and(holds, relation.holds(c, state)) }
        }
    }

    /// Drops candidates until every INIT and STEP keeps all that are left.
    mutating func run() throws {
        var obligations: [(origin: Int?, key: LoopKey)] = []
        for origin in [nil] + plan.cfg.headers.map({ Optional($0) }) {
            let keys = plan.keys(in: plan.segment(from: origin ?? 0), origin: origin)
            for key in Set(keys.values.joined()).sorted() where key.kind == .initialization || key.kind == .step {
                obligations.append((origin, key))
            }
        }
        var dropped = true
        while dropped {
            dropped = false
            for (origin, key) in obligations where kept[key.header]?.isEmpty == false {
                let failed = try broken(origin: origin, key: key)
                guard !failed.isEmpty else { continue }
                kept[key.header] = kept[key.header]?.enumerated().filter { !failed.contains($0.offset) }.map(\.element)
                dropped = true
            }
        }
    }

    /// The indices of `kept[key.header]` that some arrival of obligation `key` from `origin` breaks.
    private func broken(origin: Int?, key: LoopKey) throws -> Set<Int> {
        let relations = kept[key.header] ?? []
        let assumed = try origin.map(plan.assumedHeaders) ?? []
        let widths = plan.function.parameterWidths + (try assumed.flatMap { try plan.shape($0).widths })
        let current = Dictionary(uniqueKeysWithValues: plan.cfg.headers.map { ($0, strengthened($0)) })
        let segment = plan.segment(from: origin ?? 0)
        // One 1-bit input per candidate, equal to "some arrival breaks it", so that a model names the broken ones.
        let flags = Array(repeating: 1, count: relations.count)
        let verdict = try SFProve.prove(inputWidths: widths + flags, conflictBudget: conflictBudget) { c, inputs in
            let circuit = try LoopCircuit(
                plan: plan, module: module, builder: c, assumed: assumed, inputs: Array(inputs.prefix(widths.count)))
            var assumption = try circuit.assumption(invariants: current, requires: requires)
            var breaks = [Int32](repeating: c.falseLit, count: relations.count)
            for a in circuit.out.arrivals where segment.contains(a.source) && key.matches(a) {
                let state = try circuit.state(arriving: a)
                for (k, relation) in relations.enumerated() {
                    breaks[k] = c.or(breaks[k], c.and(a.condition, -relation.holds(c, state)))
                }
            }
            var claim = c.trueLit
            for (broke, flag) in zip(breaks, inputs.suffix(relations.count)) {
                assumption = c.and(assumption, -c.xor(broke, flag.bits[0]))
                claim = c.and(claim, -flag.bits[0])
            }
            return c.or(-assumption, claim)
        }
        switch verdict {
        case .proved: return []
        case .counterexample(let values): return Set(relations.indices.filter { values[widths.count + $0] != 0 })
        case .unknown: return Set(relations.indices)
        }
    }
}
