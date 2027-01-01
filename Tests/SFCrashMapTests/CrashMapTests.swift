import Foundation
import Testing

@testable import SFCrashMap

private let root = "/crash-map-fixture"

private func frame(_ name: String, _ file: String? = nil, _ line: Int = 0) -> Frame {
    Frame(name: name, file: file.map { "\(root)/\($0)" }, line: line)
}

private func failure(_ reason: String) -> Frame { Frame(name: "Swift runtime failure: \(reason)") }

private let crashMap = CrashMap(sourceRoot: URL(fileURLWithPath: root))

@Suite struct CrashMapReadingTests {
    /// `user` calls `fatalError`, then calls `library`, which holds a `brk`.
    private func program() -> MachOFixture {
        var fixture = MachOFixture(
            functions: [("_$s3App4useryyF", [0, MachOFixture.brk, 0, MachOFixture.ret]), ("_$sSa7libraryyyF", [MachOFixture.brk])],
            externals: ["_$ss17_assertionFailure__4file4line5flagss5NeverOs12StaticStringV_SSAHSus6UInt32VtF"])
        fixture.functions[0].code[0] = MachOFixture.bl(from: fixture.address(of: 0), to: fixture.stubAddress(0))
        fixture.functions[0].code[2] = MachOFixture.bl(from: fixture.address(of: 0) + 8, to: fixture.address(of: 1))
        return fixture
    }

    @Test func findsTrapsFailureCallsAndCallsBetweenFunctions() throws {
        let fixture = program()
        let functions = CodeScan.functions(of: try MachOImage(data: fixture.data))
        #expect(functions.map(\.symbol) == ["_$s3App4useryyF", "_$sSa7libraryyyF"])
        // The `brk` after the failure call belongs to that call, so one check, not two.
        #expect(functions[0].checks.map(\.reason) == ["fatalError or failed precondition"])
        #expect(functions[0].calls.map(\.target) == [1])
        #expect(functions[1].checks.map(\.address) == [fixture.address(of: 1)])
    }

    @Test func refusesWhatItCannotRead() {
        #expect(throws: CrashMapError.self) { try MachOImage(data: Data("not a program".utf8)) }
        #expect(throws: CrashMapError.self) { try MachOImage(data: program().data.prefix(100)) }
    }

    @Test func readsTheArm64SliceOfASystemProgram() throws {
        let image = try MachOImage(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        #expect(image.uuid.count == 32)
        #expect(!image.code.isEmpty)
    }

    @Test func pointerAuthenticationTrapsAreNotSwiftFailures() {
        #expect(ARM64.isTrap(MachOFixture.brk))
        #expect(!ARM64.isTrap(0xd438_8e20))  // brk #0xc471
        #expect(ARM64.branchTarget(MachOFixture.bl(from: 0x2000, to: 0x1000), at: 0x2000) == 0x1000)
    }

    @Test func aBinaryWithoutItsDebugFileIsAnError() {
        let error = #expect(throws: CrashMapError.self) {
            try BinaryInputs(paths: [URL(fileURLWithPath: "/usr/bin/true")])
        }
        #expect(error?.description.contains("no debug information") == true)
    }
}

@Suite struct CrashMapSymbolTests {
    @Test func readsInlinedFramesAndDropsPlacesNoOneCanOpen() {
        let output = """
            Swift runtime failure: Index out of range (in App) (/<compiler-generated>:0)
            f(_:) (in App) (/src/A.swift:3)

            g() (in App) (/src/B.swift:0)

            """
        let blocks = Symbolicator.parse(output)
        #expect(blocks.count == 2)
        #expect(blocks[0][0].file == nil)
        #expect(blocks[0][1] == Frame(name: "f(_:)", file: "/src/A.swift", line: 3))
        #expect(blocks[1] == [Frame(name: "g()")])
    }

    @Test func anAddressWithoutANameKeepsItsPlace() {
        let output = "f() (in App)\n\n\n\ng() (in App)\n\n\n\n"
        #expect(Symbolicator.parse(output).map { $0.map(\.name) } == [["f()"], [], ["g()"], []])
    }

    @Test func readsDeclarationsByAddress() {
        let output = """
            App.dSYM:\tfile format Mach-O arm64

            0x000c2807: DW_TAG_subprogram
                          DW_AT_linkage_name\t("$s3App1fyyF")

            0x000d3bd9: DW_TAG_subprogram
                          DW_AT_low_pc\t(0x000000000002541c)
                          DW_AT_name\t("f")
                          DW_AT_decl_file\t("/src/A.swift")
                          DW_AT_decl_line\t(113)
            """
        #expect(Symbolicator.parseDeclarations(output) == [0x2541c: Frame(name: "f", file: "/src/A.swift", line: 113)])
    }
}

@Suite struct CrashMapAttributionTests {
    /// A `bl` placed in a fixture: which function and instruction, and the function it calls.
    private struct Call {
        var from: Int
        var instruction = 0
        var to: Int
    }

    private func run(
        _ functions: [(String, [UInt32])], calls: [Call] = [], frames: [UInt64: [Frame]],
        declarations: [UInt64: Frame] = [:]
    ) throws -> ImageChecks {
        var fixture = MachOFixture(functions: functions.map { (name: $0.0, code: $0.1) })
        for call in calls {
            let address = fixture.address(of: call.from) + UInt64(call.instruction * 4)
            fixture.functions[call.from].code[call.instruction] = MachOFixture.bl(from: address, to: fixture.address(of: call.to))
        }
        return try crashMap.checks(
            in: try MachOImage(data: fixture.data),
            frames: { addresses in Dictionary(uniqueKeysWithValues: addresses.map { ($0, frames[$0] ?? []) }) },
            declarations: { _ in declarations })
    }

    @Test func aCheckInTheUsersLineIsListedThere() throws {
        let result = try run(
            [("_$s3App1fyyF", [MachOFixture.brk])],
            frames: [0x1000: [failure("Division by zero"), frame("f()", "A.swift", 4)]])
        #expect(result.spots == [CrashSpot(file: "A.swift", line: 4, function: "f()", reason: "Division by zero")])
    }

    @Test func checksInLibraryCopiesAreListedAtTheUsersCall() throws {
        let result = try run(
            [("_$s3App1fyyF", [0, MachOFixture.ret]), ("_$sSa9dropFirstyyF", [MachOFixture.brk, MachOFixture.brk])],
            calls: [Call(from: 0, to: 1)],
            frames: [
                0x1000: [frame("f()", "A.swift", 7)],
                0x1008: [
                    failure("Can't drop a negative number of elements from a collection"),
                    frame("specialized Collection.dropFirst(_:)"),
                ],
                0x100c: [failure("Range requires lowerBound <= upperBound"), frame("specialized Collection.dropFirst(_:)")],
            ])
        #expect(
            result.spots == [
                CrashSpot(
                    file: "A.swift", line: 7, function: "f()",
                    reason: "Can't drop a negative number of elements from a collection", via: "Collection.dropFirst(_:)")
            ])
        // The range check guards the function's own work: a caller cannot cause it.
        #expect(result.hidden.map(\.reason) == ["Range requires lowerBound <= upperBound"])
        #expect(result.untraced == 0)
    }

    @Test func aCheckTwoCopiesDeepIsListedAtTheUsersCall() throws {
        let result = try run(
            [
                ("_$s3App1fyyF", [0, MachOFixture.ret]), ("_$s3Lib5outeryyF", [0, MachOFixture.ret]),
                ("_$s3Lib5inneryyF", [MachOFixture.brk]),
            ],
            calls: [Call(from: 0, to: 1), Call(from: 1, to: 2)],
            frames: [
                0x1000: [frame("f()", "A.swift", 7)],
                0x1008: [frame("outer()")],
                0x1010: [failure("Index out of range"), frame("inner()")],
            ])
        #expect(result.spots == [CrashSpot(file: "A.swift", line: 7, function: "f()", reason: "Index out of range", via: "outer()")])
        #expect(result.untraced == 0)
    }

    @Test func anAutoclosureIsListedWhereItIsWritten() throws {
        let result = try run(
            [("_$s3App1fyyF", [MachOFixture.brk])],
            frames: [
                0x1000: [
                    failure("Division by zero"), frame("implicit closure #1 in f(_:)"), frame("g(_:)", "A.swift", 31),
                    frame("f(_:)", "A.swift", 32),
                ]
            ])
        #expect(result.spots == [CrashSpot(file: "A.swift", line: 32, function: "f(_:)", reason: "Division by zero")])
    }

    @Test func aCheckWithoutALineIsListedAtItsFunction() throws {
        let frames: [UInt64: [Frame]] = [0x1000: [failure("Index out of range"), frame("f()")]]
        let declared = try run(
            [("_$s3App1fyyF", [MachOFixture.brk])], frames: frames,
            declarations: [0x1000: frame("f", "A.swift", 113)])
        #expect(declared.spots == [CrashSpot(file: "A.swift", line: 113, function: "f()", reason: "Index out of range")])
        let lost = try run([("_$s3App1fyyF", [MachOFixture.brk])], frames: frames)
        #expect(lost.spots.isEmpty)
        #expect(lost.untraced == 1)
    }

    @Test func aCheckInYourLineIsListedWhateverYourFunctionIsCalled() throws {
        let result = try run(
            [("_$s3App7_unwrapyyF", [MachOFixture.brk])],
            frames: [
                0x1000: [failure("Unexpectedly found nil while unwrapping an Optional value"), frame("_unwrap(_:)", "A.swift", 2)]
            ])
        #expect(result.spots.map(\.line) == [2])
        #expect(result.hidden.isEmpty)
    }

    @Test func checksInOtherFoldersAreCountedNotListed() throws {
        let result = try run(
            [("_$s3Dep1fyyF", [MachOFixture.brk])],
            frames: [0x1000: [failure("Index out of range"), Frame(name: "f()", file: "/elsewhere/D.swift", line: 2)]])
        #expect(result.spots.isEmpty)
        #expect(result.outside == 1)
    }
}

@Suite struct CrashMapBundleTests {
    @Test func everyProgramInTheBundleIsReadOrReported() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crash-map-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ data: Data, to path: String) throws {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        func program(_ uuid: UInt8) -> Data {
            MachOFixture(functions: [("_$s3App1fyyF", [MachOFixture.ret])], uuid: uuid).data
        }
        try write(program(0), to: "App.app/App")
        try write(program(0), to: "App.app.dSYM/Contents/Resources/DWARF/App")
        try write(program(16), to: "App.app/Watch/Watch.app/Watch")
        try write(program(32), to: "App.app/Extensions/Intents.appex/Intents")
        try write(program(48), to: "App.app/XPCServices/Service.xpc/Contents/MacOS/Service")
        // A 32-bit watch program, which the crash map cannot read, and a resource that is no program.
        let old = [0xfeed_face, 12, 9, 2, 0, 0, 0].flatMap { word in withUnsafeBytes(of: UInt32(word).littleEndian) { Array($0) } }
        try write(Data(old), to: "App.app/Watch/Old.app/Old")
        try write(Data("not a program".utf8), to: "App.app/Info.plist")

        let inputs = try BinaryInputs(paths: [folder.appendingPathComponent("App.app")])
        #expect(inputs.images.map(\.binary.lastPathComponent) == ["App"])
        #expect(inputs.skipped.map(\.name).sorted() == ["Intents", "Old", "Service", "Watch"])
    }
}

@Suite struct CrashBaselineTests {
    private func spot(_ line: Int, _ reason: String = "Index out of range") -> CrashSpot {
        CrashSpot(file: "A.swift", line: line, function: "f()", reason: reason)
    }

    @Test func movingASpotIsNotNewButAnotherOneIs() {
        var report = CrashReport()
        report.spots = [spot(3), spot(9, "Division by zero")]
        let baseline = CrashBaseline(report: report)
        #expect(baseline.compare([spot(40), spot(9, "Division by zero")]).grown.isEmpty)
        let more = baseline.compare([spot(3), spot(5)])
        #expect(more.grown.map(\.added) == [1])
        #expect(more.grown.first?.spots.map(\.line) == [3, 5])
        #expect(more.removed == 1)
    }

    @Test func anImageThatBecameUnreadableIsNotAccepted() {
        var report = CrashReport()
        report.skipped = [UnreadImage(name: "libswiftCore.dylib", reason: "no dSYM with its UUID")]
        let baseline = CrashBaseline(report: report)
        report.skipped.append(UnreadImage(name: "Kit", reason: "no dSYM with its UUID"))
        #expect(baseline.newlyUnread(report.skipped).map(\.name) == ["Kit"])
    }
}

@Suite struct CrashRenderingTests {
    private let spot = CrashSpot(file: "a,b.swift", line: 2, function: "f(a:)", reason: "100% wrong\nhere", via: "g()")

    @Test func githubAnnotationsEscapeWhatWouldEndThem() {
        #expect(
            CrashRendering.github([spot], unread: [UnreadImage(name: "Kit", reason: "no dSYM")], prefix: "app/", isError: true)
                == "::warning title=swiftformal crashes::Not read: Kit: no dSYM\n"
                + "::error file=app/a%2Cb.swift,line=2,title=swiftformal crashes::can stop the app: 100%25 wrong%0Ahere "
                + "(in g()) in f(a:)")
    }

    @Test func textSaysWhatAnEmptyListDoesNotMean() {
        var report = CrashReport()
        report.images = ["App"]
        let text = CrashRendering.text(report, shown: [], baseline: false)
        #expect(text.contains("can still crash"))
        #expect(!text.contains("safe"))
    }
}
