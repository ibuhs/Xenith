import Foundation
import Security

/// Uses the same Sony Remote Play OAuth flow as the bundled Chiaki client.
actor RemoteAccount {
    struct Credentials: Sendable {
        let accessToken: String
        let accountID: Data
        let expiresAt: Date
    }

    enum SignInError: LocalizedError {
        case expired, unavailable

        var errorDescription: String? {
            switch self {
            case .expired: "Sign in to PlayStation again, then retry the connection."
            case .unavailable: "Sony couldn’t provide a Remote Play session. Try again in a moment."
            }
        }
    }

    private static let clientID = "ba495a24-818c-472b-b12d-ff231c1b5745"
    private static let clientSecret = "mvaiZkRsAsI1IBkY"
    private static let callback = URL(string: "https://remoteplay.dl.playstation.net/remoteplay/redirect")!
    private static let scope = "psn:clientapp referenceDataService:countryConfig.read pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update"
    private var cache: (session: String, credentials: Credentials)?

    static func accountIDBytes(_ number: UInt64) -> Data {
        var littleEndian = number.littleEndian
        return withUnsafeBytes(of: &littleEndian) { Data($0) }
    }

    static func parseNumericAccountID(_ text: String) -> UInt64? {
        UInt64(text) ?? Int64(text).map { UInt64(bitPattern: $0) }
    }

    func credentials(for accountSession: String) async throws -> Credentials {
        guard !accountSession.isEmpty else { throw SignInError.expired }
        if let cache, cache.session == accountSession, cache.credentials.expiresAt.timeIntervalSinceNow > 120 {
            return cache.credentials
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let code = try await authorize(accountSession, session: session)
        let token = try await exchange(code, session: session)
        let accountID = try await getAccountID(token.accessToken, session: session)
        try Task.checkCancellation()

        let credentials = Credentials(accessToken: token.accessToken, accountID: accountID, expiresAt: .now.addingTimeInterval(token.expiresIn))
        cache = (accountSession, credentials)
        return credentials
    }

    func clear() { cache = nil }

    private func authorize(_ accountSession: String, session: URLSession) async throws -> String {
        var url = URLComponents(string: "https://ca.account.sony.com/api/authz/v3/oauth/authorize")!
        let state = UUID().uuidString
        let parameters = [
            "client_id": Self.clientID, "redirect_uri": Self.callback.absoluteString, "scope": Self.scope,
            "response_type": "code", "service_entity": "urn:service-entity:psn", "access_type": "offline",
            "duid": try deviceID(), "smcid": "remoteplay", "layout_type": "popup",
            "PlatformPrivacyWs1": "minimal", "cid": UUID().uuidString, "state": state
        ]
        url.queryItems = parameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let authorizeURL = url.url else { throw SignInError.unavailable }

        var request = URLRequest(url: authorizeURL)
        request.setValue("npsso=\(accountSession)", forHTTPHeaderField: "Cookie")
        let redirects = StopRedirect()
        let (_, response) = try await session.data(for: request, delegate: redirects)

        let location = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location")
        guard let redirect = redirects.destination ?? location.flatMap({ URL(string: $0, relativeTo: authorizeURL)?.absoluteURL }),
              redirect.scheme == "https", redirect.host == Self.callback.host, redirect.path == Self.callback.path,
              let query = URLComponents(url: redirect, resolvingAgainstBaseURL: false)?.queryItems,
              query.first(where: { $0.name == "state" })?.value == state,
              let code = query.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw SignInError.expired
        }
        return code
    }

    private func exchange(_ code: String, session: URLSession) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://ca.account.sony.com/api/authz/v3/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let fields = [
            "grant_type": "authorization_code", "code": code, "client_id": Self.clientID,
            "client_secret": Self.clientSecret, "redirect_uri": Self.callback.absoluteString, "scope": Self.scope
        ]
        var query = URLComponents()
        query.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = query.percentEncodedQuery.map { Data($0.replacingOccurrences(of: "+", with: "%2B").utf8) }
        return try JSONDecoder().decode(TokenResponse.self, from: await responseData(for: request, session: session))
    }

    private func getAccountID(_ token: String, session: URLSession) async throws -> Data {
        let url = URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token")!
            .appending(component: token)
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let credentials = Data("\(Self.clientID):\(Self.clientSecret)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        let data = try await responseData(for: request, session: session)
        let response = try JSONDecoder().decode(AccountResponse.self, from: data)
        guard response.userID != 0 else { throw SignInError.unavailable }
        return Self.accountIDBytes(response.userID)
    }

    private func responseData(for request: URLRequest, session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(for: request, delegate: StopRedirect())
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw SignInError.unavailable
        }
        return data
    }

    private func deviceID() throws -> String {
        if SecureStore.shared.duid.count == 48 { return SecureStore.shared.duid }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw SignInError.unavailable
        }
        let deviceID = "0000000700410080" + bytes.map { String(format: "%02x", $0) }.joined()
        SecureStore.shared.duid = deviceID
        return deviceID
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let expiresIn: TimeInterval

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
    }
}

private struct AccountResponse: Decodable {
    let userID: UInt64

    enum CodingKeys: String, CodingKey { case userID = "user_id" }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try? container.decode(String.self, forKey: .userID),
           let number = RemoteAccount.parseNumericAccountID(text) {
            userID = number
        } else if let number = try? container.decode(UInt64.self, forKey: .userID) {
            userID = number
        } else {
            userID = UInt64(bitPattern: try container.decode(Int64.self, forKey: .userID))
        }
    }
}

private final class StopRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var capturedURL: URL?
    var destination: URL? { lock.withLock { capturedURL } }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        lock.withLock { capturedURL = request.url }
        completionHandler(nil)
    }
}
