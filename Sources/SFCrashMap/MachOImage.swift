package import Foundation

/// A file the crash map cannot read, or inputs that do not fit together. The crash map stops instead of listing less.
package struct CrashMapError: Error, CustomStringConvertible {
    /// What is wrong, and what to do about it.
    package let description: String

    /// An error with this message.
    package init(_ description: String) { self.description = description }
}

/// The parts of a 64-bit Mach-O image the crash map reads: code, symbol names, call stubs and the UUID.
/// A universal file is read as its arm64 slice.
package struct MachOImage {
    /// A function name and its address.
    package struct Symbol: Hashable {
        /// Where the function starts.
        package let address: UInt64
        /// The mangled name.
        package let name: String
    }

    /// The build's identifier, which its dSYM shares.
    package private(set) var uuid = ""
    /// Address of the `__TEXT` segment: what `atos -l` needs.
    package private(set) var textAddress: UInt64 = 0
    /// The `__text` section.
    package private(set) var code = Data()
    /// Where the `__text` section is loaded.
    package private(set) var codeAddress: UInt64 = 0
    /// Symbols defined in `__text`, sorted by address.
    package private(set) var symbols: [Symbol] = []
    /// Call stub address → the external symbol it calls.
    package private(set) var stubs: [UInt64: String] = [:]

    private struct Section {
        let name: String
        let address: UInt64, size: UInt64
        let offset: Int
        let kind: UInt32, reserved1: Int, reserved2: Int
    }

    private struct SymbolTable {
        var offset = 0, count = 0, strings = 0
    }

    /// The load commands that are read.
    private struct Layout {
        var sections: [Section] = []
        var symbols = SymbolTable()
        var indirectOffset = 0, indirectCount = 0
    }

    /// Reads a file; errors name it.
    package init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        do {
            try self.init(data: data)
        } catch let error as CrashMapError {
            throw CrashMapError("\(url.path): \(error.description)")
        }
    }

    /// Reads a thin or universal Mach-O file.
    package init(data: Data) throws {
        let reader = try ByteReader(data: data).arm64Slice()
        guard try reader.u32(0) == 0xfeed_facf else { throw CrashMapError("not a 64-bit Mach-O file") }
        let layout = try readLoadCommands(reader)
        guard let textIndex = layout.sections.firstIndex(where: { $0.name == "__text" }) else { return }
        let text = layout.sections[textIndex]
        codeAddress = text.address
        // A dSYM keeps the section headers and symbols but none of the code.
        if text.offset != 0 { code = try reader.bytes(text.offset, Int(text.size)) }
        try readSymbols(reader, table: layout.symbols, textSection: textIndex + 1)
        try readStubs(reader, layout: layout)
    }

    /// Whether a file is a program, for any architecture: an executable, a library or a loadable bundle. A dSYM, an
    /// object file or any other file is not.
    static func isProgram(contentsOf url: URL) throws -> Bool {
        let reader = ByteReader(data: try Data(contentsOf: url, options: .mappedIfSafe))
        guard reader.data.count >= 28 else { return false }
        var start = 0
        let magic = try reader.u32(0).byteSwapped
        if magic == 0xcafe_babe || magic == 0xcafe_babf {
            // Java class files start alike; their version is where a universal file counts its slices.
            guard (1...16).contains(try reader.u32(4).byteSwapped) else { return false }
            start = magic == 0xcafe_babf ? Int(try reader.u64(16).byteSwapped) : Int(try reader.u32(16).byteSwapped)
        }
        let header = try reader.u32(start)
        guard header == 0xfeed_facf || header == 0xfeed_face else { return false }
        return [2, 6, 8].contains(try reader.u32(start + 12))  // MH_EXECUTE, MH_DYLIB, MH_BUNDLE
    }

    /// Names from the dSYM, which keeps the ones a stripped binary lost.
    mutating func addSymbols(_ more: [Symbol]) {
        symbols = Set(symbols).union(more).sorted { ($0.address, $0.name) < ($1.address, $1.name) }
    }

    private mutating func readLoadCommands(_ reader: ByteReader) throws -> Layout {
        var layout = Layout()
        var offset = 32
        for _ in 0..<Int(try reader.u32(16)) {
            let command = try reader.u32(offset)
            let size = Int(try reader.u32(offset + 4))
            guard size >= 8 else { throw CrashMapError("a load command is too short") }
            switch command {
            case 0x19: layout.sections += try readSegment(reader, at: offset)  // LC_SEGMENT_64
            case 0x2:  // LC_SYMTAB
                layout.symbols = SymbolTable(
                    offset: Int(try reader.u32(offset + 8)), count: Int(try reader.u32(offset + 12)),
                    strings: Int(try reader.u32(offset + 16)))
            case 0xb:  // LC_DYSYMTAB
                layout.indirectOffset = Int(try reader.u32(offset + 56))
                layout.indirectCount = Int(try reader.u32(offset + 60))
            case 0x1b:  // LC_UUID
                uuid = try reader.bytes(offset + 8, 16).map { String(format: "%02X", $0) }.joined()
            default: break
            }
            offset += size
        }
        return layout
    }

    private mutating func readSegment(_ reader: ByteReader, at offset: Int) throws -> [Section] {
        if try reader.name(offset + 8) == "__TEXT" { textAddress = try reader.u64(offset + 24) }
        return try (0..<Int(try reader.u32(offset + 64))).map { index in
            let start = offset + 72 + index * 80
            return Section(
                name: try reader.name(start), address: try reader.u64(start + 32), size: try reader.u64(start + 40),
                offset: Int(try reader.u32(start + 48)), kind: try reader.u32(start + 64) & 0xff,
                reserved1: Int(try reader.u32(start + 68)), reserved2: Int(try reader.u32(start + 72)))
        }
    }

    private mutating func readSymbols(_ reader: ByteReader, table: SymbolTable, textSection: Int) throws {
        for index in 0..<table.count {
            let entry = table.offset + index * 16
            let type = try reader.u8(entry + 4)
            // Skip debugger entries (stabs); keep symbols defined in `__text`.
            guard type & 0xe0 == 0, type & 0x0e == 0x0e, Int(try reader.u8(entry + 5)) == textSection else { continue }
            let name = try reader.symbolName(index, table: table.offset, strings: table.strings)
            if !name.hasPrefix("ltmp") { symbols.append(Symbol(address: try reader.u64(entry + 8), name: name)) }
        }
        symbols.sort { ($0.address, $0.name) < ($1.address, $1.name) }
    }

    private mutating func readStubs(_ reader: ByteReader, layout: Layout) throws {
        let table = layout.symbols
        for section in layout.sections where section.kind == 0x8 && section.reserved2 > 0 {  // S_SYMBOL_STUBS
            for stub in 0..<Int(section.size) / section.reserved2 where section.reserved1 + stub < layout.indirectCount {
                let index = try reader.u32(layout.indirectOffset + (section.reserved1 + stub) * 4)
                // INDIRECT_SYMBOL_LOCAL and INDIRECT_SYMBOL_ABS have no name.
                guard index & 0xc000_0000 == 0, Int(index) < table.count else { continue }
                stubs[section.address + UInt64(stub * section.reserved2)] = try reader.symbolName(
                    Int(index), table: table.offset, strings: table.strings)
            }
        }
    }
}

/// Bounds-checked little-endian reads.
private struct ByteReader {
    let data: Data

    func bytes(_ offset: Int, _ count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset <= data.count - count else { throw CrashMapError("the file is cut short") }
        let start = data.startIndex + offset
        return data.subdata(in: start..<start + count)
    }

    private func load<T: FixedWidthInteger>(_ offset: Int, as _: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard offset >= 0, offset <= data.count - size else { throw CrashMapError("the file is cut short") }
        let start = data.startIndex + offset
        return (0..<size).reversed().reduce(0) { value, byte in value << 8 | T(data[start + byte]) }
    }

    func u8(_ offset: Int) throws -> UInt8 { try load(offset, as: UInt8.self) }
    func u32(_ offset: Int) throws -> UInt32 { try load(offset, as: UInt32.self) }
    func u64(_ offset: Int) throws -> UInt64 { try load(offset, as: UInt64.self) }

    /// A fixed 16-byte segment or section name.
    func name(_ offset: Int) throws -> String { try text(try bytes(offset, 16)) }

    func symbolName(_ index: Int, table: Int, strings: Int) throws -> String {
        let offset = strings + Int(try u32(table + index * 16))
        guard offset >= 0, offset < data.count else { throw CrashMapError("a symbol name is outside the file") }
        return try text(data[(data.startIndex + offset)...])
    }

    /// The bytes up to the first zero, as text.
    private func text(_ bytes: Data) throws -> String {
        guard let text = String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8) else {
            throw CrashMapError("a name is not text")
        }
        return text
    }

    /// The whole file, or the arm64 slice of a universal one.
    func arm64Slice() throws -> Self {
        let magic = try u32(0).byteSwapped
        guard magic == 0xcafe_babe || magic == 0xcafe_babf else { return self }
        let wide = magic == 0xcafe_babf
        var slices: [Slice] = []
        for index in 0..<Int(try u32(4).byteSwapped) {
            let entry = 8 + index * (wide ? 32 : 20)
            guard try u32(entry).byteSwapped == 0x0100_000c else { continue }  // CPU_TYPE_ARM64
            slices.append(
                Slice(
                    subtype: try u32(entry + 4).byteSwapped & 0x00ff_ffff,
                    offset: wide ? Int(try u64(entry + 8).byteSwapped) : Int(try u32(entry + 8).byteSwapped),
                    size: wide ? Int(try u64(entry + 16).byteSwapped) : Int(try u32(entry + 12).byteSwapped)))
        }
        // Plain arm64 before arm64e.
        guard let slice = slices.min(by: { $0.subtype < $1.subtype }) else {
            throw CrashMapError("no arm64 slice; the crash map reads arm64 code only")
        }
        return Self(data: try bytes(slice.offset, slice.size))
    }

    private struct Slice {
        var subtype: UInt32
        var offset: Int
        var size: Int
    }
}
