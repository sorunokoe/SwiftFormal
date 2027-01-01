import Foundation
import SFSIL

/// Where an entry-block argument sits in the source signature. A tuple parameter arrives as one argument per element.
struct ArgumentPlace: Sendable, Equatable {
    var parameter: Int
    /// The element, when the parameter is a tuple: `[0, 1]` is `parameter.0.1`.
    var path: [Int]
}

extension SILText {
    /// Positions and messages of the places in one function body where it can trap.
    struct Collected {
        var condFails: [String: (location: SourceLocation, message: String)] = [:]
        var calls: [String: SourceLocation] = [:]
        var failureBlocks: [String: (location: SourceLocation?, message: String)] = [:]
        var parameterNames: [Int: String] = [:]
        /// By the argument's value number (`%0`), from the function's own `debug_value`s.
        var argumentPlaces: [Int: ArgumentPlace] = [:]
        /// `%3 = tuple (%0, %1)`: how `-Onone` puts a tuple parameter back together before naming it.
        private var tuples: [Int: [Int]] = [:]
        /// Source position of each `%value` the function defines, for locating a refusal (plan item U7).
        var values: [String: SourceLocation] = [:]
        private var block = ""
        /// String literals and `cond_fail` messages of each block, in order.
        private var strings: [String: [String]] = [:]
        private var firstLocation: [String: SourceLocation] = [:]

        /// Where `%x = …` (or `(%x, %y) = …`) defines its first value.
        private mutating func recordValue(_ trimmed: Substring, at loc: SourceLocation?) {
            guard let loc, trimmed.hasPrefix("%") || trimmed.hasPrefix("(%"), trimmed.contains(" = ") else { return }
            values[String(trimmed.drop { $0 == "(" }.prefix { $0 != " " && $0 != "," })] = loc
        }

        mutating func record(_ line: String) {
            let trimmed = line.drop { $0 == " " }
            if trimmed.hasPrefix("bb"), let colon = trimmed.firstIndex(where: { $0 == ":" || $0 == "(" }) {
                block = String(trimmed[..<colon])
                return
            }
            let loc = SILText.location(in: line)
            if firstLocation[block] == nil, let loc { firstLocation[block] = loc }
            recordValue(trimmed, at: loc)
            if recordArgument(trimmed) { return }
            if trimmed.hasPrefix("cond_fail "), let loc {
                let operand = trimmed.dropFirst("cond_fail ".count).prefix { $0 != "," && $0 != " " }
                var message = ""
                if let open = line.firstIndex(of: "\""), let close = line[line.index(after: open)...].firstIndex(of: "\"") {
                    message = String(line[line.index(after: open)..<close])
                }
                condFails[String(operand)] = (loc, message)
                strings[block, default: []].append(message)
            } else if trimmed.hasPrefix("%"), trimmed.bytesContain(" = apply "), let loc {
                calls[String(trimmed.prefix { $0 != " " })] = loc
            } else if trimmed.hasPrefix("(%"), trimmed.bytesContain(" = begin_apply "), let loc {
                calls[String(trimmed.dropFirst().prefix { $0 != "," && $0 != " " })] = loc
            } else if trimmed.bytesContain("string_literal utf8 \""),
                let open = line.firstIndex(of: "\""), let close = line[line.index(after: open)...].firstIndex(of: "\"")
            {
                strings[block, default: []].append(String(line[line.index(after: open)..<close]))
            } else if trimmed.bytesContain("Failed_4file4line"), let kind = ContractFailureCall.kind(of: trimmed) {
                // Both contract-failure symbols contain that text; every other line skips the search for a call.
                let text = strings[block]?.first { !$0.isEmpty && !$0.hasSuffix(".swift") } ?? ""
                failureBlocks[block] = (loc ?? firstLocation[block], text.isEmpty ? kind : "\(kind): \(text)")
            } else if trimmed.hasPrefix("unreachable") {
                // The failure call also passes the "Fatal error" prefix and the file path; the message is the rest.
                let message = strings[block]?.first { !$0.isEmpty && $0 != "Fatal error" && !$0.hasSuffix(".swift") } ?? ""
                failureBlocks[block] = (loc ?? firstLocation[block], message)
            }
        }

        /// `debug_value …, argno N` names a parameter, and `%3 = tuple (…)` in the entry block collects its elements.
        /// The function's own parameters come first: an inlined callee's `argno`s follow and must not rename them.
        private mutating func recordArgument(_ trimmed: Substring) -> Bool {
            if trimmed.hasPrefix("debug_value "), let n = trimmed.byteRange(of: ", name \""), let a = trimmed.byteRange(of: ", argno "),
                let argno = Int(trimmed[a.upperBound...].prefix(while: \.isNumber))
            {
                if parameterNames[argno] == nil { parameterNames[argno] = String(trimmed[n.upperBound...].prefix { $0 != "\"" }) }
                if block == "bb0", let value = Self.valueNumber(trimmed.dropFirst("debug_value ".count)) {
                    place(value, ArgumentPlace(parameter: argno - 1, path: Self.tupleFragments(trimmed)))
                }
                return true
            }
            guard block == "bb0", trimmed.hasPrefix("%"), trimmed.bytesContain(" = tuple "), let value = Self.valueNumber(trimmed) else {
                return false
            }
            tuples[value] = Self.tupleElements(trimmed)
            return true
        }

        private mutating func place(_ value: Int, _ place: ArgumentPlace) {
            if let elements = tuples[value] {
                for (i, element) in elements.enumerated() {
                    self.place(element, ArgumentPlace(parameter: place.parameter, path: place.path + [i]))
                }
            } else if argumentPlaces[value] == nil {
                argumentPlaces[value] = place
            }
        }

        /// `12` for `%12 …`.
        private static func valueNumber(_ text: Substring) -> Int? {
            text.hasPrefix("%") ? Int(text.dropFirst().prefix(while: \.isNumber)) : nil
        }

        /// `[1]` for `…, expr op_tuple_fragment:$(Int8, Int8):1, …`: how `-O` names one element of a tuple parameter.
        private static func tupleFragments(_ line: Substring) -> [Int] {
            guard let expr = line.byteRange(of: ", expr ") else { return [] }
            let rest = line[expr.upperBound...]
            let expression = rest[..<(rest.byteRange(of: ", loc ")?.lowerBound ?? rest.endIndex)]
            return expression.components(separatedBy: "op_tuple_fragment:").dropFirst().compactMap { piece in
                piece.split(separator: ":").last.flatMap { Int($0) }
            }
        }

        /// `[0, 1]` for `%3 = tuple (%0, %1), …`, and for a labelled `tuple $(a: Int8, b: Int8) (%0, %1)`.
        private static func tupleElements(_ line: Substring) -> [Int] {
            let instruction = line[..<(line.byteRange(of: ", loc ")?.lowerBound ?? line.endIndex)]
            guard let open = instruction.lastIndex(of: "("), let close = instruction.lastIndex(of: ")"), open < close else {
                return []
            }
            return instruction[instruction.index(after: open)..<close].split(separator: ",").compactMap { element in
                valueNumber(element.drop { $0 == " " })
            }
        }
    }
}
