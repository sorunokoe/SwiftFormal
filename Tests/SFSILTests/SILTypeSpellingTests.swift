import SFProve
import SFSIL
import Testing

/// A declaration writes `Box<[Int8]>` or `Box<Int8?>`; instructions write `Box<Array<Int8>>` and
/// `Box<Optional<Int8>>`. Both are one type (these were "INVALID SIL: store type mismatch").
enum SpellingFixture {
    static let source = """
        public struct Box<T> { public var value: T; public var count: Int8 }
        public enum Load<T> { case idle; case ready(T) }
        public struct Outer {
            public var list: Box<[Int8]>
            public var maybe: Box<Int8?>
            public var table: Load<[String: Int8]>
            public var nested: Box<Box<[Int8?]>>
        }
        public func build(_ x: Int8) -> Outer {
            var outer = Outer(
                list: Box(value: [x], count: 1), maybe: Box(value: nil, count: 2), table: .idle,
                nested: Box(value: Box(value: [x], count: 3), count: 4))
            outer.maybe = Box(value: x, count: 5)
            outer.table = .ready([:])
            return outer
        }
        public func readBack(_ x: Int8) -> Int8 { let o = build(x); return (o.maybe.value ?? 0) ^ o.maybe.count ^ 5 }
        public func same(_ x: Int8) -> Int8 { x }
        public func overflows(_ x: Int8) -> Int8 { let o = build(x); return (o.maybe.value ?? 0) + o.nested.value.count }
        """
    static let module = try! SILCompiler.module(source: source, name: "Sp", optimization: .none)
    static func symbol(_ name: String) throws -> String { try module.symbol(module: "Sp", name: name) }
}

@Suite struct SILTypeSpellingTests {
    @Test func sugaredAndDesugaredGenericArgumentsAreOneType() throws {
        let m = SpellingFixture.module
        #expect(try SILVerifier.proveAggregate(try SpellingFixture.symbol("build"), in: m) == .proved)
        #expect(
            try SILVerifier.proveEquivalent(try SpellingFixture.symbol("readBack"), in: m, try SpellingFixture.symbol("same"), in: m)
                == .proved)
        guard case .counterexample(let inputs) = try SILVerifier.proveAggregate(try SpellingFixture.symbol("overflows"), in: m) else {
            Issue.record("x + 3 overflows for x > 124")
            return
        }
        #expect(inputs.count == 1 && Int8(truncatingIfNeeded: inputs[0]) > 124, "\(inputs)")
    }
}
