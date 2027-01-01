import SFVerifyKit
import Testing

/// C math functions (`sqrt`, `pow`, `sin`, `floor`, ...) never trap. The roundings and `fabs` are computed exactly;
/// every other result is unknown, so code that depends on it stays `undecided`, never `safe` or `mayTrap` on a
/// made-up value.
@Suite struct MathFunctionScanTests {
    @Test func mathFunctionsNeverTrapAndOnlyTheRoundingsAreExact() throws {
        let report = try CGFloatScanTests.run(
            """
            import Foundation
            public func length(_ x: Double, _ y: Double) -> Double { (x * x + y * y).squareRoot() }
            public func roots(_ x: Float) -> Float { sqrt(x) + x.squareRoot() }
            public func curves(_ x: Double, _ y: Double) -> Double {
                sqrt(x) + sin(x) + cos(x) + tan(x) + exp(x) + log(x) + pow(x, y) + atan2(x, y) + hypot(x, y) + fmod(x, y)
            }
            public func singles(_ x: Float, _ y: Float) -> Float { sin(x) + exp(x) + log(x) + pow(x, y) + atan2(x, y) }
            public func rounded() -> Int {
                if floor(2.5) != 2 || ceil(-2.5) != -2 || trunc(-2.5) != -2 || fabs(-3.0) != 3 { fatalError() }
                if round(2.5) != 3 || rint(2.5) != 2 { fatalError() }
                return 0
            }
            public func negative(_ x: Double) -> Int {
                if x.squareRoot() < 0 { fatalError() }
                return 0
            }
            public func throughPointer(_ x: Double) -> Double {
                let twice: @convention(c) (Double) -> Double = { $0 * 2 }
                return twice(x)
            }
            """, module: "Math")
        func function(_ name: String) -> FunctionReport? { report.functions.first { $0.name.hasPrefix(name) } }
        for name in ["length(", "roots(", "curves(", "singles(", "rounded("] {
            #expect(function(name)?.status == .safe, "\(name): \(function(name)?.detail ?? "missing")")
        }
        let negative = try #require(function("negative("))
        #expect(negative.status == .undecided, "\(negative.status): \(negative.detail ?? "")")
        let pointer = try #require(function("throughPointer("))
        #expect(pointer.status == .unsupported, "\(pointer.status): \(pointer.detail ?? "")")
    }
}
