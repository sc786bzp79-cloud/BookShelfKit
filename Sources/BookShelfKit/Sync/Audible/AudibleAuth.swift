import Foundation
import CryptoKit
import Security

/// Signs in to Audible the same way the Audible iPhone app does:
/// you log in on Amazon's own page, Amazon hands back a one-time code,
/// and the app registers itself as a device to get tokens.
/// Your password never passes through this app's code.
enum AudibleAuth {
    // US store
    static let domain = "com"
    static let countryCode = "us"
    static let marketplaceID = "AF2M0KC94RCEA"

    static let deviceType = "A2CZJZGLK2JJVM"
    static let appVersion = "3.56.2"
    static let softwareVersion = "35602678"
    static let osVersion = "15.0.0"

    private static let keychainKey = "audibleCredentials"

    struct LoginSession: Identifiable {
        let id = UUID()
        let url: URL
        let serial: String
        let codeVerifier: String
    }

    struct Credentials: Codable {
        var accessToken: String
        var refreshToken: String
        var expires: Date
    }

    enum AuthError: LocalizedError {
        case registrationFailed(String)
        case notSignedIn

        var errorDescription: String? {
            switch self {
            case .registrationFailed(let m): return "Audible sign-in failed: \(m)"
            case .notSignedIn: return "Not signed in to Audible."
            }
        }
    }

    // MARK: Login URL

    static func startLogin() -> LoginSession {
        let serial = randomString(length: 40)
        let verifier = base64URL(randomBytes(32))
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))

        var c = URLComponents(string: "https://www.amazon.\(domain)/ap/signin")!
        c.queryItems = [
            URLQueryItem(name: "openid.oa2.response_type", value: "code"),
            URLQueryItem(name: "openid.oa2.code_challenge_method", value: "S256"),
            URLQueryItem(name: "openid.oa2.code_challenge", value: challenge),
            URLQueryItem(name: "openid.return_to", value: "https://www.amazon.\(domain)/ap/maplanding"),
            URLQueryItem(name: "openid.assoc_handle", value: "amzn_audible_ios_\(countryCode)"),
            URLQueryItem(name: "openid.identity", value: "http://specs.openid.net/auth/2.0/identifier_select"),
            URLQueryItem(name: "pageId", value: "amzn_audible_ios"),
            URLQueryItem(name: "accountStatusPolicy", value: "P1"),
            URLQueryItem(name: "openid.claimed_id", value: "http://specs.openid.net/auth/2.0/identifier_select"),
            URLQueryItem(name: "openid.mode", value: "checkid_setup"),
            URLQueryItem(name: "openid.ns.oa2", value: "http://www.amazon.com/ap/ext/oauth/2"),
            URLQueryItem(name: "openid.oa2.client_id", value: "device:" + clientID(serial: serial)),
            URLQueryItem(name: "openid.ns.pape", value: "http://specs.openid.net/extensions/pape/1.0"),
            URLQueryItem(name: "marketPlaceId", value: marketplaceID),
            URLQueryItem(name: "openid.oa2.scope", value: "device_auth_access"),
            URLQueryItem(name: "forceMobileLayout", value: "true"),
            URLQueryItem(name: "openid.ns", value: "http://specs.openid.net/auth/2.0"),
            URLQueryItem(name: "openid.pape.max_auth_age", value: "0"),
        ]
        return LoginSession(url: c.url!, serial: serial, codeVerifier: verifier)
    }

    /// Pulls the one-time code out of the page Amazon redirects to after login.
    static func authorizationCode(from url: URL) -> String? {
        guard url.path.contains("/ap/maplanding") else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "openid.oa2.authorization_code" }?.value
    }

    // MARK: Device registration

    static func register(code: String, session: LoginSession) async throws {
        let body: [String: Any] = [
            "requested_token_type": ["bearer", "mac_dms", "website_cookies", "store_authentication_cookie"],
            "cookies": ["website_cookies": [Any](), "domain": ".amazon.\(domain)"],
            "registration_data": [
                "domain": "Device",
                "app_version": appVersion,
                "device_serial": session.serial,
                "device_type": deviceType,
                "device_name": "%FIRST_NAME%%FIRST_NAME_POSSESSIVE_STRING%%DUPE_STRATEGY_1ST%Audible for iPhone",
                "os_version": osVersion,
                "software_version": softwareVersion,
                "device_model": "iPhone",
                "app_name": "Audible",
            ],
            "auth_data": [
                "client_id": clientID(serial: session.serial),
                "authorization_code": code,
                "code_verifier": session.codeVerifier,
                "code_algorithm": "SHA-256",
                "client_domain": "DeviceLegacy",
            ],
            "requested_extensions": ["device_info", "customer_info"],
        ]
        var request = URLRequest(url: URL(string: "https://api.amazon.\(domain)/auth/register")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let success = (json["response"] as? [String: Any])?["success"] as? [String: Any],
              let tokens = success["tokens"] as? [String: Any],
              let bearer = tokens["bearer"] as? [String: Any],
              let access = bearer["access_token"] as? String,
              let refresh = bearer["refresh_token"] as? String else {
            throw AuthError.registrationFailed(String(decoding: data.prefix(300), as: UTF8.self))
        }
        let expiresIn = Double("\(bearer["expires_in"] ?? 3600)") ?? 3600
        save(Credentials(accessToken: access, refreshToken: refresh,
                         expires: Date().addingTimeInterval(expiresIn - 60)))
    }

    // MARK: Tokens

    static var isSignedIn: Bool { load() != nil }

    static func signOut() { Keychain.save("", for: keychainKey) }

    /// A current access token, refreshed automatically when it's expired.
    static func accessToken() async throws -> String {
        guard var creds = load() else { throw AuthError.notSignedIn }
        if creds.expires > Date() { return creds.accessToken }

        var request = URLRequest(url: URL(string: "https://api.amazon.\(domain)/auth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "app_name", value: "Audible"),
            URLQueryItem(name: "app_version", value: appVersion),
            URLQueryItem(name: "source_token", value: creds.refreshToken),
            URLQueryItem(name: "requested_token_type", value: "access_token"),
            URLQueryItem(name: "source_token_type", value: "refresh_token"),
        ]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = json["access_token"] as? String else {
            throw AuthError.registrationFailed("Couldn't renew the Audible sign-in. Sign in again.")
        }
        let expiresIn = Double("\(json["expires_in"] ?? 3600)") ?? 3600
        creds.accessToken = access
        creds.expires = Date().addingTimeInterval(expiresIn - 60)
        save(creds)
        return access
    }

    private static func save(_ creds: Credentials) {
        if let data = try? JSONEncoder().encode(creds) {
            Keychain.save(String(decoding: data, as: UTF8.self), for: keychainKey)
        }
    }

    private static func load() -> Credentials? {
        guard let s = Keychain.load(keychainKey), !s.isEmpty else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: Data(s.utf8))
    }

    // MARK: Helpers

    static func clientID(serial: String) -> String {
        Data((serial + "#" + deviceType).utf8).map { String(format: "%02x", $0) }.joined()
    }

    private static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    private static func randomString(length: Int) -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
