// `Unicode.Scalar`: one stored `_value: UInt32`, which is always a scalar value (`0...0xD7FF` or
// `0xE000...0x10FFFF`). Literals and most comparisons are inlined by the compiler; the calls below are not, so logic
// computes them (`UnicodeScalarOperation`, rows pinned by `Scripts/check-summary-pin.py`).
// Tests: Tests/SFSILTests/SILUnicodeScalarTests.swift.

import SFBV
import SFCNF

/// The layout of `Swift.Unicode.Scalar`, under a name no read module's type can have.
package enum UnicodeScalarLayout {
    /// The layout's type name, as `ValueType.aggregate` holds it.
    package static let name = "Swift.Unicode.Scalar"
    static let type = ValueType.aggregate(name: name, fields: [.init(name: "_value", type: .scalar(32))])

    /// The Swift string literal of the scalar `value`: `"a"`, `"\u{E9}"`.
    package static func literal(_ value: UInt64) -> String {
        switch value {
        case 0x22, 0x5C: "\"\\\(Character(Unicode.Scalar(UInt8(value))))\""
        case 0x20...0x7E: "\"\(Character(Unicode.Scalar(UInt8(value))))\""
        default: "\"\\u{\(String(value, radix: 16, uppercase: true))}\""  // open set: every other scalar value
        }
    }
}

extension TypeContext {
    /// `Unicode.Scalar` (or `UnicodeScalar`) where no read module declares the name; nil for any other text.
    func unicodeScalarType(_ text: String) -> ValueType? {
        if text == UnicodeScalarLayout.name { return UnicodeScalarLayout.type }
        guard text == "Unicode.Scalar" || text == "UnicodeScalar", !declaresName(text), !declaresName("Unicode") else {
            return nil
        }
        return UnicodeScalarLayout.type
    }
}

extension ValueType {
    /// A `Unicode.Scalar` is a scalar value, never a surrogate or above `0x10FFFF`; true for any other type.
    func unicodeScalarInvariant(_ c: CNFBuilder, _ leaves: ArraySlice<BV>) -> Int32 {
        guard case .aggregate(UnicodeScalarLayout.name, _) = self, leaves.count == 1 else { return c.trueLit }
        return UnicodeScalarOperation.isScalar(leaves[leaves.startIndex], c)
    }
}

/// A call on a `Unicode.Scalar` (`ComputedSummary.unicodeScalar`).
package enum UnicodeScalarOperation: Sendable, Hashable {
    case value, equal, less, isASCII
    /// `init(UInt8)`, which holds for every byte.
    case fromByte
    /// `init?(UInt32)` and `init?(Int)`, `nil` unless the integer is a scalar value.
    case checked

    /// Whether `v` (32 or 64 bits, unsigned) is in `0...0xD7FF` or `0xE000...0x10FFFF`. A negative `Int` is above both.
    static func isScalar(_ v: BV, _ c: CNFBuilder) -> Int32 {
        func constant(_ n: UInt64) -> BV { c.constant(n, width: v.width) }
        let low = c.ult(v, constant(0xD800))
        let high = c.and(c.ult(constant(0xDFFF), v), c.ult(v, constant(0x11_0000)))
        return c.or(low, high)
    }

    func encode(_ call: ComputedCall, in c: CNFBuilder) throws -> ComputedEffect {
        let operands = zip(call.inputs, call.conventions).filter { $1 != .out && !$0.isEmpty }.map(\.0)
        let arity = self == .equal || self == .less ? 2 : 1
        guard operands.count == arity, operands.allSatisfy({ $0.count == 1 }), call.writtenTypes.isEmpty else {
            throw SILError.invalid("\(call.name): operands of unexpected shape")
        }
        let effect = ComputedEffect(result: leaves(operands.map { $0[0] }, c))
        guard effect.result.map(\.width) == call.resultType.leafWidths else {
            throw SILError.invalid("\(call.name): result of unexpected shape")
        }
        return effect
    }

    private func leaves(_ x: [BV], _ c: CNFBuilder) -> [BV] {
        switch self {
        case .value: return x
        case .equal: return [BV(bits: [c.eq(x[0], x[1])])]
        case .less: return [BV(bits: [c.ult(x[0], x[1])])]
        case .isASCII: return [BV(bits: [c.ult(x[0], c.constant(128, width: x[0].width))])]
        case .fromByte: return [c.zeroExtend(x[0], to: 32)]
        case .checked:
            // `[tag, payload]`; the payload of `.none` is zero.
            let some = Self.isScalar(x[0], c)
            return [BV(bits: [some]), BV(bits: x[0].bits.prefix(32).map { c.and($0, some) })]
        }
    }
}

extension StdlibSummary {
    static func addUnicodeScalarSummaries(to t: inout [String: Entry]) {
        func add(_ symbol: String, _ name: String, _ operation: UnicodeScalarOperation) {
            t[symbol] = Entry(name: name, summary: .computed(.unicodeScalar(operation)), isGeneric: false)
        }
        add("$ss7UnicodeO6ScalarV5values6UInt32Vvg", "Unicode.Scalar.value", .value)
        add("$ss7UnicodeO6ScalarV2eeoiySbAD_ADtFZ", "Unicode.Scalar == infix(_:_:)", .equal)
        add("$ss7UnicodeO6ScalarV1loiySbAD_ADtFZ", "Unicode.Scalar < infix(_:_:)", .less)
        add("$ss7UnicodeO6ScalarV7isASCIISbvg", "Unicode.Scalar.isASCII", .isASCII)
        add("$ss7UnicodeO6ScalarVyADs5UInt8VcfC", "Unicode.Scalar.init(_:)", .fromByte)
        add("$ss7UnicodeO6ScalarVyADSgs6UInt32VcfC", "Unicode.Scalar.init(_:)", .checked)
        add("$ss7UnicodeO6ScalarVyADSgSicfC", "Unicode.Scalar.init(_:)", .checked)
    }
}
