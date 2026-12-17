// Lint fixture, never compiled: each line marked `trips:` must raise that custom rule of .swiftlint.yml, and each line
// marked `passes` must raise none (Scripts/check-lint-fixtures.py).

func verdicts(_ verdict: String, _ status: String) -> Bool {
    verdict == "proved"  // trips: no_string_verdicts
        || status != "safe"  // trips: no_string_verdicts
}

func text(_ line: String) -> Bool {
    line.contains(": error: ")  // trips: no_logic_on_rendered_text
}

func compilerOutput(_ line: String) -> Bool {
    line.contains(": error: ")  // compiler output: passes
}

func invariant(_ x: Int) {
    assert(x > 0)  // trips: no_assert_in_sources
}

func closed(_ x: Int) -> Int {
    switch x {
    case 0: 0
    default: 1  // trips: justified_default_in_engines
    }
}

/// The bare `default:` in `closed` sits above this justified one and must still trip: an exemption covers its own line only.
func later(_ x: Int) -> Int {
    switch x {
    case 0: 0
    default: 2  // open set: passes
    }
}

func load(_ path: String) -> String? {
    try? String(contentsOfFile: path, encoding: .utf8)  // trips: justified_try_optional
}

func loadJustified(_ path: String) -> String? {
    try? String(contentsOfFile: path, encoding: .utf8)  // miss: passes
}
