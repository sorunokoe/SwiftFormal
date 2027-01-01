import SFSIL
import SFVerifyKit
import Testing

/// Plan item L13: the coverage table files each refusal under the construct that caused it.
@Suite struct UnsupportedCategoryTests {
    @Test func dictionariesAreNotArraysAndArraysOfExistentialsAreArrays() {
        let note = SILError.supportedTypesNote
        #expect(Verifier.category(of: .unsupported("type [String : Int]\(note)")) == "dictionaries and sets")
        #expect(Verifier.category(of: .unsupported("type [String : [Int]]\(note)")) == "dictionaries and sets")
        #expect(Verifier.category(of: .unsupported("type [Int]\(note)")) == "arrays")
        #expect(Verifier.category(of: .unsupported("type [(a: Int, b: Int)]\(note)")) == "arrays")
        #expect(
            Verifier.category(
                of: .unsupported("array of any P: destroying its elements may run code of this module (classes, closures, existentials)"))
                == "arrays")
    }

    @Test func aSpanIsNotAClosure() {
        let note = SILError.supportedTypesNote
        #expect(Verifier.category(of: .unsupported("type @lifetime(borrow 0) @owned Span<τ_0_0>\(note)")) == "type Span<τ_0_0>")
        #expect(Verifier.category(of: .unsupported("type @noescape @callee_guaranteed (Int) -> Int\(note)")) == "closures")
        #expect(Verifier.category(of: .unsupported("type @callee_guaranteed () -> ()\(note)")) == "closures")
    }
}
