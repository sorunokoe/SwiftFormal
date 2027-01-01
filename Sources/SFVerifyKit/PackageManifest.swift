import Foundation

/// The parts of `swift package dump-package`'s JSON that the gate and `doctor` read.
package struct PackageManifest: Decodable, Sendable {
    package struct Target: Decodable, Sendable {
        package var name: String
        package var type: String
        var path: String?
        var sources: [String]?
        var exclude: [String]?
        var dependencies: [Dependency]?
        var settings: [Setting]?
    }

    /// `{"tool": "swift", "kind": {"define": {"_0": "X"}}, "condition": {"config": "debug", "platformNames": []}}`.
    struct Setting: Decodable, Sendable {
        var tool: String
        var condition: SettingCondition?
        var kind: SettingKind
    }

    struct SettingCondition: Decodable, Sendable {
        var config: String?
        var platformNames: [String]?
        var traits: [String]?
    }

    struct SettingKind: Decodable, Sendable {
        var define: [String: String]?
        var unsafeFlags: [String: [String]]?

        /// The compilation conditions this setting defines.
        var conditions: Set<String> {
            var names = Set(define?.values.map(\.self) ?? [])
            var flags = (unsafeFlags?.values.flatMap(\.self) ?? []).filter { $0 != "-Xfrontend" }[...]
            while let flag = flags.popFirst() {
                if flag == "-D", let name = flags.popFirst() {
                    names.insert(name)
                } else if flag.hasPrefix("-D") {
                    names.insert(String(flag.dropFirst(2)))
                }
            }
            return names
        }
    }

    /// `{"byName": ["X", null]}`, `{"product": ["X", "Package", null, null]}`, `{"target": ["X", null]}`: the name of the
    /// module or product depended on.
    struct Dependency: Decodable, Sendable {
        var name: String

        init(from decoder: any Decoder) throws {
            let kinds = try decoder.container(keyedBy: DependencyKind.self)
            guard let kind = kinds.allKeys.first else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "an empty dependency"))
            }
            var values = try kinds.nestedUnkeyedContainer(forKey: kind)
            name = try values.decode(String.self)
        }
    }

    package var targets: [Target]

    /// The manifest of the package at `root`, as SwiftPM evaluates it.
    package static func read(root: String) throws -> Self {
        let swift = try ScanToolchain.swiftCommand(["package", "dump-package", "--package-path", root])
        let dump = try Spawn.run(swift.executable, swift.arguments)
        guard dump.status == 0 else {
            throw ScanUsageError("could not read \(root)/Package.swift: \(dump.errorText.prefix(400))")
        }
        return try decode(dump.output)
    }

    static func decode(_ data: Data) throws -> Self {
        try JSONDecoder().decode(Self.self, from: data)
    }
    /// The targets of these `types` (by default the package's code: libraries and executables; no tests, macros or
    /// plugins) with at least one Swift file, sorted by name.
    package func sourceTargets(root: String, types: Set<String> = ["regular", "executable"]) -> [BuildCheck.Target] {
        let code = targets.filter { types.contains($0.type) }
        return code.compactMap { target in
            guard let directory = directory(of: target, root: root, alone: code.count == 1) else { return nil }
            let files = Self.swiftFiles(of: target, in: directory)
            return files.isEmpty ? nil : BuildCheck.Target(name: target.name, directory: directory, files: files)
        }.sorted { $0.name < $1.name }
    }

    /// The targets the gate checks in a package of a --workspace run: those with a promise, at the manifest's paths, and
    /// with `everyTarget` (--no-new-traps) every library and executable with code. Throws when a target's sources are
    /// not found, so that none is left out silently.
    package func gateTargets(root: String, everyTarget: Bool) throws -> [BuildCheck.Target] {
        let withSources: Set = ["regular", "executable", "macro"]
        let all = targets.filter { withSources.contains($0.type) }
        for target in all {
            let directory = directory(of: target, root: root, alone: all.count == 1)
            guard directory.map(FileManager.default.fileExists(atPath:)) == true else {
                throw ScanUsageError("could not find the sources of target \(target.name) of \(root)")
            }
        }
        let promised = sourceTargets(root: root, types: withSources).filter { BuildCheck.hasPromise($0.files) }
        guard everyTarget else { return promised }
        let code = sourceTargets(root: root)
        return (code + promised.filter { target in !code.contains { $0.name == target.name } }).sorted { $0.name < $1.name }
    }

    /// The manifest's `path`, else SwiftPM's default layout (`Sources/<name>`, `Tests/<name>`, or the parent folder for a
    /// package's only target of its kind).
    private func directory(of target: Target, root: String, alone: Bool) -> String? {
        let root = URL(fileURLWithPath: root).standardizedFileURL.path
        if let path = target.path { return URL(fileURLWithPath: root + "/" + path).standardizedFileURL.path }
        let sources = ["Sources", "Source", "src", "srcs"]
        let parents =
            switch target.type {
            case "test": ["Tests"] + sources
            case "plugin": ["Plugins"]
            default: sources  // open set: SwiftPM's target types
            }
        let folders = parents.map { root + "/" + $0 }
        let named = folders.map { $0 + "/" + target.name }
        return (named + (alone ? folders : [])).first { FileManager.default.fileExists(atPath: $0) }
    }

    /// The targets whose sources import `module` (by `imports`) without listing it as a dependency, sorted by name.
    func undeclaredImporters(of module: String, root: String, imports: (String) -> [String]) -> [String] {
        targets.filter { target in
            guard target.name != module, !(target.dependencies ?? []).contains(where: { $0.name == module }) else { return false }
            let alone = targets.filter { $0.type == target.type }.count == 1
            guard let directory = directory(of: target, root: root, alone: alone) else { return false }
            return Self.swiftFiles(of: target, in: directory).contains { imports($0).contains(module) }
        }.map(\.name).sorted()
    }

    private static func swiftFiles(of target: Target, in directory: String) -> [String] {
        // `sources` and `exclude` are paths in the target's folder: `./A/` is `A`, and `.` is all of it.
        func inside(_ file: String, _ paths: [String]) -> Bool {
            paths.contains { written in
                let path = written.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
                return path.isEmpty || file == path || file.hasPrefix(path + "/")
            }
        }
        return SourceTree.files(under: directory).filter { file in
            file.hasSuffix(".swift") && (target.sources.map { inside(file, $0) } ?? true) && !inside(file, target.exclude ?? [])
        }.map { directory + "/" + $0 }
    }
}

/// The one key of a dependency in the manifest's JSON: `byName`, `product` or `target`.
private struct DependencyKind: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue _: Int) { nil }
}
