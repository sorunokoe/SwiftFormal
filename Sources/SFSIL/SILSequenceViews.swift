import SFBV
import SFCNF

// Reading guide
// `reversed()` of an `Array` and `Array(sequence)`. A `ReversedCollection` is `_base`; its iterator is `_base` and
// `_position`, which starts at the count and goes down (`Reverse.swift`@6.4). Only counts and positions are modelled;
// elements are unknown. Counts go through `plainCount`, so a view or a copy never keeps the identity of an array literal
// whose elements it shows in another order (`SILArrayLiterals.swift`). The types' layouts are in `SILIterators.swift`,
// their loop invariant in `SILIteratorInvariants.swift`.
// Tests: Tests/SFSILTests/SILReversedTests.swift.

/// Which call (`ComputedSummary.view`).
package enum ViewOperation: Sendable, Hashable {
    /// `BidirectionalCollection.reversed()` of `Array<X>`: `ReversedCollection(_base: self)`.
    case reversed
    /// `Collection.count` of a `ReversedCollection<Array<X>>`: its base's count.
    case count
    /// `ReversedCollection.makeIterator()`: `_position = _base.endIndex`.
    case makeReversedIterator
    /// `ReversedCollection.Iterator.next()`: `nil` at `_position == 0`, else `_position -= 1` and `_base[_position]`.
    case reversedNext
    /// `Array.init(_:)` of an `Array`, an `ArraySlice`, a `Set` or a `ReversedCollection` of an array: a copy with the
    /// same count.
    case arrayInit

    /// A read module that declares one of these could make the call mean its own type: then nothing is summarized.
    private static let standardNames = ["Array", "ArraySlice", "Set", "ReversedCollection"]

    static func isReversedArray(_ type: String) -> Bool {
        Iterated.argument(of: "ReversedCollection", in: type).flatMap(TypeContext.arrayElement) != nil
    }

    func encode(_ call: ComputedCall, in c: CNFBuilder, module: SILModule, fresh: (ValueType) -> [BV]) throws -> ComputedEffect {
        try checkSubject(call)
        if let name = Self.standardNames.first(where: module.declaresType) {
            throw SILError.unsupported("\(call.name): a read module declares a type named \(name)")
        }
        let read = self == .arrayInit ? 0 : call.conventions.lastIndex { $0 == .indirect || $0 == .inout }
        // A slice is `[count, start]`; everything else read here is a count (and, for the iterator, a position).
        let isSlice = self == .arrayInit && SliceOperation.isArraySlice(call.substitutions.last ?? "")
        guard let read, call.inputs.indices.contains(read), call.inputs[read].allSatisfy({ $0.width == 64 }),
            call.inputs[read].count == (self == .reversedNext || isSlice ? 2 : 1)
        else { throw SILError.invalid("\(call.name): operands of unexpected shape") }
        let count = SILEncoder.plainCount(call.inputs[read][0], in: c)
        switch self {
        case .count, .arrayInit: return ComputedEffect(result: [count])
        case .reversed: return ComputedEffect(writtenBack: [count])
        case .makeReversedIterator: return ComputedEffect(writtenBack: [count, count])
        case .reversedNext:
            return try next(call, count: count, position: call.inputs[read][1], in: c, fresh: fresh)
        }
    }

    /// The substitutions this operation reads; anything else is unsupported.
    private func checkSubject(_ call: ComputedCall) throws {
        let subject = call.substitutions.last ?? ""
        let array = TypeContext.arrayElement(subject) != nil
        let reversed = Self.isReversedArray(subject)
        let readable =
            switch self {
            case .reversed, .makeReversedIterator, .reversedNext: call.substitutions.count == 1 && array
            case .count: call.substitutions.count == 1 && reversed
            case .arrayInit:
                call.substitutions.count == 2
                    && (array || reversed || SliceOperation.isArraySlice(subject) || HashedCollection.parse(subject)?.kind == .set)
            }
        guard readable else { throw SILError.unsupported("\(call.name) on <\(call.substitutions.joined(separator: ", "))>") }
    }

    private func next(_ call: ComputedCall, count: BV, position: BV, in c: CNFBuilder, fresh: (ValueType) -> [BV]) throws
        -> ComputedEffect
    {
        guard call.writtenTypes.count == 2, case .enumeration(_, let cases) = call.writtenTypes[0], cases.count == 2,
            let element = cases[1].payload
        else { throw SILError.invalid("\(call.name): result is not an Optional") }
        let more = -c.eq(position, c.constant(0, width: 64))
        let before = c.sub(position, c.constant(1, width: 64)).difference
        return ComputedEffect(
            traps: [(c.and(more, -c.ult(before, count)), "Index out of range")],
            writtenBack: c.optionalLeaves(isSome: more, fresh(element)) + [count, c.select(more, before, position)],
            approximations: ["Array elements"])
    }
}

extension CNFBuilder {
    /// The leaves of an `Optional`: the tag, then the payload, zero when there is none.
    func optionalLeaves(isSome: Int32, _ payload: [BV]) -> [BV] {
        [BV(bits: [isSome])] + payload.map { leaf in BV(bits: leaf.bits.map { and($0, isSome) }) }
    }
}

extension StdlibSummary {
    static func addSequenceViews(to table: inout [String: Entry]) {
        func add(_ symbol: String, _ name: String, _ operation: ViewOperation) {
            table[symbol] = Entry(name: name, summary: .computed(.view(operation)), isGeneric: true)
        }
        add("$sSKsE8reverseds18ReversedCollectionVyxGyF", "reversed()", .reversed)
        add("$sSlsE5countSivg", "Collection.count", .count)
        add("$ss18ReversedCollectionV12makeIteratorAB0D0Vyx_GyF", "ReversedCollection.makeIterator()", .makeReversedIterator)
        add("$ss18ReversedCollectionV8IteratorV4next7ElementQzSgyF", "ReversedCollection.Iterator.next()", .reversedNext)
        add("$sSaySayxGqd__c7ElementQyd__RszSTRd__lufC", "Array.init(sequence)", .arrayInit)
    }
}
