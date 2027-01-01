import Foundation

/// One frame of an address, innermost first when several are inlined into one another.
struct Frame: Equatable {
    var name: String
    /// Nil when the compiler wrote the code and no source file holds it.
    var file: String?
    var line = 0
}

/// Names addresses with `atos`, which ships with Xcode and reads the inlined frames of a dSYM.
enum Symbolicator {
    static func frames(for addresses: [UInt64], debugFile: URL, textAddress: UInt64) throws -> [UInt64: [Frame]] {
        guard !addresses.isEmpty else { return [:] }
        let list = FileManager.default.temporaryDirectory.appendingPathComponent("swiftformal-\(UUID().uuidString).txt")
        try addresses.map { "0x" + String($0, radix: 16) }.joined(separator: "\n").write(to: list, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: list) }
        let output = try Tool.run([
            "atos", "-o", debugFile.path, "-arch", "arm64", "-l", "0x" + String(textAddress, radix: 16), "-i", "--fullPath", "-f",
            list.path,
        ])
        let blocks = parse(output)
        guard blocks.count == addresses.count else {
            throw CrashMapError("atos named \(blocks.count) of \(addresses.count) addresses in \(debugFile.lastPathComponent)")
        }
        var paths = ResolvedPaths()
        return Dictionary(
            zip(addresses, blocks.map { block in block.map { paths.resolve($0) } }), uniquingKeysWith: { first, _ in first })
    }

    /// Debug information names each file many times; each is resolved once.
    private struct ResolvedPaths {
        private var known: [String: String] = [:]

        mutating func resolve(_ frame: Frame) -> Frame {
            guard let file = frame.file else { return frame }
            var frame = frame
            if let resolved = known[file] {
                frame.file = resolved
            } else {
                frame.file = CrashMap.canonical(file)
                known[file] = frame.file
            }
            return frame
        }
    }

    /// Where each of these Swift symbols is declared, keyed by its address, read from the debug file's name index.
    static func declarations(of symbols: [String], debugFile: URL) throws -> [UInt64: Frame] {
        var found: [UInt64: Frame] = [:]
        for start in stride(from: 0, to: symbols.count, by: 200) {
            let names = symbols[start..<min(start + 200, symbols.count)].map { "--name=" + $0.drop { $0 == "_" } }
            let output = try Tool.run(["dwarfdump", "--arch=arm64"] + names + [debugFile.path])
            found.merge(parseDeclarations(output)) { first, _ in first }
        }
        var paths = ResolvedPaths()
        return found.mapValues { paths.resolve($0) }
    }

    /// `dwarfdump` output: entries that start with their offset, each followed by its attributes.
    static func parseDeclarations(_ output: String) -> [UInt64: Frame] {
        var found: [UInt64: Frame] = [:]
        var address: UInt64?
        var frame = Frame(name: "")
        func close() {
            if let address, frame.file != nil, frame.line > 0 { found[address] = frame }
            (address, frame) = (nil, Frame(name: ""))
        }
        for line in output.split(separator: "\n") {
            if line.hasPrefix("0x") {
                close()
                continue
            }
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \t()\""))
            switch parts[0] {
            case "DW_AT_low_pc": address = UInt64(value.dropFirst(2), radix: 16)
            case "DW_AT_decl_file": if isSourceFile(value) { frame.file = value }
            case "DW_AT_decl_line": frame.line = Int(value) ?? 0
            case "DW_AT_name": frame.name = value
            default: break
            }
        }
        close()
        return found
    }

    /// `atos -i` output: a block of frames per address, each followed by an empty line. An address with no name gets an
    /// empty line for its block.
    static func parse(_ output: String) -> [[Frame]] {
        var lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        var blocks: [[Frame]] = []
        var block: [Frame] = []
        var separatorDue = false
        for line in lines {
            if !line.isEmpty {
                block.append(frame(String(line)))
            } else if separatorDue {
                separatorDue = false
            } else {
                separatorDue = block.isEmpty
                blocks.append(block)
                block = []
            }
        }
        if !block.isEmpty { blocks.append(block) }
        return blocks
    }

    /// `name (in binary) (/path/File.swift:12)`, or `name (in binary) + 28` without line information.
    private static func frame(_ line: String) -> Frame {
        guard let binary = line.range(of: " (in ") else { return Frame(name: line) }
        var frame = Frame(name: String(line[..<binary.lowerBound]))
        let rest = line[binary.upperBound...]
        guard let open = rest.range(of: ") ("), rest.hasSuffix(")") else { return frame }
        let location = rest[open.upperBound..<rest.index(before: rest.endIndex)]
        guard let colon = location.lastIndex(of: ":"), let number = Int(location[location.index(after: colon)...]) else { return frame }
        let path = String(location[..<colon])
        if isSourceFile(path), number > 0 {
            frame.file = path
            frame.line = number
        }
        return frame
    }

    /// Macro expansion buffers, synthesized code and the standard library's build paths name no file a user can open.
    private static func isSourceFile(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.hasSuffix("<compiler-generated>") && !path.contains("@__swiftmacro")
            && !path.contains("/swift/stdlib/")
    }
}
