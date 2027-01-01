import SFBV
import SFCNF
import SFSemantics

// Reading guide
// `random(in:)` on standard integers and floating point, and `Bool.random()`, with the system generator
// (`Integers.swift`, `FloatingPointRandom.swift`, `Bool.swift`@6.4). The result is any value of the range: a free value,
// replaced by the lower bound when it falls outside, so every value of the range is possible and no other. Traps: an
// empty half-open range and, for floating point, bounds whose difference is not finite. A `Range<Double>` parameter is
// not known to be ordered, so no trap is claimed for a range Swift cannot build (a NaN or reversed bound), as for the
// trusted ordering of integer ranges (`rangeInvariant`). The draw is not fixed by the inputs, so a failure that needs a
// particular one is `undecided`, never a counterexample.
// Tests: Tests/SFSILTests/SILRandomTests.swift.

/// Which `random` call (`ComputedSummary.random`).
package enum RandomSummary: Sendable, Hashable {
    case integer(closed: Bool)
    case floating(closed: Bool)
    case boolean

    /// The names these calls are reported by.
    package static let names: Set<String> = ["random(in:)", "Bool.random()"]

    func encode(_ call: ComputedCall, in c: CNFBuilder, fresh: (ValueType) -> [BV]) throws -> ComputedEffect {
        func shape(_ ok: Bool) throws {
            guard ok else { throw SILError.invalid("\(call.name): operands of unexpected shape") }
        }
        let closed: Bool
        switch self {
        case .boolean:
            try shape(call.substitutions.isEmpty && call.writtenTypes.isEmpty && call.resultType.leafWidths == [1])
            return ComputedEffect(result: fresh(call.resultType), approximations: [call.name])
        case .integer(let isClosed), .floating(let isClosed): closed = isClosed
        }
        // (@out Bound, @in_guaranteed Range<Bound>, @thick Bound.Type)
        try shape(call.conventions == [.out, .indirect, .value] && call.substitutions.count == 1 && call.writtenTypes.count == 1)
        let bounds = call.inputs[1]
        try shape(bounds.count == 2 && call.inputs[2].isEmpty)
        let (lower, upper) = (bounds[0], bounds[1])
        try shape(call.writtenTypes[0].leafWidths == [lower.width] && upper.width == lower.width)
        let order = try order(of: call.substitutions[0], name: call.name, width: lower.width, in: c)
        let drawn = fresh(call.writtenTypes[0])[0]
        let inRange = c.and(order.atMost(lower, drawn), closed ? order.atMost(drawn, upper) : order.below(drawn, upper))
        var effect = ComputedEffect(writtenBack: [c.select(inRange, drawn, lower)], approximations: [call.name])
        let valid = order.atMost(lower, upper)
        if !closed {
            effect.traps.append((c.and(valid, -order.below(lower, upper)), "Can't get random value with an empty range"))
        }
        if let finite = order.finiteSpan(lower, upper) {
            effect.traps.append((c.and(valid, -finite), "There is no uniform distribution on an infinite range"))
        }
        return effect
    }

    /// The comparisons of one bound type.
    private struct Order {
        let below: (BV, BV) -> Int32
        let atMost: (BV, BV) -> Int32
        /// Whether `upper - lower` is finite; nil for integers, which always have a span.
        var finiteSpan: (BV, BV) -> Int32? = { _, _ in nil }
    }

    private func order(of subject: String, name: String, width: Int, in c: CNFBuilder) throws -> Order {
        let text = subject.hasPrefix("Swift.") ? String(subject.dropFirst(6)) : subject
        guard case .floating = self else {
            guard let kind = StdlibSummary.integerKind(text) else {
                throw SILError.unsupported("\(name) on \(subject), which is not a standard integer type")
            }
            let below: (BV, BV) -> Int32 = kind == .signed ? { c.slt($0, $1) } : { c.ult($0, $1) }
            return Order(below: below, atMost: { -below($1, $0) })
        }
        guard ["Double", "Float", "Float16", "CGFloat"].contains(text), let format = FloatFormat(width: width),
            let less = S0FloatInstance(builtinName: "fcmp_olt_FPIEEE\(width)"),
            let lessOrEqual = S0FloatInstance(builtinName: "fcmp_ole_FPIEEE\(width)")
        else { throw SILError.unsupported("\(name) on \(subject), which is not a standard floating-point type") }
        return Order(
            below: { less.encode(c, [$0, $1]).value.bits[0] }, atMost: { lessOrEqual.encode(c, [$0, $1]).value.bits[0] },
            finiteSpan: { lower, upper in
                S0FloatClass.finite.encode(c, FloatCircuit(c, format).add(upper, lower, subtract: true).value)
            })
    }
}

extension StdlibSummary {
    static func addRandom(to table: inout [String: Entry]) {
        func add(_ symbol: String, _ name: String, _ summary: RandomSummary, generic: Bool = true) {
            table[symbol] = Entry(name: name, summary: .computed(.random(summary)), isGeneric: generic)
        }
        add("$ss17FixedWidthIntegerPsE6random2inxSnyxG_tFZ", "random(in:)", .integer(closed: false))
        add("$ss17FixedWidthIntegerPsE6random2inxSNyxG_tFZ", "random(in:)", .integer(closed: true))
        add("$sSBss17FixedWidthInteger14RawSignificandRpzrlE6random2inxSnyxG_tFZ", "random(in:)", .floating(closed: false))
        add("$sSBss17FixedWidthInteger14RawSignificandRpzrlE6random2inxSNyxG_tFZ", "random(in:)", .floating(closed: true))
        add("$sSb6randomSbyFZ", "Bool.random()", .boolean, generic: false)
    }
}
