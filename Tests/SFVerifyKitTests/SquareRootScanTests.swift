import SFVerifyKit
import Testing

/// `squareRoot()` and `sqrt` never trap and return any value: code that depends on the value stays `undecided`, never
/// `safe` or `mayTrap` on a made-up one.
@Suite struct SquareRootScanTests {
    @Test func squareRootsNeverTrapAndReturnAnyValue() throws {
        let report = try CGFloatScanTests.run(
            """
            import Foundation
            public func length(_ x: Double, _ y: Double) -> Double { (x * x + y * y).squareRoot() }
            public func both(_ x: Float) -> Float { sqrt(x) + x.squareRoot() }
            public func root(_ x: Double) -> Double { sqrt(x) }
            public func negative(_ x: Double) -> Int {
                if x.squareRoot() < 0 { fatalError() }
                return 0
            }
            """, module: "Roots")
        func function(_ name: String) -> FunctionReport? { report.functions.first { $0.name.hasPrefix(name) } }
        for name in ["length(", "both(", "root("] {
            #expect(function(name)?.status == .safe, "\(name): \(function(name)?.detail ?? "missing")")
        }
        let negative = try #require(function("negative("))
        #expect(negative.status == .undecided, "\(negative.status): \(negative.detail ?? "")")
    }
}
