import Foundation

// The edits the mutation check (`swiftformal check --mutate`, `SILMutation.swift`) makes to a SIL body to see
// whether a contract notices: a swapped comparison or arithmetic builtin, a changed literal, swapped branch targets.

/// One small edit of a function body.
package struct SpecMutant: Sendable, Equatable {
    /// Index into the function's SIL body lines.
    package let line: Int
    package let description: String
    let replacement: String

    /// The edited SIL line, for tools that want to show or replay the mutant.
    package var replacementLine: String { replacement }
}

extension SILVerifier {
    private static let swapped: [String: String] = [
        "cmp_slt": "cmp_sle", "cmp_sle": "cmp_slt", "cmp_sgt": "cmp_sge", "cmp_sge": "cmp_sgt",
        "cmp_ult": "cmp_ule", "cmp_ule": "cmp_ult", "cmp_ugt": "cmp_uge", "cmp_uge": "cmp_ugt",
        "cmp_eq": "cmp_ne", "cmp_ne": "cmp_eq",
        "sadd_with_overflow": "ssub_with_overflow", "ssub_with_overflow": "sadd_with_overflow",
        "uadd_with_overflow": "usub_with_overflow", "usub_with_overflow": "uadd_with_overflow",
        "smul_with_overflow": "sadd_with_overflow", "umul_with_overflow": "uadd_with_overflow",
        "add": "sub", "sub": "add", "mul": "add", "and": "or", "or": "and", "xor": "or",
    ]

    /// One small edit per line of `body` that has one: a swapped builtin, a changed literal or swapped branch targets.
    package static func mutations(of body: [String]) -> [SpecMutant] {
        var result: [SpecMutant] = []
        for (index, line) in body.enumerated() {
            if let mutant = builtinMutation(line, index) ?? literalMutation(line, index) ?? branchMutation(line, index) {
                result.append(mutant)
            }
        }
        return result
    }

    /// `builtin "cmp_slt_Int32"(...)` becomes `builtin "cmp_sle_Int32"(...)`, and so on.
    private static func builtinMutation(_ line: String, _ index: Int) -> SpecMutant? {
        guard let open = line.range(of: "builtin \"") else { return nil }
        let rest = line[open.upperBound...]
        guard let close = rest.firstIndex(of: "\"") else { return nil }
        let name = String(rest[..<close])
        guard let cut = name.range(of: "_Int", options: .backwards), !name.contains("Literal") else { return nil }
        let base = String(name[..<cut.lowerBound])
        let suffix = String(name[cut.lowerBound...])
        guard let to = swapped[base] else { return nil }
        var edited = line
        edited.replaceSubrange(open.upperBound..<rest.index(close, offsetBy: 0), with: to + suffix)
        return SpecMutant(line: index, description: "\(base) -> \(to) (\(suffix.dropFirst()))", replacement: edited)
    }

    /// `integer_literal $Builtin.Int32, 5` becomes `... 6`. Single-bit literals (overflow flags) are left alone.
    private static func literalMutation(_ line: String, _ index: Int) -> SpecMutant? {
        guard let mark = line.range(of: "integer_literal $Builtin.Int") else { return nil }
        let rest = line[mark.upperBound...]
        guard let comma = rest.range(of: ", "), let bits = Int(rest[..<comma.lowerBound]), bits > 1, bits <= 63 else { return nil }
        let tail = rest[comma.upperBound...]
        let digits = tail.prefix { $0 == "-" || $0.isNumber }
        guard let value = Int64(digits) else { return nil }
        let limit = Int64(1) << Int64(bits - 1)
        let new = value + 1 < limit ? value + 1 : value - 1
        var edited = line
        edited.replaceSubrange(comma.upperBound..<tail.index(tail.startIndex, offsetBy: digits.count), with: String(new))
        return SpecMutant(line: index, description: "literal \(value) -> \(new) (Int\(bits))", replacement: edited)
    }

    /// `cond_br %c, bb1, bb2` becomes `cond_br %c, bb2, bb1` (the condition is negated).
    private static func branchMutation(_ line: String, _ index: Int) -> SpecMutant? {
        let code = line.components(separatedBy: "//")[0]
        let trimmed = code.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("cond_br ") else { return nil }
        let parts = trimmed.dropFirst("cond_br ".count).components(separatedBy: ", ")
        guard parts.count == 3, !parts[1].contains("("), !parts[2].contains("("),
            parts[1].hasPrefix("bb"), parts[2].hasPrefix("bb")
        else { return nil }
        let indent = String(code.prefix { $0 == " " })
        let comment = line.range(of: "//").map { " " + line[$0.lowerBound...] } ?? ""
        return SpecMutant(
            line: index, description: "swap branch targets \(parts[1]) <-> \(parts[2])",
            replacement: "\(indent)cond_br \(parts[0]), \(parts[2]), \(parts[1])\(comment)"
        )
    }
}
