/// What the crash map knows about functions it cannot look into: the runtime and standard library entry points that
/// stop the program. Swift's ABI is stable, so these mangled names are too.
enum RuntimeCalls {
    /// Why a call to `symbol` stops the program, or nil when it is not a failure function.
    static func failureReason(_ symbol: String) -> String? {
        if let reason = exact[symbol] { return reason }
        if symbol.hasPrefix("_$ss17_assertionFailure") || symbol.hasPrefix("_$ss18_fatalErrorMessage") {
            return "fatalError or failed precondition"
        }
        if symbol.hasPrefix("_swift_dynamicCast"), symbol.hasSuffix("Unconditional") { return forcedCast }
        guard symbol.hasPrefix("_$ss") else { return nil }
        if symbol.contains("_diagnoseUnexpectedEnumCase") { return "unexpected enum case" }
        if symbol.contains("_diagnoseUnavailableCodeReached") { return "unavailable code was reached" }
        return nil
    }

    static let forcedCast = "forced cast (as!)"

    private static let exact = [
        "_swift_unexpectedError": "error thrown through a forced try",
        "_swift_errorInMain": "error thrown out of main",
        "_swift_dynamicCastFailure": forcedCast,
        "_swift_unownedRetainStrong": "unowned reference to a deallocated object",
        "_swift_unownedCheck": "unowned reference to a deallocated object",
        "_objc_exception_throw": "Objective-C exception",
        "_abort": "abort",
        "___assert_rtn": "abort",
    ]

    /// Standard library functions that stop the program for some arguments and are called rather than copied into the
    /// program, so their check is not in the binary. Keyed by the start of the mangled name.
    static func trappingLibraryCall(_ symbol: String) -> String? {
        trappingLibraryCalls.first { symbol.hasPrefix($0.prefix) }?.name
    }

    private static let trappingLibraryCalls: [(prefix: String, name: String)] = [
        ("_$sSS9repeating5countS2S_SitcfC", "String(repeating:count:)"),
        ("_$sSS_5radix9uppercase", "String(_:radix:)"),
        ("_$ss17FixedWidthIntegerPsE_5radix", "init(_:radix:)"),
        ("_$sSS5index_8offsetBy", "String.index(_:offsetBy:)"),
        ("_$sSS5index5after", "String.index(after:)"),
        ("_$sSS5index6before", "String.index(before:)"),
        ("_$sSs5index_8offsetBy", "Substring.index(_:offsetBy:)"),
        ("_$sSs5index5after", "Substring.index(after:)"),
        ("_$sSs5index6before", "Substring.index(before:)"),
        ("_$sSSySJSS5IndexVcig", "a String subscript"),
        ("_$sSSySsSnySS5IndexVGcig", "a String range subscript"),
        ("_$sSsySJSS5IndexVcig", "a Substring subscript"),
        ("_$sSS6remove2at", "String.remove(at:)"),
        ("_$sSS6insert_2at", "String.insert(_:at:)"),
        ("_$sSS14removeSubrange", "String.removeSubrange(_:)"),
        ("_$sSS15replaceSubrange", "String.replaceSubrange(_:with:)"),
        ("_$sSD17dictionaryLiteral", "a dictionary literal with a repeated key"),
        ("_$ss8DurationV1moi", "Duration multiplication"),
        ("_$ss8DurationV1doi", "Duration division"),
        ("_$s10Foundation4DataV15_RepresentationOys5UInt8VSici", "a Data subscript"),
        ("_$s10Foundation4DataV15_RepresentationOyACSnySiGcig", "a Data range subscript"),
        ("_$s10Foundation4DataV15_RepresentationO15replaceSubrange", "Data.replaceSubrange(_:with:)"),
        ("_$s10Foundation4DataV7subdata2in", "Data.subdata(in:)"),
        ("_$s10Foundation12DateIntervalV5start3end", "DateInterval(start:end:)"),
        ("_$s10Foundation9IndexPathVyS2icig", "an IndexPath subscript"),
        ("_$sSy10FoundationE7padding8toLength", "String.padding(toLength:withPad:startingAt:)"),
    ]
}
