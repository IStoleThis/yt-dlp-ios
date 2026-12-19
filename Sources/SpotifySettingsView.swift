import SwiftUI
import Security

struct SpotifyCredentials {
    let clientID: String
    let clientSecret: String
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
              let id = values["clientID"], let secret = values["clientSecret"] else {
            throw StoreError.status(status)
        }
        return SpotifyCredentials(clientID: id, clientSecret: secret)
    }

    static func save(_ credentials: SpotifyCredentials) throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "clientID": credentials.clientID, "clientSecret": credentials.clientSecret
        ])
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
    }

    enum StoreError: Error {
        case status(OSStatus)
    }
}

struct SpotifySettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var message: String?
    @State private var confirmDelete = false

    private var valid: Bool {
        !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Spotify Developer App") {
                    TextField("Client ID", text: $clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Client Secret", text: $clientSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Button("Save credentials") { save() }.disabled(!valid)
                    Button("Remove saved credentials", role: .destructive) {
                        confirmDelete = true
                    }
                } footer: {
                    Text("Credentials are stored in the iOS Keychain on this device, accessible only while unlocked. Saving does not verify them with Spotify.")
                }
                if let message = message {
                    Section { Text(message).font(.footnote) }
                }
                Section {
                    Link("Spotify Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                }
            }
            .navigationTitle("Spotify settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                do {
                    if let saved = try SpotifyCredentialStore.load() {
                        clientID = saved.clientID
                        clientSecret = saved.clientSecret
                    }
                } catch {
                    message = "Unable to read the Keychain."
                }
            }
            .confirmationDialog("Remove Spotify credentials?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    do {
                        try SpotifyCredentialStore.delete()
                        clientID = ""
                        clientSecret = ""
                        message = "Credentials removed."
                    } catch { message = "Unable to remove credentials." }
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
                clientID: clientID.trimmingCharacters(in: .whitespacesAndNewlines),
                clientSecret: clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)))
            message = "Credentials saved to Keychain."
        } catch { message = "Unable to save credentials to Keychain." }
    }
}
