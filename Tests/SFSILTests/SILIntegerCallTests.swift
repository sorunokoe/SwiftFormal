import SFProve
import SFSIL
import Testing

/// `signum()`, `isMultiple(of:)` and the comparisons of integer tuples (`SILIntegerCalls.swift`), against the real
/// runtime: each case computes the answer here and has the code under test check logic agrees.
@Suite(.tags(.slow)) struct SILIntegerCallTests {
    static let signed: [Int] = [.min, .min + 1, -6, -3, -2, -1, 0, 1, 2, 3, 6, .max]
    static let unsigned: [UInt8] = [0, 1, 2, 3, 6, 254, 255]

    static func literal(_ value: Int) -> String { value == .min ? "Int.min" : String(value) }

    static func proved(_ source: String, _ names: [String]) throws {
        let module = try SILCompiler.module(source: source, name: "Calls", optimization: .none)
        for name in names {
            let verdict = try SILVerifier.proveAggregate(try module.symbol(module: "Calls", name: name), in: module)
            #expect(verdict == .proved, "\(name): \(verdict)")
        }
    }

    /// The inputs go through a function call, so the compiler folds nothing.
    static func function(_ name: String, _ checks: [String]) -> String {
        "public func \(name)() {\n" + checks.joined(separator: "\n") + "\n}\n"
    }

    @Test func signumAndIsMultipleMatchTheRuntime() throws {
        var checks = Self.signed.map { a in
            "if signum(\(Self.literal(a))) != \(a.signum()) { fatalError() }"
        }
        checks += Self.unsigned.map { "if signumU(\($0)) != \($0.signum()) { fatalError() }" }
        for a in Self.signed {
            checks += Self.signed.map { b in
                "if multiple(\(Self.literal(a)), \(Self.literal(b))) != \(a.isMultiple(of: b)) { fatalError() }"
            }
        }
        for a in Self.unsigned {
            checks += Self.unsigned.map { "if multipleU(\(a), \($0)) != \(a.isMultiple(of: $0)) { fatalError() }" }
        }
        let source = """
            func signum(_ a: Int) -> Int { a.signum() }
            func signumU(_ a: UInt8) -> UInt8 { a.signum() }
            func multiple(_ a: Int, _ b: Int) -> Bool { a.isMultiple(of: b) }
            func multipleU(_ a: UInt8, _ b: UInt8) -> Bool { a.isMultiple(of: b) }
            public func neverTraps(_ a: Int8, _ b: Int8) -> Bool { a.isMultiple(of: b) && a.signum() == b.signum() }
            public func wrong() { if multiple(6, 3) { fatalError() } }

            """
        try Self.proved(source + Self.function("table", checks), ["table", "neverTraps"])
        let module = try SILCompiler.module(source: source, name: "Calls", optimization: .none)
        #expect(try SILVerifier.proveAggregate(try module.symbol(module: "Calls", name: "wrong"), in: module) != .proved)
    }

    @Test func tupleComparisonsMatchTheRuntime() throws {
        let firsts: [Int8] = [-128, 0, 127]
        let seconds: [UInt8] = [0, 255]
        var checks: [String] = []
        for a in firsts {
            for b in seconds {
                for c in firsts {
                    for d in seconds {
                        let (x, y) = ((a, b), (c, d))
                        let answers = [x == y, x != y, x < y, x <= y, x > y, x >= y]
                        checks.append("if two(\(a), \(b), \(c), \(d)) != \(Self.mask(answers)) { fatalError() }")
                    }
                }
            }
        }
        let triples = [[0, 0, 0], [0, 0, 1], [0, 1, 0], [1, 0, 0], [-1, 5, 5]]
        for x in triples {
            for y in triples {
                let (a, b) = ((x[0], x[1], x[2]), (y[0], y[1], y[2]))
                let answers = [a == b, a != b, a < b, a <= b, a > b, a >= b]
                let arguments = (x + y).map(String.init).joined(separator: ", ")
                checks.append("if three(\(arguments)) != \(Self.mask(answers)) { fatalError() }")
            }
        }
        let source = """
            func mask(_ a: Bool, _ b: Bool, _ c: Bool, _ d: Bool, _ e: Bool, _ f: Bool) -> Int {
                (a ? 1 : 0) | (b ? 2 : 0) | (c ? 4 : 0) | (d ? 8 : 0) | (e ? 16 : 0) | (f ? 32 : 0)
            }
            func two(_ a: Int8, _ b: UInt8, _ c: Int8, _ d: UInt8) -> Int {
                mask((a, b) == (c, d), (a, b) != (c, d), (a, b) < (c, d), (a, b) <= (c, d), (a, b) > (c, d), (a, b) >= (c, d))
            }
            func three(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int, _ f: Int) -> Int {
                let (x, y) = ((a, b, c), (d, e, f))
                return mask(x == y, x != y, x < y, x <= y, x > y, x >= y)
            }

            """
        try Self.proved(source + Self.function("table", checks), ["table"])
    }

    @Test func clampingMatchesTheRuntime() throws {
        var checks: [String] = []
        for v in Self.signed + [-129, -128, 127, 128, 255, 256] {
            let x = Self.literal(v)
            checks.append("if int8(\(x)) != \(Int8(clamping: v)) { fatalError() }")
            checks.append("if uint8(\(x)) != \(UInt8(clamping: v)) { fatalError() }")
            checks.append("if uint64(\(x)) != \(UInt64(clamping: v)) { fatalError() }")
        }
        for v in [0, UInt64(Int64.max), UInt64(Int64.max) + 1, .max] {
            checks.append("if int64(\(v)) != \(Int64(clamping: v)) { fatalError() }")
        }
        for v in [Int8.min, -1, 0, .max] { checks.append("if unsigned(\(v)) != \(UInt(clamping: v)) { fatalError() }") }
        // `Int128` values as text: the test itself builds for systems older than the type.
        let (min128, max128) = ("-170141183460469231731687303715884105728", "170141183460469231731687303715884105727")
        let maxU128 = "340282366920938463463374607431768211455"
        checks += [
            "if wide(Int.min) != -9223372036854775808 { fatalError() }",
            "if wideU(-5) != 0 { fatalError() }", "if wideU(Int.max) != 9223372036854775807 { fatalError() }",
            "if narrow(\(max128)) != Int.max { fatalError() }", "if narrow(\(min128)) != Int.min { fatalError() }",
            "if narrow(-3) != -3 { fatalError() }", "if toSigned(\(maxU128)) != \(max128) { fatalError() }",
            "if toUnsigned(\(min128)) != 0 { fatalError() }",
        ]
        let source = """
            func int8(_ x: Int) -> Int8 { Int8(clamping: x) }
            func uint8(_ x: Int) -> UInt8 { UInt8(clamping: x) }
            func uint64(_ x: Int) -> UInt64 { UInt64(clamping: x) }
            func int64(_ x: UInt64) -> Int64 { Int64(clamping: x) }
            func unsigned(_ x: Int8) -> UInt { UInt(clamping: x) }
            func wide(_ x: Int) -> Int128 { Int128(clamping: x) }
            func wideU(_ x: Int) -> UInt128 { UInt128(clamping: x) }
            func narrow(_ x: Int128) -> Int { Int(clamping: x) }
            func toSigned(_ x: UInt128) -> Int128 { Int128(clamping: x) }
            func toUnsigned(_ x: Int128) -> UInt128 { UInt128(clamping: x) }
            public func neverTraps(_ a: Int, _ b: UInt64) -> Int8 { Int8(clamping: a) &+ Int8(clamping: b) }
            public func wrong() { if int8(300) != 44 { fatalError() } }

            """
        try Self.proved(source + Self.function("table", checks), ["table", "neverTraps"])
        let module = try SILCompiler.module(source: source, name: "Calls", optimization: .none)
        #expect(try SILVerifier.proveAggregate(try module.symbol(module: "Calls", name: "wrong"), in: module) != .proved)
    }

    static func mask(_ answers: [Bool]) -> Int {
        answers.enumerated().reduce(0) { $0 | ($1.element ? 1 << $1.offset : 0) }
    }
}
