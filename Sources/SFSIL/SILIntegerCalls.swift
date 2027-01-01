import SFBV
import SFCNF

// `signum()`, `isMultiple(of:)` and the comparisons of integer tuples are standard-library calls whose bodies the SIL
// does not hold. Logic computes them exactly from their operands; none of them traps. Tuples compare element by
// element, the first unequal pair deciding, as the standard library's operators do.
// Tests: Tests/SFSILTests/SILIntegerCallTests.swift.

/// A call on standard integers logic computes exactly (`ComputedSummary.integerCall`).
package enum IntegerCall: Sendable, Hashable {
    case signum(signed: Bool)
    case isMultiple
    /// `==` and the `Comparable` operators on tuples of integers; `negated` is `!=`.
    case tuple(IntegerWitness.Comparison, negated: Bool)
}

extension IntegerCall {
    func encode(_ call: ComputedCall, in c: CNFBuilder, module: SILModule) throws -> ComputedEffect {
        let operands = zip(call.inputs, call.conventions).filter { $1 != .out }.map(\.0).filter { !$0.isEmpty }
        guard operands.allSatisfy({ $0.count == 1 }), call.writtenTypes.isEmpty else { throw Self.unexpected(call) }
        let values = operands.map { $0[0] }
        let signed = try call.substitutions.map { try Self.isSigned($0, call, module) }
        switch self {
        case .signum(let isSigned):
            guard values.count == 1, signed.isEmpty, call.resultType.leafWidths == [values[0].width] else {
                throw Self.unexpected(call)
            }
            return ComputedEffect(result: [Self.signum(values[0], signed: isSigned, in: c)])
        case .isMultiple:
            // The method's `self` is the last argument.
            guard values.count == 2, signed.count == 1, values[0].width == values[1].width, call.resultType.leafWidths == [1]
            else { throw Self.unexpected(call) }
            let holds = Self.isMultiple(values[1], of: values[0], signed: signed[0], in: c)
            return ComputedEffect(result: [BV(bits: [holds])])
        case .tuple(let comparison, let negated):
            let arity = signed.count
            guard arity >= 2, values.count == 2 * arity, (0..<arity).allSatisfy({ values[$0].width == values[arity + $0].width }),
                call.resultType.leafWidths == [1]
            else { throw Self.unexpected(call) }
            let holds = Self.compare(Array(values[..<arity]), Array(values[arity...]), signed: signed, comparison, in: c)
            return ComputedEffect(result: [BV(bits: [negated ? -holds : holds])])
        }
    }

    private static func unexpected(_ call: ComputedCall) -> SILError {
        SILError.invalid("\(call.name): operands of unexpected shape")
    }

    /// Whether the standard integer type `type` is signed; any other type is refused.
    private static func isSigned(_ type: String, _ call: ComputedCall, _ module: SILModule) throws -> Bool {
        let name = type.hasPrefix("Swift.") ? String(type.dropFirst(6)) : type
        guard let kind = StdlibSummary.integerKind(name), !module.types.declaresName(name) else {
            throw SILError.unsupported("\(call.name) on \(type), which is not a standard integer type")
        }
        return kind == .signed
    }

    private static func signum(_ x: BV, signed: Bool, in c: CNFBuilder) -> BV {
        let zero = c.constant(0, width: x.width)
        let positive = signed ? c.slt(zero, x) : c.ult(zero, x)
        let negative = signed ? c.slt(x, zero) : c.falseLit
        let minusOne = c.not(zero)
        return c.select(positive, c.constant(1, width: x.width), c.select(negative, minusOne, zero))
    }

    /// Only zero is a multiple of zero; otherwise the magnitudes divide, so `.min` and `-1` need no special case.
    private static func isMultiple(_ value: BV, of other: BV, signed: Bool, in c: CNFBuilder) -> Int32 {
        let zero = c.constant(0, width: value.width)
        func magnitude(_ x: BV) -> BV { signed ? c.select(x.bits[x.width - 1], c.negate(x), x) : x }
        let remainder = c.unsignedDivide(magnitude(value), magnitude(other)).remainder
        let byZero = c.eq(other, zero)
        return c.or(c.and(byZero, c.eq(value, zero)), c.and(-byZero, c.eq(remainder, zero)))
    }

    /// Lexicographic: the last pair uses the operator itself, an earlier unequal pair its strict form.
    private static func compare(
        _ lhs: [BV], _ rhs: [BV], signed: [Bool], _ comparison: IntegerWitness.Comparison, in c: CNFBuilder
    ) -> Int32 {
        if comparison == .equal {
            return lhs.indices.reduce(c.trueLit) { c.and($0, c.eq(lhs[$1], rhs[$1])) }
        }
        let strict: IntegerWitness.Comparison = comparison == .less || comparison == .lessOrEqual ? .less : .greater
        let last = lhs.count - 1
        var holds = IntegerWitness.encode(comparison, signed: signed[last], lhs[last], rhs[last], in: c)
        for i in (0..<last).reversed() {
            let same = c.eq(lhs[i], rhs[i])
            let decides = IntegerWitness.encode(strict, signed: signed[i], lhs[i], rhs[i], in: c)
            holds = c.or(c.and(same, holds), c.and(-same, decides))
        }
        return holds
    }
}

extension StdlibSummary {
    static func addIntegerCallSummaries(to t: inout [String: Entry]) {
        func add(_ symbol: String, _ name: String, _ call: IntegerCall) {
            let isGeneric = if case .signum = call { false } else { true }
            t[symbol] = Entry(name: name, summary: .computed(.integerCall(call)), isGeneric: isGeneric)
        }
        addSignum(add)
        add("$sSZss17FixedWidthIntegerRzrlE10isMultiple2ofSbx_tF", "isMultiple(of:)", .isMultiple)
        add("$sSzsE10isMultiple2ofSbx_tF", "isMultiple(of:)", .isMultiple)
        addTupleEquality(add)
        addTupleInequality(add)
        addTupleLess(add)
        addTupleLessOrEqual(add)
        addTupleGreater(add)
        addTupleGreaterOrEqual(add)
    }

    private typealias AddIntegerCall = (String, String, IntegerCall) -> Void

    private static func addSignum(_ add: AddIntegerCall) {
        add("$sSi6signumSiyF", "Int.signum()", .signum(signed: true))
        add("$ss4Int8V6signumAByF", "Int8.signum()", .signum(signed: true))
        add("$ss5Int16V6signumAByF", "Int16.signum()", .signum(signed: true))
        add("$ss5Int32V6signumAByF", "Int32.signum()", .signum(signed: true))
        add("$ss5Int64V6signumAByF", "Int64.signum()", .signum(signed: true))
        add("$sSu6signumSuyF", "UInt.signum()", .signum(signed: false))
        add("$ss5UInt8V6signumAByF", "UInt8.signum()", .signum(signed: false))
        add("$ss6UInt16V6signumAByF", "UInt16.signum()", .signum(signed: false))
        add("$ss6UInt32V6signumAByF", "UInt32.signum()", .signum(signed: false))
        add("$ss6UInt64V6signumAByF", "UInt64.signum()", .signum(signed: false))
    }

    // The standard library declares the tuple operators for two to six elements.
    private static func addTupleEquality(_ add: AddIntegerCall) {
        let call = IntegerCall.tuple(.equal, negated: false)
        add("$ss2eeoiySbx_q_t_x_q_ttSQRzSQR_r0_lF", "== on 2-tuples", call)
        add("$ss2eeoiySbx_q_q0_t_x_q_q0_ttSQRzSQR_SQR0_r1_lF", "== on 3-tuples", call)
        add("$ss2eeoiySbx_q_q0_q1_t_x_q_q0_q1_ttSQRzSQR_SQR0_SQR1_r2_lF", "== on 4-tuples", call)
        add("$ss2eeoiySbx_q_q0_q1_q2_t_x_q_q0_q1_q2_ttSQRzSQR_SQR0_SQR1_SQR2_r3_lF", "== on 5-tuples", call)
        add("$ss2eeoiySbx_q_q0_q1_q2_q3_t_x_q_q0_q1_q2_q3_ttSQRzSQR_SQR0_SQR1_SQR2_SQR3_r4_lF", "== on 6-tuples", call)
    }

    private static func addTupleInequality(_ add: AddIntegerCall) {
        let call = IntegerCall.tuple(.equal, negated: true)
        add("$ss2neoiySbx_q_t_x_q_ttSQRzSQR_r0_lF", "!= on 2-tuples", call)
        add("$ss2neoiySbx_q_q0_t_x_q_q0_ttSQRzSQR_SQR0_r1_lF", "!= on 3-tuples", call)
        add("$ss2neoiySbx_q_q0_q1_t_x_q_q0_q1_ttSQRzSQR_SQR0_SQR1_r2_lF", "!= on 4-tuples", call)
        add("$ss2neoiySbx_q_q0_q1_q2_t_x_q_q0_q1_q2_ttSQRzSQR_SQR0_SQR1_SQR2_r3_lF", "!= on 5-tuples", call)
        add("$ss2neoiySbx_q_q0_q1_q2_q3_t_x_q_q0_q1_q2_q3_ttSQRzSQR_SQR0_SQR1_SQR2_SQR3_r4_lF", "!= on 6-tuples", call)
    }

    private static func addTupleLess(_ add: AddIntegerCall) {
        let call = IntegerCall.tuple(.less, negated: false)
        add("$ss1loiySbx_q_t_x_q_ttSLRzSLR_r0_lF", "< on 2-tuples", call)
        add("$ss1loiySbx_q_q0_t_x_q_q0_ttSLRzSLR_SLR0_r1_lF", "< on 3-tuples", call)
        add("$ss1loiySbx_q_q0_q1_t_x_q_q0_q1_ttSLRzSLR_SLR0_SLR1_r2_lF", "< on 4-tuples", call)
        add("$ss1loiySbx_q_q0_q1_q2_t_x_q_q0_q1_q2_ttSLRzSLR_SLR0_SLR1_SLR2_r3_lF", "< on 5-tuples", call)
        add("$ss1loiySbx_q_q0_q1_q2_q3_t_x_q_q0_q1_q2_q3_ttSLRzSLR_SLR0_SLR1_SLR2_SLR3_r4_lF", "< on 6-tuples", call)
    }

    private static func addTupleLessOrEqual(_ add: AddIntegerCall) {
        let call = IntegerCall.tuple(.lessOrEqual, negated: false)
        add("$ss2leoiySbx_q_t_x_q_ttSLRzSLR_r0_lF", "<= on 2-tuples", call)
        add("$ss2leoiySbx_q_q0_t_x_q_q0_ttSLRzSLR_SLR0_r1_lF", "<= on 3-tuples", call)
        add("$ss2leoiySbx_q_q0_q1_t_x_q_q0_q1_ttSLRzSLR_SLR0_SLR1_r2_lF", "<= on 4-tuples", call)
        add("$ss2leoiySbx_q_q0_q1_q2_t_x_q_q0_q1_q2_ttSLRzSLR_SLR0_SLR1_SLR2_r3_lF", "<= on 5-tuples", call)
        add("$ss2leoiySbx_q_q0_q1_q2_q3_t_x_q_q0_q1_q2_q3_ttSLRzSLR_SLR0_SLR1_SLR2_SLR3_r4_lF", "<= on 6-tuples", call)
    }

    private static func addTupleGreater(_ add: AddIntegerCall) {
        let call = IntegerCall.tuple(.greater, negated: false)
        add("$ss1goiySbx_q_t_x_q_ttSLRzSLR_r0_lF", "> on 2-tuples", call)
        add("$ss1goiySbx_q_q0_t_x_q_q0_ttSLRzSLR_SLR0_r1_lF", "> on 3-tuples", call)
        add("$ss1goiySbx_q_q0_q1_t_x_q_q0_q1_ttSLRzSLR_SLR0_SLR1_r2_lF", "> on 4-tuples", call)
        add("$ss1goiySbx_q_q0_q1_q2_t_x_q_q0_q1_q2_ttSLRzSLR_SLR0_SLR1_SLR2_r3_lF", "> on 5-tuples", call)
        add("$ss1goiySbx_q_q0_q1_q2_q3_t_x_q_q0_q1_q2_q3_ttSLRzSLR_SLR0_SLR1_SLR2_SLR3_r4_lF", "> on 6-tuples", call)
    }

    private static func addTupleGreaterOrEqual(_ add: AddIntegerCall) {
        let call = IntegerCall.tuple(.greaterOrEqual, negated: false)
        add("$ss2geoiySbx_q_t_x_q_ttSLRzSLR_r0_lF", ">= on 2-tuples", call)
        add("$ss2geoiySbx_q_q0_t_x_q_q0_ttSLRzSLR_SLR0_r1_lF", ">= on 3-tuples", call)
        add("$ss2geoiySbx_q_q0_q1_t_x_q_q0_q1_ttSLRzSLR_SLR0_SLR1_r2_lF", ">= on 4-tuples", call)
        add("$ss2geoiySbx_q_q0_q1_q2_t_x_q_q0_q1_q2_ttSLRzSLR_SLR0_SLR1_SLR2_r3_lF", ">= on 5-tuples", call)
        add("$ss2geoiySbx_q_q0_q1_q2_q3_t_x_q_q0_q1_q2_q3_ttSLRzSLR_SLR0_SLR1_SLR2_SLR3_r4_lF", ">= on 6-tuples", call)
    }
}
