import Foundation
import Combine
import AuthenticationServices
import CryptoKit
import Security
import UIKit

struct SpotifyTrack: Decodable, Identifiable {
    struct Artist: Decodable { let name: String }
    struct Album: Decodable {
        struct Image: Decodable { let url: URL }
        let name: String
        let images: [Image]
    }

    let id: String
    let name: String
    let artists: [Artist]
    let album: Album
    let duration_ms: Int
    let external_urls: [String: URL]?
    
    var artistLine: String { artists.map(\.name).joined(separator: ", ") }
    var spotifyURL: URL? { external_urls?["spotify"] }
    var artworkURL: URL? { album.images.first?.url }
}

private struct SpotifyTokenResponse: Decodable {
    let access_token: String
    let expires_in: Int
}

private struct SpotifySearchResponse: Decodable {
    struct Tracks: Decodable { let items: [SpotifyTrack] }
    let tracks: Tracks
}

@MainActor
final class SpotifyCatalogService: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isSearching = false
    @Published private(set) var tracks: [SpotifyTrack] = []
    @Published var errorMessage: String?

    private let redirectURI = "ytdlpios://spotify-callback"
    private var accessToken: String?
    private var tokenExpiry = Date.distantPast
    private var authenticationSession: ASWebAuthenticationSession?
    private var expectedState: String?
    private var codeVerifier: String?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? UIWindow()
    }

    func connect(clientID: String) {
        let identifier = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !identifier.isEmpty else {
            errorMessage = "Add your Spotify Client ID in Settings first."
            return
        }

        do {
            let verifier = Self.base64URL(try Self.randomBytes(count: 32))
            let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            let state = Self.base64URL(try Self.randomBytes(count: 24))
            codeVerifier = verifier
            expectedState = state

            var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: identifier),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "redirect_uri", value: redirectURI),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "state", value: state)
            ]
            guard let url = components.url else { throw SpotifyError.invalidAuthorizationURL }

            isConnecting = true
            errorMessage = nil
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "ytdlpios") { [weak self] callbackURL, error in
                Task { @MainActor in
                    guard let self else { return }
                    self.isConnecting = false
                    if let error {
                        self.errorMessage = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                            ? "Spotify sign-in was cancelled."
                            : "Spotify sign-in could not be completed."
                        return
                    }
                    guard let callbackURL else {
                        self.errorMessage = "Spotify did not return an authorization response."
                        return
                    }
                    await self.handleAuthorizationCallback(callbackURL, clientID: identifier)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            authenticationSession = session
            guard session.start() else {
                isConnecting = false
                errorMessage = "Could not open Spotify sign-in."
                authenticationSession = nil
                return
            }
        } catch {
            isConnecting = false
            errorMessage = "Could not prepare secure Spotify sign-in."
        }
    }

    private func handleAuthorizationCallback(_ url: URL, clientID: String) async {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            errorMessage = "Spotify returned an invalid sign-in response."
            return
        }
        let values = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        guard values["state"] == expectedState else {
            errorMessage = "Spotify sign-in state validation failed."
            return
        }
        if let error = values["error"] {
            errorMessage = "Spotify authorization failed: \(error)."
            return
        }
        guard let code = values["code"], let verifier = codeVerifier else {
            errorMessage = "Spotify did not return an authorization code."
            return
        }

        do {
            var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var body = URLComponents()
            body.queryItems = [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "grant_type", value: "authorization_code"),
                URLQueryItem(name: "code", value: code),
                URLQueryItem(name: "redirect_uri", value: redirectURI),
                URLQueryItem(name: "code_verifier", value: verifier)
            ]
            request.httpBody = body.percentEncodedQuery?.data(using: .utf8)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw SpotifyError.tokenExchangeFailed
            }
            let token = try JSONDecoder().decode(SpotifyTokenResponse.self, from: data)
            accessToken = token.access_token
            tokenExpiry = Date().addingTimeInterval(TimeInterval(max(60, token.expires_in - 60)))
            isConnected = true
            errorMessage = nil
            codeVerifier = nil
            expectedState = nil
        } catch {
            errorMessage = "Spotify could not complete sign-in. Check the Client ID and redirect URI."
        }
    }

    func searchTracks(_ rawQuery: String) async {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            tracks = []
            return
        }
        guard let token = accessToken, tokenExpiry > Date() else {
            isConnected = false
            tracks = []
            errorMessage = "Connect Spotify to search its music catalog."
            return
        }

        isSearching = true
        defer { isSearching = false }
        do {
            var components = URLComponents(string: "https://api.spotify.com/v1/search")!
            components.queryItems = [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "type", value: "track"),
                URLQueryItem(name: "market", value: "US"),
                URLQueryItem(name: "limit", value: "8")
            ]
            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw SpotifyError.searchFailed }
            guard http.statusCode != 401 else {
                accessToken = nil
                isConnected = false
                throw SpotifyError.sessionExpired
            }
            guard (200...299).contains(http.statusCode) else { throw SpotifyError.searchFailed }
            tracks = try JSONDecoder().decode(SpotifySearchResponse.self, from: data).tracks.items
            errorMessage = nil
        } catch SpotifyError.sessionExpired {
            errorMessage = "Spotify sign-in expired. Connect again to continue."
        } catch {
            tracks = []
            errorMessage = "Spotify search failed. Please try again."
        }
    }

    private static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else { throw SpotifyError.randomGenerationFailed }
        return Data(bytes)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private enum SpotifyError: Error {
        case invalidAuthorizationURL
        case randomGenerationFailed
        case tokenExchangeFailed
        case searchFailed
        case sessionExpired
    }
}
