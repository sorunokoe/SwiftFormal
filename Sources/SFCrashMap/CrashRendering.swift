import Foundation

/// The report in the formats the command writes.
package enum CrashRendering {
    /// What the list does and does not say; printed under every text report.
    package static let limits =
        "A listed line stops the app only for some inputs, which the crash map does not look for. A line that is not "
        + "listed can still crash: inside Apple's frameworks, out of memory or stack, a deadlock or a data race."

    /// The text format: the spots to list (all of them, or with a baseline the new ones), a summary and the limits.
    package static func text(_ report: CrashReport, shown: [CrashSpot], baseline: Bool) -> String {
        var lines = table(shown)
        if !lines.isEmpty { lines.append("") }
        let places = Set(report.spots.map { "\($0.file):\($0.line)" }).count
        let found = "\(count(report.spots.count, "crash check")) on \(count(places, "line")) of your code"
        if baseline {
            lines.append(
                shown.isEmpty ? "Nothing new. \(found), all in the baseline." : "\(count(shown.count, "spot")) to look at. \(found).")
        } else {
            lines.append("\(found).")
        }
        lines.append(notes(report))
        lines += report.skipped.map { "Not read: \($0.name): \($0.reason)" }
        lines.append(limits)
        return lines.joined(separator: "\n")
    }

    /// The spots under a heading per file.
    private static func table(_ shown: [CrashSpot]) -> [String] {
        var lines: [String] = []
        var file = ""
        let width = shown.map { "\($0.line)".count }.max() ?? 0
        // One row per line of source and function called there, with every reason.
        let rows = Dictionary(grouping: shown) { Row(file: $0.file, line: $0.line, function: $0.function, via: $0.via ?? "") }
        var previous: Row?
        for (row, spots) in rows.sorted(by: { $0.key < $1.key }) {
            if row.file != file {
                file = row.file
                lines.append(lines.isEmpty ? file : "\n" + file)
            }
            let sameLine = previous.map { $0.file == row.file && $0.line == row.line && $0.function == row.function } ?? false
            let number = sameLine ? "" : "\(row.line)"
            let reasons = Set(spots.map(\.reason)).sorted().joined(separator: "; ")
            let via = row.via.isEmpty ? "" : " (in \(row.via))"
            let function = sameLine ? "" : " — \(row.function)"
            lines.append("  \(String(repeating: " ", count: width - number.count))\(number)  \(reasons)\(via)\(function)")
            previous = row
        }
        return lines
    }

    /// What was read, and what is not in the list.
    private static func notes(_ report: CrashReport) -> String {
        var notes = ["Read \(report.images.joined(separator: ", ")), \(count(report.functionsFromSources, "function")) of yours."]
        if report.checksOutsideSources > 0 {
            notes.append("Not listed: \(count(report.checksOutsideSources, "check")) in code outside your folder.")
        }
        if report.checksNotTraced > 0 {
            notes.append("\(count(report.checksNotTraced, "check")) in library code could not be traced to your lines.")
        }
        if report.hiddenLibraryChecks > 0 {
            notes.append("\(count(report.hiddenLibraryChecks, "standard library bookkeeping check")) hidden (--include-library-checks).")
        }
        return notes.joined(separator: " ")
    }

    private struct Row: Hashable, Comparable {
        var file: String
        var line: Int
        var function: String
        var via: String

        static func < (a: Self, b: Self) -> Bool { (a.file, a.line, a.function, a.via) < (b.file, b.line, b.function, b.via) }
    }

    /// `file:line:1: warning: …` lines, which Xcode shows at the line, after a warning for each image not read.
    package static func xcode(_ spots: [CrashSpot], unread: [UnreadImage], sourceRoot: String, isError: Bool) -> String {
        let left = unread.map { "warning: [swiftformal] not read: \($0.name): \($0.reason)" }
        let found = spots.map { "\(sourceRoot)/\($0.file):\($0.line):1: \(isError ? "error" : "warning"): [swiftformal] \(message($0))" }
        return (left + found).joined(separator: "\n")
    }

    /// GitHub Actions annotations, after a warning for each image not read. `prefix` is the source root relative to the
    /// repository, ending in `/`, or empty.
    package static func github(_ spots: [CrashSpot], unread: [UnreadImage], prefix: String, isError: Bool) -> String {
        let left = unread.map { "::warning title=swiftformal crashes::\(escape("Not read: \($0.name): \($0.reason)"))" }
        let found = spots.map { spot in
            let file = escape(prefix + spot.file).replacingOccurrences(of: ":", with: "%3A").replacingOccurrences(of: ",", with: "%2C")
            return "::\(isError ? "error" : "warning") file=\(file),line=\(spot.line),title=swiftformal crashes::\(escape(message(spot)))"
        }
        return (left + found).joined(separator: "\n")
    }

    private static func message(_ spot: CrashSpot) -> String { "can stop the app: \(spot.reason)\(via(spot)) in \(spot.function)" }

    private static func via(_ spot: CrashSpot) -> String { spot.via.map { " (in \($0))" } ?? "" }

    private static func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
    }
}
