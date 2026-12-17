import Foundation
import SwiftFormal
import Testing

@testable import SwiftFormalTesting

private func coversAllPairs(_ rows: [[Int]], levels: [Int]) -> Bool {
    for i in levels.indices {
        for j in levels.indices where j > i {
            for a in 0..<levels[i] {
                for b in 0..<levels[j] where !rows.contains(where: { $0[i] == a && $0[j] == b }) { return false }
            }
        }
    }
    return true
}

@Suite struct PairwiseTests {
    @Test func coversEveryPairAndIsMuchSmallerThanTheProduct() {
        let levels = [3, 3, 3, 3, 3, 3, 3, 3]
        let rows = Pairwise.rows(levels: levels)
        #expect(coversAllPairs(rows, levels: levels))
        #expect(rows.count < 60, "8 factors of 3 values: product is 6561")
        #expect(rows == Pairwise.rows(levels: levels), "deterministic")
    }

    @Test func mixedLevelsAndSmallCases() {
        for levels in [[2, 5], [4, 1, 7], [2, 2, 2, 2, 2, 2, 2], [1], []] {
            let rows = Pairwise.rows(levels: levels)
            #expect(coversAllPairs(rows, levels: levels))
            #expect(rows.allSatisfy { $0.count == levels.count })
        }
        #expect(Pairwise.rows(levels: [3, 0, 2]).isEmpty)
    }

    @Test func combinationsAreCompleteWhenSmallAndASampleWhenLarge() {
        let small = Domain<[Int]>.combinations(levels: [2, 3, 4], complete: true) { $0 }
        #expect(small.count == 24 && small.complete)
        #expect(Set((0..<small.count).map { small[$0] }).count == 24)

        let large = Domain<[Int]>.combinations(levels: Array(repeating: 6, count: 8), complete: true) { $0 }
        #expect(large.count < 200 && !large.complete)
    }

    @Test func hugeCombinationsStayBoundedAndShowEveryValue() {
        let levels = [3000, 2000, 1500, 900, 40, 40, 5, 5]
        let domain = Domain<[Int]>.combinations(levels: levels, complete: true) { $0 }
        #expect(domain.count <= 4096 && !domain.complete)
        let rows = (0..<domain.count).map { domain[$0] }
        for (factor, count) in levels.enumerated() where count <= domain.count {
            #expect(Set(rows.map { $0[factor] }).count == count, "factor \(factor) shows all its values")
        }
        #expect(rows == (0..<domain.count).map { domain[$0] }, "deterministic")
    }
}
