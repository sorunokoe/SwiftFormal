import Foundation

/// The one walk over source folders, so that nothing is left out of a check without a word.
package enum SourceTree {
    /// The files under `directory`, as sorted paths relative to it. Symlinked files and folders are followed, as
    /// SwiftPM does; a link back to a folder above is not entered again. Hidden files and folders are left out, and a
    /// folder whose name is in `skippedFolders`, or for which `skipping` (given its relative path) is true, is not
    /// entered.
    ///
    /// `FileManager`'s enumerator does not enter symlinked folders, and its `skipDescendants()` on a file skips the
    /// rest of the folder the file is in.
    package static func files(
        under directory: String, skippedFolders: Set<String> = [], skipping: (String) -> Bool = { _ in false }
    ) -> [String] {
        let manager = FileManager.default
        var found: [String] = []
        var above: Set<String> = []
        func walk(_ folder: String) {
            let path = folder.isEmpty ? directory : directory + "/" + folder
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            guard above.insert(real).inserted else { return }
            defer { above.remove(real) }
            let names = (try? manager.contentsOfDirectory(atPath: path)) ?? []  // miss: SwiftPM cannot build an unreadable folder
            for name in names where !name.hasPrefix(".") {
                let child = folder.isEmpty ? name : folder + "/" + name
                var isDirectory: ObjCBool = false
                guard manager.fileExists(atPath: directory + "/" + child, isDirectory: &isDirectory) else { continue }
                if !isDirectory.boolValue {
                    found.append(child)
                } else if !skippedFolders.contains(name), !skipping(child) {
                    walk(child)
                }
            }
        }
        walk("")
        return found.sorted()
    }

    /// `files(under:)` that end in `.swift`, as paths that start with `directory`.
    package static func swiftFiles(
        under directory: String, skippedFolders: Set<String> = [], skipping: (String) -> Bool = { _ in false }
    ) -> [String] {
        files(under: directory, skippedFolders: skippedFolders, skipping: skipping)
            .filter { $0.hasSuffix(".swift") }.map { directory + "/" + $0 }
    }

    /// `folders` (paths under `root`) without those that only repeat, through a link, one also listed at its own path.
    package static func withoutLinkedCopies(_ folders: [String], under root: String) -> [String] {
        func real(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        let realRoot = real(root)
        func isDirect(_ path: String) -> Bool { real(path) == realRoot + path.dropFirst(root.count) }
        let direct = Set(folders.filter(isDirect).map(real))
        return folders.filter { isDirect($0) || !direct.contains(real($0)) }
    }
}
