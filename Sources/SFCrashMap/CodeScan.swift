/// The few ARM64 instructions that matter to the crash map. Every instruction is 4 bytes.
enum ARM64 {
    /// `brk`, which Swift uses for runtime failures. The pointer authentication failures of arm64e are not Swift's.
    static func isTrap(_ instruction: UInt32) -> Bool {
        instruction & 0xffe0_001f == 0xd420_0000 && (instruction >> 5) & 0xfff0 != 0xc470
    }

    /// The target of `bl` or `b`.
    static func branchTarget(_ instruction: UInt32, at address: UInt64) -> UInt64? {
        guard instruction & 0x7c00_0000 == 0x1400_0000 else { return nil }
        let words = Int64(Int32(bitPattern: instruction << 6) >> 6)
        return UInt64(bitPattern: Int64(bitPattern: address) &+ words &* 4)
    }

    static func isCall(_ instruction: UInt32) -> Bool { instruction & 0xfc00_0000 == 0x9400_0000 }

    /// The value of `mov wN, #imm` / `mov xN, #imm` into `register`.
    static func movedImmediate(_ instruction: UInt32, into register: UInt32) -> UInt32? {
        guard instruction & 0x7fe0_0000 == 0x5280_0000, instruction & 0x1f == register else { return nil }
        return (instruction >> 5) & 0xffff
    }
}

/// One function of the image and the places in it that matter.
struct ScannedFunction {
    var symbol: String
    var address: UInt64 = 0
    var checks: [Check] = []
    /// Calls to other functions of the image: where, and which function.
    var calls: [(address: UInt64, target: Int)] = []

    struct Check {
        let address: UInt64
        /// Nil for a `brk`: the reason is in the debug information.
        let reason: String?
        /// The function of the image called just before a `brk`, which may never return.
        var after: Int?
    }
}

/// Reads the instructions of each function of an image.
struct CodeScan {
    private let image: MachOImage
    private let bytes: [UInt8]
    private let starts: [MachOImage.Symbol]
    /// Function start address → its index.
    private let index: [UInt64: Int]

    static func functions(of image: MachOImage) -> [ScannedFunction] {
        let scan = Self(image)
        return scan.starts.indices.map(scan.function)
    }

    private init(_ image: MachOImage) {
        self.image = image
        bytes = [UInt8](image.code)
        var starts: [MachOImage.Symbol] = []
        for symbol in image.symbols where symbol.address != starts.last?.address { starts.append(symbol) }
        self.starts = starts
        index = Dictionary(uniqueKeysWithValues: starts.enumerated().map { ($0.element.address, $0.offset) })
    }

    private func instruction(_ address: UInt64) -> UInt32 {
        let start = Int(address - image.codeAddress)
        return UInt32(bytes[start]) | UInt32(bytes[start + 1]) << 8 | UInt32(bytes[start + 2]) << 16
            | UInt32(bytes[start + 3]) << 24
    }

    /// What the instruction before the current one called, for the `brk` that may follow it.
    private struct PreviousCall {
        var local: Int?
        var failed = false
    }

    private func function(_ number: Int) -> ScannedFunction {
        let symbol = starts[number]
        var function = ScannedFunction(symbol: symbol.name, address: symbol.address)
        let end = image.codeAddress + UInt64(bytes.count)
        let limit = min(number + 1 < starts.count ? starts[number + 1].address : end, end)
        var address = max(symbol.address, image.codeAddress)
        var previous = PreviousCall()
        while address + 4 <= limit {
            previous = read(address, in: &function, limit: limit, previous: previous)
            address += 4
        }
        return function
    }

    private func read(_ address: UInt64, in function: inout ScannedFunction, limit: UInt64, previous: PreviousCall) -> PreviousCall {
        let word = instruction(address)
        if ARM64.isTrap(word) {
            // The `brk` after a failure call is that call's, already listed.
            if !previous.failed { function.checks.append(.init(address: address, reason: nil, after: previous.local)) }
            return PreviousCall()
        }
        guard let target = ARM64.branchTarget(word, at: address), target < function.address || target >= limit else {
            return PreviousCall()
        }
        if let name = image.stubs[target] {
            guard let reason = reason(calling: name, before: address, from: function.address) else { return PreviousCall() }
            function.checks.append(.init(address: address, reason: reason))
            return PreviousCall(failed: ARM64.isCall(word))
        }
        guard let local = index[target] else { return PreviousCall() }
        function.calls.append((address, local))
        return PreviousCall(local: ARM64.isCall(word) ? local : nil)
    }

    private func reason(calling name: String, before address: UInt64, from start: UInt64) -> String? {
        if let reason = RuntimeCalls.failureReason(name) { return reason }
        if let library = RuntimeCalls.trappingLibraryCall(name) { return "\(library) with a bad argument" }
        guard name == "_swift_dynamicCast" else { return nil }
        // The fifth argument holds the cast flags; bit 0 means the cast must succeed. `as?` passes it as 0.
        var back = address
        while back >= start + 4, address - back < 48 {
            back -= 4
            if let flags = ARM64.movedImmediate(instruction(back), into: 4) { return flags & 1 == 1 ? RuntimeCalls.forcedCast : nil }
        }
        // Flags that cannot be read: list the cast rather than miss a forced one.
        return RuntimeCalls.forcedCast
    }
}
