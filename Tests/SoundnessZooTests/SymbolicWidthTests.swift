#if (os(macOS) || os(Linux)) && compiler(>=6.3)
    import SFProve
    import Testing

    /// A comparison or `then(_:else:)` over two `SymbolicInt`s of different widths has no Swift meaning: Swift does not
    /// compare `Int8` with `Int16`. Before the width check, `Int8(0) == Int16(256)` was encoded on the low 8 bits only,
    /// so `proveSigned` proved a false claim. Each case must now stop the process instead of answering.
    @Suite struct SymbolicWidthTests {
        @Test func equalityOfDifferentWidthsStops() async {
            await #expect(processExitsWith: .failure) {
                _ = try proveSigned(widths: [8, 16], requires: { $0[0] == 0 && $0[1] == 256 }) { $0[0] == $0[1] }
            }
        }

        @Test func lessThanOfDifferentWidthsStops() async {
            await #expect(processExitsWith: .failure) {
                _ = try proveSigned(widths: [8, 16]) { $0[0] < $0[1] || $0[1] <= $0[0] }
            }
        }

        @Test func lessOrEqualOfDifferentWidthsStops() async {
            await #expect(processExitsWith: .failure) {
                _ = try proveSigned(widths: [16, 8]) { $0[0] <= $0[1] || $0[1] < $0[0] }
            }
        }

        @Test func thenElseOfDifferentWidthsStops() async {
            await #expect(processExitsWith: .failure) {
                _ = try proveSigned(widths: [8, 16]) { v in (v[0] < 0).then(v[0], else: v[1]) == v[0] }
            }
        }

        /// Control: the same claims at one width still run and give the right answers.
        @Test func sameWidthComparisonsStillWork() throws {
            #expect(try proveSigned(widths: [8, 8]) { $0[0] < $0[1] || $0[1] <= $0[0] } == .proved)
            #expect(try proveSigned(widths: [8, 8]) { $0[0] == $0[1] } != .proved)
        }
    }
#endif
