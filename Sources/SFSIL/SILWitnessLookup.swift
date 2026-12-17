import Foundation

/// A `witness_method` instruction: `%8 = witness_method $Square, #Shape.area : …` has id `%8`, type `Square` and
/// requirement `#Shape.area`.
package struct WitnessMethodLine: Equatable {
    /// The value the instruction defines.
    package let id: String
    /// The conforming type, without its `$`.
    package let type: String
    /// The requirement, with its `#`.
    package let requirement: String

    /// The instruction of `line`; nil for any other line.
    package init?(_ line: String) {
        guard let eq = line.range(of: " = witness_method $") else { return nil }
        let rest = line[eq.upperBound...]
        guard let comma = rest.range(of: ", #"), let colon = rest[comma.upperBound...].range(of: " : ") else { return nil }
        id = String(line[..<eq.lowerBound])
        type = String(rest[..<comma.lowerBound])
        requirement = "#" + rest[comma.upperBound..<colon.lowerBound]
    }
}

/// A requirement whose witness the encoder looks up by type alone, with no `witness_method` in the code it reads
/// (comparing, hashing, printing, raw values). The Scan proof cache keys every claim with the witnesses of all of
/// them, so the encoder can look up no other requirement by type: a lookup outside this list would leave its witness
/// out of the key, and a cached proof could go stale. The raw values are the cache key's text; never change one.
package enum EncoderRequirement: String, CaseIterable, Sendable {
    case equals = #"#Equatable."==""#
    case rawHashValue = "#Hashable._rawHashValue"
    case hash = "#Hashable.hash"
    case rawValueGetter = "#RawRepresentable.rawValue!getter"
    case write = "#TextOutputStreamable.write"
    case description = "#CustomStringConvertible.description!getter"
    case debugDescription = "#CustomDebugStringConvertible.debugDescription!getter"
    case customMirror = "#CustomReflectable.customMirror!getter"

    /// The requirements whose witnesses Swift's printer may run.
    package static let printing: [Self] = [.write, .description, .debugDescription, .customMirror]
}

extension SILModule {
    /// The text of every `EncoderRequirement`, which the Scan proof cache keys.
    package static let encoderWitnessRequirements = Set(EncoderRequirement.allCases.map(\.rawValue))

    /// The witness functions of the module's witness tables by requirement (`#Hashable.hash`), each list sorted.
    package var witnessSymbolsByRequirement: [String: [String]] {
        var result: [String: Set<String>] = [:]
        for (key, symbol) in witnesses {
            guard let at = key.range(of: ": #", options: .backwards) else { continue }
            result[String(key[key.index(after: at.lowerBound)...]).trimmingCharacters(in: .whitespaces), default: []].insert(symbol)
        }
        return result.mapValues { $0.sorted() }
    }

    /// The symbol implementing `requirement` for `type`, from its witness table.
    package func witness(type: String, requirement: EncoderRequirement) -> String? {
        methodWitness(type: type, requirement: requirement.rawValue)
    }

    /// The symbol implementing `requirement` for `type`, for a `witness_method` of the code.
    func methodWitness(type: String, requirement: String) -> String? {
        witnesses["\(type): \(requirement)"]
    }
}
