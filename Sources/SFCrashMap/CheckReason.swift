/// Why a check stops the program, and whether a caller of the standard library can cause it.
struct CheckReason: Hashable {
    /// The compiler's words for the check, or what the crash map knows about the call.
    let text: String
    /// In a private standard library function, whose names start with `_`.
    let inPrivate: Bool

    /// `known` is the reason of a call; a `brk` has its reason in its frames. `inUserCode` says a line of yours is in
    /// the check, so a function of yours named `_name` is not taken for the standard library's.
    init(_ known: String?, frames: [Frame], inUserCode: Bool) {
        let prefix = "Swift runtime failure: "
        let failure = frames.first { $0.name.hasPrefix(prefix) }.map { String($0.name.dropFirst(prefix.count)) }
        text = known ?? failure ?? "runtime check"
        inPrivate = !inUserCode && CrashMap.plainName(frames.last?.name ?? "").hasPrefix("_")
    }

    /// A check of the standard library's own work: what a function checks beyond its arguments, a collection
    /// disagreeing with itself, or the size of memory it allocates. A program runs out of memory before these fail.
    func isLibraryBookkeeping(via: String?) -> Bool {
        if let via, let preconditions = Self.preconditions[via] { return !preconditions.contains(where: text.hasPrefix) }
        if Self.bookkeeping.contains(where: text.contains) || Self.bookkeepingStarts.contains(where: text.hasPrefix) {
            return true
        }
        if text == "tail-allocated array size overflow" || text == "Never can't be initialized" { return true }
        // Private functions compute sizes and counts; their other checks, such as a duplicate dictionary key, are listed.
        guard inPrivate else { return false }
        return text == "arithmetic overflow" || text == "runtime check" || text.hasPrefix("Unexpectedly found nil")
    }

    private static let bookkeeping = ["invalid Collection", "count differed", "more than it", "underestimatedCount"]
    private static let bookkeepingStarts = ["Insufficient space allocated", "Hash table"]

    /// What a caller can get wrong in a standard library function: the checks of its arguments, by the start of their
    /// message. Any other check left in the copy of one of these guards the function's own work, such as a sort's
    /// indices. An empty list means it returns for every argument.
    private static let preconditions: [String: [String]] = {
        let negativeDrop = ["Can't drop a negative number"]
        var preconditions = [
            "Collection.dropFirst(_:)": negativeDrop, "Sequence.dropFirst(_:)": negativeDrop,
            "Collection.dropLast(_:)": negativeDrop, "Sequence.dropLast(_:)": negativeDrop,
            "Collection.prefix(_:)": ["Can't take a prefix"], "Sequence.prefix(_:)": ["Can't take a prefix"],
            "Collection.suffix(_:)": ["Can't take a suffix"], "Sequence.suffix(_:)": ["Can't take a suffix"],
            "RangeReplaceableCollection.removeFirst(_:)": ["Number of elements to remove", "Can't remove more items"],
            "Collection.split(maxSplits:omittingEmptySubsequences:whereSeparator:)": ["Must take zero or more splits"],
            "Collection<>.split(separator:maxSplits:omittingEmptySubsequences:)": ["Must take zero or more splits"],
            "Dictionary.init(dictionaryLiteral:)": ["Dictionary literal contains duplicate keys", "a dictionary literal"],
        ]
        let total = [
            "MutableCollection<>.sort(by:)", "closure #1 in MutableCollection<>.sort(by:)",
            "MutableCollection<>.shuffle<A>(using:)", "Sequence.reversed()", "Collection.map<A, B>(_:)",
            "Sequence.map<A, B>(_:)", "Array.append<A>(contentsOf:)", "_copyCollectionToContiguousArray<A>(_:)",
            "Sequence._copySequenceContents(initializing:)", "Data.init<A>(_:)", "Collection.first.getter",
            "Collection<>.firstIndex(of:)", "Collection<>.popFirst()", "Slice.withContiguousStorageIfAvailable<A>(_:)",
            "String.UnicodeScalarView.distance(from:to:)", "FlattenSequence<>.distance(from:to:)",
            "_parseInteger<A, B>(ascii:radix:)", "Dictionary.init<A, B>(grouping:by:)", "Dictionary.compactMapValues<A>(_:)",
            "_NativeDictionary.filter<A>(_:)", "Sequence<>.max()", "Sequence<>.min()", "Set.init(_nonEmptyArrayLiteral:)",
            "_NativeSet.intersection(_:)", "_NativeSet.subtracting<A>(_:)", "Set._subtract<A>(_:)",
            "Set.formSymmetricDifference(_:)", "Set.formUnion<A>(_:)", "Set.isDisjoint(with:)", "Set.isSubset(of:)",
        ]
        for name in total { preconditions[name] = [] }
        return preconditions
    }()
}
