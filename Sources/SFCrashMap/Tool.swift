import Foundation

/// Runs a command and returns its standard output; a failure is an error with what the command wrote.
enum Tool {
    @discardableResult
    static func run(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        // To a file, so a command that writes much to both streams cannot block on a full pipe.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("swiftformal-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        process.standardError = try FileHandle(forWritingTo: log)
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let command = arguments.prefix(3).joined(separator: " ")
        guard let text = String(bytes: data, encoding: .utf8) else { throw CrashMapError("`\(command)` wrote bytes that are not text") }
        guard process.terminationStatus == 0 else {
            let message = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            throw CrashMapError(
                "`\(command)` failed with status \(process.terminationStatus):\n" + String((message + text).suffix(4000)))
        }
        return text
    }
}
