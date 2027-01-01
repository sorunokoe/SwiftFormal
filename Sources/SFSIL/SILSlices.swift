import SFBV
import SFCNF

// Reading guide
// `dropFirst`, `dropLast`, `prefix` and `suffix` of an `Array` or an `ArraySlice`, and the slice's own members. A slice
// is `_elements` (the count of its elements, which stay unknown) and `_startIndex`, so it keeps the base's indices
// (`ArraySlice.swift`, `Collection.swift`@6.4). The array field makes the leaves refuse to decide `==` and makes printing
// run the element's code; hashing a slice is not read. Counts go through `plainCount`, so a slice never keeps the
// identity of an array literal. The layout is in `SILIterators.swift`, the `for-in` summaries in
// `SILIteratorSummaries.swift`.
// Tests: Tests/SFSILTests/SILSliceTests.swift.

/// Which call (`ComputedSummary.slice`). `k` is the argument, `n` the number of elements of the subject, `s` its start.
package enum SliceOperation: Sendable, Hashable {
    /// `Collection.dropFirst(k)`: traps when `k < 0`; drops `min(k, n)` elements from the front.
    case dropFirst
    /// `dropLast(k)`: traps when `k < 0`; drops `min(k, n)` elements from the back.
    case dropLast
    /// `Collection.prefix(k)`: traps when `k < 0`; keeps the first `min(k, n)` elements.
    case prefix
    /// `BidirectionalCollection.suffix(k)`: traps when `k < 0`; keeps the last `min(k, n)` elements.
    case suffix
    /// `ArraySlice.count`, `startIndex`, `endIndex`.
    case count, startIndex, endIndex
    /// `ArraySlice.subscript`: traps unless `s <= index < s + n`; the element is unknown.
    case element
    /// The default argument of `dropFirst` and `dropLast`: `1`.
    case defaultCount

    /// A read module that declares one of these could make the call mean its own type: then nothing is summarized.
    private static let standardNames = ["Array", "ArraySlice"]

    static func isArraySlice(_ type: String) -> Bool {
        Iterated.argument(of: "ArraySlice", in: type).map { !$0.isEmpty } ?? false
    }

    private var negativeArgumentMessage: String {
        switch self {
        case .prefix: "Can't take a prefix of negative length from a collection"
        case .suffix: "Can't take a suffix of negative length from a collection"
        case .dropFirst, .dropLast, .count, .startIndex, .endIndex, .element, .defaultCount:
            "Can't drop a negative number of elements from a collection"
        }
    }

    func encode(_ call: ComputedCall, in c: CNFBuilder, module: SILModule, fresh: (ValueType) -> [BV]) throws -> ComputedEffect {
        if self == .defaultCount {
            guard call.inputs.isEmpty, call.resultType.leafWidths == [64] else {
                throw SILError.invalid("\(call.name): of unexpected shape")
            }
            return ComputedEffect(result: [c.constant(1, width: 64)])
        }
        let (start, n) = try subject(of: call, module: module, in: c)
        switch self {
        case .count: return ComputedEffect(result: [n])
        case .startIndex: return ComputedEffect(result: [start])
        case .endIndex: return ComputedEffect(result: [c.add(start, n).sum])
        case .element: return try element(call, start: start, count: n, in: c, fresh: fresh)
        case .dropFirst, .dropLast, .prefix, .suffix: return try shorten(call, start: start, count: n, in: c)
        case .defaultCount: throw SILError.invalid("\(call.name): of unexpected shape")
        }
    }

    /// The start index and count of the array or slice the call reads.
    private func subject(of call: ComputedCall, module: SILModule, in c: CNFBuilder) throws -> (start: BV, count: BV) {
        let type = call.substitutions.first ?? ""
        let isSlice = Self.isArraySlice(type)
        let isMember = [Self.count, .startIndex, .endIndex, .element].contains(self)
        // A member's single substitution is the element type; the others' is the subject (`Self`).
        guard call.substitutions.count == 1, isMember || isSlice || TypeContext.arrayElement(type) != nil else {
            throw SILError.unsupported("\(call.name) on <\(call.substitutions.joined(separator: ", "))>")
        }
        if let name = Self.standardNames.first(where: module.declaresType) {
            throw SILError.unsupported("\(call.name): a read module declares a type named \(name)")
        }
        let read = call.conventions.lastIndex { $0 != .out }
        guard let read, call.inputs.indices.contains(read), call.inputs[read].allSatisfy({ $0.width == 64 }),
            call.inputs[read].count == (isMember || isSlice ? 2 : 1)
        else { throw SILError.invalid("\(call.name): operands of unexpected shape") }
        let count = SILEncoder.plainCount(call.inputs[read][0], in: c)
        return (isMember || isSlice ? call.inputs[read][1] : c.constant(0, width: 64), count)
    }

    private func element(_ call: ComputedCall, start: BV, count: BV, in c: CNFBuilder, fresh: (ValueType) -> [BV]) throws
        -> ComputedEffect
    {
        guard call.inputs.count == 3, call.inputs[1].count == 1, call.inputs[1][0].width == 64, call.writtenTypes.count == 1
        else { throw SILError.invalid("\(call.name): operands of unexpected shape") }
        // Indices stay below 2^48, so `index - start` is below `count` exactly when `start <= index < start + count`.
        let offset = c.sub(call.inputs[1][0], start).difference
        return ComputedEffect(
            traps: [(-c.ult(offset, count), "Index out of bounds")], writtenBack: fresh(call.writtenTypes[0]),
            approximations: ["Array elements"])
    }

    private func shorten(_ call: ComputedCall, start: BV, count: BV, in c: CNFBuilder) throws -> ComputedEffect {
        guard call.inputs.count == 3, call.inputs[1].count == 1, call.inputs[1][0].width == 64,
            call.writtenTypes.first?.leafWidths == [64, 64]
        else { throw SILError.invalid("\(call.name): operands of unexpected shape") }
        let k = call.inputs[1][0]
        // `min(k, n)` for `k >= 0`; a negative `k` traps first.
        let taken = c.select(c.ult(k, count), k, count)
        let rest = c.sub(count, taken).difference
        let kept: (start: BV, count: BV)
        switch self {
        case .dropFirst: kept = (c.add(start, taken).sum, rest)
        case .dropLast: kept = (start, rest)
        case .prefix: kept = (start, taken)
        case .suffix: kept = (c.add(start, rest).sum, taken)
        case .count, .startIndex, .endIndex, .element, .defaultCount: throw SILError.invalid("\(call.name): not a sub-sequence")
        }
        return ComputedEffect(
            traps: [(c.slt(k, c.constant(0, width: 64)), negativeArgumentMessage)],
            writtenBack: [SILEncoder.plainCount(kept.count, in: c), kept.start])
    }
}

extension ValueType {
    /// An `ArraySlice` ends below 2^48, as its base array does (TRUST.md); true for anything else.
    func sliceInvariant(_ c: CNFBuilder, _ leaves: ArraySlice<BV>) -> Int32 {
        guard case .aggregate(let name, _) = self, SliceOperation.isArraySlice(name), leaves.count == 2 else { return c.trueLit }
        let (count, start) = (leaves[leaves.startIndex], leaves[leaves.startIndex + 1])
        let limit = c.constant(1 << 48, width: 64)
        return c.and(c.ult(start, limit), c.ult(c.add(start, count).sum, limit))
    }
}

extension StdlibSummary {
    static func addSlices(to table: inout [String: Entry]) {
        func add(_ symbol: String, _ name: String, _ operation: SliceOperation) {
            table[symbol] = Entry(name: name, summary: .computed(.slice(operation)), isGeneric: true)
        }
        add("$sSlsE9dropFirsty11SubSequenceQzSiF", "dropFirst(_:)", .dropFirst)
        add("$sSlsE9dropFirsty11SubSequenceQzSiFfA_", "dropFirst(_:) default argument", .defaultCount)
        add("$sSlsE8dropLasty11SubSequenceQzSiF", "dropLast(_:)", .dropLast)
        add("$sSlsE8dropLasty11SubSequenceQzSiFfA_", "dropLast(_:) default argument", .defaultCount)
        add("$sSKsE8dropLasty11SubSequenceQzSiF", "dropLast(_:)", .dropLast)
        add("$sSlsE6prefixy11SubSequenceQzSiF", "prefix(_:)", .prefix)
        add("$sSKsE6suffixy11SubSequenceQzSiF", "suffix(_:)", .suffix)
        add("$ss10ArraySliceV5countSivg", "ArraySlice.count", .count)
        add("$ss10ArraySliceV10startIndexSivg", "ArraySlice.startIndex", .startIndex)
        add("$ss10ArraySliceV8endIndexSivg", "ArraySlice.endIndex", .endIndex)
        add("$ss10ArraySliceVyxSicig", "ArraySlice.subscript", .element)
    }
}
