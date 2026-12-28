import CryptoKit
import Foundation
import Observation
import Security

/// How the app reaches AI: through Cue's server, paid for with points bought in the app (`PointStore`), or straight to
/// OpenAI with the user's own API key, billed by OpenAI (user, 2026-10-10: "也允许用户自己填写key"). Points unless the
/// user chose their own key; a key entered before points came keeps being used. In the App Store's version, points alone
/// (`takesOwnKey`).
nonisolated enum AIAccess: Equatable {
    case points
    case ownKey(String)

    enum Mode: String, CaseIterable, Identifiable {
        case points, ownKey
        var id: Self { self }
    }

    private static let modeKey = "aiAccess"

    /// Whether the user's own key is taken: on the Mac, and on the phone in DEBUG builds. The App Store's version goes by
    /// points, whatever an earlier one was set to, and has no word of keys: what it does for money is bought in it (App
    /// Review 3.1.1; user, 2026-12-25: "要把它转成那种卖点数呢"). `-storeBuild YES` has a DEBUG build do the same.
    static var takesOwnKey: Bool {
        #if os(macOS)
        true
        #elseif DEBUG
        !UserDefaults.standard.bool(forKey: "storeBuild")
        #else
        false
        #endif
    }

    static var mode: Mode {
        get {
            guard takesOwnKey else { return .points }
            if let raw = UserDefaults.standard.string(forKey: modeKey), let mode = Mode(rawValue: raw) { return mode }
            return APIKeyStore.hasOpenAIKey ? .ownKey : .points
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modeKey) }
    }

    /// The way in now: nil when the user chose their own key and hasn't entered one.
    static var current: AIAccess? {
        switch mode {
        case .points: .points
        case .ownKey: APIKeyStore.openAIKey.map { .ownKey($0) }
        }
    }

    /// Whether anything can be asked of AI: the user agreed, and has a way in.
    static var isAvailable: Bool { AIConsent.given && current != nil }

    /// The way in, or why there is none.
    static func require() throws -> AIAccess {
        guard AIConsent.given else { throw AIError.needsConsent }
        guard let current else { throw OpenAIError.missingKey }
        return current
    }
}

/// Whether the user agreed to what they add and ask being sent to OpenAI, asked once before anything goes (App Review
/// 5.1.2(i): personal data shared with a third-party AI needs the user's explicit permission first).
nonisolated enum AIConsent {
    private static let key = "aiConsent"

    static var given: Bool { UserDefaults.standard.bool(forKey: key) }

    static func give() { UserDefaults.standard.set(true, forKey: key) }

    /// Asked again before anything more goes, the points account being deleted (`Points.deleteAccount`).
    static func withdraw() { UserDefaults.standard.set(false, forKey: key) }
}

/// What stops a request before AI sees it.
nonisolated enum AIError: LocalizedError {
    case needsConsent
    /// With how many it takes, when the server said.
    case needsPoints(Double?)

    var errorDescription: String? {
        switch self {
        case .needsConsent: String(localized: "Turn on AI to write entries, draw pictures and answer questions.")
        case .needsPoints: String(localized: "Not enough points left.")
        }
    }
}

/// The app's account on Cue's server: an id and a secret the app makes up as AI is agreed to or points are bought, kept in
/// iCloud Keychain, so the points follow the user to their other devices and outlast the app being deleted. There is
/// nothing to sign up for. The id is also every purchase's appAccountToken, which ties a purchase to the account it pays
/// for. Deleted in Settings (`Points.deleteAccount`), it isn't made anew before AI is used again.
nonisolated enum CueAccount {
    private static let service = "com.chenye.cue.account"
    private static let lock = NSLock()

    /// Whether there is one.
    static var exists: Bool { read() != nil }

    /// Makes one, unless there is one.
    static func open() { _ = credentials }

    /// Removes it from the keychain, so from the user's other devices too: with any others there, or one of them alone.
    static func forget(_ id: UUID? = nil) {
        SecItemDelete((id.map { query.merging([kSecAttrAccount: $0.uuidString]) { $1 } } ?? query) as CFDictionary)
    }

    /// Makes one, unless there is one, as `authorization` does.
    static var id: UUID { credentials.id }

    static var authorization: String { authorization(of: credentials) }

    #if DEBUG
    /// The account as the server keeps it: its id, and what its secret comes to (server/src/account.ts). Enough for giving
    /// it points by hand in the server's database, and nothing anyone could use it with: the secret stays in the keychain.
    static var asKept: String {
        let account = credentials
        let hash = SHA256.hash(data: Data(account.secret.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(account.id.uuidString.lowercased()) \(hash)"
    }
    #endif

    /// What the user's accounts besides this one give as `authorization`, to be put into it (`Points.joinOthers`): two
    /// devices, each asked to use AI before iCloud Keychain had brought it the other's account, make one each.
    static var others: [(id: UUID, authorization: String)] {
        stored.dropFirst().compactMap { id in read(id).map { (id, authorization(of: $0)) } }
    }

    private static func authorization(of account: (id: UUID, secret: String)) -> String {
        "Bearer \(account.id.uuidString.lowercased()).\(account.secret)"
    }

    private static var credentials: (id: UUID, secret: String) {
        lock.lock()
        defer { lock.unlock() }
        if let stored = read() { return stored }
        let id = UUID()
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let secret = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.uuidString,
            kSecAttrSynchronizable: true, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData: Data(secret.utf8),
        ]
        SecItemAdd(item as CFDictionary, nil)
        // Another device of the user's may have made one first, arriving through iCloud meanwhile: theirs it is.
        return read() ?? (id, secret)
    }

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrSynchronizable: kSecAttrSynchronizableAny]
    }

    /// The accounts in the keychain, the one that is used first: the same one on each of the user's devices, whichever
    /// order they came in, so that no two of them ever put theirs into each other's.
    private static var stored: [UUID] {
        var result: CFTypeRef?
        let lookup = query.merging([kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]) { $1 }
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[CFString: Any]] else { return [] }
        return items.compactMap { ($0[kSecAttrAccount] as? String).flatMap(UUID.init) }
            .sorted { $0.uuidString < $1.uuidString }
    }

    private static func read() -> (id: UUID, secret: String)? { stored.first.flatMap(read) }

    private static func read(_ id: UUID) -> (id: UUID, secret: String)? {
        var result: CFTypeRef?
        let lookup = query.merging([kSecAttrAccount: id.uuidString, kSecReturnData: true,
                                    kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let secret = String(data: data, encoding: .utf8) else { return nil }
        return (id, secret)
    }
}

/// Cue's server (server/ in the repository): it holds Cue's own OpenAI key, makes the requests the app makes with
/// points, takes what each cost from the account, and keeps the shared library of words already written and drawn.
/// It answers as OpenAI does, so the app reads both alike.
nonisolated enum CueServer {
    /// DEBUG builds can be pointed at one running on the Mac: `-serverURL http://127.0.0.1:8787`.
    static var base: URL {
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: "serverURL"), let url = URL(string: override) {
            return url
        }
        #endif
        return production
    }

    /// Deployed 2026-10-10, and since the paid version at an address of our own (server/README.md), so that it can be
    /// moved without a new version of the app.
    private static let production = URL(string: "https://cue-api.chenyeni.com")!

    /// A request to AI, paid for from the account, which it opens if there is none.
    static func request(_ path: String, json: [String: Any], timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue(CueAccount.authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: json)
        return request
    }

    /// What the server turned down other than for points: `code` is what the app acts on, and the message can be shown.
    struct Refusal: LocalizedError {
        let status: Int
        let code: String?
        let message: String
        var errorDescription: String? { message }
    }

    /// What the server answers about the account, its purchases or what AI made, which cost nothing. It opens no account.
    static func reply(_ method: String, _ path: String, json: [String: Any]? = nil,
                      timeout: TimeInterval = 15) async throws -> [String: Any] {
        var request = URLRequest(url: base.appending(path: path), timeoutInterval: timeout)
        request.httpMethod = method
        if CueAccount.exists { request.setValue(CueAccount.authorization, forHTTPHeaderField: "Authorization") }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        let reply = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let error = reply["error"] as? [String: Any]
            throw Refusal(status: status, code: error?["code"] as? String,
                          message: error?["message"] as? String ?? String(localized: "Cue’s server didn’t answer."))
        }
        return reply
    }

    /// Notes the points a reply tells of, and turns the server's "not enough points" into `AIError.needsPoints`.
    static func check(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { return }
        func points(_ header: String) -> Double? { response.value(forHTTPHeaderField: header).flatMap(Double.init) }
        if let balance = points("X-Cue-Points") { note(balance) }
        if response.statusCode == 402 { throw AIError.needsPoints(points("X-Cue-Needs")) }
    }

    /// Notes the points a streamed reply tells of, in an event of the server's own, whether it was one.
    static func note(_ event: [String: Any]) -> Bool {
        guard event["type"] as? String == "cue.points" else { return false }
        if let balance = (event["points"] as? NSNumber)?.doubleValue { note(balance) }
        return true
    }

    /// Unless the account has been deleted since the request went.
    private static func note(_ balance: Double) {
        guard CueAccount.exists else { return }
        Task { @MainActor in Points.shared.balance = balance }
    }
}

/// The account's points, as Cue's server last told them.
@Observable
final class Points {
    static let shared = Points()

    /// Nil until the server has said, and without an account.
    var balance: Double?

    /// What a new word, a question and a minute of speech take at the least: below them, the app asks for more points
    /// before sending, as the server would refuse them (server/src/routes.ts). A question takes more with many words on
    /// the wall, which go along with it; how many, the server says as it turns one down (`Chats.points`).
    static let newWord = 1.5
    static let question = 0.4
    static let dictation = 0.2

    @ObservationIgnored private var refreshing: Task<Void, Never>?

    /// Asks the server for the balance, after what may still be to come: the free points, and packs not credited yet.
    /// Asked for while it is under way, it is the same one. Without an account nothing is asked, and none is opened.
    func refresh() async {
        guard AIAccess.mode == .points else { return }
        // None, or deleted on another of the user's devices, which takes it from this one's keychain too.
        guard CueAccount.exists else { return balance = nil }
        let task = refreshing ?? Task {
            defer { refreshing = nil }
            try? await joinOthers()
            await PointStore.shared.claimFreePoints()
            await PointStore.shared.deliverUnfinished()
            guard let account = try? await CueServer.reply("GET", "v1/account"), CueAccount.exists,
                  let points = (account["points"] as? NSNumber)?.doubleValue else { return }
            balance = points
        }
        refreshing = task
        await task.value
    }

    /// Puts the points of the user's other accounts into the one that is used, and lets go of each once it has.
    private func joinOthers() async throws {
        for other in CueAccount.others {
            _ = try await CueServer.reply("POST", "v1/account/join", json: ["other": other.authorization])
            CueAccount.forget(other.id)
        }
    }

    /// Deletes the account with the points left in it, here and on the user's other devices (App Review 5.1.1(v)), and
    /// any other of theirs with it. What goes to AI is agreed to anew before another is made.
    func deleteAccount() async throws {
        try await joinOthers()
        if CueAccount.exists { _ = try await CueServer.reply("DELETE", "v1/account") }
        CueAccount.forget()
        AIConsent.withdraw()
        balance = nil
    }
}

/// What stands between the user and AI before something is sent: their agreement, points enough, or a key.
enum AIGate: String, Identifiable {
    case consent, points, key
    var id: Self { self }

    /// Why a request needing `points` can't go yet, if it can't.
    static func check(needing points: Double) -> AIGate? {
        guard AIConsent.given else { return .consent }
        switch AIAccess.mode {
        case .ownKey: return APIKeyStore.hasOpenAIKey ? nil : .key
        case .points:
            if let balance = Points.shared.balance, balance < points { return .points }
            return nil
        }
    }
}
