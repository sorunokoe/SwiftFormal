import SFVerifyKit
import Testing

/// `Unicode.Scalar` through the whole pipeline: counterexamples are written as scalar literals.
@Suite struct UnicodeScalarScanTests {
    @Test func aScalarCounterexampleIsALiteral() throws {
        let report = try CGFloatScanTests.run(
            """
            public func quote(_ x: Unicode.Scalar) -> Int { if x == "\\"" { fatalError() }; return 0 }
            public func accent(_ x: Unicode.Scalar) -> Int { if x.value == 233 { fatalError() }; return 0 }
            public struct Key {
                public var code: Unicode.Scalar
                public func press() -> Int { if code == "q" { fatalError() }; return 0 }
            }
            """, module: "Scalars")
        func inputs(_ name: String) throws -> [String] {
            let function = try #require(report.functions.first { $0.name.hasPrefix(name) })
            #expect(function.status == .mayTrap, "\(function.detail ?? "")")
            return function.counterexample?.inputs ?? []
        }
        #expect(try inputs("quote(") == [#"x = "\"""#])
        #expect(try inputs("accent(") == [#"x = "\u{E9}""#])
        let press = try #require(report.functions.first { $0.name.hasPrefix("Key.press(") })
        #expect(press.counterexample?.replay == #"Key(code: Unicode.Scalar("q")).press()"#)
    }
}
