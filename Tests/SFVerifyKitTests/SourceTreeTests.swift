import Foundation
import Testing

@testable import SFVerifyKit

/// The walk over source folders that the gate, `check`, `doctor` and the editor share.
@Suite struct SourceTreeTests {
    private func write(_ text: String, to path: String) throws {
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    @Test func hiddenFilesHideNothingAndSymlinkedFoldersAreSearched() throws {
        let root = NSTemporaryDirectory() + "sfsourcetree-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        for hidden in ["/.git", "/Features/.DS_Store", "/Features/Sources/.DS_Store", "/Features/Sources/Cart/._M.swift"] {
            try write("x", to: root + hidden)
        }
        // `Common` is listed before `Features`: the real folder being searched first must not hide the link to it.
        try write("@Verify\nfunc a() -> Int { 1 }\n", to: root + "/Common/A.swift")
        try write("func plain() {}\n", to: root + "/Features/Sources/Cart/M.swift")
        let cart = root + "/Features/Sources/Cart"
        try FileManager.default.createSymbolicLink(atPath: cart + "/Linked", withDestinationPath: root + "/Common")
        // A link back to a folder above must not loop.
        try FileManager.default.createSymbolicLink(atPath: cart + "/Loop", withDestinationPath: cart)
        let files = [cart + "/Linked/A.swift", cart + "/M.swift"]
        #expect(BuildCheck.targets(under: root).map(\.files) == [files])
        #expect(BuildCheck.target(named: "Cart", under: root)?.files == files)
        // An example app that shares the target through a link does not make it a second one.
        try FileManager.default.createDirectory(atPath: root + "/Examples/Sources", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: root + "/Examples/Sources/Cart", withDestinationPath: cart)
        #expect(BuildCheck.targets(under: root).map(\.files) == [files])
    }
}
