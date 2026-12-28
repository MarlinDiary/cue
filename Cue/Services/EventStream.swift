import Foundation

/// Reading OpenAI's streamed replies, which arrive as server-sent events: one JSON object per `data:` line.
nonisolated enum EventStream {
    /// A reply that ended before it was done, in the system's words for a connection lost: made by hand, the error says
    /// nothing of itself.
    static let brokenOff = URLError(.networkConnectionLost, userInfo: [
        NSLocalizedDescriptionKey: String(localized: "The network connection was lost."),
    ])

    /// The event a line carries, if it is a `data:` line.
    static func event(from line: String) -> [String: Any]? {
        guard line.hasPrefix("data:") else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
    }

    /// What the service says went wrong, in a reply that was asked for as a stream but came back whole.
    static func error(in bytes: URLSession.AsyncBytes) async throws -> [String: Any]? {
        var body = Data()
        for try await byte in bytes { body.append(byte) }
        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        return json?["error"] as? [String: Any]
    }
}
