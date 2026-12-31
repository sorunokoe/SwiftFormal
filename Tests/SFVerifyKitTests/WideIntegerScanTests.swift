import Foundation
import SFVerifyKit
import Testing

/// `Int128` and `UInt128` through the whole pipeline: counterexamples are written as decimal literals.
@Suite struct WideIntegerScanTests {
    @Test func a128BitCounterexampleIsADecimalLiteral() throws {
        let report = try CGFloatScanTests.run(
            """
            @available(macOS 15, *)
            public func negate(_ x: Int128) -> Int128 { 0 - x }
            @available(macOS 15, *)
            public func narrow(_ x: UInt128) -> UInt128 { x + 1 }
            @available(macOS 15, *)
            public struct Account {
                public var balance: Int128
                public func bump() -> Int128 { balance + 1 }
            }
            """, module: "Wide")
        func inputs(_ name: String) throws -> [String] {
            let function = try #require(report.functions.first { $0.name.hasPrefix(name) })
            #expect(function.status == .mayTrap, "\(function.detail ?? "")")
            return function.counterexample?.inputs ?? []
        }
        #expect(try inputs("negate(") == ["x = -170141183460469231731687303715884105728"])
        #expect(try inputs("narrow(") == ["x = 340282366920938463463374607431768211455"])
        let bump = try #require(report.functions.first { $0.name.hasPrefix("Account.bump(") })
        #expect(bump.counterexample?.replay == "Account(balance: 170141183460469231731687303715884105727).bump()")
    }
}
