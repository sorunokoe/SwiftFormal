// One spelling per type: declarations keep the source's sugar (`Box<[Int]>`), instructions do not (`Box<Array<Int>>`).

import Foundation

extension TypeContext {
    /// `text` with `[X]`, `[K: V]` and `X?` written as `Array<X>`, `Dictionary<K, V>` and `Optional<X>`, also inside
    /// generic arguments and tuples. Function types and anything not recognized are kept as written.
    static func desugared(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        if isFunctionType(t) { return t }
        if t.hasSuffix("?") || t.hasSuffix("!") { return "Optional<\(desugared(String(t.dropLast())))>" }
        func wrapped(_ open: Character, _ close: Character) -> String? {
            guard t.first == open, matchingClose(Substring(t), open: open, close: close) == t.index(before: t.endIndex) else { return nil }
            return String(t.dropFirst().dropLast())
        }
        if let inner = wrapped("[", "]") {
            var depth = 0
            for index in inner.indices {
                if "<([".contains(inner[index]) { depth += 1 }
                if ">)]".contains(inner[index]) { depth -= 1 }
                if inner[index] == ":", depth == 0 {
                    return "Dictionary<\(desugared(String(inner[..<index]))), \(desugared(String(inner[inner.index(after: index)...])))>"
                }
            }
            return "Array<\(desugared(inner))>"
        }
        if let inner = wrapped("(", ")") {
            let elements = splitTopLevel(inner).map { element in
                guard let colon = element.firstIndex(of: ":"), element[..<colon].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
                else { return desugared(element) }
                return "\(element[..<colon]): \(desugared(String(element[element.index(after: colon)...])))"
            }
            return "(\(elements.joined(separator: ", ")))"
        }
        guard let open = t.firstIndex(of: "<"),
            matchingClose(t[open...], open: "<", close: ">") == t.index(before: t.endIndex)
        else { return t }
        let arguments = splitTopLevel(String(t[t.index(after: open)..<t.index(before: t.endIndex)])).map(desugared)
        return "\(t[..<open])<\(arguments.joined(separator: ", "))>"
    }
}
