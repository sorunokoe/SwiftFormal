public import Foundation
public import SwiftFormal
public import Testing

/// The laws of a protocol that a type conforms to, such as `Equatable`'s "`==` is transitive". The compiler checks
/// that the type has the operators; `Prove(laws:over:)` checks that they keep the laws.
///
/// ```swift
/// @Test func versionLaws() {
///     Prove(laws: .comparable, .codable, over: .of([Version(major: 1), Version(major: 2)]))
/// }
/// ```
///
/// A law is about one, two or three values, so it is checked on every value, every pair or every triple of the domain.
public struct Laws<Value> {
    /// One law.
    struct Law {
        /// The name in the report: `Equatable: reflexive`.
        let name: String
        /// Laws with the same key are one check, walked once. `nil` for a law with the caller's own operator or coders,
        /// which is never taken for another.
        let key: String?
        /// How many values the law is about.
        let arity: Int
        /// What is wrong with `arity` values, or `nil`.
        let check: ([Value]) -> String?

        static func value(_ name: String, _ check: @escaping (Value) -> String?) -> Self {
            Self(name: name, key: name, arity: 1) { check($0[0]) }
        }

        static func pair(_ name: String, merged: Bool = true, _ check: @escaping (Value, Value) -> String?) -> Self {
            Self(name: name, key: merged ? name : nil, arity: 2) { check($0[0], $0[1]) }
        }

        static func triple(_ name: String, _ check: @escaping (Value, Value, Value) -> String?) -> Self {
            Self(name: name, key: name, arity: 3) { check($0[0], $0[1], $0[2]) }
        }
    }

    let laws: [Law]
}

extension Laws where Value: Equatable {
    /// `==` is reflexive (`a == a`), symmetric (`a == b` means `b == a`) and transitive (`a == b` and `b == c` mean
    /// `a == c`).
    ///
    /// `!=` is not part of `Equatable`, so these laws cannot see a type's own `!=`: pass it to ``equatable(notEqual:)``.
    public static var equatable: Laws {
        Laws(laws: [
            // A value compared with itself is the law.
            .value("Equatable: reflexive") { a in a == a ? nil : "a == a is false" },  // swiftlint:disable:this identical_operands
            .pair("Equatable: symmetric") { a, b in
                let (left, right) = (a == b, b == a)
                return left == right ? nil : "a == b is \(left), but b == a is \(right)"
            },
            .triple("Equatable: transitive") { a, b, c in
                a == b && b == c && !(a == c) ? "a == b and b == c, but a == c is false" : nil
            },
        ])
    }

    /// The laws of ``equatable``, and `!=` is the opposite of `==`. For a type that writes its own `!=`, pass it:
    /// `.equatable(notEqual: !=)`.
    public static func equatable(notEqual: @escaping (Value, Value) -> Bool) -> Laws {
        Laws(
            laws: equatable.laws + [
                .pair("Equatable: != is the opposite of ==", merged: false) { a, b in
                    let (equal, different) = (a == b, notEqual(a, b))
                    return different == !equal ? nil : "a != b is \(different), but a == b is \(equal)"
                }
            ])
    }
}

extension Laws where Value: Hashable {
    /// The laws of ``equatable``, and equal values hash equally, as `Set` and `Dictionary` need.
    ///
    /// Only pairs that are equal say something about the hash, so list values that are equal but built in different ways
    /// (`"a"` and `"A"` for a case-insensitive `==`).
    public static var hashable: Laws {
        Laws(
            laws: equatable.laws + [
                .pair("Hashable: equal values hash equally") { a, b in
                    a == b && hashed(a) != hashed(b) ? "a == b, but their hashes differ" : nil
                }
            ])
    }
}

extension Laws where Value: Comparable {
    /// The laws of ``equatable``, and `<` is a strict total order: irreflexive (never `a < a`), asymmetric (never both
    /// `a < b` and `b < a`), transitive, and total (exactly one of `a < b`, `a == b`, `a > b`). `<=`, `>` and `>=` agree
    /// with `<`: `a <= b` is `!(b < a)`, `a > b` is `b < a`, and `a >= b` is `!(a < b)`.
    public static var comparable: Laws {
        Laws(
            laws: equatable.laws + [
                .value("Comparable: irreflexive") { a in a < a ? "a < a is true" : nil },  // swiftlint:disable:this identical_operands
                .pair("Comparable: asymmetric") { a, b in a < b && b < a ? "a < b and b < a are both true" : nil },
                .triple("Comparable: transitive") { a, b, c in
                    a < b && b < c && !(a < c) ? "a < b and b < c, but a < c is false" : nil
                },
                .pair("Comparable: exactly one of <, ==, >") { a, b in
                    let (less, equal, greater) = (a < b, a == b, a > b)
                    return [less, equal, greater].filter(\.self).count == 1
                        ? nil : "a < b is \(less), a == b is \(equal), a > b is \(greater)"
                },
                .pair("Comparable: <=, >, >= agree with <") { a, b in
                    let (less, greater) = (a < b, b < a)
                    if (a <= b) == greater { return "a <= b is \(a <= b), but b < a is \(greater)" }
                    if (a > b) != greater { return "a > b is \(a > b), but b < a is \(greater)" }
                    if (a >= b) == less { return "a >= b is \(a >= b), but a < b is \(less)" }
                    return nil
                },
            ])
    }
}

extension Laws where Value: Codable & Equatable {
    /// Encoding a value as JSON and decoding it again gives an equal value, with a plain `JSONEncoder` and
    /// `JSONDecoder`. Values are compared with `==`, so what `==` ignores is not checked.
    public static var codable: Laws {
        roundTrip("Codable: JSON round trip", key: "Codable: JSON round trip", JSONEncoder(), JSONDecoder())
    }

    /// Like ``codable``, with your coders, for example the date and key strategies your app uses.
    public static func codable(encoder: JSONEncoder, decoder: JSONDecoder) -> Laws {
        roundTrip("Codable: round trip with the given coders", key: nil, encoder, decoder)
    }

    private static func roundTrip(_ name: String, key: String?, _ encoder: JSONEncoder, _ decoder: JSONDecoder) -> Laws {
        let law = Law(name: name, key: key, arity: 1) { values in
            let value = values[0]
            let data: Data
            do { data = try encoder.encode(value) } catch { return "encoding threw \(error)" }
            do {
                let decoded = try decoder.decode(Value.self, from: data)
                return decoded == value ? nil : "decoded \(readableDescription(decoded))"
            } catch {
                return "decoding threw \(error)"
            }
        }
        return Laws(laws: [law])
    }
}

private func hashed<Value: Hashable>(_ value: Value) -> Int {
    var hasher = Hasher()
    hasher.combine(value)
    return hasher.finalize()
}

/// The values a law is checked on, as a report names them: `a = 0, b = 1`.
private struct LawInput<Value>: CustomStringConvertible {
    let values: [Value]

    var description: String {
        zip(["a", "b", "c"], values).map { "\($0) = \(readableDescription($1))" }.joined(separator: ", ")
    }
}

/// Every value, every pair or every triple of `domain`.
private func inputs<Value>(of domain: Domain<Value>, arity: Int) -> Domain<LawInput<Value>> {
    switch arity {
    case 1: domain.map { LawInput(values: [$0]) }
    case 2: Domain.product(domain, domain).map { LawInput(values: [$0.0, $0.1]) }
    default: Domain.product(domain, domain, domain).map { LawInput(values: [$0.0, $0.1, $0.2]) }
    }
}

extension Prove where Output == Input {
    /// Checks the laws of the protocols a type conforms to on the values of `domain`, and records a test issue unless
    /// all are proved.
    ///
    /// ```swift
    /// @Test func versionLaws() {
    ///     Prove(laws: .hashable, .comparable, .codable, over: .of([Version(major: 1), Version(major: 2)]))
    /// }
    /// ```
    ///
    /// Each law is one property of ``report``, and a broken law names the values that break it (`a = …, b = …`). Laws
    /// that two sets share (`.hashable` and `.comparable` both include `.equatable`) are checked once.
    ///
    /// The laws about one value walk the domain; those about two or three values walk every pair or triple of it. Each
    /// of these three walks has the whole `budget`. One that does not fit checks a seeded sample, so its laws are only
    /// `bounded`, never proved. A sample may well miss the rare pair that is equal, so prefer a small domain that holds
    /// the values that matter.
    ///
    /// - Parameters:
    ///   - subject: The name in the report; by default the test's name.
    ///   - first: The laws to check, for example `.comparable`.
    ///   - more: More laws, for example `.codable`.
    ///   - domain: The values: `.of(...)`, `.int(0...9).map(Version.init)`, or `Value.domain` for a `Finite` type.
    ///   - budget: The most values, pairs or triples to check before a law is only `bounded`.
    ///   - allowBounded: Accept "no failing values found" for a domain too large to walk in full.
    ///   - reporting: `.everyFailure` lists every failing combination in the issue and in ``failures``.
    ///   - knownIssue: A failure the test expects, instead of `withKnownIssue { … }` around the walk.
    ///   - sourceLocation: Where the issues and the walk's record are placed: the call.
    @discardableResult
    public init(
        _ subject: String? = nil,
        laws first: Laws<Input>,
        _ more: Laws<Input>...,
        over domain: Domain<Input>,
        budget: Budget = WalkDefaults.budget,
        allowBounded: Bool = WalkDefaults.allowBounded,
        reporting: FailureReporting = .firstFailure,
        knownIssue: KnownFailure? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        var keys: Set<String> = []
        let laws = ([first] + more).flatMap(\.laws).filter { law in law.key.map { keys.insert($0).inserted } ?? true }
        let subject = Self.subject(subject)

        var results: [(order: Int, result: PropertyResult)] = []
        var reports: [Report] = []
        var found: [EveryFailure] = []
        for arity in 1...3 {
            let group = laws.enumerated().filter { $0.element.arity == arity }
            if group.isEmpty { continue }
            let properties = group.map { law in
                Property<LawInput<Input>, LawInput<Input>>.perInput(law.element.name) { input, _ in law.element.check(input.values) }
            }
            let walk = reporting.walk(
                subject, { $0 }, over: inputs(of: domain, arity: arity), budget: budget, properties: { properties })
            // The first result is `total`, which the identity function always keeps.
            results += zip(group, walk.report.results.dropFirst()).map { (order: $0.offset, result: $1) }
            reports.append(walk.report)
            if let every = walk.everyFailure { found.append(every) }
        }
        let everyFailure =
            reporting == .everyFailure
            ? EveryFailure(failures: found.flatMap(\.failures), sampledInputs: found.compactMap(\.sampledInputs).first) : nil
        let report = Report(
            subject: subject,
            domainSize: reports.reduce(0) { sum, report in
                let (next, overflow) = sum.addingReportingOverflow(report.domainSize)
                return overflow ? Int.max : next
            },
            domainComplete: reports.allSatisfy(\.domainComplete),
            evaluated: reports.reduce(0) { $0 + $1.evaluated },
            excluded: 0,
            results: results.sorted { $0.order < $1.order }.map(\.result))
        self.report = report
        failures = everyFailure?.failures ?? report.counterexamples
        record(
            report, allowBounded: allowBounded, inputType: Input.self, knownIssue: knownIssue, everyFailure: everyFailure,
            sourceLocation: sourceLocation)
    }
}
