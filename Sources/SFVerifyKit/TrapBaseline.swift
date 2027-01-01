import Foundation
import SFSIL

/// The committed list of functions that may trap, for `swiftformal check --gate --no-new-traps`: module → function →
/// the places it may trap, each one a `TrapSurvey.Site.signature`. Neither has a line number, so editing above a
/// function changes nothing.
package struct TrapBaseline: Codable, Sendable, Equatable {
    static let format = 1

    private var format = Self.format
    package var modules: [String: [String: [String]]]

    package init(modules: [String: [String: [String]]] = [:]) {
        self.modules = modules
    }

    /// The baseline at `path`; nil when there is no file. A file that is not one is an error, never an empty baseline.
    package static func read(_ path: String) throws -> Self? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let baseline = try JSONDecoder().decode(Self.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard baseline.format == Self.format else {
            throw ScanUsageError("\(path) has trap baseline format \(baseline.format); this swiftformal reads \(Self.format)")
        }
        return baseline
    }

    /// Changes with the text of the file at `path`; "none" when there is no file.
    package static func digest(of path: String) -> String {
        (try? String(contentsOfFile: path, encoding: .utf8)).map(ProofDigest.hash) ?? "none"  // miss: no file yet
    }

    /// Sorted and pretty-printed, so that a change shows as a line diff.
    package func write(to path: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try (encoder.encode(self) + Data("\n".utf8)).write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    /// Replaces `module`'s entries with what `survey` found. A function logic did not check, or did not search for every
    /// trap, keeps the longer list: it is not known to be fixed.
    package mutating func record(_ survey: TrapSurvey, module: String) {
        let old = modules[module] ?? [:]
        var new = survey.trapping.mapValues { $0.sites.map(\.signature).sorted() }
        for (name, places) in old where survey.unchecked[name] != nil || survey.trapping[name]?.notListed == true {
            if places.count > new[name]?.count ?? 0 { new[name] = places }
        }
        modules[module] = new.isEmpty ? nil : new
    }
}

/// Which functions had every place they may trap listed (`VerifyOptions.trapSearch`).
package final class TrapSiteSearch: @unchecked Sendable {
    private let lock = NSLock()
    private var symbols: Set<String> = []

    package init() {
        // Empty until the scan lists traps.
    }

    func finished(_ symbol: String) {
        lock.withLock { _ = symbols.insert(symbol) }
    }

    func isComplete(_ symbol: String) -> Bool {
        lock.withLock { symbols.contains(symbol) }
    }
}

/// What one scan says about the traps of the functions without a promise (the gate checks those with one itself).
package struct TrapSurvey: Sendable {
    package struct Site: Sendable {
        var location: SourceLocation?
        var text: String
        /// What a baseline keeps of the place: why it traps and the text of its line. A new line above it changes
        /// neither; editing the line itself makes it a new place.
        var signature: String
    }

    package struct Function: Sendable {
        var sites: [Site] = []
        /// Some place it may trap may be missing from `sites`: their number is then a lower bound.
        var notListed = false
    }

    /// By function name (`key`): functions that share one, such as two private helpers, are counted together.
    package var trapping: [String: Function] = [:]
    /// Functions logic did not check (unsupported, undecided, prover error), by name, and where the first one is.
    package var unchecked: [String: SourceLocation?] = [:]
    /// Every function read, and those with a promise that logic did not prove: neither is known to be fixed.
    private var seen: Set<String> = []
    private var promised: Set<String> = []

    package init(report: ScanReport, promises: [Promise], search: TrapSiteSearch) {
        var files: [String: [Substring]] = [:]
        func site(_ location: SourceLocation?, _ failure: String, _ text: String) -> Site {
            var line = ""
            if let location {
                let lines =
                    files[location.file]
                    ?? (try? String(contentsOfFile: location.file, encoding: .utf8))?  // miss: the failure alone is kept
                    .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) ?? []
                files[location.file] = lines
                if lines.indices.contains(location.line - 1) {
                    line = lines[location.line - 1].split(whereSeparator: \.isWhitespace).joined(separator: " ")
                }
            }
            return Site(location: location, text: text, signature: line.isEmpty ? failure : "\(failure) | \(line)")
        }
        for function in report.functions {
            let name = Self.key(function.name)
            seen.insert(name)
            guard !function.hasContract, function.origin == nil, !promises.contains(where: { BuildCheck.covers($0, function) })
            else {
                if function.status != .safe, function.status != .contractHolds { promised.insert(name) }
                continue
            }
            switch function.status {
            case .safe, .contractHolds: continue
            case .undecided, .unsupported, .internalError:
                if unchecked[name] == nil { unchecked[name] = function.location }
            case .mayTrap, .contractFails:
                let examples = [function.counterexample].compactMap(\.self) + (function.moreTraps ?? [])
                var entry = trapping[name] ?? Function()
                entry.sites += examples.map { example in
                    site(
                        BuildCheck.inSource(example.at) ?? function.location, example.failure,
                        "\(example.failure) when \(example.inputs.joined(separator: ", "))")
                }
                if examples.isEmpty { entry.sites.append(site(function.location, "traps", "traps")) }
                entry.notListed = entry.notListed || !search.isComplete(function.symbol)
                trapping[name] = entry
            }
        }
    }

    private static func places(_ count: Int) -> String { "\(count) \(count == 1 ? "place" : "places")" }

    /// The name a baseline uses: the function's, without the ordinal of a local function (`inner #2` → `inner`), which
    /// moves when another one is declared above it.
    package static func key(_ name: String) -> String {
        name.replacingOccurrences(of: #" #\d+"#, with: "", options: .regularExpression)
    }

    /// Compares with `baseline` (the module's entries). A function that may trap in a place it does not list is an
    /// error; with `recording` (the baseline is being written) it is a note.
    package func compare(to baseline: [String: [String]], module: String, recording: Bool = false) -> TrapComparison {
        var result = TrapComparison()
        addNew(to: &result, baseline: baseline, recording: recording)
        addFixed(to: &result, baseline: baseline, module: module, recording: recording)
        let trapping = self.trapping.count
        result.summary =
            "\(trapping) \(trapping == 1 ? "function" : "functions") without a promise may trap, "
            + "\(result.new) new, \(result.fixed) fixed, \(unchecked.count) not checked"
        if !unchecked.isEmpty {
            result.notes.append(
                "gate: \(module): \(unchecked.count) without a promise not checked (unsupported or undecided): "
                    + "a new trap in them is not seen")
        }
        let notListed = self.trapping.values.filter(\.notListed).count
        if notListed > 0 {
            result.notes.append(
                "gate: \(module): \(notListed) that may trap not searched for every place: a new trap in them may not be seen")
        }
        return result
    }

    private func addNew(to result: inout TrapComparison, baseline: [String: [String]], recording: Bool) {
        for (name, function) in trapping.sorted(by: { $0.key < $1.key }) {
            let allowed = baseline[name] ?? []
            var left = Self.multiset(allowed)
            let unlisted = function.sites.filter { !Self.take($0.signature, from: &left) }
            // Which places a partial search finds may differ from what the baseline lists: only their number tells.
            guard function.notListed ? function.sites.count > allowed.count : !unlisted.isEmpty else { continue }
            result.new += 1
            let what =
                allowed.isEmpty
                ? "\(name) may trap, and the trap baseline does not list it"
                : "\(name) may trap in a place the trap baseline does not list"
            let first = unlisted[0]
            result.add(first.location, recording ? .note : .error, "\(what): \(first.text)")
            for site in unlisted.dropFirst() { result.add(site.location, .note, "\(name) also \(site.text)") }
        }
    }

    private func addFixed(to result: inout TrapComparison, baseline: [String: [String]], module: String, recording: Bool) {
        for (name, allowed) in baseline.sorted(by: { $0.key < $1.key }) {
            let sites = trapping[name]?.sites ?? []
            var found = Self.multiset(sites.map(\.signature))
            let gone = allowed.filter { !Self.take($0, from: &found) }
            guard !gone.isEmpty else { continue }
            if unchecked[name] != nil || trapping[name]?.notListed == true {
                if sites.count < allowed.count {
                    result.notes.append(
                        "gate: \(module): \(name): the trap baseline lists \(Self.places(allowed.count)), and logic could "
                            + "not check all of it; the entry is kept")
                }
                continue
            }
            if promised.contains(name) {
                result.notes.append(
                    "gate: \(module): \(name): has a promise now, which the gate checks itself; "
                        + "--update-trap-baseline drops the entry")
                continue
            }
            result.fixed += 1
            let now =
                !seen.contains(name)
                ? "\(name) is not there any more"
                : sites.isEmpty ? "logic finds no trap in \(name) now" : "\(name) no longer has: \(gone.joined(separator: "; "))"
            result.add(
                sites.first?.location, .note,
                "fixed: \(now)" + (recording ? "" : "; drop it from the baseline with --update-trap-baseline"))
        }
    }

    private static func multiset(_ signatures: [String]) -> [String: Int] {
        signatures.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    /// Removes one `signature` from `left`; false when there is none.
    private static func take(_ signature: String, from left: inout [String: Int]) -> Bool {
        guard let count = left[signature], count > 0 else { return false }
        left[signature] = count - 1
        return true
    }
}

/// The verdict of one module against the trap baseline.
package struct TrapComparison: Sendable {
    /// Diagnostics in the compiler's format; an error fails the gate.
    package var findings: [Diagnostic] = []
    /// What could not be checked, for the gate's own messages.
    package var notes: [String] = []
    package var new = 0
    package var fixed = 0
    package var summary = ""
    package var passed: Bool { !findings.contains { $0.severity == .error } }

    fileprivate mutating func add(_ location: SourceLocation?, _ severity: CompilerDiagnostic.Severity, _ message: String) {
        findings.append(
            CompilerDiagnostic.diagnostic(location, severity, message, tag: "[SwiftFormal]", fallback: "swiftformal"))
    }
}
