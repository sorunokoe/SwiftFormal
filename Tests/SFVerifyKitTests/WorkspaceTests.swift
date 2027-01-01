import Foundation
import Testing

@testable import SFVerifyKit

/// `swiftformal check --gate --workspace <dir>`: which packages and targets are checked, and what the run says.
@Suite struct WorkspaceTests {
    /// A folder under the checkout's `.build` holding `files` (path: text).
    private static func folder(_ files: [String: String]) throws -> String {
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = checkout.appendingPathComponent(".build/test-workspaces/\(UUID().uuidString)").path
        for (path, text) in files {
            let file = root + "/" + path
            try FileManager.default.createDirectory(
                atPath: URL(fileURLWithPath: file).deletingLastPathComponent().path, withIntermediateDirectories: true)
            try text.write(toFile: file, atomically: true, encoding: .utf8)
        }
        return root
    }

    @Test func findsEveryPackageButNoneInBuildCheckoutsOrHiddenFolders() throws {
        let root = try Self.folder([
            "Package.swift": "", "B/Package.swift": "", "Packages/A/Package.swift": "", "B/Sources/B/B.swift": "",
            ".build/checkouts/X/Package.swift": "", "checkouts/Y/Package.swift": "", ".hidden/Z/Package.swift": "",
            // A hidden file must not end the search of the folder it is in.
            "Packages/.DS_Store": "", "Packages/.git": "", "Packages/C/Package.swift": "", "Packages/D/Package.swift": "",
        ])
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(Workspace.packages(under: root) == [root, root + "/B"] + ["A", "C", "D"].map { root + "/Packages/" + $0 })
        #expect(Workspace.name(of: root, in: root) == ".")
        #expect(Workspace.name(of: root + "/Packages/A", in: root) == "Packages/A")
    }

    @Test func aFileBelongsToTheDeepestPackageAboveIt() {
        let packages = ["/w", "/w/B", "/w/Packages/A"]
        #expect(Workspace.owner(of: "/w/Packages/A/Tests/T.swift", among: packages) == "/w/Packages/A")
        #expect(Workspace.owner(of: "/w/Bee/T.swift", among: packages) == "/w")
        #expect(Workspace.owner(of: "/elsewhere/T.swift", among: packages) == nil)
    }

    @Test func aGateErrorIsExit1AndOnlyABuildFailureIsExit3() {
        #expect(Workspace.exitCode([.passed, .nothingToCheck]) == 0)
        #expect(Workspace.exitCode([]) == 0)
        #expect(Workspace.exitCode([.notChecked, .passed]) == 3)
        #expect(Workspace.exitCode([.notChecked, .failed]) == 1)
    }

    @Test func theSummaryNeverCallsAnUncheckedPackageFine() {
        let lines = Workspace.summary([
            ("Empty", []), ("Broken", [.notChecked, .passed]), ("Bad", [.failed, .notChecked]), ("Good", [.passed, .nothingToCheck]),
        ])
        #expect(
            lines == [
                "gate: --workspace: Empty: nothing to check",
                "gate: --workspace: Broken: could not be built or read",
                "gate: --workspace: Bad: failed, and a target could not be built or read",
                "gate: --workspace: Good: no errors",
                "gate: --workspace: 4 packages: 1 with no errors, 1 failed, 1 not checked, 1 with nothing to check",
            ])
    }

    @Test func targetsWithAPromiseAreFoundAtTheManifestsPaths() throws {
        let root = try Self.folder([
            "Lib/Core.swift": "@Verify func f(_ x: Int) -> Int { x }", "Sources/Plain/Plain.swift": "func g() {}",
            "Tests/CoreTests/T.swift": "@Verify func t() {}",
        ])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let json = """
            {"targets": [{"name": "Core", "type": "regular", "path": "Lib"}, {"name": "Plain", "type": "regular"},
              {"name": "CoreTests", "type": "test"}]}
            """
        let manifest = try PackageManifest.decode(Data(json.utf8))
        #expect(try manifest.gateTargets(root: root, everyTarget: false).map(\.name) == ["Core"])
        #expect(try manifest.gateTargets(root: root, everyTarget: true).map(\.name) == ["Core", "Plain"])
        let lost = try PackageManifest.decode(Data(#"{"targets": [{"name": "Gone", "type": "regular", "path": "Nowhere"}]}"#.utf8))
        #expect(throws: ScanUsageError.self) { try lost.gateTargets(root: root, everyTarget: false) }
    }

    @Test func sourcesAndExcludeAreReadHoweverTheyAreWritten() throws {
        let root = try Self.folder([
            "Sources/Dot/A.swift": "", "Sources/Sub/X/A.swift": "", "Sources/Sub/Y/B.swift": "",
            "Sources/Out/Old/O.swift": "", "Sources/Out/K.swift": "",
        ])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let json = """
            {"targets": [{"name": "Dot", "type": "regular", "sources": ["."]},
              {"name": "Sub", "type": "regular", "sources": ["./X/"]},
              {"name": "Out", "type": "regular", "exclude": ["./Old"]}]}
            """
        let targets = try PackageManifest.decode(Data(json.utf8)).sourceTargets(root: root)
        #expect(targets.map(\.name) == ["Dot", "Out", "Sub"])
        #expect(
            targets.map { $0.files.map { $0.dropFirst(root.count + "/Sources/".count) } } == [
                ["Dot/A.swift"], ["Out/K.swift"], ["Sub/X/A.swift"],
            ])
    }
}
