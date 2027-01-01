package import Foundation

/// A program image and the debug file (from its dSYM) with the same UUID.
package struct BinaryImage: Hashable, Sendable {
    /// The executable, framework or library to read.
    package var binary: URL
    /// The file inside its dSYM.
    package var debugFile: URL

    /// A binary with its debug file.
    package init(binary: URL, debugFile: URL) {
        self.binary = binary
        self.debugFile = debugFile
    }
}

/// Reads built programs and lists where they can stop. The compiler removed every check it proved can never fail;
/// the checks left in the machine code are the list.
package struct CrashMap: Sendable {
    /// Only files under this folder are reported.
    let sourceRoot: String
    /// Paths under the source root that hold other people's code.
    let excluded: [String]
    let includesLibraryChecks: Bool

    /// Folders under a source root that hold dependencies and build products.
    package static let defaultExclusions = ["/.build/", "/SourcePackages/", "/checkouts/", "/Pods/", "/DerivedData/"]

    /// A map that reports the lines of the files under `sourceRoot`.
    package init(sourceRoot: URL, excluded: [String] = Self.defaultExclusions, includesLibraryChecks: Bool = false) {
        self.sourceRoot = Self.canonical(sourceRoot.path)
        self.excluded = excluded
        self.includesLibraryChecks = includesLibraryChecks
    }

    /// The path with every symbolic link resolved, as debug information records it.
    package static func canonical(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Reads every image and lists the spots under the source root. Images are read side by side: most of the time
    /// goes to `atos` waiting on the disk.
    package func report(for images: [BinaryImage]) throws -> CrashReport {
        let read = Slots<Result<ImageChecks, any Error>>(count: images.count)
        DispatchQueue.concurrentPerform(iterations: images.count) { index in
            read[index] = Result { try checks(in: images[index]) }
        }
        var report = CrashReport()
        var spots: Set<CrashSpot> = []
        var hidden: Set<CrashSpot> = []
        for (image, result) in zip(images, read.values) {
            guard let found = try result?.get() else { continue }
            spots.formUnion(found.spots)
            hidden.formUnion(found.hidden)
            report.checksOutsideSources += found.outside
            report.checksNotTraced += found.untraced
            report.functionsFromSources += found.functionsFromSources
            report.images.append(image.binary.lastPathComponent)
        }
        report.spots = spots.sorted()
        report.hiddenLibraryChecks = hidden.count
        return report
    }

    private func checks(in image: BinaryImage) throws -> ImageChecks {
        let code = try MachOImage(contentsOf: image.binary)
        let debug = try MachOImage(contentsOf: image.debugFile)
        guard !code.uuid.isEmpty, code.uuid == debug.uuid else {
            throw CrashMapError("\(image.debugFile.path) is not the debug file of \(image.binary.path) (different UUID)")
        }
        // A stripped binary keeps few names; its dSYM has them all.
        var named = code
        named.addSymbols(debug.symbols)
        guard !named.code.isEmpty else { throw CrashMapError("\(image.binary.path) has no code") }
        return try checks(
            in: named,
            frames: { try Symbolicator.frames(for: $0, debugFile: image.debugFile, textAddress: code.textAddress) },
            declarations: { try Symbolicator.declarations(of: $0, debugFile: image.debugFile) })
    }

    /// The checks of one image, placed at lines under the source root. `frames` names addresses and `declarations` finds
    /// where symbols are declared; tests give their own.
    func checks(
        in image: MachOImage, frames: Attribution.Frames, declarations: Attribution.Declarations = { _ in [:] }
    ) throws -> ImageChecks {
        let functions = CodeScan.functions(of: image)
        var attribution = Attribution(map: self, functions: functions, frames: try frames(Attribution.addresses(of: functions)))
        attribution.listOwnChecks()
        let reached = attribution.listCallsIntoCopies()
        try attribution.listLeftovers(reached: reached, declarations)
        var found = attribution.found
        found.functionsFromSources = functions.count { function in
            function.address >= image.codeAddress && (attribution.frames[function.address] ?? []).contains { isUserFile($0.file) }
        }
        return found
    }

    /// The first line under the source root among the frames of an address, innermost first.
    func spot(at frames: [Frame], reason: String, via: String? = nil) -> CrashSpot? {
        guard var index = frames.firstIndex(where: { isUserFile($0.file) }) else { return nil }
        let enclosing = autoclosureOwner(in: frames, from: index)
        if let enclosing { index = enclosing }
        guard let file = frames[index].file else { return nil }
        // Library code inlined into the user's function can carry the user's line; name the outermost function there.
        let line = frames[index].line
        let frame = frames[index...].last { $0.file == file && $0.line == line } ?? frames[index]
        // A check inlined from another module is named after the function it came from.
        let inlined = enclosing != nil ? nil : frames[..<index].first { $0.file != nil }.map { Self.plainName($0.name) }
        return CrashSpot(
            file: String(file.dropFirst(sourceRoot.count + 1)), line: frame.line,
            function: Self.plainName(frame.name), reason: reason, via: via ?? inlined)
    }

    /// An autoclosure has no lines of its own: it is written in the function around it, not where it is run.
    private func autoclosureOwner(in frames: [Frame], from index: Int) -> Int? {
        guard let closure = frames[..<index].first(where: { $0.file == nil && $0.name.hasPrefix("implicit closure #") }),
            let range = closure.name.range(of: " in ")
        else { return nil }
        let owner = Self.plainName(String(closure.name[range.upperBound...]))
        return frames.indices.first { $0 >= index && Self.plainName(frames[$0].name) == owner && isUserFile(frames[$0].file) }
    }

    static func plainName(_ name: String) -> String {
        var name = Substring(name)
        while name.hasPrefix("specialized ") { name = name.dropFirst("specialized ".count) }
        return name.trimmingCharacters(in: .whitespaces)
    }

    /// Paths in `Frame`s are already canonical (`Symbolicator`).
    func isUserFile(_ path: String?) -> Bool {
        guard let path, path.hasPrefix(sourceRoot + "/") else { return false }
        let relative = String(path.dropFirst(sourceRoot.count))
        return !excluded.contains { relative.contains($0) }
    }
}
