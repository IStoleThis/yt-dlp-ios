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
    let refresh_token: String?
}

private struct SpotifySavedSession: Codable {
    let refreshToken: String
}

private enum SpotifySessionStore {
    private static let service = "com.istolethis.ytdlpios.spotify.session"
    private static let account = "refresh-token"

    static func load() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let saved = try? JSONDecoder().decode(SpotifySavedSession.self, from: data) else {
            throw SpotifyCatalogService.SpotifyError.sessionStorageFailed
        }
        return saved.refreshToken
    }

    static func save(refreshToken: String) throws {
        let data = try JSONEncoder().encode(SpotifySavedSession(refreshToken: refreshToken))
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            let add = query.merging(values) { _, new in new }
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SpotifyCatalogService.SpotifyError.sessionStorageFailed
            }
        } else if status != errSecSuccess {
            throw SpotifyCatalogService.SpotifyError.sessionStorageFailed
        }
    }

    static func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SpotifyCatalogService.SpotifyError.sessionStorageFailed
        }
    }
}

private struct SpotifySearchResponse: Decodable {
    struct Tracks: Decodable { let items: [SpotifyTrack] }
    let tracks: Tracks
}

struct SpotifyPlaylist: Decodable, Identifiable, Hashable {
    struct Image: Decodable { let url: URL }
    let id: String
    let name: String
    let images: [Image]?
    let tracks: TrackSummary?
    let external_urls: [String: URL]?

    struct TrackSummary: Decodable { let total: Int }
    var artworkURL: URL? { images?.first?.url }
    var spotifyURL: URL? { external_urls?["spotify"] }

    static func == (lhs: SpotifyPlaylist, rhs: SpotifyPlaylist) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

private struct SpotifySavedTracksResponse: Decodable {
    struct Item: Decodable { let track: SpotifyTrack }
    let items: [Item]
}

private struct SpotifyPlaylistsResponse: Decodable {
    let items: [SpotifyPlaylist]
}

private struct SpotifyPlaylistItemsResponse: Decodable {
    struct Entry: Decodable {
        let item: SpotifyTrack?
        let track: SpotifyTrack?
        var resolvedTrack: SpotifyTrack? { item ?? track }
    }
    let items: [Entry]
    let next: URL?
}

@MainActor
final class SpotifyCatalogService: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isSearching = false
    @Published private(set) var tracks: [SpotifyTrack] = []
    @Published private(set) var savedTracks: [SpotifyTrack] = []
    @Published private(set) var playlists: [SpotifyPlaylist] = []
    @Published private(set) var playlistTracks: [SpotifyTrack] = []
    @Published private(set) var isLoadingPlaylist = false
    @Published private(set) var isLoadingLibrary = false
    @Published var errorMessage: String?

    private let redirectURI = "ytdlpios://spotify-callback"
    private var accessToken: String?
    private var tokenExpiry = Date.distantPast
    private var refreshToken: String?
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
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "scope", value: "user-library-read playlist-read-private playlist-read-collaborative")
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
            if let newRefreshToken = token.refresh_token {
                try SpotifySessionStore.save(refreshToken: newRefreshToken)
                refreshToken = newRefreshToken
            }
            isConnected = true
            errorMessage = nil
            codeVerifier = nil
            Task { await self.loadLibrary(clientID: clientID) }
            expectedState = nil
        } catch {
            errorMessage = "Spotify could not complete sign-in. Check the Client ID and redirect URI."
        }
    }

    /// Restores the previous Spotify session after app relaunch using the refresh token
    /// stored in the device-only Keychain.
    func restoreSession(clientID: String) async {
        guard refreshToken == nil else { return }
        do {
            guard let saved = try SpotifySessionStore.load() else { return }
            refreshToken = saved
            try await refreshAccessToken(clientID: clientID)
            isConnected = true
            errorMessage = nil
            await loadLibrary(clientID: clientID)
        } catch {
            accessToken = nil
            refreshToken = nil
            isConnected = false
            errorMessage = "Your saved Spotify session could not be restored. Please connect again."
        }
    }

    private func refreshAccessToken(clientID: String) async throws {
        guard let currentRefreshToken = refreshToken else { throw SpotifyError.sessionExpired }
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: currentRefreshToken)
        ]
        request.httpBody = body.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw SpotifyError.sessionExpired
        }
        let token = try JSONDecoder().decode(SpotifyTokenResponse.self, from: data)
        accessToken = token.access_token
        tokenExpiry = Date().addingTimeInterval(TimeInterval(max(60, token.expires_in - 60)))
        if let rotatedToken = token.refresh_token {
            try SpotifySessionStore.save(refreshToken: rotatedToken)
            self.refreshToken = rotatedToken
        }
    }

    func loadLibrary(clientID: String) async {
        guard isConnected || refreshToken != nil else { return }
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        do {
            if accessToken == nil || tokenExpiry <= Date() {
                try await refreshAccessToken(clientID: clientID)
                isConnected = true
            }
            guard let token = accessToken else { throw SpotifyError.sessionExpired }

            async let savedData = fetchSpotifyData(
                path: "/me/tracks?limit=50&market=US",
                token: token
            )
            async let playlistData = fetchSpotifyData(
                path: "/me/playlists?limit=50",
                token: token
            )
            let (tracksData, playlistsData) = try await (savedData, playlistData)
            savedTracks = try JSONDecoder().decode(SpotifySavedTracksResponse.self, from: tracksData)
                .items.map(\.track)
            playlists = try JSONDecoder().decode(SpotifyPlaylistsResponse.self, from: playlistsData).items
            errorMessage = nil
        } catch {
            errorMessage = "Spotify Library failed: \(error.localizedDescription)"
        }
    }

    func loadPlaylistTracks(_ playlist: SpotifyPlaylist, clientID: String) async {
        isLoadingPlaylist = true
        playlistTracks = []
        defer { isLoadingPlaylist = false }
        do {
            if accessToken == nil || tokenExpiry <= Date() {
                try await refreshAccessToken(clientID: clientID)
                isConnected = true
            }
            guard let token = accessToken else { throw SpotifyError.sessionExpired }

            var nextURL = URL(string: "https://api.spotify.com/v1/playlists/\(playlist.id)/items?limit=50")
            var loaded: [SpotifyTrack] = []
            var pageCount = 0
            while let url = nextURL, pageCount < 20 {
                let data = try await fetchSpotifyData(url: url, token: token)
                let page = try JSONDecoder().decode(SpotifyPlaylistItemsResponse.self, from: data)
                loaded.append(contentsOf: page.items.compactMap(\.resolvedTrack))
                nextURL = page.next
                pageCount += 1
            }
            playlistTracks = loaded
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't load playlist songs: \(error.localizedDescription)"
        }
    }

    private func fetchSpotifyData(path: String, token: String) async throws -> Data {
        guard let url = URL(string: "https://api.spotify.com/v1" + path) else {
            throw SpotifyError.searchFailed
        }
        return try await fetchSpotifyData(url: url, token: token)
    }

    private func fetchSpotifyData(url: URL, token: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SpotifyError.searchFailed }
        guard (200...299).contains(http.statusCode) else {
            let responseText = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "No response body"
            let detail = String(responseText.prefix(300))
            throw NSError(
                domain: "Spotify Library API",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey:
                    "\(url.path) returned HTTP \(http.statusCode): \(detail)"]
            )
        }
        return data
    }

    func searchTracks(_ rawQuery: String, clientID: String) async {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            tracks = []
            return
        }

        isSearching = true
        defer { isSearching = false }
        do {
            if accessToken == nil || tokenExpiry <= Date() {
                try await refreshAccessToken(clientID: clientID)
                isConnected = true
            }
            guard let token = accessToken else { throw SpotifyError.sessionExpired }

            var components = URLComponents(string: "https://api.spotify.com/v1/search")!
            components.queryItems = [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "type", value: "track"),
                URLQueryItem(name: "market", value: "US"),
                URLQueryItem(name: "limit", value: "8")
            ]
            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            var (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode == 401 {
                try await refreshAccessToken(clientID: clientID)
                guard let renewedToken = accessToken else { throw SpotifyError.sessionExpired }
                request.setValue("Bearer \(renewedToken)", forHTTPHeaderField: "Authorization")
                (data, response) = try await URLSession.shared.data(for: request)
            }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw SpotifyError.searchFailed
            }
            tracks = try JSONDecoder().decode(SpotifySearchResponse.self, from: data).tracks.items
            errorMessage = nil
        } catch SpotifyError.sessionExpired {
            accessToken = nil
            isConnected = false
            tracks = []
            errorMessage = "Spotify sign-in expired. Connect again to continue."
        } catch {
            tracks = []
            errorMessage = "Spotify search failed. Please try again."
        }
    }

    func disconnect() {
        accessToken = nil
        refreshToken = nil
        tokenExpiry = .distantPast
        tracks = []
        savedTracks = []
        playlists = []
        playlistTracks = []
        isConnected = false
        do { try SpotifySessionStore.delete() }
        catch { errorMessage = "Unable to remove the saved Spotify session from Keychain." }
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

    fileprivate enum SpotifyError: Error {
        case invalidAuthorizationURL
        case randomGenerationFailed
        case tokenExchangeFailed
        case searchFailed
        case sessionExpired
        case sessionStorageFailed
    }
}
