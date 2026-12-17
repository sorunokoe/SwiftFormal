import Foundation
import SFGenKit

// sfgen: writes walk domains for a binary framework's types, straight from the compiler's symbol graph.
//
//   sfgen symbols  --module SharedKt --framework-dir <dir> --out <dir> [--sdk iphonesimulator] [--target arm64-apple-ios17.0-simulator]
//                  [--access-level public|internal]
//   sfgen domains  --symbols <dir|file>... --out <file> [--import <Module>...] [--exclude <file>] [--manifest <file>]

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

struct Arguments {
    var flags: [String: [String]] = [:]

    init(_ raw: [String]) {
        var key: String?
        for item in raw {
            if item.hasPrefix("--") {
                key = String(item.dropFirst(2))
                flags[key!, default: []] = flags[key!] ?? []
            } else if let key {
                flags[key, default: []].append(item)
            }
        }
    }

    func values(_ name: String) -> [String] { flags[name] ?? [] }
    func value(_ name: String) -> String? { flags[name]?.first }
    func required(_ name: String) -> String {
        guard let found = value(name) else { fail("missing --\(name)") }
        return found
    }
}

func run(_ launch: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: launch)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

func symbolFiles(_ paths: [String]) -> [URL] {
    var urls: [URL] = []
    for path in paths {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { fail("no such path: \(path)") }
        if isDirectory.boolValue {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
            // `Module@Other.symbols.json` files only extend other modules and carry no new types.
            urls += names.filter { $0.hasSuffix(".symbols.json") && !$0.contains("@") }.sorted()
                .map { URL(fileURLWithPath: path).appendingPathComponent($0) }
        } else {
            urls.append(URL(fileURLWithPath: path))
        }
    }
    return urls
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let command = arguments.first else { fail("usage: sfgen symbols|domains ...") }
let options = Arguments(Array(arguments.dropFirst()))

switch command {
case "symbols":
    let module = options.required("module")
    let output = options.required("out")
    let sdkName = options.value("sdk") ?? "iphonesimulator"
    let target = options.value("target") ?? "arm64-apple-ios17.0-simulator"
    let sdk = try run("/usr/bin/xcrun", ["--sdk", sdkName, "--show-sdk-path"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
    try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
    var extraction = [
        "swift-symbolgraph-extract", "-module-name", module, "-target", target, "-sdk", sdk,
        "-output-dir", output, "-minimum-access-level", options.value("access-level") ?? "public",
    ]
    for directory in options.values("framework-dir") { extraction += ["-F", directory] }
    for directory in options.values("include-dir") { extraction += ["-I", directory] }
    let started = Date()
    let result = try run("/usr/bin/xcrun", extraction)
    print(result.status == 0 ? "extracted \(module) in \(String(format: "%.1f", Date().timeIntervalSince(started))) s" : result.output)
    exit(result.status)

case "domains":
    let started = Date()
    let module: BinaryModule
    do { module = try BinaryModule.load(symbolFiles(options.values("symbols"))) } catch { fail("cannot read symbol graphs: \(error)") }
    var excluded: Set<String> = []
    if let path = options.value("exclude"), let text = try? String(contentsOfFile: path, encoding: .utf8) {
        excluded = Set(text.split(separator: "\n").map { String($0.split(separator: "\t").first ?? "") })
    }
    let result = BinaryDomainWriter.generate(module, imports: options.values("import"), excluded: excluded)
    let out = options.required("out")
    try result.source.write(toFile: out, atomically: true, encoding: .utf8)
    if let manifest = options.value("manifest") {
        let rows =
            ["type\tcategory\tstatus\treason"]
            + result.entries.map { "\($0.type)\t\($0.category.rawValue)\t\($0.status.rawValue)\t\($0.reason)" }
        try (rows.joined(separator: "\n") + "\n").write(toFile: manifest, atomically: true, encoding: .utf8)
    }
    print("sfgen: \(module.types.count) types in \(module.name), \(module.sealed.count) sealed hierarchies")
    for category in [BinaryDomainEntry.Category.enumeration, .sealed, .object, .initializer, .other] {
        let entries = result.entries.filter { $0.category == category }
        guard !entries.isEmpty else { continue }
        let counts = [BinaryDomainEntry.Status.exhaustive, .bounded, .skipped].map { status in
            "\(entries.filter { $0.status == status }.count) \(status.rawValue)"
        }
        print("  \(category.rawValue): \(counts.joined(separator: ", "))")
    }
    if module.sealedEnumsMissing > 0 {
        print("sfgen: \(module.sealedEnumsMissing) onEnum(of:) switches without their enum: extract with --access-level internal")
    }
    var reasons: [String: Int] = [:]
    for entry in result.entries where entry.status == .skipped {
        // The innermost reason: `init(a:): a: no public initializer` counts as `no public initializer`.
        let innermost = entry.reason.replacingOccurrences(of: "^(init\\([^)]*\\): [^ :]+: )+", with: "", options: .regularExpression)
        let key = innermost.replacingOccurrences(of: "\\b[A-Z]\\w*(\\.\\w+)*(<.*>)?", with: "T", options: .regularExpression)
        reasons[key, default: 0] += 1
    }
    for (reason, count) in reasons.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }).prefix(12) {
        print("  \(count)\tskipped: \(reason)")
    }
    print("sfgen: wrote \(out) in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")

default:
    fail("unknown command \(command)")
}
