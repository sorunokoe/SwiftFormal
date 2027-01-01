import Foundation
import Testing

@testable import SFVerifyKit

/// A scan compiles a module for a debug and for a release build from the debug build's flags. The release build must
/// compile without `DEBUG` and with the manifest's release settings, and where that cannot be known, nothing is proved.
@Suite struct BuildConditionTests {
    static func scan(
        _ source: String, arguments: [String] = ["-D", "DEBUG"], fromBuild: Bool = false,
        configurations: [BuildConfiguration] = [.debug, .release]
    ) throws -> ScanReport {
        let directory = NSTemporaryDirectory() + "sfv-conditions-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let file = directory + "/App.swift"
        try source.write(toFile: file, atomically: true, encoding: .utf8)
        var options = CompileOptions(files: [file], moduleName: "App", extraArguments: arguments)
        options.flagsFromBuild = fromBuild
        var verify = VerifyOptions()
        verify.configurations = configurations
        return try SFVerify.run(options, verify)
    }

    static func function(_ name: String, _ report: ScanReport) throws -> FunctionReport {
        try #require(report.functions.first { $0.name.hasPrefix(name + "(") }, "\(report.functions.map(\.name))")
    }

    @Test func aReleaseBuildCompilesWithoutDEBUG() throws {
        let report = try Self.scan(
            """
            public func half(_ n: Int) -> Int {
                #if DEBUG
                return n
                #else
                return 10 / (n &- n)
                #endif
            }

            #if DEBUG
            let divisor = 1
            #else
            let divisor = 0
            #endif
            public func ratio(_ n: Int8) -> Int { 10 / divisor }

            #if DEBUG
            public func debugOnly(_ n: Int8) -> Int8 { n / 2 }
            #else
            public func releaseOnly(_ n: Int8) -> Int8 { 10 / (n &- n) }
            #endif
            """)
        let half = try Self.function("half", report)
        #expect(half.status == .mayTrap, "\(half)")
        #expect(half.counterexample?.failure.hasPrefix("in a release build") == true, "\(half)")
        // A constant behind `#if`, folded into the function.
        #expect(try Self.function("ratio", report).status.isProved == false)
        #expect(try Self.function("debugOnly", report).status == .safe)
        #expect(try Self.function("releaseOnly", report).status == .mayTrap)
    }

    @Test func aConditionOfUnknownReleaseValueProvesNothing() throws {
        let source = """
            public func pick(_ n: Int8) -> Int8 {
                #if FAST && os(macOS)
                return n
                #else
                return n / 2
                #endif
            }
            """
        let unknown = try Self.function("pick", try Self.scan(source, arguments: ["-D", "DEBUG", "-D", "FAST"], fromBuild: true))
        #expect(unknown.status == .unsupported, "\(unknown)")
        #expect(unknown.category == "build configurations")
        #expect(unknown.detail?.contains("FAST") == true, "\(unknown)")
        // A scan of the release build alone makes a claim about it too.
        let release = try Self.scan(source, arguments: ["-D", "DEBUG", "-D", "FAST"], fromBuild: true, configurations: [.release])
        #expect(try Self.function("pick", release).status == .unsupported)
        // The caller's own flags, with no build behind them, are the same in both builds.
        #expect(try Self.function("pick", try Self.scan(source, arguments: ["-D", "FAST"])).status == .safe)
    }

    static let manifest = """
        // swift-tools-version: 6.0
        import PackageDescription
        let package = Package(
            name: "App",
            targets: [
                .target(
                    name: "App",
                    swiftSettings: [
                        .define("FAST", .when(configuration: .debug)), .define("SHIPPING", .when(configuration: .release)),
                        .define("ALWAYS"),
                    ])
            ])
        """

    static let packageSource = """
        public func fast(_ n: Int) -> Int {
            #if FAST
            return n
            #else
            return 10 / (n &- n)
            #endif
        }
        public func shipping(_ n: Int) -> Int {
            #if SHIPPING
            return 10 / (n &- n)
            #else
            return n
            #endif
        }
        public func always(_ n: Int) -> Int {
            #if ALWAYS
            return n
            #else
            return 10 / (n &- n)
            #endif
        }
        """

    @Test func aPackageTargetTakesItsReleaseSettingsFromTheManifest() throws {
        let root = NSTemporaryDirectory() + "sfv-conditions-package-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root + "/Sources/App", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        try Self.manifest.write(toFile: root + "/Package.swift", atomically: true, encoding: .utf8)
        let file = root + "/Sources/App/App.swift"
        try Self.packageSource.write(toFile: file, atomically: true, encoding: .utf8)
        var options = CompileOptions(files: [file], moduleName: "App", extraArguments: ["-D", "DEBUG", "-D", "FAST", "-D", "ALWAYS"])
        options.flagsFromBuild = true
        let report = try SFVerify.run(options)
        #expect(try Self.function("fast", report).status == .mayTrap)
        #expect(try Self.function("shipping", report).status == .mayTrap)
        #expect(try Self.function("always", report).status == .safe)
    }
}
