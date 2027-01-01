/// A recorded list of crash spots, so a gate fails only when a change adds one. A spot is matched by file, function
/// and reason, not by line, so editing elsewhere in a file does not move it.
package struct CrashBaseline: Codable, Sendable {
    package struct Entry: Codable, Sendable, Hashable {
        package var file: String
        package var function: String
        package var reason: String
        package var count: Int
    }

    package var version = 1
    /// The images the spots came from. A later run must read them all, or their spots would silently be gone.
    package var images: [String]
    /// Images that could not be read when recording. A later run may not leave out any other.
    package var unread: [String]
    package var entries: [Entry]

    package init(report: CrashReport) {
        images = report.images.sorted()
        unread = report.skipped.map(\.name).sorted()
        entries = Dictionary(grouping: report.spots, by: Self.key).map { key, spots in
            Entry(file: key.file, function: key.function, reason: key.reason, count: spots.count)
        }
        .sorted { ($0.file, $0.function, $0.reason) < ($1.file, $1.function, $1.reason) }
    }

    /// The images left out now that were not left out when recording: their checks would pass unseen.
    package func newlyUnread(_ current: [UnreadImage]) -> [UnreadImage] {
        current.filter { !unread.contains($0.name) }
    }

    /// A group of spots that has more of them than the baseline recorded. Which of them is new cannot be told.
    package struct Growth: Sendable {
        package var spots: [CrashSpot]
        package var added: Int
    }

    package func compare(_ current: [CrashSpot]) -> (grown: [Growth], removed: Int) {
        var recorded: [Key: Int] = [:]
        for entry in entries { recorded[Key(file: entry.file, function: entry.function, reason: entry.reason), default: 0] += entry.count }
        var grown: [Growth] = []
        for (key, spots) in Dictionary(grouping: current, by: Self.key) {
            let added = spots.count - (recorded[key] ?? 0)
            if added > 0 { grown.append(Growth(spots: spots.sorted(), added: added)) }
            recorded[key] = max(0, (recorded[key] ?? 0) - spots.count)
        }
        return (grown.sorted { $0.spots[0] < $1.spots[0] }, recorded.values.reduce(0, +))
    }

    private struct Key: Hashable {
        var file: String
        var function: String
        var reason: String
    }

    private static func key(_ spot: CrashSpot) -> Key {
        // The same reason through another callee is the same kind of place.
        Key(file: spot.file, function: spot.function, reason: spot.reason)
    }
}
