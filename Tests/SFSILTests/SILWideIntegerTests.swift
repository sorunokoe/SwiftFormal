import SFBV
import Testing

@testable import SFSIL

/// `Int128` and `UInt128` (`SILWideIntegers.swift`) against the runtime: each builtin circuit on constant operands, and
/// whole functions that overflow unless an operation gives what it gives here, to the bit.
@Suite(.tags(.slow)) struct SILWideIntegerTests {
    @available(macOS 15.0, *)
    static var values: [Int128] {
        [
            0, 1, -1, 2, -3, 7, .max, .min, .max - 1, .min + 1, 1 << 63, -(1 << 64), (1 << 64) + 5,
            12_345_678_901_234_567_890_123, -98_765_432_109_876_543_210,
        ]
    }

    static func wide(_ lo: UInt64, _ hi: UInt64, _ c: CNFBuilder) -> [BV] { [c.constant(lo, width: 64), c.constant(hi, width: 64)] }

    @available(macOS 15.0, *)
    static func wide(_ x: Int128, _ c: CNFBuilder) -> [BV] {
        wide(UInt64(truncatingIfNeeded: x), UInt64(truncatingIfNeeded: x >> 64), c)
    }

    /// Builtin names with the result the runtime computes, as the words of its leaves: low, high and an overflow flag,
    /// or the one bit of a comparison; nil where the operation is undefined.
    @available(macOS 15.0, *)
    static var operations: [(name: String, native: (Int128, Int128) -> [UInt64]?)] {
        func u(_ x: Int128) -> UInt128 { UInt128(bitPattern: x) }
        func s(_ x: UInt128) -> Int128 { Int128(bitPattern: x) }
        func words(_ x: Int128) -> [UInt64] { [UInt64(truncatingIfNeeded: x), UInt64(truncatingIfNeeded: x >> 64)] }
        func flag<T>(_ r: (partialValue: T, overflow: Bool), _ bits: (T) -> Int128) -> [UInt64] {
            words(bits(r.partialValue)) + [r.overflow ? 1 : 0]
        }
        func compare(_ b: Bool) -> [UInt64] { [b ? 1 : 0] }
        func shift(_ a: Int128, _ b: Int128, _ op: (Int128, Int128) -> Int128) -> [UInt64]? {
            b >= 0 && b < 128 ? words(op(a, b)) : nil
        }
        return [
            ("add_Int128", { words($0 &+ $1) }), ("sub_Int128", { words($0 &- $1) }), ("mul_Int128", { words($0 &* $1) }),
            ("and_Int128", { words($0 & $1) }), ("or_Int128", { words($0 | $1) }), ("xor_Int128", { words($0 ^ $1) }),
            ("sdiv_Int128", { $1 == 0 || ($0 == .min && $1 == -1) ? nil : words($0 / $1) }),
            ("srem_Int128", { $1 == 0 || ($0 == .min && $1 == -1) ? nil : words($0 % $1) }),
            ("udiv_Int128", { $1 == 0 ? nil : words(s(u($0) / u($1))) }),
            ("urem_Int128", { $1 == 0 ? nil : words(s(u($0) % u($1))) }),
            ("shl_Int128", { shift($0, $1) { a, b in a &<< b } }),
            ("lshr_Int128", { shift($0, $1) { a, b in s(u(a) &>> u(b)) } }),
            ("ashr_Int128", { shift($0, $1) { a, b in a &>> b } }),
            ("sadd_with_overflow_Int128", { flag($0.addingReportingOverflow($1)) { $0 } }),
            ("ssub_with_overflow_Int128", { flag($0.subtractingReportingOverflow($1)) { $0 } }),
            ("smul_with_overflow_Int128", { flag($0.multipliedReportingOverflow(by: $1)) { $0 } }),
            ("uadd_with_overflow_Int128", { flag(u($0).addingReportingOverflow(u($1)), s) }),
            ("usub_with_overflow_Int128", { flag(u($0).subtractingReportingOverflow(u($1)), s) }),
            ("umul_with_overflow_Int128", { flag(u($0).multipliedReportingOverflow(by: u($1)), s) }),
            ("cmp_eq_Int128", { compare($0 == $1) }), ("cmp_ne_Int128", { compare($0 != $1) }),
            ("cmp_slt_Int128", { compare($0 < $1) }), ("cmp_sle_Int128", { compare($0 <= $1) }),
            ("cmp_sgt_Int128", { compare($0 > $1) }), ("cmp_sge_Int128", { compare($0 >= $1) }),
            ("cmp_ult_Int128", { compare(u($0) < u($1)) }), ("cmp_ule_Int128", { compare(u($0) <= u($1)) }),
            ("cmp_ugt_Int128", { compare(u($0) > u($1)) }), ("cmp_uge_Int128", { compare(u($0) >= u($1)) }),
        ]
    }

    @available(macOS 15.0, *)
    @Test func builtinCircuitsAreTheRuntimes() throws {
        let c = CNFBuilder()
        var wrong: [String] = []
        let shifts: [Int128] = [0, 1, 63, 64, 65, 127, 128, -1]
        for (name, native) in Self.operations {
            let operation = try #require(WideOperation(builtinName: name), "\(name)")
            for a in Self.values {
                for b in name.hasPrefix("shl") || name.hasPrefix("lshr") || name.hasPrefix("ashr") ? shifts : Self.values {
                    let extra = name.contains("overflow") ? [[c.falseLit]].map { [BV(bits: $0)] } : []
                    let result = try operation.encode([Self.wide(a, c), Self.wide(b, c)] + extra, c)
                    let undefined = c.constantValue(BV(bits: [result.undefined])) == 1
                    guard let expected = native(a, b) else {
                        if !undefined { wrong.append("\(name) \(a) \(b): not undefined") }
                        continue
                    }
                    let got = result.leaves.map { c.constantValue($0) }
                    if undefined || got != expected { wrong.append("\(name) \(a) \(b): \(got) not \(expected)") }
                }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.prefix(20))")
    }

    @available(macOS 15.0, *)
    @Test func castCircuitsAreTheRuntimes() throws {
        let c = CNFBuilder()
        for x in Self.values {
            let narrow = try #require(WideOperation(builtinName: "trunc_Int128_Int64")).encode([Self.wide(x, c)], c)
            #expect(narrow.leaves.map { c.constantValue($0) } == [UInt64(truncatingIfNeeded: x)])
            let checked = try #require(WideOperation(builtinName: "s_to_s_checked_trunc_Int128_Int64")).encode([Self.wide(x, c)], c)
            let fits = Int64(exactly: x) != nil
            #expect(checked.leaves.map { c.constantValue($0) } == [UInt64(truncatingIfNeeded: x), fits ? 0 : 1], "\(x)")
            let low = UInt64(truncatingIfNeeded: x)
            for (name, bits) in [("sext_Int64_Int128", Int128(Int64(bitPattern: low))), ("zext_Int64_Int128", Int128(low))] {
                let extended = try #require(WideOperation(builtinName: name)).encode([[c.constant(low, width: 64)]], c)
                #expect(extended.leaves.map { c.constantValue($0) } == Self.wide(bits, c).map { c.constantValue($0) }, "\(name) \(x)")
            }
        }
    }

    /// Swift over two `Int128` constants `a` and `b`, and the result type and value the runtime gives.
    @available(macOS 15.0, *)
    static var expressions: [(code: String, value: (Int128, Int128) -> String?)] {
        func typed<T: CustomStringConvertible>(_ x: T, _ type: String) -> String { "(\(x) as \(type))" }
        let narrow = { (x: Int128) in Int64(truncatingIfNeeded: x) }
        return [
            ("a &+ b", { typed($0 &+ $1, "Int128") }), ("a &- b", { typed($0 &- $1, "Int128") }),
            ("a &* b", { typed($0 &* $1, "Int128") }),
            ("a + b", { $0.addingReportingOverflow($1).overflow ? nil : typed($0 + $1, "Int128") }),
            ("a * b", { $0.multipliedReportingOverflow(by: $1).overflow ? nil : typed($0 * $1, "Int128") }),
            ("a / b", { $1 == 0 || ($0 == .min && $1 == -1) ? nil : typed($0 / $1, "Int128") }),
            ("a % b", { $1 == 0 || ($0 == .min && $1 == -1) ? nil : typed($0 % $1, "Int128") }),
            ("a == b", { "\($0 == $1)" }), ("a < b", { "\($0 < $1)" }), ("a >= b", { "\($0 >= $1)" }),
            (
                "UInt128(truncatingIfNeeded: a) < UInt128(truncatingIfNeeded: b)",
                { "\(UInt128(truncatingIfNeeded: $0) < UInt128(truncatingIfNeeded: $1))" }
            ),
            ("a >> 70", { a, _ in typed(a >> 70, "Int128") }), ("a << 3", { a, _ in typed(a << 3, "Int128") }),
            ("a.magnitude", { a, _ in typed(a.magnitude, "UInt128") }),
            ("Int64(truncatingIfNeeded: a)", { a, _ in typed(narrow(a), "Int64") }),
            (
                "Int128(Int64(truncatingIfNeeded: a)) * Int128(Int64(truncatingIfNeeded: b))",
                { typed(Int128(narrow($0)) * Int128(narrow($1)), "Int128") }
            ),
            (
                "UInt128(UInt64(truncatingIfNeeded: a)) &* 1_000_000_000_000_000_000_000",
                { a, _ in typed(UInt128(UInt64(truncatingIfNeeded: a)) &* 1_000_000_000_000_000_000_000, "UInt128") }
            ),
        ]
    }

    @available(macOS 15.0, *)
    @Test func arithmeticIsTheRuntimes() throws {
        let values: [Int128] = [0, -1, 7, .max, .min, 12_345_678_901_234_567_890_123, -(1 << 64)]
        var text = ""
        var names: [String] = []
        for (i, a) in values.enumerated() {
            for (j, b) in values.enumerated() {
                for (k, expression) in Self.expressions.enumerated() {
                    guard let expected = expression.value(a, b) else { continue }
                    let name = "f\(k)_\(i)_\(j)"
                    names.append(name)
                    text +=
                        "public func \(name)(_ x: Int8) -> Int8 { let a: Int128 = \(a); let b: Int128 = \(b); _ = b; "
                        + "let r = \(expression.code); return r == \(expected) ? x : x + 1 }\n"
                }
            }
        }
        let module = try SILCompiler.module(source: text, name: "Pin", optimization: .none)
        var wrong: [String] = []
        for name in names {
            let verdict = try SILVerifier.proveAggregate(try module.symbol(module: "Pin", name: name), in: module)
            if verdict != .proved { wrong.append("\(name): \(verdict)") }
        }
        #expect(wrong.isEmpty, "\(wrong.count): \(wrong.prefix(20))")
    }

    static let traps = """
        public func midpoint(_ a: Int64, _ b: Int64) -> Int64 { Int64((Int128(a) + Int128(b)) / 2) }
        public func quotient(_ a: Int64, _ b: Int64) -> Int128 { b == 0 ? 0 : Int128(a) / Int128(b) }
        public func square(_ a: UInt64) -> UInt128 { UInt128(a) * UInt128(a) }
        public func sum(_ a: Int128, _ b: Int128) -> Int128 { a + b }
        public func total(_ a: Int64, _ b: Int64) -> Int64 { Int64(Int128(a) + Int128(b)) }
        public func unsigned(_ a: Int64) -> UInt128 { UInt128(a) }
        public func divide(_ a: Int128, _ b: Int128) -> Int128 { a / b }
        public func signed(_ a: UInt128) -> Int128 { Int128(a) }
        """

    @available(macOS 15.0, *)
    @Test func trapsAreFoundAndTheirAbsenceProved() throws {
        let module = try SILCompiler.module(source: Self.traps, name: "Pin", optimization: .none)
        for name in ["midpoint", "quotient", "square"] {
            let verdict = try SILVerifier.proveAggregate(try module.symbol(module: "Pin", name: name), in: module)
            #expect(verdict == .proved, "\(name): \(verdict)")
        }
        for name in ["sum", "total", "unsigned", "divide", "signed"] {
            let verdict = try SILVerifier.proveAggregate(try module.symbol(module: "Pin", name: name), in: module)
            guard case .counterexample = verdict else {
                Issue.record("\(name): \(verdict)")
                continue
            }
        }
    }
}
