import Foundation

/// A tiny arm64 Mach-O image: `__text` with the given functions, call stubs for external symbols, and a UUID.
struct MachOFixture {
    static let textAddress: UInt64 = 0x1000
    static let stubSize = 12

    var functions: [(name: String, code: [UInt32])]
    var externals: [String] = []
    var uuid: UInt8 = 0

    static let brk: UInt32 = 0xd420_0020
    static let ret: UInt32 = 0xd65f_03c0

    static func bl(from: UInt64, to: UInt64) -> UInt32 {
        0x9400_0000 | UInt32(truncatingIfNeeded: (Int64(to) - Int64(from)) / 4) & 0x03ff_ffff
    }

    var codeSize: UInt64 { functions.reduce(0) { $0 + UInt64($1.code.count * 4) } }

    func address(of index: Int) -> UInt64 {
        Self.textAddress + functions.prefix(index).reduce(0) { $0 + UInt64($1.code.count * 4) }
    }

    func stubAddress(_ index: Int) -> UInt64 { Self.textAddress + codeSize + UInt64(index * Self.stubSize) }

    var data: Data {
        let commands = (72 + 2 * 80) + 24 + 80 + 24
        let codeOffset = 32 + commands
        let stubOffset = codeOffset + Int(codeSize)
        let indirectOffset = stubOffset + externals.count * Self.stubSize
        let symbolOffset = indirectOffset + externals.count * 4
        let names = functions.map(\.name) + externals
        let stringOffset = symbolOffset + names.count * 16

        var output = Data()
        func u8(_ value: UInt8) { output.append(value) }
        func u32(_ value: Int) { withUnsafeBytes(of: UInt32(truncatingIfNeeded: value).littleEndian) { output.append(contentsOf: $0) } }
        func u64(_ value: UInt64) { withUnsafeBytes(of: value.littleEndian) { output.append(contentsOf: $0) } }
        func name(_ value: String) {
            var bytes = Array(value.utf8)
            bytes += Array(repeating: 0, count: 16 - bytes.count)
            output.append(contentsOf: bytes)
        }
        func section(_ section: String, address: UInt64, size: Int, offset: Int, stubSize: Int = 0) {
            name(section)
            name("__TEXT")
            u64(address)
            u64(UInt64(size))
            // S_SYMBOL_STUBS is 0x8.
            for value in [offset, 2, 0, 0, stubSize > 0 ? 0x8 : 0, 0, stubSize, 0] { u32(value) }
        }

        for value in [0xfeed_facf, 0x0100_000c, 0, 2, 4, commands, 0, 0] { u32(value) }
        u32(0x19)
        u32(72 + 2 * 80)
        name("__TEXT")
        u64(Self.textAddress)
        u64(0x4000)
        u64(0)
        u64(0x4000)
        for value in [5, 5, 2, 0] { u32(value) }
        section("__text", address: Self.textAddress, size: Int(codeSize), offset: codeOffset)
        section(
            "__stubs", address: Self.textAddress + codeSize, size: externals.count * Self.stubSize, offset: stubOffset,
            stubSize: Self.stubSize)
        for value in [0x2, 24, symbolOffset, names.count, stringOffset, 0] { u32(value) }
        u32(0xb)
        u32(80)
        for index in 0..<18 { u32(index == 12 ? indirectOffset : index == 13 ? externals.count : 0) }
        u32(0x1b)
        u32(24)
        output.append(contentsOf: (0..<16).map { UInt8($0) + uuid })

        for function in functions { for word in function.code { u32(Int(word)) } }
        output.append(Data(count: externals.count * Self.stubSize))
        for index in externals.indices { u32(functions.count + index) }
        var strings = Data([0])
        for (index, symbol) in names.enumerated() {
            u32(strings.count)
            let defined = index < functions.count
            u8(defined ? 0x0f : 0x01)
            u8(defined ? 1 : 0)
            u8(0)
            u8(0)
            u64(defined ? address(of: index) : 0)
            strings.append(contentsOf: Array(symbol.utf8) + [0])
        }
        output.append(strings)
        return output
    }
}
