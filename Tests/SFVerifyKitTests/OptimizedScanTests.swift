import Foundation
import Testing

@testable import SFSIL
@testable import SFVerifyKit

/// `sfverify -O` checks the optimized code. The optimizer deletes a function nothing calls, so without
/// `-enable-testing` a whole file could scan as "0 functions" with nothing to report.
@Suite struct OptimizedScanTests {
    @Test func anUnusedInternalFunctionIsStillChecked() throws {
        let dir = NSTemporaryDirectory() + "sfv-optimized-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let file = dir + "/Unused.swift"
        try "func half(_ x: Int) -> Int { 100 / x }\n".write(toFile: file, atomically: true, encoding: .utf8)
        var compile = CompileOptions(files: [file], moduleName: "Unused")
        compile.optimization = .speed

        let report = try SFVerify.run(compile, VerifyOptions())

        #expect(report.functions.map(\.status) == [.mayTrap], "\(report.functions.map(\.name))")
    }
}
