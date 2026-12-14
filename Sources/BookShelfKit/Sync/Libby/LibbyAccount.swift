import Foundation

struct LibbyShelfItem: Sendable {
    let title: String
    let author: String
    let isAudiobook: Bool
    /// For holds: true when the hold is ready to borrow.
    let isReady: Bool
    let holdPosition: Int?
    let waitDays: Int?
}

struct LibbyShelf: Sendable {
    let libraryKeys: [String]
    let loans: [LibbyShelfItem]
    let holds: [LibbyShelfItem]
}

/// Links to your Libby account the way Libby links a new device: this app shows
/// an 8-digit code and you enter it in the Libby app.
/// Reads your library cards, loans and holds.
enum LibbyAccount {
    private static let base = "https://sentry.libbyapp.com"
    private static let keychainKey = "libbyIdentity"

    enum LibbyError: LocalizedError {
        case failed(String)
        var errorDescription: String? {
            switch self { case .failed(let m): return m }
        }
    }

    static var isConnected: Bool { !(Keychain.load(keychainKey) ?? "").isEmpty }

    static func disconnect() { Keychain.save("", for: keychainKey) }

    struct PairingCode {
        let identity: String
        let code: String
        let expires: Date
        /// "1234 5678"
        var display: String { "\(code.prefix(4)) \(code.suffix(4))" }
    }

    /// Step 1: get a code for this app to show. You type it into Libby under
    /// Menu → Copy To Another Device → Enter Setup Code.
    static func startPairing(identity existing: String? = nil) async throws -> PairingCode {
        let identity: String
        if let existing { identity = existing } else { identity = try await chip(token: nil) }
        let data = try await request("GET", "/chip/clone/code", token: identity, json: nil)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["code"] else {
            throw LibbyError.failed("Libby didn't return a setup code.")
        }
        var code = "\(raw)".filter(\.isNumber)
        while code.count < 8 { code = "0" + code }
        let expiry = (json["expiry"] as? Double).map { Date(timeIntervalSince1970: $0) }
            ?? Date().addingTimeInterval(60)
        return PairingCode(identity: identity, code: code, expires: expiry)
    }

    /// Step 2: check whether you've entered the code in Libby yet.
    /// Returns true once Libby has linked your library cards to this app.
    static func checkPairing(_ pairing: PairingCode) async -> Bool {
        guard let data = try? await request("GET", "/chip/sync", token: pairing.identity, json: nil),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cards = json["cards"] as? [Any], !cards.isEmpty else { return false }
        // Refresh the identity so it carries the linked cards, then keep it.
        let linked = (try? await chip(token: pairing.identity)) ?? pairing.identity
        Keychain.save(linked, for: keychainKey)
        return true
    }

    static func sync() async throws -> LibbyShelf {
        guard let token = Keychain.load(keychainKey), !token.isEmpty else {
            throw LibbyError.failed("Libby isn't connected.")
        }
        let data = try await request("GET", "/chip/sync", token: token, json: nil)

        struct Response: Decodable {
            struct Card: Decodable { let advantageKey: String? }
            struct MediaType: Decodable { let id: String? }
            struct Item: Decodable {
                let title: String?
                let firstCreatorName: String?
                let type: MediaType?
                let isAvailable: Bool?
                let holdListPosition: Int?
                let estimatedWaitDays: Int?
            }
            let cards: [Card]?
            let loans: [Item]?
            let holds: [Item]?
        }
        let r = try JSONDecoder().decode(Response.self, from: data)

        func convert(_ items: [Response.Item]?) -> [LibbyShelfItem] {
            (items ?? []).compactMap { i in
                guard let title = i.title, i.type?.id != "magazine" else { return nil }
                return LibbyShelfItem(title: title,
                                      author: i.firstCreatorName ?? "",
                                      isAudiobook: i.type?.id == "audiobook",
                                      isReady: i.isAvailable ?? false,
                                      holdPosition: i.holdListPosition,
                                      waitDays: i.estimatedWaitDays)
            }
        }
        return LibbyShelf(libraryKeys: (r.cards ?? []).compactMap(\.advantageKey),
                          loans: convert(r.loans),
                          holds: convert(r.holds))
    }

    private static func chip(token: String?) async throws -> String {
        let data = try await request("POST", "/chip?client=dewey", token: token, json: nil)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let identity = json["identity"] as? String else {
            throw LibbyError.failed("Libby didn't respond as expected.")
        }
        return identity
    }

    private static func request(_ method: String, _ path: String, token: String?, json: [String: Any]?) async throws -> Data {
        var request = URLRequest(url: URL(string: base + path)!)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw LibbyError.failed(code == 401 || code == 403
                                    ? "Libby didn't accept that. Get a fresh setup code and try again."
                                    : "Libby returned an error (\(code)).")
        }
        return data
    }
}
