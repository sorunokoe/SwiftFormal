import Testing

@testable import SFSIL

/// `Unicode.Scalar` (`SILUnicodeScalars.swift`) against the runtime: whole functions that overflow unless an operation
/// gives what it gives here, to the bit, and proofs that only a valid scalar can be an input.
@Suite(.tags(.slow)) struct SILUnicodeScalarTests {
    static let values: [UInt32] = [0, 65, 127, 128, 233, 0xD7FF, 0xD800, 0xDFFF, 0xE000, 0x10FFFF, 0x110000, 0xFFFF_FFFF]
    static let integers: [Int] = [.min, -1, 0, 97, 0xD800, 0x10FFFF, 0x110000, .max]

    /// Each function returns `x` when the model agrees with the runtime, else `x + 1`, which overflows.
    static var functions: [String] {
        func scalar(_ v: UInt32) -> String { "(\"\\u{\(String(v, radix: 16))}\" as Unicode.Scalar)" }
        /// `code` is a `Unicode.Scalar?` whose value the runtime says is `expected`.
        func initializer(_ code: String, _ expected: UInt32?) -> String {
            guard let expected else { return "if let _ = \(code) { return x + 1 }; return x" }
            return "if let s = \(code), s.value == \(expected) as UInt32 { return x }; return x + 1"
        }
        var bodies = values.map { value in initializer("Unicode.Scalar(\(value) as UInt32)", Unicode.Scalar(value)?.value) }
        bodies += integers.map { value in initializer("Unicode.Scalar(\(value) as Int)", Unicode.Scalar(value)?.value) }
        bodies += [UInt8(0), 65, 255].map { byte in
            "return Unicode.Scalar(\(byte) as UInt8).value == \(Unicode.Scalar(byte).value) as UInt32 ? x : x + 1"
        }
        let pairs: [(UInt32, UInt32)] = [(0, 0), (65, 66), (66, 65), (233, 0xD7FF), (0x10FFFF, 0xE000)]
        for (a, b) in pairs {
            let (l, r) = (Unicode.Scalar(a)!, Unicode.Scalar(b)!)
            let comparisons = [("==", l == r), ("!=", l != r), ("<", l < r), ("<=", l <= r), (">", l > r), (">=", l >= r)]
            bodies += comparisons.map { op, holds in
                "return (\(scalar(a)) \(op) \(scalar(b))) == \(holds) ? x : x + 1"
            }
        }
        bodies += ([0, 65, 127, 128, 0x10FFFF] as [UInt32]).map { value in
            "return \(scalar(value)).isASCII == \(Unicode.Scalar(value)!.isASCII) ? x : x + 1"
        }
        return bodies.enumerated().map { "public func f\($0)(_ x: Int8) -> Int8 { \($1) }" }
    }

    @Test func operationsAreTheRuntimes() throws {
        let functions = Self.functions
        let module = try SILCompiler.module(source: functions.joined(separator: "\n"), name: "Pin", optimization: .none)
        var wrong: [String] = []
        for i in functions.indices {
            let verdict = try SILVerifier.proveAggregate(try module.symbol(module: "Pin", name: "f\(i)"), in: module)
            if verdict != .proved { wrong.append("\(functions[i]): \(verdict)") }
        }
        #expect(wrong.isEmpty, "\(wrong.count): \(wrong.prefix(10))")
    }

    static let inputs = """
        public func next(_ x: Unicode.Scalar) -> UInt32 { x.value + 1 }
        public func surrogate(_ x: Unicode.Scalar) -> Int { if x.value >= 0xD800 && x.value <= 0xDFFF { fatalError() }; return 0 }
        public func again(_ x: Unicode.Scalar) -> Unicode.Scalar { Unicode.Scalar(x.value)! }
        public func optional(_ x: Unicode.Scalar?) -> Unicode.Scalar { if let x { return Unicode.Scalar(x.value)! }; return "a" }
        public func build(_ n: UInt32) -> Unicode.Scalar { Unicode.Scalar(n)! }
        public func letter(_ x: Unicode.Scalar) -> Int { if x == "q" { fatalError() }; return 0 }
        """

    @Test func onlyARealScalarIsAnInput() throws {
        let module = try SILCompiler.module(source: Self.inputs, name: "Pin", optimization: .none)
        for name in ["next", "surrogate", "again", "optional"] {
            let verdict = try SILVerifier.proveAggregate(try module.symbol(module: "Pin", name: name), in: module)
            #expect(verdict == .proved, "\(name): \(verdict)")
        }
        for name in ["build", "letter"] {
            let verdict = try SILVerifier.proveAggregate(try module.symbol(module: "Pin", name: name), in: module)
            guard case .counterexample = verdict else {
                Issue.record("\(name): \(verdict)")
                continue
            }
        }
    }

    @Test func aModulesOwnUnicodeScalarHasNoInputAssumption() throws {
        let source = """
            public enum Unicode { public struct Scalar { public var value: UInt32 } }
            public func next(_ x: Unicode.Scalar) -> UInt32 { x.value + 1 }
            """
        let module = try SILCompiler.module(source: source, name: "Pin", optimization: .none)
        let verdict = try SILVerifier.proveAggregate(try module.symbol(module: "Pin", name: "next"), in: module)
        guard case .counterexample = verdict else {
            Issue.record("\(verdict)")
            return
        }
    }
}
