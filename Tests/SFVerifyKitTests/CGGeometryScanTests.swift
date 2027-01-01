import SFVerifyKit
import Testing

/// The CoreGraphics geometry structs through the whole pipeline: the package-type probe confirms the bare names, and a
/// counterexample is written with their initializers.
@Suite struct CGGeometryScanTests {
    @Test func geometryIsReadAndATrapShowsAReplayableLiteral() throws {
        let report = try CGFloatScanTests.run(
            """
            import Foundation
            public func isWide(_ s: CGSize) -> Bool { s.width > s.height }
            public func shifted(_ r: CGRect, _ v: CGVector) -> CGRect {
                CGRect(origin: CGPoint(x: r.origin.x + v.dx, y: r.origin.y + v.dy), size: r.size)
            }
            public func column(_ p: CGPoint) -> Int { Int(p.x) }
            public struct Box { public var origin: CGPoint; public func column() -> Int { Int(origin.x) } }
            """, module: "Geometry")
        func function(_ name: String) throws -> FunctionReport {
            try #require(report.functions.first { $0.name.hasPrefix(name) })
        }
        for name in ["isWide(", "shifted("] {
            let report = try function(name)
            #expect(report.status == .safe, "\(name): \(report.detail ?? "")")
        }
        let column = try function("column(")
        #expect(column.status == .mayTrap, "\(column.detail ?? "")")
        // Foundation alone imports the fields as `Double`.
        let inputs = column.counterexample?.inputs.first ?? ""
        #expect(inputs.contains("CGPoint(x: ") && !inputs.contains("CGFloat"), "\(inputs)")
        let replay = try function("Box.column(").counterexample?.replay ?? ""
        #expect(replay.hasPrefix("Box(origin: CGPoint(x: "), "\(replay)")
    }

    @Test func withCoreGraphicsTheFieldsAreCGFloats() throws {
        let report = try CGFloatScanTests.run(
            """
            import CoreGraphics
            public func area(_ r: CGRect) -> CGFloat { r.size.width * r.size.height }
            public struct Box { public var origin: CGPoint; public func column() -> Int { Int(origin.x) } }
            """, module: "Drawing")
        let area = try #require(report.functions.first { $0.name.hasPrefix("area(") })
        #expect(area.status == .safe, "\(area.detail ?? "")")
        let column = try #require(report.functions.first { $0.name.hasPrefix("Box.column(") })
        let replay = column.counterexample?.replay ?? ""
        #expect(replay.hasPrefix("Box(origin: CGPoint(x: CGFloat("), "\(replay)")
    }

    @Test func aModulesOwnCGPointIsNeverTakenForCoreGraphics() throws {
        let report = try CGFloatScanTests.run(
            """
            import Foundation
            public struct CGPoint { public var x: Int8 }
            public func bump(_ p: CGPoint) -> Int8 { p.x + 1 }
            """, module: "OwnPoint")
        let bump = try #require(report.functions.first { $0.name.hasPrefix("bump(") })
        #expect(bump.status == .unsupported, "\(bump.detail ?? "")")
    }
}
