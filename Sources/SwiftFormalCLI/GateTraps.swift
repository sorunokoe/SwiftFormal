import Foundation
import SFVerifyKit

/// The trap baseline of a `--no-new-traps` run: read once at the start, so that stamps are keyed by what was read, and
/// written at the end with --update-trap-baseline.
final class TrapRun {
    let path: String
    /// --update-trap-baseline: new traps are recorded, not errors.
    let recording: Bool
    /// Changes with the file's text: part of the stamp, so that a passing stamp never hides a changed baseline.
    let digest: String
    private let old: TrapBaseline
    private var new: TrapBaseline
    private var recorded: Set<String> = []

    /// Reads the baseline; prints why and returns nil when the file is not one.
    init?(path: String, recording: Bool) {
        digest = TrapBaseline.digest(of: path)
        do {
            old = try TrapBaseline.read(path) ?? TrapBaseline()
        } catch {
            print("swiftformal: error: [SwiftFormal] could not read the trap baseline \(path): \(error)")
            return nil
        }
        (self.path, self.recording, new) = (path, recording, old)
        if digest == "none", !recording {
            note("gate: no trap baseline at \(path): every trap is new (write one with --update-trap-baseline)")
        }
    }

    /// The verdict of the target `module` against the baseline.
    func compare(_ report: ScanReport, module: String, promises: [Promise], search: TrapSiteSearch) -> TrapComparison {
        let survey = TrapSurvey(report: report, promises: promises, search: search)
        recorded.insert(module)
        new.record(survey, module: module)
        return survey.compare(to: old.modules[module] ?? [:], module: module, recording: recording)
    }

    /// Reports the baseline's modules that are no target any more (`everyTarget`: none was left out by --target), and
    /// writes the baseline when recording. False when it should have been written and was not.
    func finish(targets: [String], everyTarget: Bool) -> Bool {
        if everyTarget {
            for module in old.modules.keys.sorted() where !targets.contains(module) {
                note("gate: the trap baseline lists \(module), which is not a target with code\(recording ? ": dropped" : "")")
                new.modules[module] = nil
            }
        }
        guard recording else { return true }
        guard recorded.isSuperset(of: targets) else {
            print("swiftformal: error: [SwiftFormal] the trap baseline is not written: not every target was checked")
            return false
        }
        do {
            try new.write(to: path)
        } catch {
            print("swiftformal: error: [SwiftFormal] could not write the trap baseline \(path): \(error)")
            return false
        }
        note("gate: wrote the trap baseline \(path)")
        return true
    }
}
