// `CGPoint`, `CGSize`, `CGRect` and `CGVector`: C structs of numbers (in `CGRect`, of each other). Their memberwise
// initializers, `.zero`, field access and `CGPoint ==` are inlined by the compiler, so logic only needs the layouts.
// The numbers are `CGFloat` when the code (or a module it imports) imports CoreGraphics, and plain `Double` with
// Foundation alone: the importer decides that once for the whole compilation. So like `CGFloat` (`SILCGFloat.swift`),
// a bare name is used only after the package-type probe confirms, with the code's own imports, which of the two it is
// (on 64-bit targets), and a read module that declares the name wins. Computed members such as `CGRect.width` stay
// calls without a body.
// Tests: Tests/SFSILTests/SILCGGeometryTests.swift, Tests/SFVerifyKitTests/CGGeometryScanTests.swift.

extension TypeContext {
    /// The geometry structs' layouts on a 64-bit target whose stored numbers are of type `number`, fields in order.
    static func coreGraphicsLayouts(of number: ValueType) -> [String: ValueType] {
        func pair(_ name: String, _ first: String, _ second: String) -> ValueType {
            .aggregate(name: name, fields: [.init(name: first, type: number), .init(name: second, type: number)])
        }
        let point = pair("CGPoint", "x", "y")
        let size = pair("CGSize", "width", "height")
        return [
            "CGPoint": point, "CGSize": size, "CGVector": pair("CGVector", "dx", "dy"),
            "CGRect": .aggregate(name: "CGRect", fields: [.init(name: "origin", type: point), .init(name: "size", type: size)]),
        ]
    }

    /// The layout of a geometry struct the probe confirmed, where no read module declares it or `CGFloat`.
    func coreGraphicsType(_ text: String) -> ValueType? {
        var t = text
        for module in ["CoreGraphics.", "CoreFoundation."] where t.hasPrefix(module) { t.removeFirst(module.count) }
        let asCGFloat = confirmedPackageTypes.contains(t)
        let asDouble = confirmedPackageTypes.contains(t + SILModule.doubleFieldsMark)
        guard asCGFloat != asDouble, !declaresName(t), !declaresName("CGFloat") else { return nil }
        return Self.coreGraphicsLayouts(of: asDouble ? .scalar(64) : Self.cgFloat)[t]
    }

    /// The layouts logic gives types of the standard library and the SDK: `CGFloat`, `Int128`, `Unicode.Scalar` and the
    /// geometry structs. Nil for any other type.
    func standardValueType(_ text: String) -> ValueType? {
        cgFloatType(text) ?? wideIntegerType(text) ?? unicodeScalarType(text) ?? coreGraphicsType(text)
    }
}

extension SILModule {
    /// The CoreGraphics names the package-type probe confirms, `CGFloat` first.
    package static let coreGraphicsNames = ["CGFloat", "CGPoint", "CGSize", "CGRect", "CGVector"]

    /// Marks the candidate that asks whether a geometry struct's numbers are `Double`s: `CGPoint/Double`.
    static let doubleFieldsMark = "/Double"

    /// Every name `confirmPackageTypes` accepts for CoreGraphics.
    static let coreGraphicsKeys = coreGraphicsNames + coreGraphicsNames.dropFirst().map { $0 + doubleFieldsMark }

    /// The type a package-type candidate names: the candidate without its mark.
    package static func probeTypeName(_ candidate: String) -> String { String(candidate.prefix { $0 != "/" }) }

    /// The `packageProbeBody` of a geometry struct: that its numbers have the candidate's type. They are passed
    /// `inout`, so no implicit `CGFloat`/`Double` conversion can answer yes. Nil for any other name.
    static func coreGraphicsProbeBody(_ candidate: String) -> String? {
        let paths = [
            "CGPoint": ["x", "y"], "CGSize": ["width", "height"], "CGVector": ["dx", "dy"],
            "CGRect": ["origin.x", "origin.y", "size.width", "size.height"],
        ]
        guard let paths = paths[probeTypeName(candidate)] else { return nil }
        let number = candidate.hasSuffix(doubleFieldsMark) ? "Swift.Double" : "CoreFoundation.CGFloat"
        return "func sfSame(_: inout \(number)) {}; var y = x; " + paths.map { "sfSame(&y.\($0)); " }.joined() + "return y"
    }
}
