import Foundation
import SFVerifyKit

/// The options of one `swiftformal check --gate` run, and what follows from them.
struct GateRequest {
    var package = FileManager.default.currentDirectoryPath
    var packageGiven = false
    var targets: [String] = []
    var strict = false
    var budget = 300_000
    var proofCache: String?
    var noProofCache = false
    var tests: [String] = []
    var force = false
    var opaqueCalls = true
    var buildLog: String?
    var scratchPath: String?
    var cacheDirectory: String?
    var noNewTraps = false
    var trapBaseline: String?
    var updateTraps = false
    /// The trap baseline of a --no-new-traps run (`openTraps`).
    var traps: TrapRun?
    var workspace: String?
    /// The packages of a --workspace run.
    var workspacePackages: [String] = []

    init(_ arguments: [String]) {
        var args = arguments
        func value(_ flag: String) -> String {
            guard !args.isEmpty else { fail("\(flag) needs a value") }
            return args.removeFirst()
        }
        while !args.isEmpty {
            let a = args.removeFirst()
            if a == "-h" || a == "--help" {
                print(gateUsage)
                exit(0)
            }
            if a == "--gate" || setSwitch(a) { continue }
            guard a.hasPrefix("-") else { fail("unexpected argument \(a)\n\n\(gateUsage)") }
            set(a, value(a))
        }
        validate()
        package = URL(fileURLWithPath: package).standardizedFileURL.path
    }

    /// An option without a value; false when `flag` is not one.
    private mutating func setSwitch(_ flag: String) -> Bool {
        switch flag {
        case "--strict": strict = true
        case "--force": force = true
        case "--no-proof-cache": noProofCache = true
        case "--no-opaque-calls": opaqueCalls = false
        case "--no-new-traps": noNewTraps = true
        case "--update-trap-baseline": updateTraps = true
        default: return false
        }
        return true
    }

    /// Options that exclude or need each other.
    private func validate() {
        if workspace != nil, packageGiven || !targets.isEmpty || buildLog != nil || trapBaseline != nil {
            fail("--workspace does not apply with --package, --target, --build-log or --trap-baseline")
        }
        if noProofCache, proofCache != nil { fail("--proof-cache and --no-proof-cache exclude each other") }
        if buildLog != nil, targets.count != 1 { fail("--build-log needs exactly one --target") }
        if buildLog == nil, scratchPath != nil || cacheDirectory != nil { fail("--scratch-path and --cache-dir need --build-log") }
        if !noNewTraps, trapBaseline != nil || updateTraps { fail("--trap-baseline and --update-trap-baseline need --no-new-traps") }
    }

    /// An option with a value; any other option of `check` is a usage error here, not silently ignored.
    private mutating func set(_ flag: String, _ value: @autoclosure () -> String) {
        let paths: [String: WritableKeyPath<Self, String?>] = [
            "--build-log": \.buildLog, "--scratch-path": \.scratchPath, "--cache-dir": \.cacheDirectory,
            "--proof-cache": \.proofCache, "--trap-baseline": \.trapBaseline, "--workspace": \.workspace,
        ]
        if let path = paths[flag] {
            self[keyPath: path] = value()
            return
        }
        switch flag {
        case "--package": (package, packageGiven) = (value(), true)
        case "--target": targets.append(value())
        case "--tests": tests.append(URL(fileURLWithPath: value()).standardizedFileURL.path)
        case "--budget":
            guard let n = Int(value()), n > 0 else { fail("--budget needs a number") }
            budget = n
        default:
            fail("\(flag) does not apply with --gate (the gate proves @Verify promises and runs no walks)\n\n\(gateUsage)")
        }
    }

    /// The proof cache of this run: given, the package's own, or none with --no-proof-cache.
    var cache: ScanProofCache? {
        noProofCache ? nil : ScanProofCache(directory: proofCache ?? ScanProofCache.directory(package: package))
    }

    /// Where the stamps of passing targets are kept (`VerifyStampCheck`): next to the proof cache; none with
    /// --no-proof-cache, and none with --build-log (a log is not a build whose inputs the stamp can hash).
    var stamps: String? {
        noProofCache || buildLog != nil
            ? nil : URL(fileURLWithPath: proofCache ?? ScanProofCache.directory(package: package)).standardizedFileURL.path + "/verify-v1"
    }

    /// The flags that change what a check prints.
    var settings: String {
        "strict=\(strict) budget=\(budget)\(opaqueCalls ? "" : " no-opaque-calls")"
            + (traps.map { " no-new-traps baseline=\($0.digest)" } ?? "")
            + (tests.isEmpty ? "" : " tests=\(BuildCheck.fingerprint(of: testFiles, salt: tests.joined(separator: ",")))")
    }

    /// The Swift files under the --tests folders; with --workspace, only those in this package's folder, so that a walk
    /// never counts for a function of another package.
    var testFiles: [String] {
        let files = tests.flatMap { folder -> [String] in
            let names = FileManager.default.enumerator(atPath: folder)?.compactMap { $0 as? String } ?? []
            return names.filter { $0.hasSuffix(".swift") && !$0.contains(".build/") }.map { folder + "/" + $0 }
        }.sorted()
        guard !workspacePackages.isEmpty else { return files }
        return files.filter { Workspace.owner(of: $0, among: workspacePackages) == package }
    }

    /// The walks of the --tests sources, or `nil` without --tests.
    var walks: [WalkCheck]? { tests.isEmpty ? nil : Check.findWalks(in: testFiles) }

    /// The targets to check: the named ones, or every target under the package with a promise; with --no-new-traps,
    /// every target of the manifest with code too.
    func found() throws -> [BuildCheck.Target] {
        if workspace != nil { return try PackageManifest.read(root: package).gateTargets(root: package, everyTarget: noNewTraps) }
        guard targets.isEmpty else {
            return targets.map { name in
                BuildCheck.target(named: name, under: package) ?? BuildCheck.Target(name: name, directory: "", files: [])
            }
        }
        let promised = BuildCheck.targets(under: package)
        guard noNewTraps else { return promised }
        let code = try PackageManifest.read(root: package).sourceTargets(root: package)
        return (code + promised.filter { target in !code.contains { $0.name == target.name } }).sorted { $0.name < $1.name }
    }

    /// Reads the trap baseline of a --no-new-traps run; false (after saying why) when the file is not one.
    mutating func openTraps() -> Bool {
        guard noNewTraps else { return true }
        traps = TrapRun(path: trapBaseline ?? package + "/swiftformal-traps.json", recording: updateTraps)
        return traps != nil
    }

    /// Writes or checks the trap baseline after `targets` were checked; false fails the gate.
    func finishTraps(_ targets: [String]) -> Bool {
        traps?.finish(targets: targets, everyTarget: self.targets.isEmpty && buildLog == nil) ?? true
    }

    /// The scratch path of --build-log: given, or `<package>/.build` when --package was given, or a folder given as
    /// the log, or the log's own folder.
    var logScratch: String {
        if let scratchPath { return scratchPath }
        if packageGiven { return package + "/.build" }
        guard let buildLog else { return "." }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: buildLog, isDirectory: &isDirectory) && isDirectory.boolValue
            ? buildLog : URL(fileURLWithPath: buildLog).deletingLastPathComponent().path
    }
}
