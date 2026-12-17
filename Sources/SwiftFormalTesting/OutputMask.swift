import Foundation

/// An output as text, `String(describing:)` with memory addresses and UUIDs masked, so that two runs print the same.
package func describeMasked<Output>(_ value: Output) -> String { OutputMask.mask(String(describing: value)) }

/// Masks what differs between two runs of the same code: object addresses and fresh identifiers.
enum OutputMask {
    /// Replaces runs like `0x000000012ab3c4d0` and UUIDs so object addresses and fresh identifiers do not look
    /// like different outputs.
    static func mask(_ text: String) -> String {
        // Most outputs hold neither, so look at the bytes before doing the slow work:
        // an address needs "0x", a UUID needs four "-". Masking never adds or removes a "-".
        var hasHexPrefix = false
        var dashes = 0
        var previous: UInt8 = 0
        for byte in text.utf8 {
            if previous == UInt8(ascii: "0") && byte == UInt8(ascii: "x") { hasHexPrefix = true }
            if byte == UInt8(ascii: "-") { dashes += 1 }
            previous = byte
        }
        let withoutAddresses = hasHexPrefix ? maskAddresses(text) : text
        guard dashes >= 4 else { return withoutAddresses }
        return withoutAddresses.replacingOccurrences(of: uuidPattern, with: "<uuid>", options: .regularExpression)
    }

    private static let uuidPattern = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"

    private static func maskAddresses(_ text: String) -> String {
        var result = ""
        var scalars = text.unicodeScalars[...]
        while let first = scalars.first {
            if first == "0", scalars.dropFirst().first == "x" {
                let digits = scalars.dropFirst(2).prefix(while: { $0.properties.isASCIIHexDigit })
                if digits.count >= 6 {
                    result += "0x*"
                    scalars = scalars.dropFirst(2 + digits.count)
                    continue
                }
            }
            result.unicodeScalars.append(first)
            scalars = scalars.dropFirst()
        }
        return result
    }
}
