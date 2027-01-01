import SFCNF

extension CNF {
    /// `numVars`, after checking that every literal names one of the variables `1...numVars` (at most 2³⁰, so that
    /// the solver's internal numbering `2v` fits in an `Int32`). The solver refuses any other formula (KNOWN-ISSUES 1).
    var checkedNumVars: Int {
        precondition(numVars <= 1 << 30, "a formula of \(numVars) variables: at most 2^30 are supported")
        for clause in clauses {
            for lit in clause {
                precondition(lit != 0 && lit.magnitude <= numVars, "literal \(lit) names no variable of this formula (1...\(numVars))")
            }
        }
        return numVars
    }
}
