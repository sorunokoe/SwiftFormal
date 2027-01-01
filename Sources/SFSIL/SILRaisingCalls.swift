// Apple APIs that raise an Objective-C exception or trap for some arguments or states. Scan has no body for them, so it
// refuses the function instead of assuming that they return (`SILRunCalls.swift`, `SILFoundationValues.swift`).
// The lists hold the known ones, not every such API: any other call stays an assumption the report lists.

enum RaisingCalls {
    /// Ends every refusal; `Verifier.category(of:)` reads it.
    static let note = "Scan does not assume it returns"

    /// Classes whose members take indexes, ranges, lengths or numbers and raise outside them, or raise in some states.
    /// Of these only getters and `returning` methods are assumed.
    private static let strictClasses: Set<String> = [
        "NSArray", "NSMutableArray", "NSString", "NSMutableString", "NSData", "NSMutableData", "NSAttributedString",
        "NSMutableAttributedString", "NSOrderedSet", "NSMutableOrderedSet", "NSIndexSet", "NSMutableIndexSet",
        "NSPointerArray", "NSDecimalNumber", "FileHandle", "Process",
    ]

    private static let returning: Set<String> = [
        "isEqual", "hasPrefix", "hasSuffix", "contains", "localizedStandardContains", "localizedCaseInsensitiveContains",
        "caseInsensitiveCompare", "localizedCompare", "localizedStandardCompare", "localizedCaseInsensitiveCompare",
        "lowercased", "uppercased", "trimmingCharacters", "appendingPathComponent", "appendingPathExtension",
        "removeAllObjects",
    ]

    /// Raising members by class: a getter or method by name, a setter as `name!setter`.
    private static let raising: [String: Set<String>] = [
        "NSObject": [
            "value", "setValue", "setValuesForKeys", "mutableArrayValue", "mutableSetValue", "mutableOrderedSetValue",
            "dictionaryWithValues", "perform", "copy", "mutableCopy", "removeObserver",
        ],
        "NSException": ["raise"],
        "FileHandle": ["availableData", "offsetInFile"],
        "Process": ["terminationStatus", "terminationReason"],
        "Thread": ["start"],
        "NSLayoutConstraint": ["isActive!setter"],
        "UIViewController": ["performSegue"],
        "NSViewController": ["performSegue"],
        "UIStoryboard": ["instantiateViewController"],
        "NSStoryboard": ["instantiateController"],
        "UINavigationController": ["pushViewController"],
        "UIPickerView": ["selectRow"],
        "UITableView": ["dequeueReusableCell", "scrollToRow"],
        "UICollectionView": ["dequeueReusableCell", "dequeueReusableSupplementaryView", "scrollToItem"],
        "AVCaptureSession": ["addInput", "addOutput"],
    ]

    /// Why the Objective-C call `target` (`foreign:Owner.member!getter.foreign : …`) is not assumed to return, or nil.
    static func refusal(objectiveC target: String) -> String? {
        guard target.hasPrefix(ForeignCall.prefix) else { return nil }
        let owner = ForeignCall.owner(target)
        let reference = target.dropFirst(ForeignCall.prefix.count).prefix { $0 != " " }
        guard let dot = reference.firstIndex(of: "."), let bang = reference[dot...].firstIndex(of: "!") else { return nil }
        let name = String(reference[reference.index(after: dot)..<bang])
        let isSetter = reference[bang...].hasPrefix("!setter")
        let isGetter = reference[bang...].hasPrefix("!getter")
        let listed = raising[owner]?.contains(isSetter ? name + "!setter" : name) == true
        let strict = strictClasses.contains(owner) && !isGetter && (isSetter || !returning.contains(name))
        guard listed || strict else { return nil }
        return "`\(owner).\(ForeignCall.memberLabel(target))` can raise an exception or trap for some arguments or states: \(note)"
    }

    /// Why a call without a body on a Foundation value type (`OpaqueValues`) is not assumed to return, or nil.
    static func refusal(foundation symbol: String, label: String) -> String? {
        // `Decimal(_: Double)` traps for ±infinity.
        if symbol == "$sSo9NSDecimala10FoundationEyABSdcfC" {
            return "`Decimal.init(_:)` of a Double traps for an infinite value: \(note)"
        }
        // These `URLComponents` setters trap for a negative port or characters their component does not allow.
        let parts = label.split(separator: ".")
        guard parts.count == 3, parts[0] == "URLComponents", parts[2] == "setter" || parts[2] == "modify",
            ["port", "scheme", "encodedHost"].contains(parts[1]) || parts[1].hasPrefix("percentEncoded")
        else { return nil }
        return "`\(label)` traps for some values: \(note)"
    }
}
