/// The functions behind `#available` and `#unavailable`, also inside Foundation's back-deployed functions. Their
/// answer depends on the machine the code runs on, so each call may answer either way; none of them traps.
///
/// Kept out of `StdlibSummary.table`, whose entries the summary probe must reach on every pinned compiler: the
/// zippered variant only appears through Foundation code of SDK 27.3 and later.
enum AvailabilityCheck {
    static let symbols: Set<String> = [
        "$ss26_stdlib_isOSVersionAtLeastyBi1_Bw_BwBwtF",
        "$ss33_stdlib_isVariantOSVersionAtLeastyBi1_Bw_BwBwtF",
        "$ss042_stdlib_isOSVersionAtLeastOrVariantVersiondE0yBi1_Bw_BwBwBwBwBwtF",
    ]

    static let entry: StdlibSummary.Entry = {
        var entry = StdlibSummary.Entry(name: "an OS availability check", summary: .unknown, isGeneric: false)
        entry.semantics = ["availability.osversion"]
        return entry
    }()
}
