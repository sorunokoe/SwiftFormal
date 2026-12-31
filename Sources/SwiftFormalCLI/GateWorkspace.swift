import Foundation
import SFVerifyKit

/// `swiftformal check --gate --workspace <dir>`: gates every SwiftPM package under the folder, then sums up.
func runWorkspaceGate(_ request: GateRequest, workspace: String) -> Never {
    let root = URL(fileURLWithPath: workspace).standardizedFileURL.path
    let packages = Workspace.packages(under: root)
    guard !packages.isEmpty else { fail("swiftformal: error: no Package.swift under \(root)") }
    // Before anything is built: an unpinned compiler passes nothing.
    if refusesCompiler(nil) { exit(1) }
    var every = request
    every.workspacePackages = packages
    var results: [(name: String, targets: [GateOutcome])] = []
    for package in packages {
        let name = Workspace.name(of: package, in: root)
        note("gate: --workspace: checking \(name)")
        every.package = package
        results.append((name, gatePackage(every)))
    }
    for line in Workspace.summary(results) { note(line) }
    exit(Workspace.exitCode(results.flatMap(\.targets)))
}

/// The outcomes of one package's targets, with a package that cannot be read, or whose trap baseline is not one or is
/// not written, as an outcome too.
private func gatePackage(_ request: GateRequest) -> [GateOutcome] {
    var request = request
    guard request.openTraps() else { return [.failed] }
    let found: [BuildCheck.Target]
    do { found = try request.found() } catch {
        print("swiftformal: error: [SwiftFormal] \(error)")
        return [.notChecked]
    }
    guard !found.isEmpty else { return [] }
    var outcomes = gateTargets(found, request: request)
    // A baseline is not written when a target was not checked: that is already in the outcomes.
    if !request.finishTraps(found.map(\.name)), !outcomes.contains(.notChecked) { outcomes.append(.failed) }
    return outcomes
}
