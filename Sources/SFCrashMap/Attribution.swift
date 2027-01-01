/// The checks of one image, by where they ended up.
struct ImageChecks {
    var spots: [CrashSpot] = []
    /// Checks of the standard library's bookkeeping, kept apart unless asked for.
    var hidden: [CrashSpot] = []
    /// Checks in code outside the source root.
    var outside = 0
    /// Checks in library code copied into the program that no line under the source root was found calling.
    var untraced = 0
    /// Functions written in files under the source root; none means the root matches nothing in this image.
    var functionsFromSources = 0
}

/// Places each check of one image at a line under the source root: first the checks in the user's own code, then
/// those in library code copied into the program, at the user's calls into it.
struct Attribution {
    typealias Frames = ([UInt64]) throws -> [UInt64: [Frame]]
    typealias Declarations = ([String]) throws -> [UInt64: Frame]

    let map: CrashMap
    let functions: [ScannedFunction]
    /// The names of at least `addresses(of:)`.
    let frames: [UInt64: [Frame]]
    private(set) var found = ImageChecks()
    /// The calls into each function, by its index.
    private let callers: [Int: [Caller]]
    /// The checks a function with no source of its own can reach.
    private var carried: [Int: Carried] = [:]
    /// The functions with checks of their own and no source.
    private var origins: [Int: Carried] = [:]

    init(map: CrashMap, functions: [ScannedFunction], frames: [UInt64: [Frame]]) {
        self.map = map
        self.functions = functions
        self.frames = frames
        callers = Self.callers(of: functions)
    }

    /// Every address attribution may name: each function's start, its checks, and each call into a function that has
    /// checks or can reach one. Naming them in one go spares `atos` from reading the debug file again.
    static func addresses(of functions: [ScannedFunction]) -> [UInt64] {
        let callers = callers(of: functions)
        var addresses = Set(functions.map(\.address))
        addresses.formUnion(functions.lazy.flatMap { $0.checks.map(\.address) })
        var reaching = Set(functions.indices.filter { !functions[$0].checks.isEmpty })
        var pending = Array(reaching)
        while let target = pending.popLast() {
            for call in callers[target] ?? [] {
                addresses.insert(call.address)
                if reaching.insert(call.function).inserted { pending.append(call.function) }
            }
        }
        return addresses.sorted()
    }

    private static func callers(of functions: [ScannedFunction]) -> [Int: [Caller]] {
        var callers: [Int: [Caller]] = [:]
        for (index, function) in functions.enumerated() {
            for call in function.calls where call.target != index {
                callers[call.target, default: []].append(Caller(function: index, address: call.address))
            }
        }
        return callers
    }

    private struct Caller {
        var function: Int
        var address: UInt64
    }

    private struct Carried: Equatable {
        var reasons: Set<CheckReason> = []
        /// The functions whose checks these are.
        var origins: Set<Int> = []
    }

    mutating func listOwnChecks() {
        for (index, function) in functions.enumerated() {
            for check in function.checks {
                // A `brk` behind a call that never returns belongs to the checks listed inside that function.
                if let after = check.after, !functions[after].checks.isEmpty { continue }
                let stack = frames[check.address] ?? []
                let body = frames[function.address] ?? []
                let reason = CheckReason(
                    check.reason, frames: stack, inUserCode: (stack + body).contains { map.isUserFile($0.file) })
                // The optimizer can drop the line of a check; it still stops the user's function that holds it.
                if add(reason, at: stack) || add(reason, at: body) { continue }
                if stack.contains(where: { $0.file != nil }) || !function.symbol.hasPrefix("_$s") {
                    // A dependency, or the C++ runtime support the toolchain links into programs.
                    found.outside += 1
                } else {
                    // Swift code with no source file is a copy made for its callers.
                    carried[index, default: Carried(origins: [index])].reasons.insert(reason)
                }
            }
        }
        origins = carried
    }

    /// Moves reasons up through library copies until nothing changes, then lists each call from the user's code.
    /// Returns the functions whose checks were listed that way.
    mutating func listCallsIntoCopies() -> Set<Int> {
        var reached: Set<Int> = []
        for (_, call) in carryUp().sorted(by: { $0.key < $1.key }) {
            guard let below = carried[call.target] else { continue }
            // Name the function the user's line calls, not the helper deep inside it that holds the check.
            let target = functions[call.target]
            let via = CrashMap.plainName(frames[target.address]?.last?.name ?? target.symbol)
            for reason in below.reasons { _ = add(reason, at: call.stack, via: via) }
            reached.formUnion(below.origins)
        }
        return reached
    }

    /// The checks no call from the user's lines reached. A function the optimizer left without any line still has its
    /// declaration in the debug file.
    mutating func listLeftovers(reached: Set<Int>, _ declarations: Declarations) throws {
        let lost = origins.filter { !reached.contains($0.key) }.sorted { $0.key < $1.key }
        // Protocol witness thunks (`TW`) have no declaration of their own.
        let declared = try declarations(lost.map { functions[$0.key].symbol }.filter { !$0.hasSuffix("TW") })
        for (index, value) in lost {
            let function = functions[index]
            guard let declaration = declared[function.address] else {
                found.untraced += value.reasons.count
                continue
            }
            let name = frames[function.address]?.last?.name ?? declaration.name
            let stack = [Frame(name: name, file: declaration.file, line: declaration.line)]
            for reason in value.reasons.sorted(by: { $0.text < $1.text }) where !add(reason, at: stack) { found.outside += 1 }
        }
    }

    private struct UserCall {
        var target: Int
        var stack: [Frame]
    }

    /// The calls from the user's code into functions that carry checks, by address.
    private mutating func carryUp() -> [UInt64: UserCall] {
        var userCalls: [UInt64: UserCall] = [:]
        var frontier = Set(carried.keys)
        while !frontier.isEmpty {
            var changed: Set<Int> = []
            for target in frontier.sorted() {
                for call in callers[target] ?? [] where userCalls[call.address] == nil {
                    let stack = frames[call.address] ?? []
                    if stack.contains(where: { map.isUserFile($0.file) }) {
                        userCalls[call.address] = UserCall(target: target, stack: stack)
                    } else if stack.allSatisfy({ $0.file == nil }), carry(from: target, to: call.function) {
                        changed.insert(call.function)
                    }
                }
            }
            frontier = changed
        }
        return userCalls
    }

    /// Adds the checks a callee can reach to its caller. True when the caller gained one.
    private mutating func carry(from callee: Int, to caller: Int) -> Bool {
        guard let below = carried[callee] else { return false }
        var above = carried[caller] ?? Carried()
        let before = above
        above.reasons.formUnion(below.reasons)
        above.origins.formUnion(below.origins)
        if above == before { return false }
        carried[caller] = above
        return true
    }

    /// Lists a check at the first user line of `stack`, if there is one.
    private mutating func add(_ reason: CheckReason, at stack: [Frame], via: String? = nil) -> Bool {
        guard let spot = map.spot(at: stack, reason: reason.text, via: via) else { return false }
        if !map.includesLibraryChecks, reason.isLibraryBookkeeping(via: via) {
            found.hidden.append(spot)
        } else {
            found.spots.append(spot)
        }
        return true
    }
}
