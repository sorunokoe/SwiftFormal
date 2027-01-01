import Foundation

/// What one target, or one package, of `swiftformal check --gate` came to.
package enum GateOutcome: Sendable, Equatable {
    /// No error. Promises logic did not prove may still be left to the tests.
    case passed
    /// A gate error.
    case failed
    /// It could not be built or read.
    case notChecked
    case nothingToCheck
}

/// `swiftformal check --gate --workspace <dir>`: every SwiftPM package under a folder.
package enum Workspace {
    /// The folders with a Package.swift under `directory`, itself included, sorted. `.build`, `checkouts` and hidden
    /// folders are not searched.
    package static func packages(under directory: String) -> [String] {
        let root = URL(fileURLWithPath: directory).standardizedFileURL.path
        let manifests = SourceTree.files(under: root, skippedFolders: ["checkouts"])
            .filter { $0 == "Package.swift" || $0.hasSuffix("/Package.swift") }
        let found = manifests.map { manifest in
            let folder = manifest.dropLast("Package.swift".count).dropLast()
            return folder.isEmpty ? root : root + "/" + folder
        }
        // A package also reached through a link is checked once, at its own path.
        return SourceTree.withoutLinkedCopies(found, under: root).sorted()
    }

    /// The one of `packages` that `file` is in: the deepest folder above it.
    package static func owner(of file: String, among packages: [String]) -> String? {
        packages.filter { file.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }

    /// `package` as the run names it: relative to `root`.
    package static func name(of package: String, in root: String) -> String {
        package == root ? "." : String(package.dropFirst(root.count + 1))
    }

    /// 1 when something failed; else 3 when something could not be built or read; else 0.
    package static func exitCode(_ outcomes: [GateOutcome]) -> Int32 {
        if outcomes.contains(.failed) { return 1 }
        return outcomes.contains(.notChecked) ? 3 : 0
    }

    /// A package from its targets: failed first, then not checked; passed only when a target passed.
    package static func outcome(of targets: [GateOutcome]) -> GateOutcome {
        if targets.contains(.failed) { return .failed }
        if targets.contains(.notChecked) { return .notChecked }
        return targets.contains(.passed) ? .passed : .nothingToCheck
    }

    /// One line for each package (from its targets' outcomes), then the counts.
    package static func summary(_ packages: [(name: String, targets: [GateOutcome])]) -> [String] {
        let outcomes = packages.map { outcome(of: $0.targets) }
        var lines = zip(packages, outcomes).map { package, outcome in
            let verdict =
                switch outcome {
                case .passed: "no errors"
                case .failed: "failed" + (package.targets.contains(.notChecked) ? ", and a target could not be built or read" : "")
                case .notChecked: "could not be built or read"
                case .nothingToCheck: "nothing to check"
                }
            return "gate: --workspace: \(package.name): \(verdict)"
        }
        func count(_ outcome: GateOutcome) -> Int { outcomes.count { $0 == outcome } }
        lines.append(
            "gate: --workspace: \(packages.count) packages: \(count(.passed)) with no errors, \(count(.failed)) failed, "
                + "\(count(.notChecked)) not checked, \(count(.nothingToCheck)) with nothing to check")
        return lines
    }
}
