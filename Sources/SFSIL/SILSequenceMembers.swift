import SFBV
import SFCNF
import SFSemantics

// Reading guide
// `min()`, `max()` and `sorted()` of an `Array` or `Set` whose elements are standard `Comparable` types (integers,
// floating point, strings and characters), so no code of the read modules runs. Written after `SequenceAlgorithms.swift`
// and `Sort.swift`@6.4: none of them traps (the sort's loops stay in bounds whatever `<` answers, so also with NaN).
// `min()`/`max()` are nil exactly when empty. Their value is exact only for an integer array literal, whose elements
// are known; otherwise it is any value, and the result is approximate. `sorted()` keeps the count; its elements are
// unknown.
// Tests: Tests/SFSILTests/SILSequenceMemberTests.swift.

/// Which member (`ComputedSummary.sequence`).
package enum SequenceSummary: Sendable, Hashable {
    case minimum, maximum, sorted

    func encode(_ call: ComputedCall, in c: CNFBuilder, module: SILModule, fresh: (ValueType) -> [BV]) throws -> ComputedEffect {
        let element = try Self.element(of: call, module: module)
        // (@out Optional<Element>, @in_guaranteed Self) or (@in_guaranteed Self) -> @owned [Element]
        guard let read = call.conventions.lastIndex(of: .indirect), call.inputs[read].count == 1 else {
            throw SILError.invalid("\(call.name): operands of unexpected shape")
        }
        let count = call.inputs[read][0]
        if self == .sorted {
            guard call.conventions == [.indirect], call.resultType.leafWidths == [64] else {
                throw SILError.invalid("\(call.name): result of unexpected shape")
            }
            // A new array: it must not keep the identity of a literal, whose elements it may not have.
            return ComputedEffect(result: [SILEncoder.plainCount(count, in: c)])
        }
        guard call.conventions == [.out, .indirect], call.writtenTypes.count == 1,
            case .enumeration(_, let cases) = call.writtenTypes[0], cases.count == 2, let wrapped = cases[1].payload
        else { throw SILError.invalid("\(call.name): result of unexpected shape") }
        let empty = c.eq(count, c.constant(0, width: 64))
        var approximations: Set<String> = []
        let value: [BV]
        if let known = extremum(ofLiteral: count, element: element, widths: wrapped.leafWidths, in: c) {
            value = known
        } else {
            value = fresh(wrapped)
            approximations = [call.name]
        }
        let masked = c.optionalLeaves(isSome: -empty, value)
        return ComputedEffect(writtenBack: masked, approximations: approximations)
    }

    /// The element type of `Array<X>` or `Set<X>`, which must be a standard `Comparable` type.
    private static func element(of call: ComputedCall, module: SILModule) throws -> String {
        let unsupported = SILError.unsupported("\(call.name) on <\(call.substitutions.joined(separator: ", "))>")
        guard call.substitutions.count == 1 else { throw unsupported }
        let subject = call.substitutions[0]
        var element = TypeContext.arrayElement(subject)
        if element == nil, let hashed = HashedCollection.parse(subject), hashed.kind == .set { element = hashed.components[0] }
        guard var name = element else { throw unsupported }
        if name.hasPrefix("Swift.") { name.removeFirst(6) }
        // `Bool` and `Optional` are not `Comparable` in the library: a conformance would be code of some module.
        guard StdlibSummary.isStandardType(name), name != "Bool", StdlibSummary.optionalWrapped(name) == nil,
            !module.declaresType(name)
        else {
            throw SILError.unsupported("\(call.name) on \(subject), whose elements' `<` may run code of this module")
        }
        return name
    }

    /// The smallest or largest element of an integer array literal whose elements are all known.
    private func extremum(ofLiteral count: BV, element: String, widths: [Int], in c: CNFBuilder) -> [BV]? {
        guard let kind = StdlibSummary.integerKind(element), widths.count == 1,
            let elements = c.arrayLiterals[count.bits]?.elements, let first = elements.first,
            elements.allSatisfy({ $0.map(\.width) == widths })
        else { return nil }
        let below: (BV, BV) -> Int32 = kind == .signed ? { c.slt($0, $1) } : { c.ult($0, $1) }
        var best = first[0]
        for next in elements.dropFirst() {
            let better = self == .minimum ? below(next[0], best) : below(best, next[0])
            best = c.select(better, next[0], best)
        }
        return [best]
    }
}

extension StdlibSummary {
    /// The dictionary and set calls, the sequence members and the views and slices of arrays.
    static func addCollections(to table: inout [String: Entry]) {
        addHashedCollections(to: &table)
        addSequenceMembers(to: &table)
        addSequenceViews(to: &table)
        addSlices(to: &table)
        addCollectionIterators(to: &table)
    }

    private static func addSequenceMembers(to table: inout [String: Entry]) {
        func add(_ symbol: String, _ name: String, _ summary: SequenceSummary) {
            table[symbol] = Entry(name: name, summary: .computed(.sequence(summary)), isGeneric: true)
        }
        add("$sSTsSL7ElementRpzrlE3minABSgyF", "min()", .minimum)
        add("$sSTsSL7ElementRpzrlE3maxABSgyF", "max()", .maximum)
        add("$sSTsSL7ElementRpzrlE6sortedSayABGyF", "sorted()", .sorted)
    }
}
