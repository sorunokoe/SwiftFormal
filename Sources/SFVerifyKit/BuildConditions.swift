import Foundation

/// A scan compiles a module for a debug and for a release build from the flags of one build, and `#if` code can differ
/// between the two (plan item R5). This works out the flags of each, and which conditions of them are not known.
enum BuildConditions {
    /// SwiftPM defines these in every configuration.
    private static let alwaysTheSame: Set = ["SWIFT_PACKAGE", "SWIFT_MODULE_RESOURCE_BUNDLE_AVAILABLE"]

    /// The frontend arguments of `options.configuration`: a release build does not define `DEBUG`, and a package target
    /// defines what its manifest says it does in that configuration.
    static func arguments(_ options: CompileOptions) -> [String] {
        let release = options.configuration == .release
        var arguments = release ? removing("DEBUG", from: options.extraArguments) : options.extraArguments
        guard options.flagsFromBuild, !tested(in: options.files).isEmpty,
            let manifest = ManifestConditions.of(options.files)
        else { return arguments }
        let (defined, undefined) = release ? (manifest.releaseOnly, manifest.debugOnly) : (manifest.debugOnly, manifest.releaseOnly)
        for name in undefined.sorted() { arguments = removing(name, from: arguments) }
        for name in defined.sorted() where !defines(arguments, name) { arguments += ["-D", name] }
        return arguments
    }

    /// The conditions the sources test whose value in the other build configuration is not known. Empty when the
    /// flags are the caller's own, which hold in both.
    static func unknown(_ options: CompileOptions) -> Set<String> {
        guard options.flagsFromBuild else { return [] }
        var tested = tested(in: options.files).subtracting(alwaysTheSame)
        // `DEBUG` is the debug build's by convention: a release build never defines it, and a debug build's flags do.
        if options.configuration == .release || defines(options.extraArguments, "DEBUG") { tested.remove("DEBUG") }
        if tested.isEmpty { return [] }
        guard let manifest = ManifestConditions.of(options.files) else { return tested }
        return tested.intersection(manifest.unknown.union(["DEBUG"]))
    }

    /// The custom conditions of the `#if` and `#elseif` lines of `files`: every name that is not a platform condition
    /// such as `os(…)` or `canImport(…)`. Directives in strings and block comments count too, which only makes a scan
    /// say less.
    static func tested(in files: [String]) -> Set<String> {
        var names: Set<String> = []
        for file in files {
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }  // miss: fails the compile
            for line in text.split(whereSeparator: \.isNewline) where !line.drop(while: \.isWhitespace).hasPrefix("//") {
                guard let keyword = line.range(of: "#if") ?? line.range(of: "#elseif") else { continue }
                var rest = line[keyword.upperBound...]
                if let comment = rest.range(of: "//") { rest = rest[..<comment.lowerBound] }
                names.formUnion(customNames(in: rest))
            }
        }
        return names
    }

    private static func customNames(in condition: Substring) -> Set<String> {
        var names: Set<String> = []
        var name = ""
        var depth = 0  // inside the parentheses of a platform condition
        let characters = Array(condition) + [" "]
        for (index, character) in characters.enumerated() {
            if depth > 0 {
                depth += character == "(" ? 1 : character == ")" ? -1 : 0
            } else if character.isLetter || character.isNumber || character == "_" {
                name.append(character)
            } else if !name.isEmpty {
                if characters[index...].first(where: { !$0.isWhitespace }) == "(" {
                    if character == "(" { depth = 1 }
                } else if name != "true", name != "false", name.first?.isNumber != true {
                    names.insert(name)
                }
                name = ""
            } else if character == "(", let before = characters[..<index].last(where: { !$0.isWhitespace }),
                before.isLetter || before.isNumber || before == "_"
            {
                depth = 1
            }
        }
        return names
    }

    static func defines(_ arguments: [String], _ name: String) -> Bool {
        arguments.indices.contains { index in
            arguments[index] == "-D" + name || (arguments[index] == "-D" && arguments.dropFirst(index + 1).first == name)
        }
    }

    /// `arguments` without `-D name` (`-Dname`, and the Clang importer's `-Xcc -Dname`).
    static func removing(_ name: String, from arguments: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            let next = index + 1 < arguments.count ? arguments[index + 1] : nil
            if (argument == "-D" && next == name) || (argument == "-Xcc" && (next == "-D" + name || next?.hasPrefix("-D\(name)=") == true))
            {
                index += 2
                continue
            }
            if argument != "-D" + name { result.append(argument) }
            index += 1
        }
        return result
    }

    static let category = "build configurations"

    /// `functions` with no verdict left proved, when the release build could not be compiled (`failure`) or depends on
    /// a condition that is not known.
    static func unproved(_ functions: [FunctionReport], unknown: Set<String>, failure: String?) -> [FunctionReport] {
        guard let reason = reason(unknown: unknown, failure: failure) else { return functions }
        return functions.map { report in
            guard report.status.isProved else { return report }
            var result = report
            result.status = .unsupported
            result.category = category
            result.detail = reason
            result.hint = Verifier.hint(forCategory: category)
            result.assumptions = nil
            return result
        }
    }

    static func unproved(_ results: [RelationalResult]?, unknown: Set<String>, failure: String?) -> [RelationalResult]? {
        guard let reason = reason(unknown: unknown, failure: failure) else { return results }
        return results?.map { result in
            guard result.verdict == .proved else { return result }
            var unproved = RelationalResult(request: result.request, verdict: .unknown, detail: reason)
            unproved.inputType = result.inputType
            return unproved
        }
    }

    private static func reason(unknown: Set<String>, failure: String?) -> String? {
        if let failure { return "the release build (without DEBUG) does not compile: " + failure.prefix(400) }
        if unknown.isEmpty { return nil }
        let names = unknown.sorted().joined(separator: ", ")
        return "the code tests #if \(names), and only one build's flags are known: nothing is proved for both builds"
    }
}

/// The conditions a package target defines in one configuration only, as its manifest says.
struct ManifestConditions: Equatable {
    var debugOnly: Set<String> = []
    var releaseOnly: Set<String> = []
    /// Defined in one configuration on some platforms or traits only: not known.
    var unknown: Set<String> = []

    /// Those of the package target whose sources include `files`; nil when there is none or its manifest cannot be read.
    static func of(_ files: [String]) -> Self? {
        let generated = ["/.build/", "/DerivedData/", "/Build/Intermediates"]
        guard let file = files.first(where: { file in !generated.contains { file.contains($0) } }) else { return nil }
        let source = URL(fileURLWithPath: file).resolvingSymlinksInPath().path
        var directory = URL(fileURLWithPath: source).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path) {
            if directory.path == "/" { return nil }
            directory = directory.deletingLastPathComponent()
        }
        let root = directory.path
        guard let manifest = try? PackageManifest.read(root: root) else { return nil }  // miss: every condition is unknown
        let types: Set = ["regular", "executable", "macro", "test"]
        let targets = manifest.sourceTargets(root: root, types: types).filter { target in
            target.files.contains { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == source }
        }
        guard targets.count == 1, let target = manifest.targets.first(where: { $0.name == targets[0].name }) else { return nil }
        return Self(target.settings ?? [])
    }

    init(_ settings: [PackageManifest.Setting]) {
        var always: Set<String> = []
        var restricted: Set<String> = []  // some platforms or traits only
        var byConfiguration: [String: Set<String>] = [:]
        for setting in settings where setting.tool == "swift" {
            let names = setting.kind.conditions
            let condition = setting.condition
            let everywhere = (condition?.platformNames ?? []).isEmpty && (condition?.traits ?? []).isEmpty
            if !everywhere {
                restricted.formUnion(names)
                if condition?.config != nil { unknown.formUnion(names) }
            } else if let configuration = condition?.config {
                byConfiguration[configuration, default: []].formUnion(names)
            } else {
                always.formUnion(names)
            }
        }
        let debug = byConfiguration["debug", default: []]
        let release = byConfiguration["release", default: []]
        unknown.formUnion(restricted.intersection(debug.union(release)))
        unknown.subtract(always)
        debugOnly = debug.subtracting(release).subtracting(always).subtracting(unknown)
        releaseOnly = release.subtracting(debug).subtracting(always).subtracting(unknown)
    }
}
