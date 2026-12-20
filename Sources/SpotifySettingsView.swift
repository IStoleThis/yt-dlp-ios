import SwiftUI
import Security

struct SpotifyCredentials {
    let clientID: String
}

enum SpotifyCredentialStore {
    private static let service = "com.istolethis.ytdlpios.spotify"
    private static let account = "developer-credentials"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func load() throws -> SpotifyCredentials? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let values = try JSONSerialization.jsonObject(with: data) as? [String: String],
              let id = values["clientID"] else {
            throw StoreError.status(status)
        }
        return SpotifyCredentials(clientID: id)
    }

    static func save(_ credentials: SpotifyCredentials) throws {
        // Replacing the prior record also removes any legacy client secret.
        let data = try JSONSerialization.data(withJSONObject: ["clientID": credentials.clientID])
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let add = query.merging(attributes) { _, new in new }
            let result = SecItemAdd(add as CFDictionary, nil)
            guard result == errSecSuccess else { throw StoreError.status(result) }
        } else if status != errSecSuccess {
            throw StoreError.status(status)
        }
    }

    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StoreError.status(status)
        }
        let sessionQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.istolethis.ytdlpios.spotify.session",
            kSecAttrAccount as String: "refresh-token"
        ]
        let sessionStatus = SecItemDelete(sessionQuery as CFDictionary)
        guard sessionStatus == errSecSuccess || sessionStatus == errSecItemNotFound else {
            throw StoreError.status(sessionStatus)
        }
    }

    enum StoreError: Error { case status(OSStatus) }
}

struct SpotifySettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = ""
    @State private var message: String?
    @State private var confirmDelete = false

    private var valid: Bool {
        !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Spotify Developer App") {
                    TextField("Client ID", text: $clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Button("Save Client ID") { save() }.disabled(!valid)
                    Button("Remove saved Client ID", role: .destructive) {
                        confirmDelete = true
                    }
                } footer: {
                    Text("The Client ID is stored in this device's Keychain. This native app uses Spotify's PKCE sign-in flow, so a Client Secret is not required or sent from the phone. Saving replaces any older stored credential record.")
                }
                if let message {
                    Section { Text(message).font(.footnote) }
                }
                Section {
                    Link("Spotify Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                    Text("Add this Redirect URI to your Spotify app: ytdlpios://spotify-callback")
                        .font(.footnote)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Spotify settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                do {
                    clientID = try SpotifyCredentialStore.load()?.clientID ?? ""
                } catch {
                    message = "Unable to read the Keychain."
                }
            }
            .confirmationDialog("Remove Spotify Client ID?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    do {
                        try SpotifyCredentialStore.delete()
                        clientID = ""
                        message = "Client ID removed."
                    } catch { message = "Unable to remove the Client ID." }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .preferredColorScheme(.dark)
    }

    private func save() {
        guard valid else { return }
        do {
            try SpotifyCredentialStore.save(SpotifyCredentials(
                clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines)))
            message = "Client ID saved to Keychain."
        } catch { message = "Unable to save the Client ID to Keychain." }
    }
}
