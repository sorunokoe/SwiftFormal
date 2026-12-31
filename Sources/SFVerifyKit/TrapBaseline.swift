import Foundation
import SFSIL

/// The committed list of functions that may trap, for `swiftformal check --gate --no-new-traps`: module → function →
/// how many places it may trap. Functions are keyed by name, never by line, so editing above one changes nothing.
package struct TrapBaseline: Codable, Sendable, Equatable {
    static let format = 1

    private var format = Self.format
    package var modules: [String: [String: Int]]

    package init(modules: [String: [String: Int]] = [:]) {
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
    /// trap, keeps the larger count: it is not known to be fixed.
    package mutating func record(_ survey: TrapSurvey, module: String) {
        let old = modules[module] ?? [:]
        var new = survey.trapping.mapValues(\.count)
        for (name, count) in old where survey.unchecked[name] != nil || survey.trapping[name]?.notListed == true {
            new[name] = max(count, new[name] ?? 0)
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
    }

    package struct Function: Sendable {
        package var count = 0
        var sites: [Site] = []
        /// Some place it may trap may be missing from `sites`: `count` is then a lower bound.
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
                entry.count += max(1, examples.count)
                entry.sites += examples.map { example in
                    Site(
                        location: BuildCheck.inSource(example.at) ?? function.location,
                        text: "\(example.failure) when \(example.inputs.joined(separator: ", "))")
                }
                if examples.isEmpty { entry.sites.append(Site(location: function.location, text: "traps")) }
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

    /// Compares with `baseline` (the module's entries). A function that may trap in more places than it allows is an
    /// error; with `recording` (the baseline is being written) it is a note.
    package func compare(to baseline: [String: Int], module: String, recording: Bool = false) -> TrapComparison {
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

    private func addNew(to result: inout TrapComparison, baseline: [String: Int], recording: Bool) {
        for (name, function) in trapping.sorted(by: { $0.key < $1.key }) {
            let allowed = baseline[name] ?? 0
            guard function.count > allowed else { continue }
            result.new += 1
            let what =
                allowed == 0
                ? "\(name) may trap, and the trap baseline does not list it"
                : "\(name) may trap in \(Self.places(function.count)), and the trap baseline allows \(allowed)"
            let first = function.sites[0]
            result.add(first.location, recording ? .note : .error, "\(what): \(first.text)")
            for site in function.sites.dropFirst() { result.add(site.location, .note, "\(name) also \(site.text)") }
        }
    }

    private func addFixed(to result: inout TrapComparison, baseline: [String: Int], module: String, recording: Bool) {
        for (name, allowed) in baseline.sorted(by: { $0.key < $1.key }) {
            let function = trapping[name]
            let count = function?.count ?? 0
            guard count < allowed else { continue }
            if unchecked[name] != nil || function?.notListed == true {
                result.notes.append(
                    "gate: \(module): \(name): the trap baseline allows \(allowed), and logic could not check all of it; "
                        + "the entry is kept")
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
                : count == 0 ? "logic finds no trap in \(name) now" : "\(name) may trap in \(Self.places(count)) now"
            result.add(
                function?.sites.first?.location, .note,
                "fixed: \(now); the trap baseline allows \(allowed)"
                    + (recording ? "" : "; lower it with --update-trap-baseline"))
        }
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
