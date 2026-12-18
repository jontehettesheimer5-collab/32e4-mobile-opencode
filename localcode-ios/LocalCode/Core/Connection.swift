import Foundation
import Security

/// Where the Local Code server lives and how to sign in to it.
struct Connection: Codable, Equatable {
    var url: String
    var user: String
    var pass: String

    static let defaultURL = "https://localcode.up.railway.app"
    static let defaultUser = "localcode"

    /// The server address without a trailing slash, with https added when no scheme was typed.
    var baseURL: String {
        var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !u.lowercased().hasPrefix("http://") && !u.lowercased().hasPrefix("https://") {
            u = "https://" + u
        }
        while u.hasSuffix("/") { u.removeLast() }
        return u
    }

    var authHeader: String {
        let name = user.isEmpty ? Connection.defaultUser : user
        let raw = Data("\(name):\(pass)".utf8).base64EncodedString()
        return "Basic \(raw)"
    }

    var hostLabel: String {
        URL(string: baseURL)?.host ?? baseURL
    }
}

/// Keeps the connection, password included, in the iOS Keychain.
enum ConnectionStore {
    private static let service = "app.localcode.mobile"
    private static let account = "connection"

    static func load() -> Connection? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Connection.self, from: data)
    }

    @discardableResult
    static func save(_ connection: Connection) -> Bool {
        guard let data = try? JSONEncoder().encode(connection) else { return false }
        clear()
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
