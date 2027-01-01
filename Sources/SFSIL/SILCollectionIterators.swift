import SFBV
import SFCNF

// Reading guide
// `for-in` over a `Set`, a `Dictionary` and `zip` of two arrays or slices. A hashed collection's iterator is the
// collection (its count) and a position: it yields exactly `count` elements, each unknown. `Zip2Sequence` keeps the
// library's stored properties (`Zip2Sequence.swift`@6.4): the two sequences, their iterators and `_reachedEnd`. None of
// these calls traps, apart from the array iterator's index check.
// Tests: Tests/SFSILTests/SILCollectionIteratorTests.swift.

/// Which call (`IteratorOperation.collection`).
package enum CollectionIteration: Sendable, Hashable {
    case makeHashedIterator, hashedNext, zip, makeZipIterator, zipNext

    static let standardNames = ["Array", "ArraySlice", "IndexingIterator", "Set", "Dictionary", "Zip2Sequence"]

    /// The layout name of a hashed collection's iterator.
    static func iteratorName(_ kind: HashedCollection.Kind) -> String {
        kind == .set ? "Set.Iterator" : "Dictionary.Iterator"
    }

    func encode(_ call: ComputedCall, in c: CNFBuilder, module: SILModule, fresh: @escaping (ValueType) -> [BV]) throws
        -> ComputedEffect
    {
        let arguments = call.substitutions
        let supported =
            switch self {
            case .makeHashedIterator, .hashedNext: arguments.count == 1 || arguments.count == 2
            case .zip, .makeZipIterator, .zipNext: arguments.count == 2 && arguments.allSatisfy(Self.isArrayOrSlice)
            }
        guard supported else { throw SILError.unsupported("\(call.name) on <\(arguments.joined(separator: ", "))>") }
        if let name = Self.standardNames.first(where: module.declaresType) {
            throw SILError.unsupported("\(call.name): a read module declares a type named \(name)")
        }
        var model = IteratorModel(call: call, c: c, fresh: fresh)
        switch self {
        case .makeHashedIterator: try model.makeHashedIterator()
        case .hashedNext: try model.hashedNext(of: arguments.count == 1 ? "Set" : "Dictionary")
        case .zip: try model.zipSequences()
        case .makeZipIterator: try model.makeZipIterator()
        case .zipNext: try model.zipNext()
        }
        return model.effect
    }

    static func isArrayOrSlice(_ type: String) -> Bool {
        TypeContext.arrayElement(type) != nil || Iterated.argument(of: "ArraySlice", in: type) != nil
    }
}

extension IteratorModel {
    /// `Set.makeIterator()`, `Dictionary.makeIterator()`: the collection and position 0.
    mutating func makeHashedIterator() throws {
        let count = try input(0, [64])
        guard call.resultType.leafWidths == [64, 64], call.writtenTypes.isEmpty else {
            throw SILError.invalid("\(call.name): results of unexpected shape")
        }
        effect.result = count + [constant(0, 64)]
    }

    /// `next()` of a hashed iterator: an unknown element while `position < count`, then `nil`.
    mutating func hashedNext(of kind: String) throws {
        let state = try input(1, [64, 64])
        let (count, position) = (state[0], state[1])
        let more = c.ult(position, count)
        let element = try payload(of: try written(0))
        effect.approximations.insert("\(kind) elements")
        let result = try optional(try written(0), isSome: more, payload: fresh(element))
        try write([result, [count, c.select(more, c.add(position, constant(1, 64)).sum, position)]])
    }

    /// `zip(_:_:)`: `Zip2Sequence(sequence1, sequence2)`.
    mutating func zipSequences() throws {
        guard call.inputs.count == 3 else { throw SILError.invalid("\(call.name): operands of unexpected shape") }
        try write([call.inputs[1] + call.inputs[2]])
    }

    /// `Zip2Sequence.makeIterator()`: both sequences' iterators (position at the start) and `_reachedEnd = false`.
    mutating func makeZipIterator() throws {
        guard case .aggregate(_, let fields) = try written(0), fields.count == 3 else {
            throw SILError.invalid("\(call.name): iterator type")
        }
        let widths = [fields[0], fields[1]].map { $0.type.leafWidths.count - 1 }
        guard widths.allSatisfy({ $0 == 1 || $0 == 2 }) else { throw SILError.invalid("\(call.name): iterator type") }
        let sequences = try input(1, Array(repeating: 64, count: widths[0] + widths[1]))
        var leaves: [BV] = []
        var offset = 0
        for width in widths {
            let sequence = Array(sequences[offset..<offset + width])
            // An array is `[count]` and starts at 0; a slice is `[count, start]` and starts at its start.
            leaves += sequence + [width == 1 ? constant(0, 64) : sequence[1]]
            offset += width
        }
        try write([leaves + [constant(0, 1)]])
    }

    /// `Zip2Sequence.Iterator.next()`: `nil` once `_reachedEnd`; otherwise the first iterator's `next()`, then, if it
    /// gave an element, the second's. If either ends, `_reachedEnd = true` and the result is `nil`.
    mutating func zipNext() throws {
        guard case .aggregate(_, let fields) = try written(1), fields.count == 3 else {
            throw SILError.invalid("\(call.name): iterator type")
        }
        let state = try input(1, try written(1).leafWidths)
        let split = fields[0].type.leafWidths.count
        let (first, second) = (Array(state[0..<split]), Array(state[split..<state.count - 1]))
        let reached = state[state.count - 1].bits[0]
        let step1 = try zipStep(first, when: -reached)
        let gave1 = c.and(-reached, step1.more)
        let step2 = try zipStep(second, when: gave1)
        let gave = c.and(gave1, step2.more)
        guard case .aggregate(let name, let elements) = try payload(of: try written(0)), name.isEmpty, elements.count == 2 else {
            throw SILError.invalid("\(call.name): result is not an Optional of a pair")
        }
        effect.approximations.insert("Array elements")
        let result = try optional(try written(0), isSome: gave, payload: fresh(elements[0].type) + fresh(elements[1].type))
        let newReached = c.or(reached, -gave)
        try write([result, select(-reached, step1.state, first) + select(gave1, step2.state, second) + [BV(bits: [newReached])]])
    }

    /// One `next()` of an array's (`[count, position]`) or slice's (`[count, start, position]`) iterator, made only when
    /// `condition` holds: whether it gave an element, and the state after it.
    private mutating func zipStep(_ state: [BV], when condition: Int32) throws -> (more: Int32, state: [BV]) {
        guard state.count == 2 || state.count == 3, state.allSatisfy({ $0.width == 64 }) else {
            throw SILError.invalid("\(call.name): iterator state")
        }
        let (count, position) = (state[0], state[state.count - 1])
        let start = state.count == 3 ? state[1] : constant(0, 64)
        let more = -c.eq(position, c.add(start, count).sum)
        // Indices stay below 2^48, so this is `start <= position < start + count`.
        trap(c.and(condition, c.and(more, -c.ult(c.sub(position, start).difference, count))), "Index out of range")
        var next = state
        next[state.count - 1] = c.select(more, c.add(position, constant(1, 64)).sum, position)
        return (more, next)
    }

    /// The payload type of an Optional.
    private func payload(of type: ValueType) throws -> ValueType {
        guard case .enumeration(_, let cases) = type, cases.count == 2, let payload = cases[1].payload else {
            throw SILError.invalid("\(call.name): result is not an Optional")
        }
        return payload
    }
}

extension TypeContext {
    /// `Set<E>.Iterator` and `Dictionary<K, V>.Iterator` (`_base`, `_position`), `Zip2Sequence<A, B>` and its iterator;
    /// nil for any other type.
    func collectionIterationType(_ t: String, depth: Int) throws(SILError) -> ValueType? {
        let isIterator = t.hasSuffix(">.Iterator")
        let sequence = isIterator ? String(t.dropLast(".Iterator".count)) : t
        if isIterator, let collection = HashedCollection.parse(sequence) {
            let base = try resolve(sequence, depth: depth + 1)
            // Named without the type arguments: `makeIterator()` returns it directly, under the generic signature.
            return .aggregate(
                name: CollectionIteration.iteratorName(collection.kind),
                fields: [.init(name: "_base", type: base), .init(name: "_position", type: .scalar(64))])
        }
        guard sequence.hasPrefix("Zip2Sequence<"), sequence.hasSuffix(">") else { return nil }
        let arguments = splitTopLevel(String(sequence.dropFirst("Zip2Sequence<".count).dropLast()))
        guard arguments.count == 2, arguments.allSatisfy(CollectionIteration.isArrayOrSlice) else { return nil }
        let names = isIterator ? ["_baseStream1", "_baseStream2"] : ["_sequence1", "_sequence2"]
        var fields = try Swift.zip(names, arguments).map { name, argument throws(SILError) in
            ValueType.Field(name: name, type: try resolve(isIterator ? "IndexingIterator<\(argument)>" : argument, depth: depth + 1))
        }
        if isIterator { fields.append(.init(name: "_reachedEnd", type: .scalar(1))) }
        return .aggregate(name: t, fields: fields)
    }
}

extension StdlibSummary {
    static func addCollectionIterators(to table: inout [String: Entry]) {
        func add(_ symbol: String, _ name: String, _ iteration: CollectionIteration) {
            table[symbol] = Entry(name: name, summary: .computed(.iterator(.collection(iteration))), isGeneric: true)
        }
        add("$sSh12makeIteratorSh0B0Vyx_GyF", "Set.makeIterator()", .makeHashedIterator)
        add("$sSh8IteratorV4nextxSgyF", "Set.Iterator.next()", .hashedNext)
        add("$sSD12makeIteratorSD0B0Vyxq__GyF", "Dictionary.makeIterator()", .makeHashedIterator)
        add("$sSD8IteratorV4nextx3key_q_5valuetSgyF", "Dictionary.Iterator.next()", .hashedNext)
        add("$ss3zipys12Zip2SequenceVyxq_Gx_q_tSTRzSTR_r0_lF", "zip(_:_:)", .zip)
        add("$ss12Zip2SequenceV12makeIteratorAB0D0Vyxq__GyF", "Zip2Sequence.makeIterator()", .makeZipIterator)
        add("$ss12Zip2SequenceV8IteratorV4next7ElementQz_AFQy_tSgyF", "Zip2Sequence.Iterator.next()", .zipNext)
    }
}
