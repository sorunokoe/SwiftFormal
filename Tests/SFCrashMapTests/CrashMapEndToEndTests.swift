import Foundation
import Testing

@testable import SFCrashMap

/// Builds a real program, so it runs in the slow lane.
@Suite struct CrashMapEndToEndSlowTests {
    private let program = """
        @inline(never) func element(_ values: [Int], _ index: Int) -> Int { values[index] }
        @inline(never) func ratio(_ a: Int, _ b: Int) -> Int { a / b }
        @inline(never) func total(_ values: [Int]) -> Int { values.reduce(0, &+) }
        let count = CommandLine.arguments.count
        print(element([1, 2, 3], count), ratio(4, count), total([count]))
        """

    @Test func readsAnExecutableNamedAfterItsProduct() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crash-map-\(UUID().uuidString)")
        let sources = folder.appendingPathComponent("Sources/DemoCLI")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try """
        // swift-tools-version:5.9
        import PackageDescription
        let package = Package(
            name: "Demo", products: [.executable(name: "demo", targets: ["DemoCLI"])],
            targets: [.executableTarget(name: "DemoCLI")])
        """.write(to: folder.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try "print(Int(CommandLine.arguments.last ?? \"\")!)\n"
            .write(to: sources.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)

        let built = try PackageImages(package: folder).build()
        #expect(built.unread.isEmpty)
        let report = try CrashMap(sourceRoot: folder).report(for: built.images)
        #expect(report.spots.contains { $0.file == "Sources/DemoCLI/main.swift" && $0.line == 1 })
    }

    @Test func listsTheChecksTheOptimizerKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crash-map-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("main.swift")
        try program.write(to: source, atomically: true, encoding: .utf8)
        let binary = folder.appendingPathComponent("app")
        let object = folder.appendingPathComponent("main.o")
        // Two steps: the debug information stays in the object file until dsymutil collects it.
        let swiftc = ["xcrun", "--sdk", "macosx", "swiftc", "-O", "-g", "-wmo"]
        try Tool.run(swiftc + ["-c", source.path, "-o", object.path])
        try Tool.run(swiftc + [object.path, "-o", binary.path])
        try Tool.run(["xcrun", "dsymutil", binary.path])

        let report = try CrashMap(sourceRoot: folder).report(for: try BinaryInputs(paths: [binary]).images)
        func reasons(_ line: Int) -> Set<String> { Set(report.spots.filter { $0.line == line }.map(\.reason)) }
        #expect(reasons(1) == ["Index out of range"])
        #expect(reasons(2) == ["Division by zero", "Division results in an overflow"])
        // Wrapping addition over a whole array cannot stop the program: nothing to list.
        #expect(reasons(3).isEmpty)
    }
}
