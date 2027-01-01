import Foundation
import SFProve
import SFSIL
import Testing

/// `static let` and global `let` values whose initializer logic reads (`SILGlobals.swift`), in real `swiftc` output:
/// the addressor's `builtin "once"`, then `pointer_to_address` of the global's address.
enum GlobalFixture {
    static let source = """
        public struct Helper { public var a: Int8; public var b: Int8 }
        public struct Empty { public init() {} }
        public enum Limits {
            public static let helper = Helper(a: 100, b: -100)
            public static let empty = Empty()
            public static let doubled = Limits.helper.a / 2 * 2
            public static var counter = Helper(a: 1, b: 2)
            public static let failing = Helper(a: Limits.helper.a + Limits.helper.a, b: 0)
            public static let shared = Config(scale: 3)
            public static let literal: Int8 = 100
            public static let pair: (Int8, Int8) = (3, 4)
            public static let maybe: Int8? = 5
        }
        public struct Config { public var scale: Int8; public init(scale: Int8) { self.scale = scale } }
        public let topLevel = Helper(a: 7, b: 8)

        public func twiceLiteral(_ x: Int8) -> Int8 { x > Limits.literal ? Limits.literal : x }
        public func twicePair(_ x: Int8) -> Int8 { x > Limits.pair.1 ? Limits.pair.1 : x }
        public func twiceMaybe(_ x: Int8) -> Int8 { x > (Limits.maybe ?? 0) ? (Limits.maybe ?? 1) : x }
        public func plusA(_ x: Int8) -> Int8 { x > 20 ? 0 : x + Limits.helper.a }
        public func plusAOver(_ x: Int8) -> Int8 { x > 30 ? 0 : x + Limits.helper.a }
        public func minusB(_ x: Int8) -> Int8 { x < -20 ? 0 : x + Limits.helper.b }
        public func useEmpty(_ x: Int8) -> Int8 { _ = Limits.empty; return x &+ 1 }
        public func nested(_ x: Int8) -> Int8 { x > 27 ? 0 : x + Limits.doubled }
        public func mutable(_ x: Int8) -> Int8 { x &+ Limits.counter.a }
        public func trapsOnFirstUse(_ x: Int8) -> Int8 { x &+ Limits.failing.b }
        public func scaled(_ x: Int8) -> Int8 { x > 40 || x < -40 ? 0 : x * Limits.shared.scale }
        public func global(_ x: Int8) -> Int8 { x > 120 ? 0 : x + topLevel.a }
        """
    static let module = try! SILCompiler.module(source: source, name: "Gl", optimization: .none)

    static func verdict(_ name: String) throws -> ProofVerdict {
        try SILVerifier.proveAggregate(try module.symbol(module: "Gl", name: name), in: module)
    }
}

@Suite(.tags(.slow)) struct SILGlobalTests {
    @Test func aStaticLetOfAStructIsItsInitialValue() throws {
        for name in ["plusA", "minusB", "useEmpty", "nested", "scaled", "global"] {
            #expect(try GlobalFixture.verdict(name) == .proved, "\(name)")
        }
        guard case .counterexample(let inputs) = try GlobalFixture.verdict("plusAOver") else {
            Issue.record("plusAOver overflows for 28...30")
            return
        }
        #expect(inputs.count == 1 && (28...30).contains(Int8(truncatingIfNeeded: inputs[0])), "\(inputs)")
    }

    @Test func anInitializerThatTrapsTrapsOnFirstUse() throws {
        // `helper.a + helper.a` is 200: the first read of `failing` traps, whatever the input.
        guard case .counterexample = try GlobalFixture.verdict("trapsOnFirstUse") else {
            Issue.record("reading Limits.failing traps")
            return
        }
    }

    @Test func aStaticVarIsNotRead() throws {
        #expect(throws: SILError.self) { try GlobalFixture.verdict("mutable") }
    }

    /// A literal initializer is a `sil_global … = {…}` value, and its addressor has no `builtin "once"`.
    @Test func aStaticallyInitializedLetReadTwiceIsRead() throws {
        for name in ["twiceLiteral", "twicePair", "twiceMaybe"] {
            #expect(try GlobalFixture.verdict(name) == .proved, "\(name)")
        }
    }

    /// A read from another module loads the value through the addressor; it must be the initializer's value.
    @Test func aStaticallyInitializedLetOfAnotherModuleIsItsValue() throws {
        let lib = """
            public enum Limits {
                public static let literal: Int8 = 100
                public static let pair: (Int8, Int8) = (3, 4)
            }
            """
        let client = """
            import Lib
            public func add(_ x: Int8) -> Int8 { x > 27 ? 0 : x + Limits.literal }
            public func addOver(_ x: Int8) -> Int8 { x > 28 ? 0 : x + Limits.literal }
            public func second(_ x: Int8) -> Int8 { x > 123 ? 0 : x + Limits.pair.1 }
            public func secondOver(_ x: Int8) -> Int8 { x > 124 ? 0 : x + Limits.pair.1 }
            """
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/sf-global-lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Lib.swift")
        try lib.write(to: file, atomically: true, encoding: .utf8)
        let swiftc = Process()
        swiftc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        swiftc.arguments = [
            "swiftc", "-emit-module", "-parse-as-library", "-module-name", "Lib", "-emit-module-path",
            directory.appendingPathComponent("Lib.swiftmodule").path, file.path,
        ]
        try swiftc.run()
        swiftc.waitUntilExit()
        try #require(swiftc.terminationStatus == 0)
        var module = try SILCompiler.module(source: client, name: "Cl", optimization: .none, extraArguments: ["-I", directory.path])
        module.link(try SILCompiler.module(source: lib, name: "Lib", optimization: .none))
        func verdict(_ name: String) throws -> ProofVerdict {
            try SILVerifier.proveAggregate(try module.symbol(module: "Cl", name: name), in: module)
        }
        for name in ["add", "second"] { #expect(try verdict(name) == .proved, "\(name)") }
        for name in ["addOver", "secondOver"] {
            guard case .counterexample = try verdict(name) else {
                Issue.record("\(name) overflows")
                continue
            }
        }
    }
}
