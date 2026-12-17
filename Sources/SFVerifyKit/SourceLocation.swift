/// A position in a source file, as the compiler's debug info gives it.
package struct SourceLocation: Codable, Sendable, Equatable, CustomStringConvertible {
    package var file: String
    package var line: Int
    package var column: Int
    package var description: String { "\(file):\(line):\(column)" }

    package init(file: String, line: Int, column: Int) {
        self.file = file
        self.line = line
        self.column = column
    }
}
