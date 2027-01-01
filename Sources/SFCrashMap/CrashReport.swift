/// One place in the user's sources that can stop the program.
package struct CrashSpot: Codable, Hashable, Comparable, Sendable {
    /// Relative to the source root.
    package var file: String
    package var line: Int
    package var function: String
    /// The compiler's words for the check, or what the crash map knows about the call.
    package var reason: String
    /// The function called at this line that holds the check, when it is not in the line itself.
    package var via: String?

    package init(file: String, line: Int, function: String, reason: String, via: String? = nil) {
        self.file = file
        self.line = line
        self.function = function
        self.reason = reason
        self.via = via
    }

    /// By file, line, function, reason and callee.
    package static func < (a: Self, b: Self) -> Bool {
        (a.file, a.line, a.function, a.reason, a.via ?? "") < (b.file, b.line, b.function, b.reason, b.via ?? "")
    }
}

/// A binary or target the crash map did not read, so its checks are not listed.
package struct UnreadImage: Codable, Hashable, Sendable {
    package var name: String
    package var reason: String

    package init(name: String, reason: String) {
        self.name = name
        self.reason = reason
    }
}

/// What one run of the crash map read and found. A list, not a proof: no spot does not mean no crash.
package struct CrashReport: Codable, Sendable {
    package var schemaVersion = 1
    package var spots: [CrashSpot] = []
    /// With a baseline: the spots of the groups that grew. Which spot of such a group is the new one cannot be told.
    package var newSpots: [CrashSpot]?
    /// Functions with a line under the source root. None means the source root or the debug files are wrong.
    package var functionsFromSources = 0
    /// Crash checks in code outside the source root: dependencies.
    package var checksOutsideSources = 0
    /// Crash checks in library code copied into the program that no line under the source root was found calling.
    package var checksNotTraced = 0
    /// Checks of the standard library's own bookkeeping, left out unless asked for.
    package var hiddenLibraryChecks = 0
    package var images: [String] = []
    /// Images that were not read, and why.
    package var skipped: [UnreadImage] = []
}
