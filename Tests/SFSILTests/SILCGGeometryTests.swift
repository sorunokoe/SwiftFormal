import SFProve
import SFSIL
import Testing

/// `CGPoint`, `CGSize`, `CGRect` and `CGVector` read as their stored `CGFloat` fields (`SILCGGeometry.swift`), in real
/// `swiftc` output: every field of a value holds exactly the bits the code put there.
@Suite(.tags(.slow)) struct SILCGGeometryTests {
    static let source = """
        import CoreGraphics
        public func rect(_ a: Double, _ b: Double, _ c: Double, _ d: Double) {
            let r = CGRect(origin: CGPoint(x: a, y: b), size: CGSize(width: c, height: d))
            if r.origin.x.native.bitPattern != a.bitPattern || r.origin.y.native.bitPattern != b.bitPattern { fatalError() }
            if r.size.width.native.bitPattern != c.bitPattern || r.size.height.native.bitPattern != d.bitPattern { fatalError() }
        }
        public func vector(_ a: CGFloat, _ b: CGFloat) {
            var v = CGVector(dx: a, dy: b)
            v.dx = b
            if v.dx.native.bitPattern != b.native.bitPattern || v.dy.native.bitPattern != b.native.bitPattern { fatalError() }
        }
        public func fourNumbers(_ a: CGFloat, _ b: CGFloat) {
            let r = CGRect(x: a, y: 2, width: b, height: 3)
            if r.origin.x.native.bitPattern != a.native.bitPattern || r.size.width.native.bitPattern != b.native.bitPattern {
                fatalError()
            }
            if r.origin.y != 2 || r.size.height != 3 { fatalError() }
        }
        public func zero() {
            let p = CGPoint.zero
            let r = CGRect.zero
            if p.x != 0 || p.y != 0 || r.origin.x != 0 || r.size.height != 0 { fatalError() }
        }
        public func equal(_ a: CGPoint, _ b: CGPoint) { if a == b && a.x != b.x { fatalError() } }
        public func column(_ p: CGPoint) -> Int { Int(p.x) }
        """

    static let names = ["CGFloat", "CGPoint", "CGSize", "CGRect", "CGVector"]

    static func module(confirmed: [String] = names) throws -> SILModule {
        var module = try SILCompiler.module(source: source, name: "Cg", optimization: .none)
        module.confirmPackageTypes(confirmed)
        return module
    }

    static func verdict(_ name: String, in module: SILModule) throws -> ProofVerdict {
        try SILVerifier.proveAggregate(try module.symbol(module: "Cg", name: name), in: module)
    }

    @Test func fieldsHoldExactlyWhatWasPutThere() throws {
        let module = try Self.module()
        for name in ["rect", "vector", "fourNumbers", "zero", "equal"] {
            let verdict = try Self.verdict(name, in: module)
            #expect(verdict == .proved, "\(name): \(verdict)")
        }
        guard case .counterexample = try Self.verdict("column", in: module) else {
            Issue.record("column traps for NaN")
            return
        }
    }

    /// Without CoreGraphics, the SDK's C structs have `Double` fields.
    @Test func withoutCoreGraphicsTheFieldsAreDoubles() throws {
        var module = try SILCompiler.module(
            source: """
                import Foundation
                public func size(_ a: Double, _ b: Double) {
                    let s = CGSize(width: a, height: b)
                    if s.width.bitPattern != a.bitPattern || s.height.bitPattern != b.bitPattern { fatalError() }
                }
                public func rect(_ a: Double, _ b: Double) {
                    let r = CGRect(origin: CGPoint(x: a, y: b), size: CGSize(width: 0, height: 0))
                    if r.origin.x.bitPattern != a.bitPattern || r.origin.y.bitPattern != b.bitPattern { fatalError() }
                    if r.size.width != 0 || r.size.height != 0 { fatalError() }
                }
                """, name: "Cg", optimization: .none)
        module.confirmPackageTypes(["CGFloat", "CGPoint/Double", "CGSize/Double", "CGRect/Double"])
        for name in ["size", "rect"] {
            let verdict = try Self.verdict(name, in: module)
            #expect(verdict == .proved, "\(name): \(verdict)")
        }
    }

    @Test func aNameTheProbeDidNotConfirmIsNotRead() throws {
        let module = try Self.module(confirmed: ["CGFloat"])
        do {
            _ = try Self.verdict("column", in: module)
            Issue.record("an unconfirmed CGPoint must not be read")
        } catch {
            #expect("\(error)".contains("CGPoint"), "\(error)")
        }
    }
}
