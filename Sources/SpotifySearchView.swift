import SwiftUI

struct SpotifySearchView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var service = SpotifyCatalogService()
    @State private var clientID = ""
    @State private var query = ""
    @State private var selectedTrack: SpotifyTrack?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                if !service.isConnected {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Connect Spotify", systemImage: "music.note")
                            .font(.headline)
                        Text("Use your Spotify Developer Client ID to authorize this app. You will sign in with Spotify; your password is never entered into this app.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button {
                            service.connect(clientID: clientID)
                        } label: {
                            HStack {
                                if service.isConnecting { ProgressView().tint(.black) }
                                Text(service.isConnecting ? "Waiting for Spotify…" : "Connect Spotify")
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(14)
                            .background(Color.green, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(service.isConnecting || clientID.isEmpty)
                    }
                    .padding(16)
                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                } else {
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("Spotify connected").font(.caption.weight(.semibold))
                        Spacer()
                        Button("Reconnect") { service.connect(clientID: clientID) }
                            .font(.caption.weight(.semibold))
                    }
                }

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Start typing a song or artist…", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(!service.isConnected)
                    if !query.isEmpty {
                        Button { query = ""; selectedTrack = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(13)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

                if service.isSearching {
                    HStack { ProgressView(); Text("Searching Spotify…").font(.caption).foregroundStyle(.secondary) }
                }

                if let selectedTrack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("SELECTED TRACK").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(.green)
                        Text(selectedTrack.name).font(.headline)
                        Text(selectedTrack.artistLine + " • " + selectedTrack.album.name)
                            .font(.caption).foregroundStyle(.secondary)
                        Text("Track selected. Audio-source matching and automatic downloading are the next integration stage.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let url = selectedTrack.spotifyURL {
                            Link("Open in Spotify", destination: url).font(.caption.weight(.semibold))
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                }

                if !service.tracks.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(service.tracks) { track in
                                Button {
                                    selectedTrack = track
                                } label: {
                                    HStack(spacing: 11) {
                                        if let artwork = track.artworkURL {
                                            AsyncImage(url: artwork) { image in
                                                image.resizable().scaledToFill()
                                            } placeholder: {
                                                RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08))
                                            }
                                            .frame(width: 52, height: 52)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                        } else {
                                            RoundedRectangle(cornerRadius: 8)
                                                .fill(Color.white.opacity(0.08))
                                                .frame(width: 52, height: 52)
                                                .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
                                        }
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(track.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                            Text(track.artistLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            Text(track.album.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: selectedTrack?.id == track.id ? "checkmark.circle.fill" : "chevron.right")
                                            .foregroundStyle(selectedTrack?.id == track.id ? .green : .secondary)
                                    }
                                    .padding(10)
                                    .background(selectedTrack?.id == track.id ? Color.green.opacity(0.09) : Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } else if service.isConnected && query.count >= 2 && !service.isSearching {
                    Text("No matching tracks yet. Try another title or artist.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Spacer()
                }

                if let message = service.errorMessage {
                    Text(message).font(.caption).foregroundStyle(.orange)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .navigationTitle("Spotify search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "gearshape") }
                }
            }
            .task {
                do {
                    clientID = try SpotifyCredentialStore.load()?.clientID ?? ""
                } catch {
                    service.errorMessage = "Unable to read Spotify settings from Keychain."
                }
            }
            .task(id: query) {
                guard service.isConnected else { return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                await service.searchTracks(query)
            }
        }
        .preferredColorScheme(.dark)
    }
}
