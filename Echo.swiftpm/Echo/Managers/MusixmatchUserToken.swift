import Foundation

/// A Musixmatch user token, as used by the Musixmatch iOS app (and by EeveeSpotify).
/// The user can paste their own token, or let Echo request an anonymous one.
enum MusixmatchUserToken {
    static let tokenKey = "musixmatchUserToken"
    /// The last token Echo requested itself. Only that token is renewed automatically.
    static let generatedTokenKey = "musixmatchGeneratedToken"
    /// A token belongs to the app it was made for: the iPhone or the iPad Musixmatch app.
    static let appIDKey = "musixmatchAppID"
    static let apiURL = "https://apic.musixmatch.com/ws/1.1/"
    static let phoneAppID = "mac-ios-v2.0"
    static let padAppID = "mac-ios-ipad-v1.0"

    static var token: String {
        (UserDefaults.standard.string(forKey: tokenKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var appID: String {
        let stored = UserDefaults.standard.string(forKey: appIDKey) ?? ""
        return [phoneAppID, padAppID].contains(stored) ? stored : phoneAppID
    }

    static var isGenerated: Bool {
        let generated = UserDefaults.standard.string(forKey: generatedTokenKey) ?? ""
        return !generated.isEmpty && generated == token
    }

    /// Accepts a bare token, or the debug info text that Musixmatch and EeveeSpotify show ("[UserToken]: …").
    static func extract(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: #"\[UserToken\]:\s*([A-Za-z0-9]+)"#, options: .regularExpression) {
            let match = String(text[range])
            if let start = match.lastIndex(of: " ") ?? match.lastIndex(of: ":") {
                let token = String(match[match.index(after: start)...]).trimmingCharacters(in: .whitespaces)
                if isValid(token) { return token }
            }
        }
        return isValid(text) ? text : nil
    }

    static func isValid(_ token: String) -> Bool {
        token.range(of: #"^[A-Za-z0-9]{30,80}$"#, options: .regularExpression) != nil
    }

    static func save(_ token: String, appID: String, generated: Bool) {
        let defaults = UserDefaults.standard
        defaults.set(token, forKey: tokenKey)
        defaults.set(appID, forKey: appIDKey)
        if generated { defaults.set(token, forKey: generatedTokenKey) }
    }

    enum TokenError: Error { case invalidResponse, rateLimited }

    /// Asks Musixmatch for an anonymous user token, the same way EeveeSpotify does.
    static func requestAnonymous(appID: String, session: URLSession = .shared) async throws -> String {
        var components = URLComponents(string: apiURL + "token.get")
        components?.queryItems = [URLQueryItem(name: "app_id", value: appID), URLQueryItem(name: "format", value: "json")]
        guard let url = components?.url else { throw TokenError.invalidResponse }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, _) = try await session.data(for: request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any] else { throw TokenError.invalidResponse }
        let header = message["header"] as? [String: Any]
        if let status = header?["status_code"] as? Int, status != 200 {
            throw status == 401 || status == 429 ? TokenError.rateLimited : TokenError.invalidResponse
        }
        guard let body = message["body"] as? [String: Any],
              let token = body["user_token"] as? String, isValid(token),
              !token.uppercased().contains("UPGRADEONLYUPGRADEONLY") else { throw TokenError.invalidResponse }
        return token
    }

    /// Turns Musixmatch subtitles ([{"text": …, "time": {"total": seconds}}]) into LRC lines.
    static func lrc(fromSubtitleBody body: String) -> String? {
        struct Line: Decodable {
            struct Time: Decodable { let total: Double }
            let text: String
            let time: Time
        }
        guard let lines = try? JSONDecoder().decode([Line].self, from: Data(body.utf8)), !lines.isEmpty else { return nil }
        let text = lines.map { line -> String in
            let total = max(0, line.time.total)
            let minutes = Int(total / 60)
            let seconds = total - Double(minutes * 60)
            return String(format: "[%02d:%05.2f]", minutes, seconds) + line.text
        }.joined(separator: "\n")
        return lines.contains { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } ? text : nil
    }

    static func plainText(fromLRC lrc: String) -> String? {
        let text = lrc.components(separatedBy: .newlines).map { line -> String in
            guard line.hasPrefix("["), let closing = line.firstIndex(of: "]") else { return line }
            return String(line[line.index(after: closing)...]).trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
