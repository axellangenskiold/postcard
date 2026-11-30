import Foundation
import Security

struct APIError: LocalizedError {
    let status: Int
    var errorDescription: String? {
        switch status {
        case 0: "Couldn’t reach the post office. Check your connection and try again."
        case 401: "Please sign in again."
        case 403: "This account has been suspended."
        case 429: "That’s a lot of postcards for one day. Try again tomorrow."
        default: "Something went wrong at the post office (\(status))."
        }
    }
}

/// Authenticated calls to the Worker (§14).
enum API {
    static var session: String? {
        get { Keychain.read() }
        set {
            if let newValue { Keychain.write(newValue) } else { Keychain.delete() }
            DispatchQueue.main.async { Account.shared.signedIn = newValue != nil }
        }
    }

    static func call<T: Decodable>(_ method: String, _ path: String, json: [String: Any]? = nil, as _: T.Type = T.self) async throws -> T {
        var req = URLRequest(url: Config.api.appending(path: path))
        req.httpMethod = method
        if let session { req.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization") }
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return try await send(req)
    }

    static func upload(_ url: URL, data: Data, type: String) async throws {
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(session ?? "")", forHTTPHeaderField: "Authorization")
        req.setValue(type, forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        let _: OK = try await send(req)
    }

    private static func send<T: Decodable>(_ req: URLRequest) async throws -> T {
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession.shared.data(for: req) } catch { throw APIError(status: 0) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { session = nil }
        guard status == 200 else { throw APIError(status: status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    struct OK: Decodable {}
    struct Session: Decodable { let session: String }
    struct Tokens: Decodable { let tokens: [String] }
    struct Created: Decodable {
        struct Upload: Decodable { let kind: String; let position: Int; let url: URL }
        struct Delivery: Decodable { let token: String; let url: URL }
        let id: String
        let uploads: [Upload]
        let deliveries: [Delivery]
    }
    struct Shoebox: Decodable {
        struct Delivery: Decodable { let token: String; let claimed: Int }
        let deliveries: [Delivery]
    }
}

enum Keychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "postcard.session"]

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String) {
        delete()
        var q = query
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}
