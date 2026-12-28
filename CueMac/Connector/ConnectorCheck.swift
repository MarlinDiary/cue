#if DEBUG
import Foundation
import Network
import Security
import SwiftData

/// `-connectorCheck YES -aiConsent NO`: the connector tried end to end for free, against a store of its own in memory,
/// never the user's, with an Access team, audience and signing key of its own: the token checks, the HTTP, MCP's
/// messages and every tool, each as Claude would call it through the loopback port. With AI turned off, adding a new
/// word and rewriting stop at the gate, so nothing is paid for. Run at launch, before any window; the app then quits,
/// 0 when every check passed.
@MainActor
enum ConnectorCheck {
    static func runIfAsked() {
        guard UserDefaults.standard.bool(forKey: "connectorCheck") else { return }
        guard !AIConsent.given else {
            say("FAIL run with -aiConsent NO, so no check can reach AI")
            exit(2)
        }
        var failed: Int?
        Task { failed = await run() }
        while failed == nil { RunLoop.main.run(mode: .default, before: .now.addingTimeInterval(0.05)) }
        say(failed == 0 ? "ALL OK" : "\(failed ?? -1) FAILED")
        exit(failed == 0 ? 0 : 1)
    }

    private static var failures = 0

    private static func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if !ok { failures += 1 }
        say("\(ok ? "ok  " : "FAIL") \(label)\(ok ? "" : " — \(detail())")")
    }

    private static func run() async -> Int {
        // A wall of three cards, one left out of review, and the wall's conversation.
        let schema = Schema([Word.self, Conversation.self, Voice.self, ReviewDay.self])
        guard let container = try? ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)) else {
            check("an in-memory store", false, "no store")
            return failures
        }
        let context = container.mainContext
        let serendipity = Word(text: "serendipity", entry: WordEntry(
            phoneticUS: "/ˌserənˈdɪpəti/", summary: "n. 机缘巧合", parts: [.init(pos: "noun", senses: [
                .init(chinese: "机缘巧合", english: "finding good things by chance", example: "It was pure serendipity.",
                      exampleChinese: "纯属机缘巧合。")])]), createdAt: .now.addingTimeInterval(-3 * 86_400))
        serendipity.recall = Recall.State(stability: 2.3, difficulty: 5, reviewedAt: .now.addingTimeInterval(-86_400),
                                          forgotten: false)
        let ephemeral = Word(text: "ephemeral", entry: WordEntry(summary: "adj. 短暂的", parts: []))
        ephemeral.hiddenFromReview = true
        let commute = Word(text: "commute", entry: WordEntry(summary: "v. 通勤", parts: []),
                           createdAt: .now.addingTimeInterval(-60))
        commute.request = "通勤"
        commute.recall = Recall.State(stability: 0.5, difficulty: 8, reviewedAt: .now.addingTimeInterval(-3_600),
                                      forgotten: true)
        for word in [serendipity, ephemeral, commute] { context.insert(word) }
        let conversation = Conversation(key: Chats.wall)
        var chat = Chat()
        chat.messages = [.init(role: .user, text: "Which words did I add this week?"),
                         .init(role: .assistant, text: "serendipity, ephemeral and commute.")]
        conversation.data = try? JSONEncoder().encode(chat)
        context.insert(conversation)
        // Yesterday's goal was met, though only one of its words was last seen then.
        context.insert(ReviewDay(day: ReviewHistory.key(for: .now.addingTimeInterval(-86_400)), remembered: 30, goal: 30,
                                 at: .now))
        try? context.save()

        // The team's signing key, as a JWK would give it: its modulus and exponent, rebuilt by the verifier.
        guard let signing = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
                                                    as CFDictionary, nil),
              let pkcs1 = SecKeyCopyPublicKey(signing).flatMap({ SecKeyCopyExternalRepresentation($0, nil) as Data? }),
              let parts = integers(inSequence: pkcs1),
              let rebuilt = AccessVerifier.publicKey(modulus: parts.0, exponent: parts.1) else {
            check("a signing key", false, "couldn't make one")
            return failures
        }
        let team = "check.cloudflareaccess.com", audience = "check-audience"
        let verifier = AccessVerifier(team: team, audience: audience, emails: ["owner@example.com"],
                                      commonNames: ["service.access"], keys: ["check": rebuilt])
        func token(_ changes: [String: Any] = [:], kid: String = "check") -> String {
            var claims: [String: Any] = ["iss": "https://\(team)", "aud": [audience], "email": "owner@example.com",
                                         "exp": Date.now.timeIntervalSince1970 + 600,
                                         "iat": Date.now.timeIntervalSince1970]
            for (key, value) in changes { claims[key] = value is NSNull ? nil : value }
            return jwt(claims, key: signing, kid: kid)
        }
        func passes(_ token: String) async -> Bool { (try? await verifier.verify(token)) != nil }
        check("the owner's token passes", await passes(token()))
        check("the service token passes",
              await passes(token(["email": NSNull(), "common_name": "service.access"])))
        check("another audience is refused", !(await passes(token(["aud": ["other"]]))))
        check("a bare audience string is read", await passes(token(["aud": audience])))
        check("an expired token is refused", !(await passes(token(["exp": Date.now.timeIntervalSince1970 - 120]))))
        check("another issuer is refused", !(await passes(token(["iss": "https://other.cloudflareaccess.com"]))))
        check("another email is refused", !(await passes(token(["email": "someone@example.com"]))))
        check("an unknown key id is refused", !(await passes(token(kid: "other"))))
        var tampered = token()
        tampered.removeLast(4)
        tampered += "AAAA"
        check("a changed signature is refused", !(await passes(tampered)))
        check("garbage is refused", !(await passes("not.a.token")))

        // The server, on a port of its own.
        let port: UInt16 = 18_766
        Connector.shared.start(port: port, container: container, verifier: verifier)
        for _ in 0..<100 where Connector.shared.state != .serving(port) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        check("listening on 127.0.0.1:\(port)", Connector.shared.state == .serving(port), "\(Connector.shared.state)")
        let good = token()

        var response = await exchange(port, request("POST", body: #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#))
        check("no Access token: 401", response.status == 401, "\(response.status)")
        response = await exchange(port, request("POST", body: #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#,
                                                token: token(["aud": ["other"]])))
        check("a token for another application: 401", response.status == 401, "\(response.status)")
        response = await exchange(port, request("GET", token: good))
        check("GET: 405", response.status == 405, "\(response.status)")
        response = await exchange(port, request("POST", path: "/other", body: "{}", token: good))
        check("another path: 404", response.status == 404, "\(response.status)")
        response = await exchange(port, request("POST", body: "{not json", token: good))
        check("bad JSON: 400 with a parse error", response.status == 400 && response.text.contains("-32700"),
              response.text)

        let initialize = await rpc(port, good, "initialize",
                                   ["protocolVersion": "2025-06-18", "capabilities": [:],
                                    "clientInfo": ["name": "check", "version": "1"]])
        let info = (initialize?["result"] as? [String: Any])?["serverInfo"] as? [String: Any]
        check("initialize names the server", info?["name"] as? String == "cue", "\(initialize ?? [:])")
        response = await exchange(port, request("POST", body: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
                                                token: good))
        check("a notification: 202", response.status == 202, "\(response.status)")
        let list = await rpc(port, good, "tools/list")
        let tools = ((list?["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
        check("tools/list gives the \(ConnectorTools.names.count) tools", tools.count == ConnectorTools.names.count,
              "\(tools.count)")
        response = await exchange(port, request(
            "POST", body: #"[{"jsonrpc":"2.0","id":1,"method":"ping"},{"jsonrpc":"2.0","id":2,"method":"nope"}]"#,
            token: good))
        let batch = (try? JSONSerialization.jsonObject(with: response.body)) as? [[String: Any]]
        check("a batch is answered as one", batch?.count == 2 && batch?[1]["error"] != nil, response.text)
        response = await exchange(port, request("POST", body: #"{"jsonrpc":"2.0","id":7,"method":"ping"}"#, token: good,
                                                chunked: true))
        check("a chunked body is read", response.status == 200 && response.text.contains("\"id\":7"), response.text)
        response = await exchange(port, Data(("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\n"
            + "7fffffffffffffff\r\n{}\r\n0\r\n\r\n").utf8))
        check("a chunk too large to count: 400", response.status == 400, "\(response.status)")

        var text = await call(port, good, "cue_overview")
        check("cue_overview counts the cards", text.contains("\"cards\" : 3"), text)
        text = await call(port, good, "cue_list_words", ["query": "机缘"])
        check("cue_list_words finds a card by its Chinese", text.contains("serendipity") && !text.contains("commute"),
              text)
        text = await call(port, good, "cue_list_words", ["include_hidden": false, "order": "alphabetical"])
        check("cue_list_words leaves out hidden cards", !text.contains("ephemeral") && text.contains("\"total\" : 2"),
              text)
        text = await call(port, good, "cue_list_words", ["added_since": "2d"])
        check("cue_list_words: added in the last two days", text.contains("commute") && !text.contains("serendipity"),
              text)
        text = await call(port, good, "cue_get_word", ["word": "通勤"])
        check("cue_get_word finds a card by what was typed", text.contains("\"word\" : \"commute\""), text)
        text = await call(port, good, "cue_get_word", ["id": serendipity.id.uuidString])
        check("cue_get_word gives the entry", text.contains("finding good things by chance"), text)
        text = await call(port, good, "cue_get_word", ["word": "nothing-like-it"])
        check("cue_get_word: an unknown word is an error", text.hasPrefix("ERROR"), text)

        text = await call(port, good, "cue_add_words", ["words": ["serendipity", "a brand new word"]])
        check("cue_add_words: a card the wall has isn't added again", text.contains("already on the wall"), text)
        check("cue_add_words: a new one stops at the AI gate", text.contains("not added")
              && text.contains("hasn't been allowed to use AI"), text)
        check("…and nothing was added", (try? context.fetchCount(FetchDescriptor<Word>())) == 3)

        text = await call(port, good, "cue_update_word", ["word": "serendipity", "hidden_from_review": true])
        check("cue_update_word leaves a card out of review", text.contains("left out of review")
              && serendipity.hiddenFromReview, text)
        text = await call(port, good, "cue_update_word", ["word": "serendipity", "hidden_from_review": false,
                                                          "rewrite_entry": true])
        check("cue_update_word: a rewrite stops at the AI gate", text.contains("back in review")
              && text.contains("rewrite: Cue on this Mac hasn't been allowed"), text)
        serendipity.workingDevice = "another device"
        serendipity.workingSince = .now
        text = await call(port, good, "cue_update_word", ["word": "serendipity", "redraw_picture": true])
        check("cue_update_word: a card another device works on isn't redrawn",
              text.hasPrefix("ERROR") && text.contains("another of the user's devices"), text)
        serendipity.workingDevice = nil
        serendipity.workingSince = nil

        text = await call(port, good, "cue_review_stats")
        check("cue_review_stats: one card forgotten", text.contains("\"word\" : \"commute\"")
              && text.contains("\"in_review\" : 2"), text)
        check("cue_review_stats: yesterday as it was noted, and the streak it makes", text.contains("\"remembered\" : 30")
              && text.contains("\"goal_met\" : true") && text.contains("\"streak_days\" : 1"), text)
        // The day's is the one not remembered; the other holds until tomorrow at least.
        check("cue_review_stats: today's words", text.contains("\"words_today\" : 1")
              && text.contains("\"remembered_today\" : 0") && text.contains("\"progress\" : 0,")
              && !text.contains("later_today"), text)
        text = await call(port, good, "cue_list_chats")
        check("cue_list_chats lists the wall's conversation", text.contains("the whole wall"), text)
        text = await call(port, good, "cue_get_chat", ["key": "wall"])
        check("cue_get_chat reads it", text.contains("Which words did I add this week?"), text)
        text = await call(port, good, "cue_sync_status")
        check("cue_sync_status answers for a store with no file", !text.isEmpty, text)

        text = await call(port, good, "cue_delete_words", ["ids": [ephemeral.id.uuidString, UUID().uuidString]])
        check("cue_delete_words deletes a card", text.contains("\"result\" : \"deleted\"")
              && text.contains("not found"), text)
        check("…and the wall has two", (try? context.fetchCount(FetchDescriptor<Word>())) == 2)

        Connector.shared.stop()

        // A port another app has: the connector listens once it is given back.
        let other = port + 1
        guard let taken = listener(on: other) else {
            check("a port taken by another", false, "couldn't take it")
            return failures
        }
        Connector.shared.start(port: other, container: container, verifier: verifier)
        try? await Task.sleep(for: .seconds(1))
        if case .failed = Connector.shared.state {} else {
            check("a port taken: it says so", false, "\(Connector.shared.state)")
        }
        close(taken)
        for _ in 0..<80 where Connector.shared.state != .serving(other) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        check("a port taken, then given back: listening", Connector.shared.state == .serving(other),
              "\(Connector.shared.state)")
        response = await exchange(other, request("POST", body: #"{"jsonrpc":"2.0","id":9,"method":"ping"}"#, token: good))
        check("…and answering", response.status == 200, "\(response.status)")
        Connector.shared.stop()
        return failures
    }

    /// A plain socket listening on `port`, as another app's would, sharing it with nobody.
    private static func listener(on port: UInt16) -> Int32? {
        let socket = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(socket, 1) == 0 else {
            close(socket)
            return nil
        }
        return socket
    }

    // MARK: Talking to it as Claude would

    private struct Response {
        var status = 0
        var body = Data()
        var text: String { String(decoding: body, as: UTF8.self) }
    }

    private static func rpc(_ port: UInt16, _ token: String, _ method: String, _ params: [String: Any] = [:]) async
        -> [String: Any]? {
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": method, "params": params]
        let body = String(decoding: (try? JSONSerialization.data(withJSONObject: message)) ?? Data(), as: UTF8.self)
        let response = await exchange(port, request("POST", body: body, token: token))
        return (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
    }

    /// A tool's text, "ERROR …" first when it was one.
    private static func call(_ port: UInt16, _ token: String, _ name: String, _ arguments: [String: Any] = [:]) async
        -> String {
        let reply = await rpc(port, token, "tools/call", ["name": name, "arguments": arguments])
        guard let result = reply?["result"] as? [String: Any] else { return "ERROR no result: \(reply ?? [:])" }
        let text = ((result["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }
            .joined(separator: "\n")
        return (result["isError"] as? Bool == true ? "ERROR " : "") + text
    }

    private static func request(_ method: String, path: String = "/mcp", body: String = "", token: String? = nil,
                                chunked: Bool = false) -> Data {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n"
        if let token { head += "Cf-Access-Jwt-Assertion: \(token)\r\n" }
        let bytes = Data(body.utf8)
        guard chunked else { return Data((head + "Content-Length: \(bytes.count)\r\n\r\n").utf8) + bytes }
        let half = bytes.count / 2
        var out = Data((head + "Transfer-Encoding: chunked\r\n\r\n").utf8)
        for part in [bytes.prefix(half), bytes.dropFirst(half)] where !part.isEmpty {
            out += Data((String(part.count, radix: 16) + "\r\n").utf8) + part + Data("\r\n".utf8)
        }
        return out + Data("0\r\n\r\n".utf8)
    }

    nonisolated private final class Exchange: @unchecked Sendable {
        var received = Data()
        var done = false
    }

    private static func exchange(_ port: UInt16, _ raw: Data) async -> Response {
        let data: Data = await withCheckedContinuation { continuation in
            let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            let state = Exchange()
            let queue = DispatchQueue(label: "connector-check")
            @Sendable func finish() {
                guard !state.done else { return }
                state.done = true
                connection.cancel()
                continuation.resume(returning: state.received)
            }
            @Sendable func read() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, complete, error in
                    if let data { state.received.append(data) }
                    if complete || error != nil { finish() } else { read() }
                }
            }
            connection.stateUpdateHandler = { update in
                switch update {
                case .ready: connection.send(content: raw, completion: .contentProcessed { _ in read() })
                case .failed, .cancelled: finish()
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 20) { finish() }
        }
        guard let end = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[..<end.lowerBound], encoding: .utf8),
              let status = head.split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else { return Response() }
        return Response(status: status, body: Data(data[end.upperBound...]))
    }

    // MARK: Tokens

    private static func jwt(_ claims: [String: Any], key: SecKey, kid: String) -> String {
        let header = ["alg": "RS256", "kid": kid, "typ": "JWT"]
        let signed = base64URL((try? JSONSerialization.data(withJSONObject: header)) ?? Data()) + "."
            + base64URL((try? JSONSerialization.data(withJSONObject: claims)) ?? Data())
        let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(signed.utf8) as CFData, nil)
        return signed + "." + base64URL((signature as Data?) ?? Data())
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The two INTEGERs of a DER SEQUENCE: an RSA public key's modulus and exponent.
    private static func integers(inSequence der: Data) -> (Data, Data)? {
        let bytes = [UInt8](der)
        var index = 0
        func length() -> Int? {
            guard index < bytes.count else { return nil }
            let first = Int(bytes[index])
            index += 1
            guard first & 0x80 != 0 else { return first }
            var value = 0
            for _ in 0..<(first & 0x7f) {
                guard index < bytes.count else { return nil }
                value = value << 8 | Int(bytes[index])
                index += 1
            }
            return value
        }
        func integer() -> Data? {
            guard index < bytes.count, bytes[index] == 0x02 else { return nil }
            index += 1
            guard let count = length(), index + count <= bytes.count else { return nil }
            defer { index += count }
            return Data(bytes[index..<index + count])
        }
        guard bytes.first == 0x30 else { return nil }
        index = 1
        guard length() != nil, let modulus = integer(), let exponent = integer() else { return nil }
        return (modulus, exponent)
    }

    private static func say(_ line: String) {
        FileHandle.standardError.write(Data("connector-check: \(line)\n".utf8))
    }
}
#endif
