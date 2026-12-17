#if (os(macOS) || os(Linux)) && compiler(>=6.3)
    import SFBV
    import SFCNF
    import Testing

    /// A binary operation on bit vectors of different widths is an encoder bug. Before the guards, a narrower right operand
    /// trapped on an index and a wider one was cut to the left operand's width without a word, so a circuit could say
    /// something other than the code. Each operation must now stop at its entry.
    @Suite struct WidthGuardTests {
        /// Each binary operation by name; a name crosses into the exit test, a closure cannot.
        static let operations: [String: @Sendable (CNFBuilder, BV, BV) -> Void] = [
            "add": { _ = $0.add($1, $2) }, "sub": { _ = $0.sub($1, $2) }, "mul": { _ = $0.mul($1, $2) },
            "addSigned": { _ = $0.addSigned($1, $2) }, "subSigned": { _ = $0.subSigned($1, $2) },
            "eq": { _ = $0.eq($1, $2) }, "ult": { _ = $0.ult($1, $2) }, "slt": { _ = $0.slt($1, $2) },
            "select": { _ = $0.select($0.fresh(), $1, $2) },
            "signedAddOverflows": { _ = $0.signedAddOverflows($1, $2) },
            "signedSubOverflows": { _ = $0.signedSubOverflows($1, $2) },
            "signedMulOverflows": { _ = $0.signedMulOverflows($1, $2) },
            "unsignedDivide": { _ = $0.unsignedDivide($1, $2) }, "signedDivide": { _ = $0.signedDivide($1, $2) },
        ]
        static let names = operations.keys.sorted()

        static func run(_ name: String, _ c: CNFBuilder, _ a: BV, _ b: BV) {
            guard let operation = operations[name] else {
                Issue.record("unknown operation \(name)")
                return
            }
            operation(c, a, b)
        }

        /// `wideRight`: an 8-bit left operand with a 16-bit right one; otherwise the other way round.
        @Test(arguments: names, [true, false])
        func mismatchedWidthsStop(name: String, wideRight: Bool) async {
            await #expect(processExitsWith: .failure) { [name, wideRight] in
                let c = CNFBuilder()
                WidthGuardTests.run(name, c, c.input(width: wideRight ? 8 : 16), c.input(width: wideRight ? 16 : 8))
            }
        }

        /// Control: the same operations at one width run.
        @Test(arguments: names)
        func matchingWidthsRun(name: String) {
            let c = CNFBuilder()
            WidthGuardTests.run(name, c, c.input(width: 8), c.input(width: 8))
        }

        @Test func extensionAndTruncationCheckTheirTargetWidth() async {
            await #expect(processExitsWith: .failure) {
                let c = CNFBuilder()
                _ = c.signExtend(c.input(width: 16), to: 8)
            }
            await #expect(processExitsWith: .failure) {
                let c = CNFBuilder()
                _ = c.zeroExtend(c.input(width: 16), to: 8)
            }
            await #expect(processExitsWith: .failure) {
                let c = CNFBuilder()
                _ = c.truncate(c.input(width: 8), to: 16)
            }
        }
    }
#endif
