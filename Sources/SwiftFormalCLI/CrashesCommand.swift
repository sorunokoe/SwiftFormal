#if canImport(SFCrashMap)
    import Foundation
    import SFCrashMap

    let crashesUsage = """
        swiftformal crashes — list the lines of your code that can stop the app, read from the built program.

        USAGE
          swiftformal crashes <app | .xcarchive | .framework | binary> […] [--dsym <dSYM> …] [options]
          swiftformal crashes --package <dir> [options]

        WHAT IT LISTS
          The compiler removes every check it can show never fails. The crash map lists the checks left in the
          optimized arm64 code, at your lines: index and range checks, arithmetic overflow, force unwraps, forced
          casts and tries, preconditions, fatalError and some standard library calls. It runs nothing.

          A listed line stops the app only for some inputs, which the crash map does not look for. A line that is not
          listed can still crash: inside Apple's frameworks, out of memory or stack, a deadlock or a data race.

        INPUT
          A Release build of an app, archive, framework or binary, with its dSYM (found next to it, in the archive,
          or with --dsym), or --package to build a Swift package for release first.

        OPTIONS
          --package <dir>            Build this Swift package for macOS and read its targets.
          --dsym <path>              A dSYM for the binaries; repeatable.
          --source-root <dir>        Your sources; only lines under it are listed (default: the --package folder,
                                     else the current folder).
          --exclude <text>           Also skip files whose path holds this text; repeatable. Skipped already:
                                     .build, SourcePackages, checkouts, Pods, DerivedData.
          --baseline <file>          List only spots the file does not have, and fail when there are any.
          --update-baseline          Write the spots found to the --baseline file.
          --format <f>               text (default), json, xcode (file:line warnings) or github (annotations).
          --include-library-checks   Also list the standard library's checks of collections against themselves.
          -h, --help                 This text.

        A baseline holds spots by file, function and reason, not by line, and the images that could not be read; any
        other image that cannot be read is an error. Record and check it with the same compiler.

        EXIT CODES  0 listed, or nothing new · 1 a spot the baseline does not have · 2 usage, build or read error
        """

    /// The inputs and flags of `swiftformal crashes`.
    struct CrashesOptions {
        var paths: [String] = []
        var package: String?
        var symbols: [String] = []
        var sourceRoot: String?
        var excluded: [String] = []
        var baseline: String?
        var updateBaseline = false
        var format = "text"
        var includesLibraryChecks = false

        init(_ arguments: [String]) {
            var rest = arguments[...]
            while let argument = rest.popFirst() {
                if readSwitch(argument) { continue }
                if let set = valueFlag(argument) {
                    guard let value = rest.popFirst() else { fail("\(argument) needs a value") }
                    set(&self, value)
                } else if argument.hasPrefix("-") {
                    fail("unknown option \(argument)\n\n\(crashesUsage)")
                } else {
                    paths.append(argument)
                }
            }
            check()
        }

        private mutating func readSwitch(_ argument: String) -> Bool {
            switch argument {
            case "-h", "--help":
                print(crashesUsage)
                exit(0)
            case "--update-baseline": updateBaseline = true
            case "--json": format = "json"
            case "--include-library-checks": includesLibraryChecks = true
            default: return false
            }
            return true
        }

        private func valueFlag(_ argument: String) -> ((inout Self, String) -> Void)? {
            switch argument {
            case "--package": return { $0.package = $1 }
            case "--dsym": return { $0.symbols.append($1) }
            case "--source-root": return { $0.sourceRoot = $1 }
            case "--exclude": return { $0.excluded.append($1) }
            case "--baseline": return { $0.baseline = $1 }
            case "--format": return { $0.format = $1 }
            default: return nil
            }
        }

        private func check() {
            if paths.isEmpty, package == nil { fail(crashesUsage) }
            if !paths.isEmpty, package != nil { fail("give --package or built products, not both") }
            if package != nil, !symbols.isEmpty { fail("--dsym goes with built products, not --package") }
            if !["text", "json", "xcode", "github"].contains(format) { fail("unknown format \(format): text, json, xcode or github") }
            if updateBaseline, baseline == nil { fail("--update-baseline needs --baseline <file>") }
        }
    }

    /// `swiftformal crashes`: builds or finds the images, maps their crash checks to the user's lines, and compares
    /// them with the baseline.
    func runCrashes(_ arguments: [String]) -> Never {
        let options = CrashesOptions(arguments)
        do {
            exit(try crashes(options))
        } catch {
            fail("swiftformal crashes: \(error)")
        }
    }

    private func crashes(_ options: CrashesOptions) throws -> Int32 {
        let current = FileManager.default.currentDirectoryPath
        let root = URL(fileURLWithPath: options.sourceRoot ?? options.package ?? current).standardizedFileURL
        // Read first: a missing baseline should not cost a build.
        let recorded = try options.updateBaseline ? nil : options.baseline.map(readBaseline)
        var report = try map(options, root: root)
        if let path = options.baseline, options.updateBaseline {
            try encoded(CrashBaseline(report: report)).write(to: URL(fileURLWithPath: path), options: .atomic)
            note("wrote \(report.spots.count) spot(s) to \(path)")
        }
        var added = 0
        if let recorded { added = compare(&report, with: recorded) }
        let shown = report.newSpots ?? report.spots
        print(try render(report, shown: shown, options: options, root: CrashMap.canonical(root.path), current: current))
        return added > 0 ? 1 : 0
    }

    private func readBaseline(_ path: String) throws -> CrashBaseline {
        guard let data = FileManager.default.contents(atPath: path) else {
            fail("no baseline at \(path): record one with --update-baseline")
        }
        return try JSONDecoder().decode(CrashBaseline.self, from: data)
    }

    /// Reads the images the options name, building the package first when asked to.
    private func map(_ options: CrashesOptions, root: URL) throws -> CrashReport {
        var skipped: [UnreadImage] = []
        let images: [BinaryImage]
        if let package = options.package {
            guard FileManager.default.fileExists(atPath: package + "/Package.swift") else { fail("no Package.swift in \(package)") }
            note("building \(package) for release…")
            (images, skipped) = try PackageImages(package: URL(fileURLWithPath: package)).build()
        } else {
            let inputs = try BinaryInputs(
                paths: options.paths.map { URL(fileURLWithPath: $0) }, debugSymbols: options.symbols.map { URL(fileURLWithPath: $0) })
            images = inputs.images
            skipped = inputs.skipped
        }
        let map = CrashMap(
            sourceRoot: root, excluded: CrashMap.defaultExclusions + options.excluded,
            includesLibraryChecks: options.includesLibraryChecks)
        var report = try map.report(for: images)
        report.skipped = skipped
        guard report.functionsFromSources > 0 else {
            fail(
                "swiftformal crashes: no function of \(report.images.joined(separator: ", ")) is from a file under \(root.path). "
                    + "Set --source-root to the folder of your sources. If it is already right, the dSYM has no line information.")
        }
        return report
    }

    /// Records the spots that are new against the baseline, and returns how many were added.
    private func compare(_ report: inout CrashReport, with recorded: CrashBaseline) -> Int {
        let missing = recorded.images.filter { !report.images.contains($0) }
        guard missing.isEmpty else {
            fail(
                "swiftformal crashes: the baseline was recorded with \(missing.joined(separator: ", ")), which was not read. "
                    + "Pass its dSYM, or record the baseline again if it is gone.")
        }
        let unseen = recorded.newlyUnread(report.skipped)
        guard unseen.isEmpty else {
            fail(
                "swiftformal crashes: not read, and not left out when the baseline was recorded: "
                    + unseen.map { "\($0.name) (\($0.reason))" }.joined(separator: ", ")
                    + ". Pass the dSYM, or record the baseline again to accept it.")
        }
        let grown = recorded.compare(report.spots).grown
        report.newSpots = grown.flatMap(\.spots)
        return grown.reduce(0) { $0 + $1.added }
    }

    private func encoded(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private func render(
        _ report: CrashReport, shown: [CrashSpot], options: CrashesOptions, root: String, current: String
    ) throws -> String {
        let isError = options.baseline != nil && !options.updateBaseline
        switch options.format {
        case "json":
            return String(bytes: try encoded(report), encoding: .utf8) ?? ""
        case "xcode":
            return CrashRendering.xcode(shown, unread: report.skipped, sourceRoot: root, isError: isError)
        case "github":
            let here = CrashMap.canonical(current) + "/"
            let prefix = root + "/" == here ? "" : (root + "/").hasPrefix(here) ? String((root + "/").dropFirst(here.count)) : root + "/"
            return CrashRendering.github(shown, unread: report.skipped, prefix: prefix, isError: isError)
        default:
            return CrashRendering.text(report, shown: shown, baseline: isError)
        }
    }
#endif
