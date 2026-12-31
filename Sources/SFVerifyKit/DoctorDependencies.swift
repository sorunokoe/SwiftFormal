import Foundation

// The `doctor` checks of how a package depends on SwiftFormal: the swift-syntax version that Package.resolved pins, and
// targets that import SwiftFormal without listing it as a dependency.

/// What Package.resolved pins swift-syntax to.
package enum SyntaxPin: Sendable, Equatable {
    case version(String)
    /// `branch main`, `revision 0123456789`.
    case unversioned(String)
}

/// The parts of a Package.resolved (format 1 nests the pins in `object`).
private struct ResolvedPins: Decodable {
    struct State: Decodable {
        var version: String?
        var branch: String?
        var revision: String?
    }
    struct Pin: Decodable {
        var identity: String?
        var location: String?
        var repositoryURL: String?
        var state: State
    }
    struct Object: Decodable { var pins: [Pin] }
    var pins: [Pin]?
    var object: Object?
}

extension Doctor {
    /// The major versions of swift-syntax that SwiftFormal's Package.swift accepts (a test keeps the two in step).
    package static let syntaxMajors = 600..<700

    static func dependencyChecks(_ package: PackageFacts) -> [DoctorCheck] {
        var checks = package.syntaxPin.flatMap(syntaxCheck).map { [$0] } ?? []
        checks += package.undeclaredImporters.map { target in
            DoctorCheck(
                name: "dependency \(target)", outcome: .warning,
                message: "imports SwiftFormal but does not list it in its dependencies: it builds only while another dependency "
                    + "brings it in",
                fix: "add .product(name: \"SwiftFormal\", package: \"SwiftFormal\") to the dependencies of \(target)")
        }
        if let problem = package.manifestProblem {
            checks.append(
                DoctorCheck(
                    name: "dependencies", outcome: .warning,
                    message: "sources import SwiftFormal, but which targets depend on it is not checked: \(problem)",
                    fix: "fix Package.swift so that `swift package dump-package` reads it"))
        }
        return checks
    }

    /// Nil when SwiftFormal accepts the pin.
    private static func syntaxCheck(_ pin: SyntaxPin) -> DoctorCheck? {
        let range = "\(syntaxMajors.lowerBound).0.0 up to \(syntaxMajors.upperBound).0.0"
        let fix = "update what holds swift-syntax back (`swift package resolve` names it), then `swift package update swift-syntax`"
        let outcome: DoctorCheck.Outcome
        let pinned: String
        switch pin {
        case .version(let version):
            guard let major = Int(version.prefix(while: \.isNumber)), syntaxMajors.contains(major) else {
                (outcome, pinned) = (.failure, version)
                break
            }
            // SwiftPM keeps prereleases out of a range that does not name one.
            guard version.contains("-") else { return nil }
            (outcome, pinned) = (.warning, "the prerelease \(version)")
        case .unversioned(let what): (outcome, pinned) = (.warning, what)
        }
        return DoctorCheck(
            name: "swift-syntax", outcome: outcome,
            message: "Package.resolved pins swift-syntax to \(pinned); SwiftFormal needs \(range)", fix: fix)
    }

    /// The swift-syntax pin of the Package.resolved at `root` (format 1, 2 or 3); nil when there is none.
    static func syntaxPin(root: String) -> SyntaxPin? {
        guard let data = FileManager.default.contents(atPath: root + "/Package.resolved"),
            let resolved = try? JSONDecoder().decode(ResolvedPins.self, from: data)  // miss: SwiftPM reports a broken file itself
        else { return nil }
        let pins = resolved.pins ?? resolved.object?.pins ?? []
        let syntax = pins.first { pin in
            let url = pin.location ?? pin.repositoryURL ?? ""
            let name = URL(fileURLWithPath: url).deletingPathExtension().lastPathComponent
            return pin.identity == "swift-syntax" || name.lowercased() == "swift-syntax"
        }
        guard let state = syntax?.state else { return nil }
        if let version = state.version { return .version(version) }
        return .unversioned(state.branch.map { "branch \($0)" } ?? "revision \(state.revision?.prefix(10) ?? "?")")
    }

    /// The targets of the package at `root` whose sources import SwiftFormal without depending on it, or why that cannot
    /// be told. Package.swift is only evaluated when a source imports SwiftFormal.
    static func undeclaredImporters(root: String) -> (targets: [String], problem: String?) {
        let root = URL(fileURLWithPath: root).standardizedFileURL.path
        guard sourcesImport("SwiftFormal", under: root) else { return ([], nil) }
        do {
            let manifest = try PackageManifest.read(root: root)
            return (manifest.undeclaredImporters(of: "SwiftFormal", root: root, imports: importedModules), nil)
        } catch {
            return ([], "\(error)".split(separator: "\n").first.map(String.init))
        }
    }

    /// Whether a Swift file of the package at `root` imports `module` (other packages and build folders not searched).
    private static func sourcesImport(_ module: String, under root: String) -> Bool {
        let walker = FileManager.default.enumerator(atPath: root)
        while let relative = walker?.nextObject() as? String {
            let name = URL(fileURLWithPath: relative).lastPathComponent
            if name.hasPrefix(".") || name == "checkouts"
                || FileManager.default.fileExists(atPath: root + "/" + relative + "/Package.swift")
            {
                walker?.skipDescendants()
                continue
            }
            if name.hasSuffix(".swift"), importedModules(root + "/" + relative).contains(module) { return true }
        }
        return false
    }

    /// `X` for each `import X` (also `import struct X.Y`, with or without an access level or attribute) at the start of a
    /// line.
    static func importedModules(_ file: String) -> [String] {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return [] }  // miss: not Swift text
        let access: Set = ["public", "package", "internal", "private", "fileprivate"]
        let kinds: Set = ["typealias", "struct", "class", "enum", "protocol", "let", "var", "func", "actor"]
        return SourceRanges(text).codeOnly.split(whereSeparator: \.isNewline).compactMap { line in
            var words = line.split(separator: " ").filter { !$0.hasPrefix("@") }[...]
            guard let at = words.firstIndex(of: "import"), words[..<at].allSatisfy({ access.contains(String($0)) }) else { return nil }
            words = words[(at + 1)...]
            if let first = words.first, kinds.contains(String(first)) { words = words.dropFirst() }
            return words.first.map { String($0.prefix { $0 != "." && $0 != ";" }) }
        }
    }
}
