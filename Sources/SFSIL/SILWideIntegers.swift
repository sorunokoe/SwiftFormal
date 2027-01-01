// Reading guide
// `Int128` and `UInt128` (the standard library, macOS 15) read exactly. Both are `struct { var _value: Builtin.Int128 }`.
// Nothing else in the reader is wider than 64 bits, so logic holds the builtin as two 64-bit leaves, low word first, and
// gives the `..._Int128` builtins their circuits here (`S0` models widths up to 64). What `-Onone` code does with them
// (Swift 6.4, read from `-emit-sil`):
// - arithmetic, comparisons and conversions to narrower integers are builtins;
// - `Int128.min` and division go through a `(UInt64, Int64)` stack slot read back with `unchecked_addr_cast`;
// - conversions from another integer are the generic `init(_:)` and `init(truncatingIfNeeded:)`, which have no printed
//   body: `WideConversion` summarizes them (rows pinned by `Scripts/check-summary-pin.py`).
// Tests: Tests/SFSILTests/SILWideIntegerTests.swift.

import Foundation
package import SFBV

/// A literal or builtin on `Int128` values.
package struct WideOperation: Sendable, Equatable {
    enum Binary: String { case add, sub, mul, and, or, xor, sdiv, udiv, srem, urem, shl, lshr, ashr }
    enum Overflowing: String { case sadd, uadd, ssub, usub, smul, umul }
    enum Comparison: String { case eq, ne, slt, sle, sgt, sge, ult, ule, ugt, uge }

    enum Kind: Sendable, Equatable {
        case constant(lo: UInt64, hi: UInt64)
        case binary(Binary)
        case overflowing(Overflowing)
        case compare(Comparison)
        /// `sext` and `zext` from a narrower builtin.
        case extend(from: Int, signed: Bool)
        /// `trunc` and `truncOrBitCast` to a narrower builtin.
        case truncate(to: Int)
        /// `s_to_s_checked_trunc`: the low bits, and whether the signed value does not fit in them.
        case checkedTruncate(to: Int)
    }

    let kind: Kind

    init(kind: Kind) { self.kind = kind }

    /// Fail closed: any other name is nil.
    package init?(builtinName: String) {
        let words = builtinName.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        guard let kind = Self.integerKind(words) ?? Self.widthKind(words) else { return nil }
        self.kind = kind
    }

    /// Arithmetic, comparisons and overflow operations on `Int128`.
    private static func integerKind(_ words: [String]) -> Kind? {
        if words.count == 2, words[1] == "Int128" { return Binary(rawValue: words[0]).map(Kind.binary) }
        if words.count == 3, words[0] == "cmp", words[2] == "Int128" { return Comparison(rawValue: words[1]).map(Kind.compare) }
        guard words.count == 4, words[1...] == ["with", "overflow", "Int128"] else { return nil }
        return Overflowing(rawValue: words[0]).map(Kind.overflowing)
    }

    /// Extensions to `Int128` and truncations of it.
    private static func widthKind(_ words: [String]) -> Kind? {
        let narrow: [String: Int] = ["Int1": 1, "Int8": 8, "Int16": 16, "Int32": 32, "Int64": 64]
        if words.count == 3, words[2] == "Int128", let from = narrow[words[1]],
            ["sext", "sextOrBitCast", "zext", "zextOrBitCast"].contains(words[0])
        {
            return .extend(from: from, signed: words[0].hasPrefix("s"))
        }
        if words.count == 3, words[1] == "Int128", let to = narrow[words[2]], ["trunc", "truncOrBitCast"].contains(words[0]) {
            return .truncate(to: to)
        }
        guard words.count == 7, words[0..<6] == ["s", "to", "s", "checked", "trunc", "Int128"], let to = narrow[words[6]] else {
            return nil
        }
        return .checkedTruncate(to: to)
    }

    /// The layout of `Builtin.Int128`: the low word, then the high word.
    static let layout = ValueType.tuple([64, 64])

    var resultType: ValueType {
        func pair(_ first: ValueType) -> ValueType {
            .aggregate(name: "", fields: [.init(name: "0", type: first), .init(name: "1", type: .scalar(1))])
        }
        return switch kind {
        case .constant, .binary, .extend: Self.layout
        case .overflowing: pair(Self.layout)
        case .compare: .scalar(1)
        case .truncate(let to): .scalar(to)
        case .checkedTruncate(let to): pair(.scalar(to))
        }
    }

    /// The result type as SIL prints it, without the `$`.
    var typeText: String {
        switch kind {
        case .constant, .binary, .extend: "Builtin.Int128"
        case .overflowing: "(Builtin.Int128, Builtin.Int1)"
        case .compare: "Builtin.Int1"
        case .truncate(let to): "Builtin.Int\(to)"
        case .checkedTruncate(let to): "(Builtin.Int\(to), Builtin.Int1)"
        }
    }

    /// The leaf widths of each operand. Overflow operations take a third `Int1` that only controls diagnostics.
    var operandWidths: [[Int]] {
        switch kind {
        case .constant: []
        case .binary, .compare: [[64, 64], [64, 64]]
        case .overflowing: [[64, 64], [64, 64], [1]]
        case .extend(let from, _): [[from]]
        case .truncate, .checkedTruncate: [[64, 64]]
        }
    }

    /// The result's leaves, and a literal that is true when the operation is undefined.
    package func encode(_ operands: [[BV]], _ c: CNFBuilder) throws -> (leaves: [BV], undefined: Int32) {
        guard operands.map({ $0.map(\.width) }) == operandWidths else {
            throw SILError.invalid("operands of a 128-bit builtin")
        }
        let values = operands.map { BV(bits: $0.flatMap(\.bits)) }
        let none = c.falseLit
        switch kind {
        case .constant(let lo, let hi):
            return ([c.constant(lo, width: 64), c.constant(hi, width: 64)], none)
        case .binary(let op):
            let (result, undefined) = Self.binary(op, values[0], values[1], c)
            return (Self.words(result), undefined)
        case .overflowing(let op):
            let (result, overflow) = Self.overflowing(op, values[0], values[1], c)
            return (Self.words(result) + [BV(bits: [overflow])], none)
        case .compare(let op):
            return ([BV(bits: [Self.compare(op, values[0], values[1], c)])], none)
        case .extend(_, let signed):
            return (Self.words(signed ? c.signExtend(values[0], to: 128) : c.zeroExtend(values[0], to: 128)), none)
        case .truncate(let to):
            return ([c.truncate(values[0], to: to)], none)
        case .checkedTruncate(let to):
            let low = c.truncate(values[0], to: to)
            return ([low, BV(bits: [-c.eq(c.signExtend(low, to: 128), values[0])])], none)
        }
    }

    private static func words(_ x: BV) -> [BV] { [BV(bits: Array(x.bits[0..<64])), BV(bits: Array(x.bits[64..<128]))] }

    private static func binary(_ op: Binary, _ a: BV, _ b: BV, _ c: CNFBuilder) -> (BV, Int32) {
        func bitwise(_ gate: (Int32, Int32) -> Int32) -> BV { BV(bits: zip(a.bits, b.bits).map(gate)) }
        let none = c.falseLit
        switch op {
        case .add: return (c.addSigned(a, b), none)
        case .sub: return (c.subSigned(a, b), none)
        case .mul: return (truncatedProduct(a, b, c), none)
        case .and: return (bitwise { c.and($0, $1) }, none)
        case .or: return (bitwise { c.or($0, $1) }, none)
        case .xor: return (bitwise { c.xor($0, $1) }, none)
        case .udiv, .urem, .sdiv, .srem: return divide(op, a, b, c)
        case .shl: return (c.shiftLeft(a, by: b), c.shiftAmountOutOfRange(a, b))
        case .lshr: return (c.logicalShiftRight(a, by: b), c.shiftAmountOutOfRange(a, b))
        case .ashr: return (c.arithmeticShiftRight(a, by: b), c.shiftAmountOutOfRange(a, b))
        }
    }

    /// Undefined for a zero divisor, and for a signed division that overflows (`min / -1`).
    private static func divide(_ op: Binary, _ a: BV, _ b: BV, _ c: CNFBuilder) -> (BV, Int32) {
        let byZero = c.eq(b, c.constant(0, width: 128))
        guard op == .sdiv || op == .srem else {
            let (q, r) = c.unsignedDivide(a, b)
            return (op == .udiv ? q : r, byZero)
        }
        let (q, r) = c.signedDivide(a, b)
        let minimum = BV(bits: Array(repeating: c.falseLit, count: 127) + [c.trueLit])
        let overflows = c.and(c.eq(a, minimum), c.eq(b, BV(bits: Array(repeating: c.trueLit, count: 128))))
        return (op == .sdiv ? q : r, c.or(byZero, overflows))
    }

    private static func overflowing(_ op: Overflowing, _ a: BV, _ b: BV, _ c: CNFBuilder) -> (BV, Int32) {
        switch op {
        case .sadd: return (c.addSigned(a, b), c.signedAddOverflows(a, b))
        case .ssub: return (c.subSigned(a, b), c.signedSubOverflows(a, b))
        case .uadd:
            let (sum, carry) = c.add(a, b)
            return (sum, carry)
        case .usub:
            let (difference, borrow) = c.sub(a, b)
            return (difference, borrow)
        case .smul:
            // The exact product of numbers of `ka` and `kb` signed bits fits `ka + kb` bits.
            let (ka, kb) = (c.signedWidth(a), c.signedWidth(b))
            if ka + kb <= 128 { return (truncatedProduct(a, b, c), c.falseLit) }
            let x = c.signExtend(BV(bits: Array(a.bits[0..<ka])), to: ka + kb)
            let y = c.signExtend(BV(bits: Array(b.bits[0..<kb])), to: ka + kb)
            let product = shiftAdd(x, y, c)
            let top = product.bits[127]
            let overflow = product.bits[128...].reduce(c.falseLit) { c.or($0, c.xor($1, top)) }
            return (c.truncate(product, to: 128), overflow)
        case .umul:
            func length(_ x: BV) -> Int { (x.bits.lastIndex { $0 != c.falseLit } ?? 0) + 1 }
            let width = max(128, length(a) + length(b))
            let product = shiftAdd(c.zeroExtend(a, to: width), c.zeroExtend(b, to: width), c)
            return (c.truncate(product, to: 128), product.bits[128...].reduce(c.falseLit) { c.or($0, $1) })
        }
    }

    private static func compare(_ op: Comparison, _ a: BV, _ b: BV, _ c: CNFBuilder) -> Int32 {
        switch op {
        case .eq: c.eq(a, b)
        case .ne: -c.eq(a, b)
        case .slt: c.slt(a, b)
        case .sle: c.sle(a, b)
        case .sgt: c.slt(b, a)
        case .sge: c.sle(b, a)
        case .ult: c.ult(a, b)
        case .ule: c.ule(a, b)
        case .ugt: c.ult(b, a)
        case .uge: c.ule(b, a)
        }
    }

    /// The low 128 bits of `a * b`, built at the width the operands need when they are sign extensions. Not
    /// `CNFBuilder.mul`: its multiplication hook works in 64 bits.
    private static func truncatedProduct(_ a: BV, _ b: BV, _ c: CNFBuilder) -> BV {
        let (ka, kb) = (c.signedWidth(a), c.signedWidth(b))
        guard ka + kb < 128 else { return shiftAdd(a, b, c) }
        let x = c.signExtend(BV(bits: Array(a.bits[0..<ka])), to: ka + kb)
        let y = c.signExtend(BV(bits: Array(b.bits[0..<kb])), to: ka + kb)
        return c.signExtend(shiftAdd(x, y, c), to: 128)
    }

    /// `a * b` modulo `2^a.width`.
    private static func shiftAdd(_ a: BV, _ b: BV, _ c: CNFBuilder) -> BV {
        var accumulator = c.constant(0, width: a.width)
        for (i, bit) in b.bits.enumerated() where bit != c.falseLit {
            let shifted = (0..<a.width).map { j in j < i ? c.falseLit : c.and(a.bits[j - i], bit) }
            accumulator = c.add(accumulator, BV(bits: shifted)).sum
        }
        return accumulator
    }

    /// The two's complement words of a decimal integer of at most 128 bits, low word first; nil when out of range.
    static func words(ofDecimal text: String) -> (lo: UInt64, hi: UInt64)? {
        let negative = text.hasPrefix("-")
        let digits = text.dropFirst(negative ? 1 : 0)
        var (lo, hi): (UInt64, UInt64) = (0, 0)
        for character in digits {
            guard let digit = character.wholeNumberValue, digit < 10 else { return nil }
            let (carry, low) = lo.multipliedFullWidth(by: 10)
            let (sum, overflowed) = low.addingReportingOverflow(UInt64(digit))
            let (high, highOverflows) = hi.multipliedReportingOverflow(by: 10)
            let (total, totalOverflows) = high.addingReportingOverflow(carry + (overflowed ? 1 : 0))
            guard !highOverflows, !totalOverflows else { return nil }
            (lo, hi) = (sum, total)
        }
        guard !digits.isEmpty else { return nil }
        guard negative else { return (lo, hi) }
        guard hi < 1 << 63 || (hi == 1 << 63 && lo == 0) else { return nil }
        lo = ~lo &+ 1
        hi = ~hi &+ (lo == 0 ? 1 : 0)
        return (lo, hi)
    }
}

/// `zeroInitializer` and the `..._Int128` builtins; any other builtin is unsupported.
func readWideBuiltin(_ name: String, result: String, arguments: [String], type: String, line: String)
    throws(SILError) -> Instruction
{
    if name == "zeroInitializer", arguments.isEmpty {
        if type == "$Builtin.Int128" {
            return .wide(result: result, operation: WideOperation(kind: .constant(lo: 0, hi: 0)), arguments: [])
        }
        if type.hasPrefix("$Builtin."), let width = scalarWidth(type) { return .literal(result: result, width: width, value: 0) }
    }
    guard let operation = WideOperation(builtinName: name) else { throw SILError.unsupported("builtin \(name)") }
    guard arguments.count == operation.operandWidths.count, type == "$" + operation.typeText else {
        throw SILError.invalid("bad builtin: \(line)")
    }
    return .wide(result: result, operation: operation, arguments: arguments)
}

/// `unchecked_addr_cast`, read only to `Int128` or `UInt128` (the encoder checks the source).
func readWideAddressCast(_ t: InstructionText) throws(SILError) -> Instruction {
    let parts = t.rest.components(separatedBy: " to $*")
    guard parts.count == 2, isValue(parts[0]), ["Int128", "UInt128"].contains(parts[1]) else {
        throw SILError.unsupported("unchecked_addr_cast: \(t.line)")
    }
    let type = try t.types.resolve(parts[1])
    guard type == t.types.wideIntegerType(parts[1]) else { throw SILError.unsupported("unchecked_addr_cast: \(t.line)") }
    return .wideAddressCast(result: t.result, source: parts[0], type: type)
}

/// `Int128.init<A>(_:)` and `init<A>(truncatingIfNeeded:)`, and `UInt128`'s (`ComputedSummary.wideConversion`).
package struct WideConversion: Sendable, Hashable {
    /// Whether the result is `Int128`; else `UInt128`.
    let signed: Bool
    /// `truncatingIfNeeded:` keeps the low bits; `init(_:)` traps on a value outside the range.
    let truncating: Bool

    /// The source is a standard integer (one word of at most 64 bits) or `Int128`/`UInt128` (two words): it is
    /// extended to 128 bits by its own signedness, and `init(_:)` of the other signedness traps when the top bit is set.
    func encode(_ call: ComputedCall, in c: CNFBuilder, module: SILModule) throws -> ComputedEffect {
        let operands = zip(call.inputs, call.conventions).filter { $1 != .out && !$0.isEmpty }.map(\.0)
        guard operands.count == 1, call.substitutions.count == 1, call.writtenTypes.isEmpty, call.resultType.leafWidths == [64, 64]
        else { throw SILError.invalid("\(call.name): operands of unexpected shape") }
        let source = try Self.bits128(
            operands[0], of: call.substitutions[0], for: "conversion to \(signed ? "Int128" : "UInt128")", c, module: module)
        let bits = source.bits
        let result = [BV(bits: Array(bits[0..<64])), BV(bits: Array(bits[64..<128]))]
        guard !truncating, source.signed != signed else { return ComputedEffect(result: result) }
        let type = signed ? "Int128" : "UInt128"
        let message = "value cannot be converted to \(type) because it is outside the representable range"
        return ComputedEffect(traps: [(bits[127], message)], result: result)
    }

    /// A standard integer or a 128-bit one, extended to 128 bits by its own signedness.
    static func bits128(_ value: [BV], of subject: String, for conversion: String, _ c: CNFBuilder, module: SILModule) throws
        -> (bits: [Int32], signed: Bool)
    {
        let name = subject.hasPrefix("Swift.") ? String(subject.dropFirst(6)) : subject
        if name == "Int128" || name == "UInt128", value.map(\.width) == [64, 64], !module.types.declaresName(name) {
            return (value[0].bits + value[1].bits, name == "Int128")
        }
        guard let kind = StdlibSummary.integerKind(name), value.count == 1, value[0].width <= 64 else {
            throw SILError.unsupported("\(conversion) of \(subject)")
        }
        let top = kind == .signed ? value[0].bits[value[0].width - 1] : c.falseLit
        return (value[0].bits + Array(repeating: top, count: 128 - value[0].width), kind == .signed)
    }
}

extension StdlibSummary {
    /// The calls on value types logic computes exactly, beyond the standard integers and floating-point types.
    static func addValueTypeSummaries(to t: inout [String: Entry]) {
        func add(_ symbol: String, _ name: String, _ summary: ComputedSummary) {
            t[symbol] = Entry(name: name, summary: .computed(summary), isGeneric: true)
        }
        addObjectIdentity(to: &t)
        addUnicodeScalarSummaries(to: &t)
        addIntegerCallSummaries(to: &t)
        add("$ss6Int128VyABxcSzRzlufC", "Int128.init(_:)", .wideConversion(.init(signed: true, truncating: false)))
        add("$ss7UInt128VyABxcSzRzlufC", "UInt128.init(_:)", .wideConversion(.init(signed: false, truncating: false)))
        add(
            "$ss6Int128V18truncatingIfNeededABx_tcSzRzlufC", "Int128.init(truncatingIfNeeded:)",
            .wideConversion(.init(signed: true, truncating: true)))
        add(
            "$ss7UInt128V18truncatingIfNeededABx_tcSzRzlufC", "UInt128.init(truncatingIfNeeded:)",
            .wideConversion(.init(signed: false, truncating: true)))
    }
}

extension WideOperation {
    /// The decimal text of an `Int128` or `UInt128` value (`words` are its leaves, low first); nil for any other layout.
    package static func decimal(_ type: ValueType, _ words: ArraySlice<UInt64>) -> String? {
        guard case .aggregate(let name, let fields) = type, name == "Int128" || name == "UInt128",
            fields.map(\.name) == ["_value"], fields.map(\.type) == [layout], words.count == 2
        else { return nil }
        var (low, high) = (words[words.startIndex], words[words.startIndex + 1])
        let negative = name == "Int128" && high >> 63 == 1
        if negative {
            low = 0 &- low
            high = ~high &+ (low == 0 ? 1 : 0)
        }
        var digits: [String] = []
        repeat {
            let (highQuotient, carry) = high.quotientAndRemainder(dividingBy: 10)
            let (lowQuotient, digit) = (10 as UInt64).dividingFullWidth((carry, low))
            digits.append(String(digit))
            (high, low) = (highQuotient, lowQuotient)
        } while high != 0 || low != 0
        return (negative ? "-" : "") + digits.reversed().joined()
    }
}

extension TypeContext {
    /// `Builtin.Int128`, and `Int128` and `UInt128` where no read module declares the name; nil for any other text.
    func wideIntegerType(_ text: String) -> ValueType? {
        if text == "Builtin.Int128" { return WideOperation.layout }
        let name = text.hasPrefix("Swift.") ? String(text.dropFirst(6)) : text
        guard name == "Int128" || name == "UInt128", !declaresName(name) else { return nil }
        return .aggregate(name: name, fields: [.init(name: "_value", type: WideOperation.layout)])
    }
}

extension FunctionRun {
    /// `Instruction.floatBuiltin`, `.wide` and `.wideAddressCast`.
    func encodeWideOrFloat(_ instruction: Instruction) throws {
        if case .floatBuiltin(let id, let op, let names) = instruction {
            try encodeFloatBuiltin(id, op, names)
        } else if case .wide(let id, let operation, let names) = instruction {
            let result = try operation.encode(try names.map(flat), c)
            undefined(result.undefined)
            env[id] = make(operation.resultType, result.leaves)
        } else if case .wideAddressCast(let id, let source, let type) = instruction {
            // Both words of the source must be 64-bit integers: then the bits are the same.
            let from = try slot(source)
            guard from.type == WideOperation.layout else { throw SILError.unsupported("unchecked_addr_cast of \(source)") }
            env[id] = .address(.slot(id: from.id, leaf: from.leaf, type: type))
        } else {
            throw SILError.invalid("not a 128-bit or floating-point instruction")
        }
    }
}

/// An `integer_literal` wider than 64 bits.
func readWideLiteral(result: String, parts: [String], line: String) throws(SILError) -> Instruction {
    guard parts.count == 2, parts[0] == "$Builtin.Int128", let words = WideOperation.words(ofDecimal: parts[1]) else {
        throw SILError.unsupported("integer literal: \(line)")
    }
    return .wide(result: result, operation: WideOperation(kind: .constant(lo: words.lo, hi: words.hi)), arguments: [])
}
