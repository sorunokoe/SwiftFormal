import Foundation
import Testing

@testable import SFVerifyKit

/// `swiftformal check --gate --no-new-traps`: the functions without a promise, against a committed baseline of those
/// that may trap.
@Suite struct TrapBaselineTests {
    /// Traps in `ratio`, two in `mixed` (one behind an array read, which logic only summarizes), none that logic can
    /// see in `halve`, and one function logic cannot read.
    private static let source = """
        public func ratio(_ a: Int, _ b: UInt) -> Int { a / Int(bitPattern: b | 1) + 1 }
        public func mixed(_ a: [Int], _ x: Int) -> Int {
            let head = a[0]
            return 100 / x &+ head
        }
        public func halve(_ x: Int) -> Int { x / 2 }
        public func doubled<T: AdditiveArithmetic>(_ x: T) -> T { x + x }
        """

    private static func survey(_ source: String, promisedLine: Int? = nil) throws -> (survey: TrapSurvey, report: ScanReport) {
        let directory = NSTemporaryDirectory() + "sfv-traps-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let file = directory + "/App.swift"
        try source.write(toFile: file, atomically: true, encoding: .utf8)
        let search = TrapSiteSearch()
        var options = VerifyOptions()
        options.configurations = [.debug]
        options.trapSearch = search
        options.moreTraps = 16
        let report = try SFVerify.run(CompileOptions(files: [file], moduleName: "App"), options)
        let promises = promisedLine.map { line in
            [Promise(file: file, firstLine: line, declarationLine: line, name: "f", kind: .verify, walk: nil)]
        }
        return (TrapSurvey(report: report, promises: promises ?? [], search: search), report)
    }

    @Test func aFunctionThatGotAPromiseIsNotCalledFixed() throws {
        let (survey, _) = try Self.survey(Self.source, promisedLine: 7)  // `doubled`, which logic cannot read
        let result = survey.compare(to: ["doubled<A>(_:)": ["traps"], "gone()": ["traps"]], module: "App")
        #expect(result.fixed == 1)
        #expect(result.findings.contains { $0.text.contains("fixed: gone() is not there any more") })
        #expect(!result.findings.contains { $0.text.contains("fixed: doubled") })
        #expect(result.notes.contains { $0.contains("doubled<A>(_:): has a promise now") })
    }

    @Test func aNewTrapFailsWithItsPlaceAndAFixedOneIsReported() throws {
        let (first, _) = try Self.survey(Self.source)
        let fresh = first.compare(to: [:], module: "App")
        #expect(!fresh.passed)
        let errors = fresh.findings.filter { $0.severity == .error }.map(\.text)
        #expect(errors.contains { $0.range(of: #"App\.swift:\d+:\d+: error: \[SwiftFormal\] mixed"#, options: .regularExpression) != nil })
        // Every site is listed, also behind a call logic only summarizes.
        #expect(first.trapping["mixed(_:_:)"]?.sites.count == 2)

        var baseline = TrapBaseline()
        baseline.record(first, module: "App")
        #expect(baseline.modules["App"]?["mixed(_:_:)"]?.contains("traps: Index out of range | let head = a[0]") == true)
        #expect(baseline.modules["App"]?["mixed(_:_:)"]?.count == 2)
        #expect(first.compare(to: baseline.modules["App"] ?? [:], module: "App").passed)

        let (fixed, _) = try Self.survey(Self.source.replacingOccurrences(of: "100 / x &+ head", with: "100 &+ x &+ head"))
        let result = fixed.compare(to: baseline.modules["App"] ?? [:], module: "App")
        #expect(result.passed)
        #expect(result.fixed == 1)
        #expect(result.findings.contains { $0.severity == .note && $0.text.contains("fixed: mixed(_:_:)") })

        let (worse, _) = try Self.survey(Self.source.replacingOccurrences(of: "{ x / 2 }", with: "{ 2 / x }"))
        let failed = worse.compare(to: baseline.modules["App"] ?? [:], module: "App")
        #expect(!failed.passed)
        #expect(failed.new == 1)
    }

    @Test func aSwappedTrapFailsAndAMovedOneDoesNot() throws {
        let (first, _) = try Self.survey(Self.source)
        var baseline = TrapBaseline()
        baseline.record(first, module: "App")

        let (moved, _) = try Self.survey("// a new line above\n\n" + Self.source)
        #expect(moved.compare(to: baseline.modules["App"] ?? [:], module: "App").passed)

        // As many places as before, but one of them is another one.
        let (swapped, _) = try Self.survey(Self.source.replacingOccurrences(of: "let head = a[0]", with: "let head = a.first!"))
        let result = swapped.compare(to: baseline.modules["App"] ?? [:], module: "App")
        #expect(!result.passed)
        #expect(result.new == 1)
        #expect(result.fixed == 1)
        #expect(result.findings.contains { $0.severity == .error && $0.text.contains("nil") })
    }

    @Test func aFunctionLogicCannotReadIsNeverCalledSafe() throws {
        let (survey, _) = try Self.survey(Self.source)
        let name = "doubled<A>(_:)"
        #expect(survey.unchecked[name] != nil)
        let result = survey.compare(to: [name: ["traps"]], module: "App")
        #expect(result.fixed == 0)
        #expect(result.notes.contains { $0.contains("not checked") && $0.contains("new trap") })
        #expect(!(result.notes + result.findings.map(\.text)).contains { $0.contains("safe") })
        // Writing the baseline keeps the entry of a function logic did not check.
        var baseline = TrapBaseline(modules: ["App": [name: ["traps"], "gone()": ["traps"]], "Other": ["f()": ["traps"]]])
        baseline.record(survey, module: "App")
        #expect(baseline.modules["App"]?[name] == ["traps"])
        #expect(baseline.modules["App"]?["gone()"] == nil)
        #expect(baseline.modules["Other"] == ["f()": ["traps"]])
    }

    @Test func theFileKeysByNameNotByLineAndAWrongOneIsAnError() throws {
        let path = NSTemporaryDirectory() + "sfv-traps-\(UUID().uuidString).json"
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(try TrapBaseline.read(path) == nil)
        let baseline = TrapBaseline(modules: ["App": ["inner (_:) in outer(_:)": ["traps"]]])
        try baseline.write(to: path)
        #expect(try TrapBaseline.read(path) == baseline)
        #expect(TrapSurvey.key("inner #2 (_:) in outer(_:)") == "inner (_:) in outer(_:)")
        for wrong in ["{}", "not json", #"{"format":2,"modules":{}}"#] {
            try wrong.write(toFile: path, atomically: true, encoding: .utf8)
            #expect(throws: (any Error).self) { try TrapBaseline.read(path) }
        }
    }

    @Test func theManifestNamesTheSourceTargets() throws {
        let root = NSTemporaryDirectory() + "sfv-manifest-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        for file in ["Sources/A/a.swift", "Code/C/c.swift", "Code/C/Old/old.swift", "Tests/T/t.swift", "Sources/Empty/note.md"] {
            let path = root + "/" + file
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "".write(toFile: path, atomically: true, encoding: .utf8)
        }
        let dump = """
            {"targets": [
              {"name": "A", "type": "regular"}, {"name": "Empty", "type": "regular"}, {"name": "T", "type": "test"},
              {"name": "C", "type": "executable", "path": "Code/C", "exclude": ["Old"]}, {"name": "M", "type": "macro"}
            ]}
            """
        let targets = try PackageManifest.decode(Data(dump.utf8)).sourceTargets(root: root)
        #expect(targets.map(\.name) == ["A", "C"])
        #expect(targets.last?.files == [root + "/Code/C/c.swift"])
    }
}
