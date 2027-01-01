import Foundation
import SFVerifyKit

let gateUsage = """
    swiftformal check --gate — the build-time check: prove every promise with logic, before the tests run.

    USAGE
      swiftformal check --gate [--package <dir>] [--target <name> …] [--strict] [--tests <dir> …] [--budget <n>] [--force]
                               [--no-proof-cache] [--no-opaque-calls]
      swiftformal check --gate --build-log <file> --target <name> [--package <dir>] [--scratch-path <dir>] [--strict]
                               [--no-opaque-calls]
      swiftformal check --gate --no-new-traps [--trap-baseline <file>] [--update-trap-baseline] [the options above]
      swiftformal check --gate --workspace <dir> [--no-new-traps] [--strict] [--tests <dir> …] [the other options]

    WHAT IT CHECKS
      Functions and computed properties marked `@Verify` (a contract is `#requires` / `#ensures` in the body), in every
      target under --package (found as Sources/<Target>/), or only the --target ones. Each target is built with
      SwiftPM in the package's own .build (the one `swift build` and `swift test` use) and proved for all inputs.
      A hand-written `f_requires` / `f_ensures` and a `// sf:verify` comment are not read: each is an error that says
      to write the contract in place with @Verify, #requires and #ensures.
      With --build-log, the target's compile command is read from the log of a build that already ran (an Xcode app
      target: `xcodebuild … | tee build.log`, or the folder of Xcode's activity logs); nothing is built, and every run
      checks again (no stamps).
      With --no-new-traps, every function without a promise is checked too, in every library and executable target of
      the manifest: one that may trap in more places than the trap baseline lists is an error. One that logic cannot
      check (unsupported, undecided) is counted and reported; a new trap in it is not seen.
      With --workspace, every SwiftPM package under <dir> is checked like --package, with its own .build and trap
      baseline (.build, checkouts and hidden folders are not searched). Targets are read from Package.swift. A walk
      under --tests counts only for the package whose folder it is in. A summary ends the run.

    OUTPUT  file:line:col diagnostics, which Xcode shows in the editor:
      error    a promise is broken, or the function may trap, for a concrete input (shown).
      warning  logic could not prove a `@Verify` function (unsupported, undecided). Only a test can check it now: the
               warning names the walk to call. With --strict, an error. With --tests, an error unless a `Prove`
               walk in those test sources is linked to the function (then a note names the walk).

    Every target is built on each run. One that passed before is not checked again while nothing the check read has
    changed: its files and build arguments with every module, header and macro they name, every file the compiler
    read, the local modules it links (theirs too), Package.swift and Package.resolved, the compiler and SDK,
    swiftformal itself, and the flags; its diagnostics are printed again. A target that is checked takes the answers
    checked before for the same code, contracts, callees, compiler and flags from the proof cache instead of proving
    them again. Both live in <package>/.build/swiftformal/proofs.

    OPTIONS
      --package <dir>       The SwiftPM package to check (default: the current directory).
      --target <name>       Check only this target; repeatable. With --build-log, exactly one.
      --build-log <file>    Read the target's compile command from this build log (or folder of activity logs).
      --scratch-path <dir>  With --build-log: the build folder of that build (default <package>/.build, or the log's
                            folder).
      --cache-dir <dir>     With --build-log: where the saved command is kept (default: the scratch path).
      --strict              Every promise must be proved by logic: warnings become errors. (Without --gate, --strict
                            makes a function that may trap fail the run; with it, the gate's warnings.)
      --tests <dir>         Test sources (a folder, searched for `Prove` walks); repeatable. A `@Verify` function that logic
                            cannot prove must have a walk linked to it, as `swiftformal check` links them, or the gate
                            fails. The gate does not run the walks: that the linked test runs and passes is for the tests.
      --budget <n>          Solver conflict budget per function (default 300000).
      --proof-cache <dir>   Keep checked answers in <dir> instead (trusted only when it and every directory above
                            it are writable by you or root alone).
      --no-proof-cache      Check every target and prove everything again; read and write no proof cache.
      --force               Check even the targets unchanged since they last passed.
      --no-opaque-calls     Refuse every call with no body (binary modules, Objective-C methods, `==` of Objective-C
                            objects) instead of assuming it returns any value without trapping.
      --no-new-traps        Also fail on a new trap in any function without a promise (see above). Fixed entries are
                            reported.
      --trap-baseline <file>  The trap baseline (default <package>/swiftformal-traps.json). Commit it.
      --update-trap-baseline  Write the trap baseline from this run instead of failing on new traps.
      --workspace <dir>     Check every SwiftPM package under <dir>. Not with --package, --target, --build-log or
                            --trap-baseline.
      The other options of `swiftformal check` (--scan, --at, --json, …) do not apply with --gate.

    XCODE  Add a Run Script build phase (with "User Script Sandboxing" off for it):
      /path/to/swiftformal check --gate --package "$SRCROOT/Packages"
    CI     Run the same command (for an app target: --build-log of the CI build), then `swiftformal check` for the walks.

    EXIT CODES  0 no errors · 1 an error above, or a target that could not be built · 2 usage error
                With --workspace: 1 an error above · 3 no error, but something could not be built or read
    """

/// Xcode gives a Run Script phase the build settings of an iOS build (`SDKROOT`, `ARCHS`, deployment targets …).
/// `swift build` would pick some of them up and build something else than the developer's `swift build`, so the
/// check runs with a plain environment: the same as in a terminal or on CI.
func dropXcodeBuildSettings() {
    let environment = ProcessInfo.processInfo.environment
    guard environment["XCODE_VERSION_ACTUAL"] != nil || environment["BUILT_PRODUCTS_DIR"] != nil else { return }
    let kept: Set = [
        "PATH", "HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "DEVELOPER_DIR", "TOOLCHAINS",
        "SWIFTFORMAL_WALK_LOG",
    ]
    for name in environment.keys where !kept.contains(name) { unsetenv(name) }
}

/// `swiftformal check --gate` (was `swiftformal verify`).
func runGate(_ arguments: [String]) -> Never {
    var request = GateRequest(arguments)
    dropXcodeBuildSettings()
    if let workspace = request.workspace { runWorkspaceGate(request, workspace: workspace) }
    if let buildLog = request.buildLog, let name = request.targets.first {
        guard request.openTraps() else { exit(1) }
        let outcome = gateFromLog(name, log: buildLog, request: request)
        exit(request.finishTraps([name]) && Workspace.exitCode([outcome]) == 0 ? 0 : 1)
    }
    guard FileManager.default.fileExists(atPath: request.package + "/Package.swift") else {
        fail("swiftformal: error: no Package.swift in \(request.package); pass --package <dir>, or --build-log for an app target")
    }
    guard request.openTraps() else { exit(1) }
    let found: [BuildCheck.Target]
    do { found = try request.found() } catch {
        print("swiftformal: error: [SwiftFormal] \(error)")
        exit(1)
    }
    if found.isEmpty {
        let what = request.noNewTraps ? "no target with code" : "no @Verify, sf:verify or _ensures"
        note("gate: nothing to check (\(what) under \(request.package))")
        exit(0)
    }
    // Before anything is built; each target's own compiler is checked again once its build names it.
    if refusesCompiler(nil) { exit(1) }
    let outcomes = gateTargets(found, request: request)
    exit(request.finishTraps(found.map(\.name)) && Workspace.exitCode(outcomes) == 0 ? 0 : 1)
}

/// Builds and checks each of `found` of the request's package.
func gateTargets(_ found: [BuildCheck.Target], request: GateRequest) -> [GateOutcome] {
    // Two or more targets in a package built before: one `swift build` of the package, each target planned from its
    // log (one null build instead of one per target, and a build description that a plain `swift build` keeps).
    var packageLog: String?
    if found.count > 1, SwiftPMBuild.hasBuiltBefore(root: request.package) {
        packageLog = try? SwiftPMBuild.buildPackage(root: request.package)
    }
    return found.map { gate($0.name, request: request, packageLog: &packageLog) }
}

/// Builds and checks one target of the package and prints its diagnostics. A target unchanged since it last passed
/// (`VerifyStampCheck`) is not checked again: its diagnostics are printed again. With `packageLog` (one build of the
/// package), the target is planned from it instead of from a build of its own.
private func gate(_ name: String, request: GateRequest, packageLog: inout String?) -> GateOutcome {
    let started = Date()
    do {
        var fromPackage: SwiftPMBuild.Plan?
        if let log = packageLog, let found = try SwiftPMBuild.plan(fromPackageBuild: log, root: request.package, target: name) {
            (fromPackage, packageLog) = (found.plan, found.log)
        }
        let plan = try fromPackage ?? SwiftPMBuild.plan(root: request.package, target: name)
        // Before a stamp is read: an unpinned compiler passes nothing, not even a replay.
        if refusesCompiler(plan.compiler) { return .failed }
        var compile = CompileOptions(files: plan.files, moduleName: name, extraArguments: plan.arguments)
        compile.compiler = plan.compiler
        let resolve: (String) throws -> CompileOptions? = { try SwiftPMBuild.localDependency($0, root: request.package) }
        // Hashed before anything reads the sources: the promises come from the bytes hashed, and an edit saved after
        // that is seen when the stamp would be written.
        let stamp = request.stamps.flatMap {
            VerifyStampCheck(
                directory: $0, package: request.package, target: name, settings: request.settings, compile: compile,
                toolchain: try? ScanToolchain.select(swiftc: compile.compiler))
        }
        // Writing the trap baseline needs every target's functions: nothing is replayed then.
        if !request.force, !request.updateTraps, let saved = stamp?.unchanged(resolve: resolve) {
            replay(saved, name: name)
            return .passed
        }
        let read: (String) -> String? = { path in stamp.map { $0.source(path) } ?? (try? String(contentsOfFile: path, encoding: .utf8)) }
        let target = GateTarget(name: name, files: plan.files, read: read, started: started)
        return check(
            target, request: request,
            run: { options in try SFVerify.run(stamp?.recording(compile) ?? compile, options, linking: stamp?.recording(resolve) ?? resolve)
            },
            passed: { result, report, notes, summary in
                guard !request.updateTraps else { return }
                stamp?.store(output: result.diagnostics, notes: notes, summary: summary, unlinked: report.unlinkedModules, resolve: resolve)
            })
    } catch {
        return couldNotBuild(name, error)
    }
}

/// Checks the target `name` compiled by the build that wrote `log` (an Xcode app target), without building it and
/// without stamps.
private func gateFromLog(_ name: String, log: String, request: GateRequest) -> GateOutcome {
    let started = Date()
    do {
        let scratch = request.logScratch
        let logText = try SwiftPMBuild.readBuildLog(log, module: name)
        let plan = try SwiftPMBuild.plan(log: logText, target: name, scratch: scratch, cacheDirectory: request.cacheDirectory)
        // The compiler of the log's build, which is the one that reads the code.
        if refusesCompiler(plan.compiler) { return .failed }
        var compile = CompileOptions(files: plan.files, moduleName: name, extraArguments: plan.arguments)
        compile.compiler = plan.compiler
        let otherLogs = SwiftPMBuild.ActivityLogs(folder: log)
        let arguments = plan.arguments
        let cacheDirectory = request.cacheDirectory
        let resolve: @Sendable (String) throws -> CompileOptions? = { dependency in
            try SwiftPMBuild.localDependency(
                dependency, log: logText, scratch: scratch, cacheDirectory: cacheDirectory, otherLogs: otherLogs,
                compatibleWith: arguments)
        }
        let target = GateTarget(name: name, files: plan.files, read: { try? String(contentsOfFile: $0, encoding: .utf8) }, started: started)
        return check(
            target, request: request, run: { options in try SFVerify.run(compile, options, linking: resolve) }, passed: { _, _, _, _ in })
    } catch {
        return couldNotBuild(name, error)
    }
}

/// One target to check: its name, its files, how to read them, and when its check started.
private struct GateTarget {
    var name: String
    var files: [String]
    var read: (String) -> String?
    var started: Date
}

/// The promises of the target's files, proved with `run`; prints the diagnostics and returns the outcome.
private func check(
    _ target: GateTarget, request: GateRequest, run: (VerifyOptions) throws -> ScanReport,
    passed: (BuildCheckResult, ScanReport, [String], String) -> Void
) -> GateOutcome {
    let (name, files, read, started) = (target.name, target.files, target.read, target.started)
    let promises = BuildCheck.promises(in: files, read: read)
    let names = BuildCheck.names(of: promises.promises, contractNames: Gate.contractNames(in: files, read: read))
    guard names != nil || request.traps != nil else {
        for problem in promises.problems { print(problem.text) }  // only `// sf:verify` comments: errors, no compiler run
        note("gate: \(name): no promises")
        return promises.problems.contains { $0.severity == .error } ? .failed : .nothingToCheck
    }
    // With --no-new-traps every function is read, and every place each may trap is listed.
    var options = VerifyOptions(conflictBudget: request.budget, only: request.traps == nil ? names ?? [] : [])
    if request.traps != nil {
        options.moreTraps = 32
        options.trapSearch = TrapSiteSearch()
    }
    options.proofCache = request.cache
    options.opaqueCalls = request.opaqueCalls
    let report: ScanReport
    do { report = try run(options) } catch { return couldNotBuild(name, error) }
    var notes = (report.warnings ?? []).map { "gate: \(name): warning: \($0)" }
    for line in notes { note(line) }
    var result = BuildCheck.evaluate(report, promises: promises.promises, strict: request.strict, walks: request.walks)
    result.findings = promises.problems + result.findings
    var trapNotes: [String] = []
    if let traps = request.traps, let search = options.trapSearch {
        let compared = traps.compare(report, module: name, promises: promises.promises, search: search)
        result.findings += compared.findings
        trapNotes = compared.notes + ["gate: \(name): \(compared.summary)"]
    }
    for line in result.diagnostics { print(line) }
    fflush(stdout)
    for line in trapNotes { note(line) }
    notes += trapNotes
    let assuming = result.provedAssuming > 0 ? " (\(result.provedAssuming) assuming calls with no body)" : ""
    let summary =
        "\(result.proved) of \(result.checked) promises proved by logic\(assuming), \(result.broken) broken, "
        + "\(result.unproved) left to the tests"
    note(
        "gate: \(name): \(summary) (\(Int(Date().timeIntervalSince(started))) s"
            + "\(report.proofCache.map { "; " + $0.shortSummary } ?? ""))")
    if result.passed { passed(result, report, notes, summary) }
    return result.passed ? .passed : .failed
}

/// Prints why the gate cannot run with `swiftc` (nil: the located compiler), when it cannot: it fails closed (K2).
func refusesCompiler(_ swiftc: String?) -> Bool {
    guard let line = ScanToolchain.publicGateRefusal(swiftc: swiftc) else { return false }
    print(line)
    fflush(stdout)
    return true
}

/// Prints why target `name` could not be built or read, as an error line; the gate then fails.
private func couldNotBuild(_ name: String, _ error: any Error) -> GateOutcome {
    let reason = "\(error)"
    for line in reason.split(separator: "\n") where line.contains(": error:") { print(line) }  // compiler output: swiftc's
    print("swiftformal: error: [SwiftFormal] could not build \(name) to check it: \(reason.prefix(400))")
    return .notChecked
}

/// Prints again what the last passing check of target `name` printed.
private func replay(_ stamp: VerifyStamp, name: String) {
    for line in stamp.notes { note(line) }
    for line in stamp.output { print(line) }
    fflush(stdout)
    note("gate: \(name): \(stamp.summary) (unchanged since it last passed)")
}
