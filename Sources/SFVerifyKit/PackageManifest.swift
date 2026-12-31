import Foundation

/// The parts of `swift package dump-package`'s JSON that the gate and `doctor` read.
package struct PackageManifest: Decodable, Sendable {
    package struct Target: Decodable, Sendable {
        package var name: String
        package var type: String
        var path: String?
        var sources: [String]?
        var exclude: [String]?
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

    /// The targets that hold code of the package (libraries and executables; no tests, macros or plugins) with at least
    /// one Swift file, sorted by name.
    package func sourceTargets(root: String) -> [BuildCheck.Target] {
        let code = targets.filter { ["regular", "executable"].contains($0.type) }
        return code.compactMap { target in
            guard let directory = directory(of: target, root: root, alone: code.count == 1) else { return nil }
            let files = Self.swiftFiles(of: target, in: directory)
            return files.isEmpty ? nil : BuildCheck.Target(name: target.name, directory: directory, files: files)
        }.sorted { $0.name < $1.name }
    }

    /// The manifest's `path`, else SwiftPM's default layout (`Sources/<name>`, or `Sources` for a package's only target).
    private func directory(of target: Target, root: String, alone: Bool) -> String? {
        let root = URL(fileURLWithPath: root).standardizedFileURL.path
        if let path = target.path { return URL(fileURLWithPath: root + "/" + path).standardizedFileURL.path }
        let folders = ["Sources", "Source", "src", "srcs"].map { root + "/" + $0 }
        let named = folders.map { $0 + "/" + target.name }
        return (named + (alone ? folders : [])).first { FileManager.default.fileExists(atPath: $0) }
    }

    private static func swiftFiles(of target: Target, in directory: String) -> [String] {
        func inside(_ file: String, _ paths: [String]) -> Bool {
            paths.contains { file == $0 || file.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
        }
        guard let walker = FileManager.default.enumerator(atPath: directory) else { return [] }
        return walker.compactMap { $0 as? String }.filter { file in
            file.hasSuffix(".swift") && !file.split(separator: "/").contains { $0.hasPrefix(".") }
                && (target.sources.map { inside(file, $0) } ?? true) && !inside(file, target.exclude ?? [])
        }.map { directory + "/" + $0 }.sorted()
    }
}
