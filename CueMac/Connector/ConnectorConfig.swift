import Foundation

/// Where Cue's connector for Claude listens and whom it lets in (`Connector`), kept in the app's defaults. It is given
/// once, as launch arguments, and kept for every launch after, so Cue opened from the Dock serves as well:
///
///     -mcpPort 8766 -mcpTeam <team>.cloudflareaccess.com -mcpAudience <the Access application's AUD tag>
///     -mcpEmails <the owner's email> -mcpCommonNames <the service token's client id>
///
/// Several emails or client ids go comma-separated. The connector stays off until a team and an audience are known;
/// `-mcpOff YES` forgets them.
nonisolated struct ConnectorConfig: Equatable, Sendable {
    var port: UInt16
    /// The Cloudflare Access team domain, such as example.cloudflareaccess.com.
    var team: String
    /// The Access application's AUD tag.
    var audience: String
    /// Who may use it: emails signed in through Access (Claude's OAuth), and service tokens' client ids (Claude Code).
    var emails: [String]
    var commonNames: [String]

    static let defaultPort: UInt16 = 8766

    private enum Key {
        static let port = "connectorPort"
        static let team = "connectorTeam"
        static let audience = "connectorAudience"
        static let emails = "connectorEmails"
        static let commonNames = "connectorCommonNames"
        static let all = [port, team, audience, emails, commonNames]
    }

    /// The configuration, after keeping any given at launch; nil while the connector is off.
    static func current() -> ConnectorConfig? {
        let defaults = UserDefaults.standard
        let given = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        if let off = given["mcpOff"], ["yes", "true", "1"].contains("\(off)".lowercased()) {
            for key in Key.all { defaults.removeObject(forKey: key) }
            return nil
        }
        let arguments = [("mcpPort", Key.port), ("mcpTeam", Key.team), ("mcpAudience", Key.audience),
                         ("mcpEmails", Key.emails), ("mcpCommonNames", Key.commonNames)]
        for (argument, key) in arguments {
            guard let value = given[argument] else { continue }
            let text = (value as? [Any]).map { $0.map { "\($0)" }.joined(separator: ",") } ?? "\(value)"
            defaults.set(text.trimmingCharacters(in: .whitespacesAndNewlines), forKey: key)
        }
        let team = defaults.string(forKey: Key.team) ?? "", audience = defaults.string(forKey: Key.audience) ?? ""
        guard !team.isEmpty, !audience.isEmpty else { return nil }
        let port = defaults.string(forKey: Key.port).flatMap { UInt16($0) } ?? defaultPort
        return ConnectorConfig(port: port, team: team, audience: audience,
                               emails: list(defaults.string(forKey: Key.emails)).map { $0.lowercased() },
                               commonNames: list(defaults.string(forKey: Key.commonNames)))
    }

    private static func list(_ text: String?) -> [String] {
        (text ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
