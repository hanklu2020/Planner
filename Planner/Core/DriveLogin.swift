import AuthenticationServices
import UIKit
import Security

@MainActor
final class DriveLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = DriveLogin()
    private var session: ASWebAuthenticationSession?
    private let scope = "https://www.googleapis.com/auth/drive.file"
    private let loginError = PlannerError.invalidBackup("Google 登入未完成，請檢查 iOS 用戶端、帳號和授權。")
    private struct Tokens: Decodable {
        let access_token: String
        let refresh_token: String?
        let scope: String?
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? UIWindow()
    }
    private func query(_ client: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Planner.Drive",
         kSecAttrAccount as String: client]
    }
    func forget(_ client: String) { SecItemDelete(query(client) as CFDictionary) }
    private func form(_ values: [String: String]) -> String {
        values.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }.joined(separator: "&")
    }
    private func exchange(_ client: String, fields: [String: String]) async throws -> Tokens {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form(fields.merging(["client_id": client]) { _, new in new }).utf8)
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let tokens = try? JSONDecoder().decode(Tokens.self, from: data),
              tokens.scope == nil || tokens.scope == scope else { throw loginError }
        return tokens
    }
    func token(_ client: String, interactive: Bool) async throws -> String {
        guard client.range(of: #"^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$"#, options: .regularExpression) != nil else {
            throw PlannerError.invalidBackup("請先填寫 Google 的 iOS OAuth Client ID。")
        }
        var key = query(client)
        if !interactive {
            var raw: CFTypeRef?
            key[kSecReturnData as String] = true
            guard SecItemCopyMatching(key as CFDictionary, &raw) == errSecSuccess,
                  let data = raw as? Data, let refresh = String(data: data, encoding: .utf8) else { throw loginError }
            let tokens = try await exchange(client, fields: ["grant_type": "refresh_token", "refresh_token": refresh])
            return tokens.access_token
        }
        let scheme = client.split(separator: ".").reversed().joined(separator: ".")
        let callback = scheme + ":/oauthredirect"
        let state = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString
        let challenge = SQLiteVault.digest(Data(verifier.utf8)).replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let params = form(["client_id": client, "response_type": "code", "redirect_uri": callback,
                           "scope": scope, "state": state, "code_challenge": challenge,
                           "code_challenge_method": "S256", "prompt": "consent"])
        guard let url = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?" + params), session == nil else { throw loginError }
        defer { session = nil }
        let redirect: URL = try await withCheckedThrowingContinuation { continuation in
            let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { url, problem in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: problem ?? URLError(.cancelled)) }
            }
            session = auth
            auth.presentationContextProvider = self
            if !auth.start() { continuation.resume(throwing: loginError) }
        }
        guard redirect.scheme == scheme, redirect.host == nil, redirect.path == "/oauthredirect",
              let values = URLComponents(url: redirect, resolvingAgainstBaseURL: false)?.queryItems,
              values.first(where: { $0.name == "state" })?.value == state,
              let code = values.first(where: { $0.name == "code" })?.value else { throw loginError }
        let tokens = try await exchange(client, fields: ["grant_type": "authorization_code", "redirect_uri": callback,
                                                        "code_verifier": verifier, "code": code])
        guard let refresh = tokens.refresh_token else { throw loginError }
        forget(client)
        key[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        key[kSecValueData as String] = Data(refresh.utf8)
        guard SecItemAdd(key as CFDictionary, nil) == errSecSuccess else { throw loginError }
        return tokens.access_token
    }
}
