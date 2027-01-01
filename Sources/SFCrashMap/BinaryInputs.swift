package import Foundation

/// Finds the program images of an app, an Xcode archive, a framework or a binary, with their debug files.
package struct BinaryInputs {
    /// Debug files (the file inside a dSYM) by UUID.
    private var debugFiles: [String: URL] = [:]
    /// The images with a debug file.
    package private(set) var images: [BinaryImage] = []
    /// The images left out, and why.
    package private(set) var skipped: [String] = []

    /// Finds the binaries of each path and pairs them with the dSYMs found next to them or given in `debugSymbols`.
    package init(paths: [URL], debugSymbols: [URL] = []) throws {
        for symbols in debugSymbols { try index(symbols, required: true) }
        var binaries: [URL] = []
        for path in paths { binaries += try find(path.standardizedFileURL) }
        var missing: [String] = []
        for binary in binaries {
            let uuid = try MachOImage(contentsOf: binary).uuid
            if let debugFile = debugFiles[uuid] {
                images.append(BinaryImage(binary: binary, debugFile: debugFile))
            } else {
                missing.append(binary.lastPathComponent)
            }
        }
        skipped = missing.map { "\($0): no dSYM with its UUID" }
        guard !images.isEmpty else {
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
            return applications.flatMap(Self.binaries)
        case "app", "framework", "appex":
            // Xcode's products folder keeps each dSYM next to its product.
            for symbols in Self.contents(path.deletingLastPathComponent()) where symbols.pathExtension == "dSYM" {
                try index(symbols)
            }
            return Self.binaries(of: path)
        default:
            if isFolder.boolValue {
                throw CrashMapError(
                    "\(path.path) is a folder, not an app, archive, framework or binary. Use --package for a Swift package.")
            }
            try index(URL(fileURLWithPath: path.path + ".dSYM"))
            return [path]
        }
    }

    /// The executable of a bundle and of the frameworks and extensions inside it.
    private static func binaries(of bundle: URL) -> [URL] {
        let name = bundle.deletingPathExtension().lastPathComponent
        // A Mac bundle keeps its files under `Contents`.
        let isMac = FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/Info.plist").path)
        let root = isMac ? bundle.appendingPathComponent("Contents") : bundle
        let executable = executableName(root.appendingPathComponent("Info.plist")) ?? name
        let folder = isMac ? root.appendingPathComponent("MacOS") : root
        var binaries = [folder.appendingPathComponent(executable), folder.appendingPathComponent(executable + ".debug.dylib")]
        for nested in contents(root.appendingPathComponent("Frameworks")) + contents(root.appendingPathComponent("PlugIns")) {
            if nested.pathExtension == "dylib" {
                binaries.append(nested)
            } else if ["framework", "appex", "xctest"].contains(nested.pathExtension) {
                binaries += Self.binaries(of: nested)
            }
        }
        return binaries.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func executableName(_ plist: URL) -> String? {
        guard let data = try? Data(contentsOf: plist),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return info["CFBundleExecutable"] as? String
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
