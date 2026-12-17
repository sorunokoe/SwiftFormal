import Testing

@testable import SFVerifyKit

/// `swiftformal check --gate --tests`: which walk covers which function.
extension BuildCheckTests {
    /// A walk whose subject names only the type does not show that it calls this member, so `swiftformal check` takes
    /// no proof from it (`wholeType`). The gate must not count it either: before, it linked such a walk to every member
    /// of the type, and a promise no walk checks passed the strict gate.
    @Test func aWalkOverTheWholeTypeDoesNotCoverAMember() {
        let boxed = function("Shop.boxed(_:)", .unsupported, line: 21, category: "classes and objects")
        let typeWalk = WalkCheck(subject: "Shop", file: "/p/ShopTests.swift", line: 9, suite: "ShopProofTests", test: "all")
        let result = BuildCheck.evaluate(report([boxed]), promises: [promise("boxed", .verify, line: 20)], walks: [typeWalk])
        #expect(!result.passed)
        #expect(result.diagnostics.first?.contains("no walk is linked to it") == true)
    }

    /// The gate and `swiftformal check` link a walk to a function by one rule, so a walk the gate counts is one `check`
    /// takes a proof from.
    @Test func theGateLinksWalksByTheRuleCheckUses() {
        let names = ["Shop.boxed(_:)", "Shop.boxed(into:)", "Shop.total.getter", "Cart.boxed(_:)", "static Shop.make()"]
        let subjects = ["Shop", "Shop.boxed", "Shop.boxed(into:)", "Shop.total", "$0.boxed", "Cart", "Shop.make"]
        let linker = WalkLinker(scans: [report(names.map { function($0, .unsupported, line: 1) })])
        for subject in subjects {
            let walk = WalkCheck(subject: subject, file: "/p/T.swift", line: 1, suite: nil, test: nil)
            for name in names {
                let gate = WalkCoverage([walk], function: function(name, .unsupported, line: 1), linker: linker).linked != nil
                let check = Check.provesWith(walk, functionName: name, linker: linker)
                #expect(gate == check, "\(subject) → \(name): gate \(gate), check \(check)")
            }
        }
    }
}
