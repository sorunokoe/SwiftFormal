package import Foundation

/// What `swift package dump-package` says about a package's products and targets.
private struct Manifest: Decodable {
    var products: [ManifestProduct]
    var targets: [ManifestTarget]
}

private struct ManifestProduct: Decodable {
    var name: String
    var targets: [String]
}

private struct ManifestTarget: Decodable {
    var name: String
    var type: String
}

/// Builds a Swift package for release and returns the images that hold its code.
package struct PackageImages {
    let package: URL
    let scratch: URL

    /// The package in `package`, built into `scratch`, or a folder of its own under `.build`.
    package init(package: URL, scratch: URL? = nil) {
        self.package = package.standardizedFileURL
        // A folder of its own, so the crash map never invalidates the user's build.
        self.scratch = scratch ?? self.package.appendingPathComponent(".build/swiftformal-crashes")
    }

    /// Builds the package and returns one image per executable target and one for all library targets, and the targets
    /// it could not read.
    package func build() throws -> (images: [BinaryImage], unread: [UnreadImage]) {
        let paths = ["--package-path", package.path, "--scratch-path", scratch.path]
        let flags = [
            // Keep internal functions nothing calls, and one body per function so each has its own lines.
            "-g", "-enable-testing", "-Xfrontend", "-disable-llvm-merge-functions-pass",
        ].flatMap { ["-Xswiftc", $0] }
        let swiftBuild = ["swift", "build"] + paths + ["-c", "release"] + flags
        let dump = try Tool.run(["swift", "package"] + paths + ["dump-package"])
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(dump.utf8))
        try Tool.run(swiftBuild)
        let bin = try Tool.run(swiftBuild + ["--show-bin-path"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let images = try images(of: manifest, in: URL(fileURLWithPath: bin))
        guard !images.images.isEmpty else { throw CrashMapError("\(package.path) built no code the crash map can read") }
        return images
    }

    private func images(of manifest: Manifest, in products: URL) throws -> (images: [BinaryImage], unread: [UnreadImage]) {
        var images: [BinaryImage] = []
        var unread: [UnreadImage] = []
        var objects: [URL] = []
        for target in manifest.targets where target.type == "regular" || target.type == "executable" {
            // An executable is named after its product, not its target.
            let names = manifest.products.filter { $0.targets.contains(target.name) }.map(\.name) + [target.name]
            let executables = names.map { products.appendingPathComponent($0) }
            if target.type == "executable", let executable = executables.first(where: Self.isFile) {
                images.append(try image(executable))
                continue
            }
            let object = products.appendingPathComponent(target.name + ".o")
            if Self.isFile(object) {
                objects.append(object)
                continue
            }
            // SwiftPM's native build system keeps one object per source file.
            let folder = products.appendingPathComponent(target.name + ".build")
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL]
            let found = (files ?? []).filter { $0.pathExtension == "o" }
            if found.isEmpty { unread.append(UnreadImage(name: target.name, reason: "the build left no code file for it")) }
            objects += found
        }
        if !objects.isEmpty { images.append(try link(objects)) }
        return (images, unread)
    }

    private static func isFile(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && !isFolder.boolValue
    }

    /// Libraries have no linked image of their own; links one to read. Symbols from elsewhere stay undefined.
    private func link(_ objects: [URL]) throws -> BinaryImage {
        let library = scratch.appendingPathComponent("swiftformal-libraries.dylib")
        try Tool.run(
            ["xcrun", "--sdk", "macosx", "clang", "-dynamiclib", "-arch", "arm64", "-undefined", "dynamic_lookup", "-o", library.path]
                + objects.map(\.path))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: library.path + ".dSYM"))
        return try image(library)
    }

    private func image(_ binary: URL) throws -> BinaryImage {
        let symbols = URL(fileURLWithPath: binary.path + ".dSYM")
        if !FileManager.default.fileExists(atPath: symbols.path) {
            try Tool.run(["xcrun", "dsymutil", binary.path, "-o", symbols.path])
        }
        let debugFile = symbols.appendingPathComponent("Contents/Resources/DWARF/\(binary.lastPathComponent)")
        return BinaryImage(binary: binary, debugFile: debugFile)
    }
}
