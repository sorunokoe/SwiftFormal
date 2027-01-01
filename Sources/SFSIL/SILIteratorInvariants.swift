import SFBV
import SFCNF

extension SILVerifier {
    /// Plan item L4: one invariant per loop header of `symbol`, the well-formedness of every `for-in` iterator whose
    /// state the header carries in a stack cell (`IteratorWellFormedness`), `true` where there is none. These are
    /// candidates, not assumptions: `proveLoopFunction` checks each one (INIT: it holds when the loop is entered; STEP:
    /// one pass through the body keeps it), so a wrong one fails the proof and is never believed. It holds because only
    /// `makeIterator()` and `next()` touch an iterator's state.
    package static func iteratorInvariants(of symbol: String, in module: SILModule) throws -> [LoopInvariant] {
        try iteratorSlots(of: symbol, in: module).map { info, checks in
            LoopInvariant(header: info.header) { c, state in
                checks.reduce(c.trueLit) { holds, check in
                    c.and(holds, check.wellFormed.holds(c, check.leaves.map { state.variables[$0] }))
                }
            }
        }
    }

    /// For each loop header, the `for-in` iterators whose state it carries, with the positions of their leaves in the
    /// header state.
    static func iteratorSlots(of symbol: String, in module: SILModule) throws
        -> [(info: LoopInfo, slots: [(wellFormed: IteratorWellFormedness, leaves: [Int])])]
    {
        let function = try module.function(symbol)
        var slots: [(id: String, wellFormed: IteratorWellFormedness)] = []
        for block in function.blocks {
            for case .allocStack(let id, let type) in block.instructions {
                if let wellFormed = IteratorWellFormedness(type) { slots.append((id, wellFormed)) }
            }
        }
        return try loops(of: symbol, in: module).map { info in
            var position: [String: Int] = [:]
            for (index, variable) in info.variables.enumerated() where variable.isStackCell { position[variable.name] = index }
            let carried = slots.compactMap { slot -> (wellFormed: IteratorWellFormedness, leaves: [Int])? in
                let indices = (0..<slot.wellFormed.leafCount).compactMap { position["\(slot.id)#\($0)"] }
                return indices.count == slot.wellFormed.leafCount ? (slot.wellFormed, indices) : nil
            }
            return (info, carried)
        }
    }
}

/// What every state of a `for-in` iterator satisfies when only `makeIterator()` and `next()` made it (`SILIterators.swift`).
struct IteratorWellFormedness {
    indirect enum Kind {
        /// `IndexingIterator<Range<B>>`, leaves `[lowerBound, upperBound, position]`: `lowerBound <= position <=
        /// upperBound`.
        case range(signed: Bool)
        /// `IndexingIterator<ClosedRange<B>>`, leaves `[lowerBound, upperBound, inRange, x]`: `lowerBound <= upperBound`,
        /// and `lowerBound <= x <= upperBound` unless the position is `.pastEnd`.
        case closedRange(signed: Bool)
        /// `IndexingIterator<Array<X>>`, leaves `[count, position]`: `count < 2^48` and `position <= count`.
        case array
        /// `ReversedCollection<Array<X>>.Iterator`, leaves `[count, position]` as `array`; `position` counts down.
        case reversedArray
        /// `EnumeratedSequence<Array<X>>.Iterator`, leaves `[count, position, offset]`: as `array`, and `offset == position`.
        case enumerated
        /// `IndexingIterator<ArraySlice<X>>`, leaves `[count, start, position]`: `count, start < 2^48` and `position` in
        /// `start...start + count`.
        case slice
        /// `Zip2Sequence<A, B>.Iterator`: both iterators' leaves, each as above, then `_reachedEnd`.
        case zip(Self, Self)

        var leafCount: Int {
            switch self {
            case .range, .enumerated, .slice: 3
            case .closedRange: 4
            case .array, .reversedArray: 2
            case .zip(let first, let second): first.leafCount + second.leafCount + 1
            }
        }
    }

    let kind: Kind
    let leafCount: Int

    init?(_ type: ValueType) {
        guard case .aggregate(let name, let fields) = type, let kind = Self.kind(name, fields) else { return nil }
        self.kind = kind
        leafCount = type.leafWidths.count
        guard leafCount == kind.leafCount else { return nil }
    }

    private static func kind(_ name: String, _ fields: [ValueType.Field]) -> Kind? {
        if let argument = Iterated.argument(of: "IndexingIterator", in: name) { return indexingKind(Iterated(argument)) }
        // `Set` and `Dictionary` iterators have leaves `[count, position]`, like an array's iterator.
        if name == CollectionIteration.iteratorName(.set) || name == CollectionIteration.iteratorName(.dictionary) { return .array }
        guard name.hasSuffix(">.Iterator") else { return nil }
        if name.hasPrefix("EnumeratedSequence<") { return .enumerated }
        // Leaves `[count, position]`, like an array's iterator: `position` goes from `count` down to 0.
        if name.hasPrefix("ReversedCollection<") { return .reversedArray }
        guard name.hasPrefix("Zip2Sequence<"), fields.count == 3, let first = Self(fields[0].type), let second = Self(fields[1].type)
        else { return nil }
        return .zip(first.kind, second.kind)
    }

    private static func indexingKind(_ elements: Iterated?) -> Kind? {
        switch elements {
        case .range(let b): .range(signed: StdlibSummary.integerKind(b) == .signed)
        case .closedRange(let b): .closedRange(signed: StdlibSummary.integerKind(b) == .signed)
        case .array: .array
        case .slice: .slice
        case .integer, nil: nil
        }
    }

    func holds(_ c: CNFBuilder, _ leaves: [BV]) -> Int32 { Self.holds(kind, c, leaves[...]) }

    private static func holds(_ kind: Kind, _ c: CNFBuilder, _ slice: ArraySlice<BV>) -> Int32 {
        let leaves = Array(slice)
        func lessOrEqual(_ a: BV, _ b: BV, _ signed: Bool) -> Int32 { signed ? c.sle(a, b) : -c.ult(b, a) }
        switch kind {
        case .range(let signed):
            return c.and(lessOrEqual(leaves[0], leaves[2], signed), lessOrEqual(leaves[2], leaves[1], signed))
        case .closedRange(let signed):
            let inside = c.and(lessOrEqual(leaves[0], leaves[3], signed), lessOrEqual(leaves[3], leaves[1], signed))
            return c.and(lessOrEqual(leaves[0], leaves[1], signed), c.or(-leaves[2].bits[0], inside))
        case .array, .reversedArray, .enumerated:
            let (count, position) = (leaves[0], leaves[1])
            let valid = c.and(c.ult(count, c.constant(1 << 48, width: 64)), -c.ult(count, position))
            guard case .enumerated = kind else { return valid }
            return c.and(valid, c.eq(leaves[2], position))
        case .slice:
            let (count, start, position) = (leaves[0], leaves[1], leaves[2])
            let limit = c.constant(1 << 48, width: 64)
            let bounded = c.and(c.ult(count, limit), c.ult(start, limit))
            // `position - start <= count`, unsigned, which also says `position >= start`.
            return c.and(bounded, -c.ult(count, c.sub(position, start).difference))
        case .zip(let first, let second):
            let n = first.leafCount
            return c.and(holds(first, c, leaves[0..<n]), holds(second, c, leaves[n..<n + second.leafCount]))
        }
    }
}
