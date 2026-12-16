import Foundation
import Security

/// Checks the Cloudflare Access token that every request coming through the tunnel carries (`Cf-Access-Jwt-Assertion`),
/// as the user's Things connector does: signed with the team's keys (RS256), issued by the team, for this application,
/// in date, and for someone allowed. Access puts the owner's email in it when Claude signed in through its OAuth, and
/// the service token's client id when Claude Code came with one. A request without a valid one never passed Access and
/// is turned away, whatever reached the loopback port.
actor AccessVerifier {
    struct Identity: Sendable {
        let email: String?
        let commonName: String?

        /// Who it was, short enough for a log line.
        var shown: String {
            let who = email ?? commonName ?? "?"
            return who.count > 12 ? String(who.prefix(10)) + "…" : who
        }
    }

    struct Refusal: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private let issuer: String
    private let certs: URL
    private let audience: String
    private let emails: Set<String>
    private let commonNames: Set<String>
    /// The team's signing keys by key id, and when they were fetched.
    private var keys: [String: SecKey]
    private var fetched: Date
    private var lastAttempt = Date.distantPast
    /// Keys given rather than fetched: a check's own, never replaced by the team's.
    private let given: Bool

    /// `keys` given (a check's own) are used as they are, never fetched.
    init(team: String, audience: String, emails: [String], commonNames: [String], keys: [String: SecKey]? = nil) {
        issuer = "https://" + team
        certs = URL(string: "https://\(team)/cdn-cgi/access/certs")!
        self.audience = audience
        self.emails = Set(emails.map { $0.lowercased() })
        self.commonNames = Set(commonNames)
        self.keys = keys ?? [:]
        given = keys != nil
        fetched = given ? .distantFuture : .distantPast
    }

    func verify(_ token: String) async throws -> Identity {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let headerData = Self.base64URL(parts[0]), let claimsData = Self.base64URL(parts[1]),
              let signature = Self.base64URL(parts[2]),
              let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let claims = try? JSONSerialization.jsonObject(with: claimsData) as? [String: Any] else {
            throw Refusal("malformed token")
        }
        guard header["alg"] as? String == "RS256" else { throw Refusal("unexpected alg") }
        let key = try await key(for: header["kid"] as? String ?? "")
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, signed as CFData, signature as CFData,
                                    nil) else { throw Refusal("bad signature") }
        let now = Date().timeIntervalSince1970
        guard let expiry = (claims["exp"] as? NSNumber)?.doubleValue, expiry >= now - 30 else { throw Refusal("expired") }
        if let notBefore = (claims["nbf"] as? NSNumber)?.doubleValue, notBefore > now + 30 {
            throw Refusal("not yet valid")
        }
        guard claims["iss"] as? String == issuer else { throw Refusal("wrong issuer") }
        let audiences = (claims["aud"] as? [String]) ?? [claims["aud"] as? String].compactMap { $0 }
        guard audiences.contains(audience) else { throw Refusal("wrong audience") }
        let email = (claims["email"] as? String).map { $0.lowercased() }.flatMap { $0.isEmpty ? nil : $0 }
        let commonName = (claims["common_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if !emails.isEmpty || !commonNames.isEmpty {
            let allowed = (commonName.map(commonNames.contains) ?? false) || (email.map(emails.contains) ?? false)
            guard allowed else { throw Refusal("identity not allowed") }
        }
        return Identity(email: email, commonName: commonName)
    }

    /// The team's key with this id, fetched again when unknown (at most once a minute) or an hour old.
    private func key(for id: String) async throws -> SecKey {
        if given {
            guard let key = keys[id] else { throw Refusal("unknown key id") }
            return key
        }
        let age = Date().timeIntervalSince(fetched)
        if let key = keys[id], age < 3600 { return key }
        if keys.isEmpty || age >= 3600 || Date().timeIntervalSince(lastAttempt) > 60 {
            lastAttempt = .now
            do {
                try await refresh()
            } catch {
                if keys[id] == nil { throw Refusal("cannot fetch the signing keys: \(error)") }
            }
        }
        guard let key = keys[id] else { throw Refusal("unknown key id") }
        return key
    }

    private func refresh() async throws {
        var request = URLRequest(url: certs, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["keys"] as? [[String: Any]] else { throw Refusal("no keys at \(certs)") }
        var found: [String: SecKey] = [:]
        for jwk in list where jwk["kty"] as? String == "RSA" {
            guard let id = jwk["kid"] as? String, let modulus = (jwk["n"] as? String).flatMap({ Self.base64URL($0) }),
                  let exponent = (jwk["e"] as? String).flatMap({ Self.base64URL($0) }),
                  let key = Self.publicKey(modulus: modulus, exponent: exponent) else { continue }
            found[id] = key
        }
        guard !found.isEmpty else { throw Refusal("no signing keys at \(certs)") }
        keys = found
        fetched = .now
    }

    /// An RSA public key from a JWK's modulus and exponent: a PKCS #1 RSAPublicKey, SEQUENCE { INTEGER n, INTEGER e },
    /// which is what the Security framework takes.
    static func publicKey(modulus: Data, exponent: Data) -> SecKey? {
        let der = sequence(integer(modulus) + integer(exponent))
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }

    private static func integer(_ value: Data) -> Data {
        var bytes = Array(value.drop { $0 == 0 })
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return Data([0x02]) + length(bytes.count) + Data(bytes)
    }

    private static func sequence(_ content: Data) -> Data { Data([0x30]) + length(content.count) + content }

    private static func length(_ count: Int) -> Data {
        guard count >= 0x80 else { return Data([UInt8(count)]) }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xff), at: 0)
            rest >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    static func base64URL<S: StringProtocol>(_ text: S) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
