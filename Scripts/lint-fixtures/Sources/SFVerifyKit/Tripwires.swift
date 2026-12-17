// Lint fixture, never compiled (Scripts/check-lint-fixtures.py).

func refused(_ message: String) -> Bool {
    message.hasPrefix("UNSUPPORTED: ")  // trips: no_unsupported_prefix_parsing
}
