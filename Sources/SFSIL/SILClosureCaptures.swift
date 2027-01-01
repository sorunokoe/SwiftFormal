import Foundation
import SFBV
import SFCNF
import SFSemantics

// Reading guide
// The closure of a collection call (`SILClosureCollections.swift`) with the variables it captures. A closure that
// captures a `var` (`var total = 0; a.forEach { total += $0 }`) takes its address (`@inout_aliasable`). The call runs
// the closure once per element, in order, so each run reads the variable's value and writes the new one back, only when
// that element is reached. Swift's exclusivity rule keeps anything else from using the variable during the call. Only a
// closure literal made in the calling function has such captures; one passed in from a caller keeps plain values only
// (`SILClosureCalls.swift`).
// Tests: Tests/SFSILTests/SILClosureReductionTests.swift.

/// A closure literal as a collection call runs it.
struct BoundClosure {
    enum Capture {
        case value([BV])
        /// A captured variable: its slot, read before each run and written back after it.
        case variable(SlotReference)
    }

    let symbol: String
    let captures: [Capture]
}

extension FunctionRun {
    /// The closure `name`, when it is a literal whose captures are values or (made here) variables.
    func boundClosure(_ name: String) throws -> BoundClosure? {
        if let literal = closureLiterals[name], case .function(let target) = try lookup(literal.callee) {
            var captures: [BoundClosure.Capture] = []
            for capture in literal.captures {
                switch try lookup(capture) {
                case .scalar(let value): captures.append(.value([value]))
                case .aggregate(let type, let value) where type != TypeContext.keyPath: captures.append(.value(value))
                case .address: captures.append(.variable(try slot(capture)))
                case .aggregate, .function, .array, .opaque, .sink, .literalStorage: return nil
                }
            }
            return BoundClosure(symbol: module.closureBody(target), captures: captures)
        }
        guard let closure = knownClosure(name), let values = closure.captures else { return nil }
        return BoundClosure(symbol: closure.symbol, captures: values.map { .value($0) })
    }

    /// Runs `closure` on `arguments` when `condition` holds: what it returns, or wrote through its `@out` or `inout`
    /// parameters. Its captured variables change only under `condition`.
    func run(_ closure: BoundClosure, _ arguments: [BV], when condition: Int32) throws -> [BV] {
        let body = try module.function(closure.symbol)
        let conventions = Array(body.conventions.suffix(closure.captures.count))
        guard conventions.count == closure.captures.count, !body.returnsObject, body.errorType == nil else {
            throw SILError.unsupported("a closure that captures a variable or an object (\(closure.symbol))")
        }
        var operands = arguments
        var variables: [(slot: SlotReference, current: [BV])] = []
        for (capture, convention) in zip(closure.captures, conventions) {
            switch capture {
            case .value(let value) where convention == .value: operands += value
            case .variable(let slot) where convention == .indirect || convention == .inout:
                let current = try slotLeaves(slot)
                operands += current
                if convention == .inout { variables.append((slot, current)) }
            case .value, .variable:
                throw SILError.unsupported("a closure that captures a variable or an object (\(closure.symbol))")
            }
        }
        let encoded = try call(closure.symbol, operands, at: nil, when: condition)
        var written = variables.reduce(0) { $0 + $1.current.count }
        guard encoded.writtenBack.count >= written else {
            throw SILError.invalid("\(closure.symbol): its captured variables were not written back")
        }
        let own = Array(encoded.writtenBack.dropLast(written))
        for (slot, current) in variables {
            let start = encoded.writtenBack.count - written
            for (i, old) in current.enumerated() {
                let new = encoded.writtenBack[start + i]
                guard new.width == old.width else { throw SILError.invalid("\(closure.symbol): a captured variable changed type") }
                cells["\(slot.id)#\(slot.leaf + i)"] = c.select(condition, new, old)
            }
            written -= current.count
        }
        return own.isEmpty ? encoded.results : own
    }

    private func slotLeaves(_ slot: SlotReference) throws -> [BV] {
        try slot.type.leafWidths.indices.map { i in
            guard let value = cells["\(slot.id)#\(slot.leaf + i)"] else {
                throw SILError.unsupported("a closure that captures a variable Scan does not track (\(function.symbol))")
            }
            return value
        }
    }
}
