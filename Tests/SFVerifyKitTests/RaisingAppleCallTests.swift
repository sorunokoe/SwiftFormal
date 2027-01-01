import Foundation
import Testing

@testable import SFVerifyKit

/// Apple APIs that raise or trap for some arguments or states: Scan has no body for them and must not assume they
/// return. Each of the calls below was reported `safe` once.
@Suite struct RaisingAppleCallTests {
    static let source = """
        import AppKit
        import Foundation

        public func characterAt(_ s: NSString) -> unichar { s.character(at: 100) }
        public func substringFrom(_ s: NSString) -> String { s.substring(from: 100) }
        public func substringTo(_ s: NSString) -> String { s.substring(to: 100) }
        public func mutableSubstring(_ s: NSMutableString) -> String { s.substring(from: 100) }
        public func removeAt(_ a: NSMutableArray) { a.removeObject(at: 5) }
        public func removeLast(_ a: NSMutableArray) { a.removeLastObject() }
        public func exchange(_ a: NSMutableArray) { a.exchangeObject(at: 0, withObjectAt: 5) }
        public func negativeIndex(_ s: NSMutableIndexSet) { s.add(-1) }
        public func negativeLength(_ d: NSMutableData) { d.length = -1 }
        public func divideByZero(_ n: NSDecimalNumber) -> NSDecimalNumber { n.dividing(by: .zero) }
        public func overflow(_ n: NSDecimalNumber) -> NSDecimalNumber { n.multiplying(byPowerOf10: 127) }
        public func raise(_ e: NSException) { e.raise() }
        public func closeTwice(_ f: FileHandle) { f.closeFile(); f.closeFile() }
        public func statusOfRunning(_ p: Process) -> Int32 { p.terminationStatus }
        public func launch(_ p: Process) { p.launch() }
        public func startTwice(_ t: Thread) { t.start(); t.start() }
        public func activate(_ c: NSLayoutConstraint) { c.isActive = true }
        public func negativePort(_ c: inout URLComponents) { c.port = -1 }
        public func badPath(_ c: inout URLComponents) { c.percentEncodedPath = "%" }
        public func badHost(_ c: inout URLComponents) { c.encodedHost = "%" }
        public func badScheme(_ c: inout URLComponents) { c.scheme = "%" }
        public func infinite(_ x: Double) -> Decimal { Decimal(x) }

        public func length(_ s: NSString) -> Int { s.length }
        public func count(_ a: NSArray) -> Int { a.count }
        public func value(_ n: NSDecimalNumber) -> Double { n.doubleValue }
        public func active(_ c: NSLayoutConstraint) -> Bool { c.isActive }
        public func host(_ c: inout URLComponents) { c.host = "%" }
        public func integer(_ x: Int) -> Decimal { Decimal(x) }
        """

    static let raising = [
        "characterAt", "substringFrom", "substringTo", "mutableSubstring", "removeAt", "removeLast", "exchange", "negativeIndex",
        "negativeLength", "divideByZero", "overflow", "raise", "closeTwice", "statusOfRunning", "launch", "startTwice", "activate",
        "negativePort", "badPath", "badHost", "badScheme", "infinite",
    ]

    static let report = Result {
        let directory = NSTemporaryDirectory() + "sfv-raising-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let file = directory + "/App.swift"
        try source.write(toFile: file, atomically: true, encoding: .utf8)
        return try SFVerify.run(CompileOptions(files: [file], moduleName: "App"), VerifyOptions())
    }

    static func function(_ name: String) throws -> FunctionReport {
        let report = try Self.report.get()
        return try #require(report.functions.first { $0.name.hasPrefix(name + "(") }, "\(report.functions.map(\.name))")
    }

    @Test(arguments: raising) func aCallThatMayRaiseIsNeverProved(_ name: String) throws {
        let f = try Self.function(name)
        #expect(f.status == .unsupported, "\(f)")
        #expect(f.category == "Apple calls that may trap", "\(f)")
        #expect(f.detail?.contains("does not assume it returns") == true, "\(f)")
    }

    @Test(arguments: ["length", "count", "value", "active", "host", "integer"]) func otherCallsAreStillAssumed(_ name: String) throws {
        let f = try Self.function(name)
        #expect(f.status == .safe, "\(f)")
        #expect(f.assumptions?.isEmpty == false, "\(f)")
    }
}
