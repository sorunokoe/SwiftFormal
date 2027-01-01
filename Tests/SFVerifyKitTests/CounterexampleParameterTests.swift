import Foundation
import SFSIL
import SFVerifyKit
import Testing

/// The inputs of a counterexample are named and grouped as the source declares them: a tuple parameter arrives in SIL as
/// one value per element, and at `-O` an inlined callee's parameter names sit next to the function's own.
@Suite struct CounterexampleParameterTests {
    static let source = """
        public func after(_ pair: (UInt8, UInt8), _ y: Int8) -> Int8 { y - 1 }

        public func nested(_ t: ((Int8, Bool), Int8), and z: (a: Int8, b: Int8)) -> Int8 { t.0.0 + t.1 + z.b }

        @inline(__always) func inner(value: Int8) -> Int8 { value + 1 }
        public func outer(_ x: Int8) -> Int8 { inner(value: x) }
        """

    static func scan(_ optimization: Optimization) throws -> ScanReport {
        let directory = NSTemporaryDirectory() + "sfv-parameters-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let file = directory + "/Parameters.swift"
        try source.write(toFile: file, atomically: true, encoding: .utf8)
        var compile = CompileOptions(files: [file], moduleName: "Parameters")
        compile.optimization = optimization
        return try SFVerify.run(compile, VerifyOptions())
    }

    @Test(arguments: [Optimization.none, .speed])
    func inputsAreTheSourceParameters(_ optimization: Optimization) throws {
        let report = try Self.scan(optimization)
        func example(_ name: String) throws -> ScanCounterexample {
            try #require(report.functions.first { $0.name == name }?.counterexample, "\(name)")
        }

        let after = try example("after(_:_:)")
        #expect(after.inputs == ["pair = (0, 0)", "y = -128"], "\(after.inputs)")
        #expect(after.replay == "after((0, 0), -128)", "\(after.replay ?? "nil")")

        let nested = try example("nested(_:and:)")
        #expect(nested.inputs.map { $0.prefix(4) } == ["t = ", "z = "], "\(nested.inputs)")
        #expect(nested.replay?.hasPrefix("nested(((") == true, "\(nested.replay ?? "nil")")
        #expect(nested.replay?.contains("), and: (") == true, "\(nested.replay ?? "nil")")

        let outer = try example("outer(_:)")
        #expect(outer.inputs == ["x = 127"], "\(outer.inputs)")
        #expect(outer.replay == "outer(127)", "\(outer.replay ?? "nil")")
    }
}
