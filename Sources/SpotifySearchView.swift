import SwiftUI

struct SpotifySearchView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var service = SpotifyCatalogService()
    @ObservedObject var mediaManager: NativeMediaManager
    @ObservedObject var pythonRuntime: EmbeddedPythonRuntime
    @State private var clientID = ""
    @State private var query = ""
    @State private var selectedTrack: SpotifyTrack?
    @State private var selectedPlaylist: SpotifyPlaylist?
    @State private var showingSearch = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                connectionHeader

                if service.isConnected {
                    Picker("Spotify view", selection: $showingSearch) {
                        Text("Your Library").tag(false)
                        Text("Search").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if showingSearch {
                        searchContent
                    } else {
                        libraryContent
                    }
                } else {
                    connectContent
                }

                if let message = service.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(18)
            .navigationTitle("Spotify")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedPlaylist) { playlist in
                playlistDetail(playlist)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                do {
                    clientID = try SpotifyCredentialStore.load()?.clientID ?? ""
                    await service.restoreSession(clientID: clientID)
                } catch {
                    service.errorMessage = "Unable to read Spotify settings from Keychain."
                }
            }
            .task(id: query) {
                guard service.isConnected, showingSearch else { return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                await service.searchTracks(query, clientID: clientID)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var connectionHeader: some View {
        HStack {
            Label(service.isConnected ? "Spotify connected" : "Spotify not connected",
                  systemImage: service.isConnected ? "checkmark.circle.fill" : "music.note")
                .font(.caption.weight(.semibold))
                .foregroundStyle(service.isConnected ? .green : .secondary)
            Spacer()
            if service.isConnected {
                Button("Reconnect") {
                    service.connect(clientID: clientID)
                }
                .font(.caption.weight(.semibold))
                Button {
                    Task { await service.loadLibrary(clientID: clientID) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .accessibilityLabel("Refresh Spotify Library")
            } else {
                Button("Connect") { service.connect(clientID: clientID) }
                    .font(.caption.weight(.semibold))
                    .disabled(clientID.isEmpty || service.isConnecting)
            }
        }
    }

    private var connectContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Connect Spotify", systemImage: "music.note")
                .font(.headline)
            Text("Sign in to see your saved songs and playlists. Your Spotify password is entered only on Spotify.")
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
    }

    private var libraryContent: some View {
        Group {
            if service.isLoadingLibrary {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading your Spotify Library…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("PLAYLISTS")
                                .font(.caption.weight(.bold)).tracking(1)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(service.playlists.count)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        if service.playlists.isEmpty {
                            emptyRow("No playlists returned by Spotify.")
                        } else {
                            ForEach(service.playlists) { playlist in
                                Button {
                                    selectedPlaylist = playlist
                                    Task {
                                        await service.loadPlaylistTracks(playlist, clientID: clientID)
                                    }
                                } label: {
                                    playlistRow(playlist)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack {
                            Text("SAVED SONGS")
                                .font(.caption.weight(.bold)).tracking(1)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(service.savedTracks.count)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.top, 8)

                        if service.savedTracks.isEmpty {
                            emptyRow("No saved songs returned by Spotify.")
                        } else {
                            ForEach(service.savedTracks) { track in
                                trackRow(track)
                            }
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
        .task {
            if service.isConnected && service.savedTracks.isEmpty && service.playlists.isEmpty {
                await service.loadLibrary(clientID: clientID)
            }
        }
    }

    private func playlistDetail(_ playlist: SpotifyPlaylist) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                artwork(playlist.artworkURL)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(playlist.name)
                        .font(.headline)
                    Text("\\(playlist.tracks?.total ?? service.playlistTracks.count) songs")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if service.isLoadingPlaylist {
                Spacer()
                ProgressView("Loading playlist…")
                    .frame(maxWidth: .infinity)
                Spacer()
            } else if service.playlistTracks.isEmpty {
                emptyRow("This playlist has no playable tracks, or Spotify didn't return any items.")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(service.playlistTracks.enumerated()), id: \\.element.id) { index, track in
                            HStack(spacing: 8) {
                                Text("\\(index + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, alignment: .trailing)
                                trackRow(track)
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if service.playlistTracks.isEmpty && !service.isLoadingPlaylist {
                await service.loadPlaylistTracks(playlist, clientID: clientID)
            }
        }
    }

    private var searchContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search songs or artists…", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button {
                        query = ""
                        selectedTrack = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(13)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

            if let selectedTrack {
                selectedTrackCard(selectedTrack)
            }

            if service.isSearching {
                HStack { ProgressView(); Text("Searching Spotify…").font(.caption).foregroundStyle(.secondary) }
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(service.tracks) { track in
                        trackRow(track)
                    }
                }
            }
        }
    }

    private func selectedTrackCard(_ track: SpotifyTrack) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("SELECTED TRACK").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(.green)
            Text(track.name).font(.headline)
            Text(track.artistLine + " • " + track.album.name)
                .font(.caption).foregroundStyle(.secondary)
            if mediaManager.isDownloading {
                HStack(spacing: 8) {
                    ProgressView().tint(.green)
                    Text(mediaManager.statusMessage ?? "Preparing download…")
                        .font(.caption.weight(.medium)).foregroundStyle(.green)
                }
            } else if let message = mediaManager.statusMessage,
                      message.hasPrefix("Saved to Library") || message.hasPrefix("Spotify audio download failed:") {
                Text(message)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(message.hasPrefix("Saved") ? .green : .orange)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                if message.hasPrefix("Spotify audio download failed:") {
                    Button("Retry audio download") {
                        Task { await mediaManager.downloadSpotifyTrack(track, runtime: pythonRuntime) }
                    }
                    .font(.caption.weight(.semibold))
                }
            }
            if let url = track.spotifyURL {
                Link("Open in Spotify", destination: url).font(.caption.weight(.semibold))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private func trackRow(_ track: SpotifyTrack) -> some View {
        Button {
            selectedTrack = track
            showingSearch = true
            Task { await mediaManager.downloadSpotifyTrack(track, runtime: pythonRuntime) }
        } label: {
            HStack(spacing: 11) {
                artwork(track.artworkURL)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(track.artistLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(track.album.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: selectedTrack?.id == track.id ? "checkmark.circle.fill" : "arrow.down.circle")
                    .foregroundStyle(selectedTrack?.id == track.id ? .green : .secondary)
            }
            .padding(10)
            .background(selectedTrack?.id == track.id ? Color.green.opacity(0.09) : Color.white.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(mediaManager.isDownloading || !pythonRuntime.isReady)
    }

    private func playlistRow(_ playlist: SpotifyPlaylist) -> some View {
        HStack(spacing: 11) {
            artwork(playlist.artworkURL)
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text("\(playlist.tracks?.total ?? 0) songs")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private func artwork(_ url: URL?) -> some View {
        if let url {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08))
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.08))
                .frame(width: 48, height: 48)
                .overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
        }
    }

    private func emptyRow(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.vertical, 8)
    }
}
