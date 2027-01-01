package import Foundation

/// Finds the program images of an app, an Xcode archive, a framework or a binary, with their debug files.
package struct BinaryInputs {
    /// Debug files (the file inside a dSYM) by UUID.
    private var debugFiles: [String: URL] = [:]
    /// The images with a debug file.
    package private(set) var images: [BinaryImage] = []
    /// The images left out, and why.
    package private(set) var skipped: [UnreadImage] = []

    /// Finds the binaries of each path and pairs them with the dSYMs found next to them or given in `debugSymbols`.
    package init(paths: [URL], debugSymbols: [URL] = []) throws {
        for symbols in debugSymbols { try index(symbols, required: true) }
        var binaries: [URL] = []
        for path in paths { binaries += try find(path.standardizedFileURL) }
        var seen: Set<String> = []
        var missing: [String] = []
        for binary in binaries {
            let uuid: String
            do {
                uuid = try MachOImage(data: Data(contentsOf: binary, options: .mappedIfSafe)).uuid
            } catch let error as CrashMapError {
                skipped.append(UnreadImage(name: binary.lastPathComponent, reason: error.description))
                continue
            }
            // The same build copied to two places is read once.
            if !uuid.isEmpty, !seen.insert(uuid).inserted { continue }
            if let debugFile = debugFiles[uuid] {
                images.append(BinaryImage(binary: binary, debugFile: debugFile))
            } else {
                missing.append(binary.lastPathComponent)
            }
        }
        let unreadable = skipped
        skipped += missing.map { UnreadImage(name: $0, reason: "no dSYM with its UUID") }
        guard !images.isEmpty else {
            guard !missing.isEmpty else { throw CrashMapError(unreadable.map { "\($0.name): \($0.reason)" }.joined(separator: "; ")) }
            throw CrashMapError(
                "no debug information for \(missing.joined(separator: ", ")). Build the Release configuration, or set "
                    + "DEBUG_INFORMATION_FORMAT=dwarf-with-dsym, and pass the dSYM with --dsym if it is elsewhere.")
        }
    }

    /// The binaries of one input; indexes the dSYMs that belong to it.
    private mutating func find(_ path: URL) throws -> [URL] {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path.path, isDirectory: &isFolder) else {
            throw CrashMapError("\(path.path) does not exist")
        }
        switch path.pathExtension {
        case "xcarchive":
            for symbols in Self.contents(path.appendingPathComponent("dSYMs")) { try index(symbols) }
            let applications = Self.contents(path.appendingPathComponent("Products/Applications")).filter { $0.pathExtension == "app" }
            if applications.isEmpty { throw CrashMapError("\(path.lastPathComponent) holds no app") }
            return try applications.flatMap(Self.programs)
        case "app", "framework", "appex":
            // Xcode's products folder keeps each dSYM next to its product.
            for symbols in Self.contents(path.deletingLastPathComponent()) where symbols.pathExtension == "dSYM" {
                try index(symbols)
            }
            return try Self.programs(in: path)
        default:
            if isFolder.boolValue {
                throw CrashMapError(
                    "\(path.path) is a folder, not an app, archive, framework or binary. Use --package for a Swift package.")
            }
            try index(URL(fileURLWithPath: path.path + ".dSYM"))
            return [path]
        }
    }

    /// Every program file in a bundle, wherever it sits: frameworks, extensions, watch apps, services and helpers.
    private static func programs(in bundle: URL) throws -> [URL] {
        var failure: (any Error)?
        let files = FileManager.default.enumerator(
            at: bundle.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey]
        ) { _, error in
            failure = error
            return false
        }
        var programs: [URL] = []
        while let file = files?.nextObject() as? URL {
            // Symbolic links, such as those of a Mac framework, lead to files that are read where they are.
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            if try MachOImage.isProgram(contentsOf: file) { programs.append(file) }
        }
        if let failure { throw failure }
        guard !programs.isEmpty else { throw CrashMapError("\(bundle.path) holds no program") }
        return programs.sorted { $0.path < $1.path }
    }

    private mutating func index(_ symbols: URL, required: Bool = false) throws {
        let files = Self.contents(symbols.appendingPathComponent("Contents/Resources/DWARF"))
        if files.isEmpty, required { throw CrashMapError("\(symbols.path) is not a dSYM") }
        for file in files {
            if required {
                debugFiles[try MachOImage(contentsOf: file).uuid] = file
            } else if let image = try? MachOImage(contentsOf: file) {
                // A dSYM for another architecture only is no use, and no error unless it was asked for.
                debugFiles[image.uuid] = file
            }
        }
    }

    private static func contents(_ folder: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().map { folder.appendingPathComponent($0) }
    }
}
