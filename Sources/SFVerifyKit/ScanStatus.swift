/// What logic found for one function: proved (`safe`, `contractHolds`), broken with an input (`mayTrap`,
/// `contractFails`), or not decided (`undecided`, `unsupported`, `internalError`).
package enum ScanStatus: String, Codable, Sendable {
    /// No input makes the function trap or hit undefined behaviour (proved for all inputs).
    case safe
    /// Some input makes the function trap; a concrete input is given.
    case mayTrap
    /// `requires ⇒ cannot trap ∧ ensures` holds for all inputs.
    case contractHolds
    /// The contract is false for a concrete input (the function, the spec, or both are wrong).
    case contractFails
    case undecided
    case unsupported
    /// The prover itself failed (proof or model rejected by the independent checker).
    case internalError

    /// Whether logic proved the function: it cannot trap (`safe`), or its contract holds (`contractHolds`). The one
    /// place that decides it; every case is listed, so a new verdict must be placed here.
    package var isProved: Bool {
        switch self {
        case .safe, .contractHolds: true
        case .mayTrap, .contractFails, .undecided, .unsupported, .internalError: false
        }
    }
}
