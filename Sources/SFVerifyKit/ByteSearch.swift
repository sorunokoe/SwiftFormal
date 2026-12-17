extension StringProtocol {
    /// `range(of:)` for an ASCII `needle`, comparing UTF-8 bytes: the same match in SIL text, several times faster than
    /// Foundation's search, which compares characters. SIL is read line by line, so this runs on every line.
    func byteRange(of needle: String) -> Range<Index>? {
        let bytes = utf8
        let pattern = needle.utf8
        guard let first = pattern.first else { return nil }
        var start = bytes.startIndex
        while let candidate = bytes[start...].firstIndex(of: first) {
            var position = candidate
            var matched = true
            for byte in pattern {
                guard position != bytes.endIndex, bytes[position] == byte else {
                    matched = false
                    break
                }
                bytes.formIndex(after: &position)
            }
            if matched { return candidate..<position }
            start = bytes.index(after: candidate)
        }
        return nil
    }

    func bytesContain(_ needle: String) -> Bool { byteRange(of: needle) != nil }
}
