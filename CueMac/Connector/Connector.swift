import Foundation
import Observation
import OSLog
import SwiftData

/// Cue's connector for Claude: an MCP server inside the app, so Claude can look through the wall, add words, and check
/// review and iCloud sync, the way the user's Things connector lets it work their to-dos (user, 2026-12-16: "给 Claude
/// 用我们软件的这个 Connector…这样的话…很多事情我们可能就会更方便去处理了"; "MacBook 上不是有那个 Things 吗？…我们给它也
/// 做了 Connector").
///
/// It lives in the app because only the app may touch its store, which iCloud mirrors: whatever Claude adds or changes
/// goes the way the user's own typing does, through `WallAdding`, `Lexicographer` and `Illustrator`, and so to the
/// phones. It answers MCP's Streamable HTTP on the loopback address only (`LoopbackHTTPServer`), where a Cloudflare
/// Tunnel hands on what Cloudflare Access let through at the connector's public address: Claude's own OAuth sign-in
/// (the owner's email) or Claude Code's service token. Each request's Access token is checked here too
/// (`AccessVerifier`). Off unless configured (`ConnectorConfig`).
@Observable
final class Connector {
    static let shared = Connector()

    enum State: Equatable {
        case off
        case starting(UInt16)
        case serving(UInt16)
        case failed(String)
    }

    private(set) var state = State.off
    /// The last tool Claude used, and when.
    private(set) var lastCall: (tool: String, at: Date)?

    @ObservationIgnored private var server: LoopbackHTTPServer?
    /// How often in a row it couldn't listen: the more often, the longer until it tries again (`listenAgain`).
    @ObservationIgnored private var failures = 0
    /// Held while serving: App Nap would put off answering Claude while Cue's window is closed or hidden.
    @ObservationIgnored private var awake: NSObjectProtocol?
    @ObservationIgnored private(set) var tools: ConnectorTools?
    @ObservationIgnored private let log = Logger(subsystem: "com.chenye.cue", category: "connector")

    /// MCP's revision this was written to; a client asking for another is answered in its own.
    static let protocolVersion = "2025-06-18"

    static let instructions = """
        Cue is the user's English vocabulary app; they are a Chinese speaker learning English. Each card on their wall \
        is a word, phrase or sentence with an AI-written learner's dictionary entry (Chinese meanings, English \
        definitions, examples, collocations, notes) and an AI-drawn picture; review uses FSRS spaced repetition; \
        everything syncs through iCloud between their iPhone, iPad and Macs. This server runs inside Cue on their Mac, \
        which has to be awake. Find cards with cue_list_words, read one with cue_get_word, see the day with \
        cue_overview and cue_review_stats, and how the devices sync with cue_sync_status. cue_add_words adds cards as \
        if typed into the wall's field; each new card is written and drawn by AI, paid with the user's points or their \
        own OpenAI key, so add only what the user asked for. Times are in the Mac's time zone.
        """

    /// Starts serving, if configured, with the app's own store.
    func start(container: ModelContainer) {
        guard server == nil, let config = ConnectorConfig.current() else { return }
        let verifier = AccessVerifier(team: config.team, audience: config.audience, emails: config.emails,
                                      commonNames: config.commonNames)
        start(port: config.port, container: container, verifier: verifier)
    }

    /// Serves `container` on `port`, letting in what `verifier` passes (a DEBUG check gives its own of both).
    func start(port: UInt16, container: ModelContainer, verifier: AccessVerifier) {
        tools = ConnectorTools(container: container)
        let server = LoopbackHTTPServer(port: port) { request in
            await Connector.shared.respond(to: request, verifier: verifier)
        }
        server.onState = { problem in
            Task { @MainActor in Connector.shared.listening(port: port, problem: problem) }
        }
        self.server = server
        listen(server)
    }

    private func listen(_ server: LoopbackHTTPServer) {
        state = .starting(server.port)
        do { try server.start() } catch { listening(port: server.port, problem: "\(error)") }
    }

    /// Listens again a while after it couldn't, or no longer could: the first time after 5 s, then ever later, up to
    /// every 5 minutes. It had stayed off until Cue was next opened, on a Mac nobody sits at (found 2026-12-22).
    private func listenAgain() {
        guard let server else { return }
        failures += 1
        let failure = failures
        Task {
            try? await Task.sleep(for: .seconds(min(5 * pow(2, Double(failure - 1)), 300)))
            guard server === self.server, failure == failures else { return }
            listen(server)
        }
    }

    func stop() {
        server?.stop()
        server = nil
        failures = 0
        state = .off
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
    }

    /// For Settings: whether Claude can reach Cue here, and when it last did.
    var summary: String {
        switch state {
        case .off: String(localized: "Off")
        case .starting: String(localized: "Starting…")
        case .serving:
            lastCall.map { String(localized: "On · last used \($0.at.formatted(.relative(presentation: .named)))") }
                ?? String(localized: "On")
        case .failed(let problem): String(localized: "Not working: \(problem)")
        }
    }

    private func listening(port: UInt16, problem: String?) {
        if let problem {
            state = .failed(problem)
            say("connector: 127.0.0.1:\(port) \(problem)")
            listenAgain()
        } else {
            state = .serving(port)
            failures = 0
            if awake == nil {
                awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                              reason: "Serving Claude's connector")
            }
            say("connector: serving MCP at http://127.0.0.1:\(port)/mcp")
        }
    }

    /// One HTTP request from the tunnel: only POST /mcp, and only with a valid Access token.
    nonisolated func respond(to request: HTTPRequest, verifier: AccessVerifier) async -> HTTPResponse {
        let path = request.path.split(separator: "?").first.map(String.init) ?? request.path
        guard path == "/mcp" else { return .text(404, "Not found\n") }
        guard let token = request.header("cf-access-jwt-assertion") else {
            await say("connector: DENY \(request.method) \(path): no Access token")
            return .text(401, "Unauthorized\n")
        }
        let identity: AccessVerifier.Identity
        do {
            identity = try await verifier.verify(token)
        } catch {
            await say("connector: DENY \(request.method) \(path): \(error)")
            return .text(401, "Unauthorized\n")
        }
        guard request.method == "POST" else {
            // No stream of the server's own: Streamable HTTP lets a server answer 405 here.
            return .text(405, "Method not allowed\n", headers: ["Allow": "POST"])
        }
        return await handle(body: request.body, caller: identity.shown)
    }

    /// The JSON-RPC message or batch in a request, answered.
    func handle(body: Data, caller: String) async -> HTTPResponse {
        guard let json = try? JSONSerialization.jsonObject(with: body) else {
            return Self.json(Self.failure(nil, -32700, "Parse error"), status: 400)
        }
        let batch = json as? [Any]
        var replies: [[String: Any]] = []
        for message in batch ?? [json] {
            guard let message = message as? [String: Any] else {
                replies.append(Self.failure(nil, -32600, "Invalid request"))
                continue
            }
            if let reply = await reply(to: message, caller: caller) { replies.append(reply) }
        }
        guard !replies.isEmpty else { return HTTPResponse(status: 202) }
        return Self.json(batch == nil ? replies[0] : replies)
    }

    private func reply(to message: [String: Any], caller: String) async -> [String: Any]? {
        let method = message["method"] as? String ?? ""
        let id = message["id"]
        let params = message["params"] as? [String: Any] ?? [:]
        if method == "initialize" {
            say("connector: OK initialize [\(caller)]")
            return Self.success(id, [
                "protocolVersion": params["protocolVersion"] as? String ?? Self.protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "cue", "title": "Cue", "version": Self.appVersion],
                "instructions": Self.instructions,
            ])
        }
        // A notification (no id) is taken and not answered.
        guard id != nil else { return nil }
        switch method {
        case "ping":
            return Self.success(id, [:])
        case "tools/list":
            return Self.success(id, ["tools": ConnectorTools.definitions])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            guard let tools, ConnectorTools.names.contains(name) else {
                return Self.failure(id, -32602, "Unknown tool: \(name)")
            }
            let outcome = await tools.call(name, arguments: params["arguments"] as? [String: Any] ?? [:])
            lastCall = (name, .now)
            say("connector: OK tools/call \(name)\(outcome.isError ? " (error)" : "") [\(caller)]")
            return Self.success(id, outcome.result)
        default:
            return Self.failure(id, -32601, "Method not found: \(method)")
        }
    }

    private static func success(_ id: Any?, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]
    }

    private static func failure(_ id: Any?, _ code: Int, _ message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]
    }

    private static func json(_ object: Any, status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data()
        return HTTPResponse(status: status, body: data, contentType: "application/json")
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    /// One line per request in the system log, kept (`log show --predicate 'subsystem == "com.chenye.cue" AND
    /// category == "connector"'`), and on standard error; never a token.
    private func say(_ line: String) {
        log.notice("\(line, privacy: .public)")
        FileHandle.standardError.write(Data("\(ConnectorTime.stamp(.now)) \(line)\n".utf8))
    }
}
