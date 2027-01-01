import Foundation
import SFSIL
import SFVerifyKit
import Testing

/// Found by the verdict fuzzer: the report of a failed compile cut the compiler's output at 8000 characters, so
/// enough warnings pushed the error itself out of the message.
@Suite struct CompilerFailureTests {
    @Test func theErrorSurvivesManyWarnings() throws {
        let directory = NSTemporaryDirectory() + "sfv-failure-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let file = directory + "/noisy.swift"
        let noise = (0..<120).map { "func noisy\($0)() { let unused\($0) = 1 }" }
        try (noise + ["func broken() -> Int { missingName }"]).joined(separator: "\n")
            .write(toFile: file, atomically: true, encoding: .utf8)
        do {
            _ = try ModuleCompiler.compile(CompileOptions(files: [file], moduleName: "Noisy"))
            Issue.record("the file compiled")
        } catch SILError.compilerFailed(let message) {
            #expect(message.contains("cannot find 'missingName' in scope"), "\(message.suffix(600))")
            #expect(message.count <= 8000)
        }
    }

    @Test func aBuildLogShowsItsDiagnosticsWithoutTheCommandLines() {
        let log = """
            Copy Demo.swiftdoc (arm64)
                builtin-copy -exclude .git -rename a.swiftdoc b.swiftdocerror: SwiftCompile failed. Command line:
            /tmp/pkg/Sources/Demo/Demo.swift:1:31: \u{1B}[1;31merror: \u{1B}[1;39mcannot find 'missingName' in scope\u{1B}[0;0m
            1 | public func broken() -> Int { missingName }
              |                               `- error: cannot find 'missingName' in scope
            2 |
            Failed frontend command:
            /usr/bin/swift-frontend -frontend -c -primary-file /tmp/pkg/Sources/Demo/Demo.swift
            error: Build failed
            """
        #expect(
            ModuleCompiler.errorDiagnostics(in: log) == """
                /tmp/pkg/Sources/Demo/Demo.swift:1:31: error: cannot find 'missingName' in scope
                1 | public func broken() -> Int { missingName }
                  |                               `- error: cannot find 'missingName' in scope
                2 |
                """)
        #expect(ModuleCompiler.errorDiagnostics(in: "error: Build failed\nerror: fatalError") == nil)
    }
}
