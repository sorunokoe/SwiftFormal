import Foundation
import SwiftFormal
import SwiftFormalTesting
import Testing

/// Keeps every law.
private struct Version: Hashable, Comparable, Codable {
    var major: Int
    var minor = 0

    static func < (a: Self, b: Self) -> Bool { (a.major, a.minor) < (b.major, b.minor) }
}

/// `==` within one: not transitive.
private struct Near: Equatable, CustomStringConvertible {
    let value: Int
    var description: String { "\(value)" }

    static func == (a: Self, b: Self) -> Bool { abs(a.value - b.value) <= 1 }
}

private let near = Domain.of([Near(value: 0), Near(value: 1), Near(value: 2)])

/// `==` ignores case, the hash does not.
private struct Tag: Hashable {
    let name: String

    static func == (a: Self, b: Self) -> Bool { a.name.lowercased() == b.name.lowercased() }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

/// Each beats the next: `<` is not transitive.
private enum Hand: Int, CaseIterable, Comparable {
    case rock, paper, scissors

    static func < (a: Self, b: Self) -> Bool { (a.rawValue + 1) % 3 == b.rawValue }
}

/// A wrong `>`: `Comparable`'s own, so generic code calls it.
private struct WrongGreater: Comparable {
    let value: Int

    static func < (a: Self, b: Self) -> Bool { a.value < b.value }
    static func > (a: Self, b: Self) -> Bool { a.value >= b.value }
}

/// A wrong `!=`: not part of `Equatable`, so only a caller that names the type sees it.
private struct Cents: Equatable {
    let amount: Int

    static func != (a: Self, b: Self) -> Bool { a.amount < b.amount }
}

/// The coding keys leave a property out.
private struct Profile: Codable, Equatable {
    var name: String
    var nickname = ""

    enum CodingKeys: CodingKey { case name }
}

/// Runs `body`, whose laws are broken on purpose, and gives back the `Prove` it made.
private func broken<Value>(_ body: () -> Prove<Value, Value>) -> Prove<Value, Value> {
    var made: Prove<Value, Value>?
    withKnownIssue { made = body() }
    return made!
}

extension Report {
    fileprivate var failed: [String] { counterexamples.map(\.property) }

    fileprivate func input(of law: String) -> String? {
        counterexamples.first { $0.property == law }?.counterexample.input
    }
}

@Suite struct LawTests {
    @Test func aLawfulTypeIsProved() {
        let versions = Domain.of([Version(major: 1), Version(major: 1, minor: 1), Version(major: 2)])
        let report = Prove(laws: .hashable, .comparable, .codable, over: versions).report
        #expect(report.isProved)
        // The `Equatable` laws are part of both `.hashable` and `.comparable`, and are walked once.
        #expect(
            report.results.map(\.name) == [
                "Equatable: reflexive", "Equatable: symmetric", "Equatable: transitive", "Hashable: equal values hash equally",
                "Comparable: irreflexive", "Comparable: asymmetric", "Comparable: transitive", "Comparable: exactly one of <, ==, >",
                "Comparable: <=, >, >= agree with <", "Codable: JSON round trip",
            ])
        #expect(report.results.map(\.verdict) == [3, 9, 27, 9, 3, 9, 27, 9, 9, 3].map { .proved(checked: $0) })
        // 3 values, 9 pairs and 27 triples.
        #expect(report.evaluated == 39)
        #expect(report.domainSize == 39)
        #expect(report.domainComplete)
    }

    @Test func equalityWithinOneIsNotTransitive() {
        let report = broken { Prove(laws: .equatable, over: near) }.report
        #expect(report.failed == ["Equatable: transitive"])
        #expect(report.input(of: "Equatable: transitive") == "a = 0, b = 1, c = 2")
        #expect(report.counterexamples.first?.counterexample.detail == "a == b and b == c, but a == c is false")
    }

    @Test func aOneWayEqualityIsNotSymmetric() {
        struct AtMost: Equatable {
            let value: Int
            static func == (a: Self, b: Self) -> Bool { a.value <= b.value }
        }
        let report = broken { Prove(laws: .equatable, over: .of([AtMost(value: 0), AtMost(value: 1)])) }.report
        #expect(report.failed == ["Equatable: symmetric"])
        #expect(report.input(of: "Equatable: symmetric") == "a = AtMost(value: 0), b = AtMost(value: 1)")
    }

    @Test func aNanIsNotEqualToItself() {
        let report = broken { Prove(laws: .comparable, over: .of([1.0, .nan])) }.report
        #expect(
            report.failed == ["Equatable: reflexive", "Comparable: exactly one of <, ==, >", "Comparable: <=, >, >= agree with <"])
        #expect(report.input(of: "Equatable: reflexive") == "a = nan")
    }

    @Test func equalValuesMustHashEqually() {
        let report = broken { Prove(laws: .hashable, over: .of([Tag(name: "a"), Tag(name: "A"), Tag(name: "b")])) }.report
        #expect(report.failed == ["Hashable: equal values hash equally"])
        #expect(report.input(of: "Hashable: equal values hash equally") == #"a = Tag(name: "a"), b = Tag(name: "A")"#)
    }

    @Test func aCycleIsNotTransitive() {
        let report = broken { Prove(laws: .comparable, over: Domain<Hand>.allCases) }.report
        #expect(report.failed == ["Comparable: transitive"])
        #expect(report.input(of: "Comparable: transitive") == "a = rock, b = paper, c = scissors")
    }

    @Test func anOrderThatSkipsAFieldIsNotTotal() {
        struct ByMajor: Comparable {
            let major, minor: Int
            static func < (a: Self, b: Self) -> Bool { a.major < b.major }
        }
        let report = broken { Prove(laws: .comparable, over: .of([ByMajor(major: 1, minor: 0), ByMajor(major: 1, minor: 1)])) }.report
        #expect(report.failed == ["Comparable: exactly one of <, ==, >"])
    }

    @Test func lessThanOrEqualAsLessThanIsNotIrreflexive() {
        struct Loose: Comparable {
            let value: Int
            static func < (a: Self, b: Self) -> Bool { a.value <= b.value }
        }
        let report = broken { Prove(laws: .comparable, over: .of([Loose(value: 0), Loose(value: 1)])) }.report
        #expect(report.failed.contains("Comparable: irreflexive"))
        #expect(report.failed.contains("Comparable: asymmetric"))
    }

    @Test func theTypesOwnGreaterThanIsChecked() {
        let report = broken { Prove(laws: .comparable, over: .of([WrongGreater(value: 0), WrongGreater(value: 1)])) }.report
        #expect(report.failed == ["Comparable: exactly one of <, ==, >", "Comparable: <=, >, >= agree with <"])
    }

    @Test func theNotEqualPassedIsChecked() {
        let cents = Domain.of([Cents(amount: 1), Cents(amount: 2)])
        let report = broken { Prove(laws: .equatable(notEqual: !=), over: cents) }.report
        #expect(report.failed == ["Equatable: != is the opposite of =="])
        #expect(report.input(of: "Equatable: != is the opposite of ==") == "a = Cents(amount: 2), b = Cents(amount: 1)")
        // Without `notEqual:` there is no `!=` law: generic code cannot see the type's own.
        let without = Prove(laws: .equatable, over: cents).report
        #expect(without.isProved)
        #expect(!without.results.map(\.name).contains { $0.contains("!=") })
        #expect(Prove(laws: .equatable(notEqual: !=), over: .of([1, 2, 3])).report.isProved)
    }

    @Test func aPropertyLeftOutOfTheCodingKeysDoesNotRoundTrip() {
        let profiles = Domain.of([Profile(name: "Ann"), Profile(name: "Ann", nickname: "A")])
        let report = broken { Prove(laws: .codable, over: profiles) }.report
        #expect(report.input(of: "Codable: JSON round trip") == #"a = Profile(name: "Ann", nickname: "A")"#)
        #expect(report.counterexamples.first?.counterexample.detail.contains(#"nickname: """#) == true)
    }

    @Test func aValueThatCannotBeEncodedFailsAndAnotherCoderCanTakeIt() {
        let values = Domain.of([1.5, .infinity])
        let report = broken { Prove(laws: .codable, over: values) }.report
        #expect(report.counterexamples.first?.counterexample.detail.hasPrefix("encoding threw") == true)

        let encoder = JSONEncoder()
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let custom = Prove(laws: .codable(encoder: encoder, decoder: decoder), over: values).report
        #expect(custom.isProved)
        #expect(custom.results.map(\.name) == ["Codable: round trip with the given coders"])
    }

    @Test func pairsAndTriplesOverTheBudgetAreOnlyBounded() {
        let versions = Domain.int(0...99).map { Version(major: $0) }
        let report = Prove(laws: .comparable, over: versions, budget: Budget(maxEvaluations: 1_000), allowBounded: true).report
        let verdicts = Dictionary(uniqueKeysWithValues: report.results.map { ($0.name, $0.verdict) })
        #expect(verdicts["Equatable: reflexive"] == .proved(checked: 100))
        #expect(
            verdicts["Equatable: symmetric"]
                == .bounded(checked: 1_000, reason: "domain has 10000 values; budget allows 1000, checked a seeded sample"))
        #expect(
            verdicts["Comparable: transitive"]
                == .bounded(checked: 1_000, reason: "domain has 1000000 values; budget allows 1000, checked a seeded sample"))
        #expect(!report.isProved)
        #expect(report.hasNoCounterexample)
        #expect(!report.domainComplete)
        #expect(report.domainSize == 100 + 10_000 + 1_000_000)
        #expect(report.evaluated == 100 + 1_000 + 1_000)
        // Without `allowBounded`, a bounded verdict is a test failure, as for any `Prove`.
        withKnownIssue { Prove(laws: .comparable, over: versions, budget: Budget(maxEvaluations: 1_000)) }
    }

    @Test func aSampledDomainIsNeverProved() {
        let report = Prove(laws: .hashable, over: .samples([1, 2, 3]), allowBounded: true).report
        #expect(report.results.allSatisfy { !$0.verdict.isProved })
        #expect(report.hasNoCounterexample)
    }

    @Test func aKnownFailureNamesTheValues() {
        Prove(laws: .equatable, over: near, knownIssue: KnownFailure("equal within one", failingInputs: ["a = 0, b = 1, c = 2"]))
    }

    @Test func everyFailureListsEachBrokenCombination() {
        let found = broken { Prove("Near laws", laws: .equatable, over: near, reporting: .everyFailure) }
        #expect(found.report.subject == "Near laws")
        #expect(found.failures.map(\.counterexample.input) == ["a = 0, b = 1, c = 2", "a = 2, b = 1, c = 0"])
    }
}
