import Foundation
import Combine
import AVFoundation

struct DownloadedMedia: Identifiable {
    let url: URL
    let fileSize: Int64
    let modifiedAt: Date

    var id: String { url.absoluteString }
    var filename: String { url.lastPathComponent }
}

struct MediaInspection: Equatable {
    enum Kind: Equatable {
        case directMedia
        case webpage
    }

    let url: URL
    let kind: Kind
    let contentType: String?
    let suggestedFilename: String
    let detail: String
}

@MainActor
final class NativeMediaManager: ObservableObject {
    @Published private(set) var inspection: MediaInspection?
    @Published private(set) var isInspecting = false
    @Published private(set) var isDownloading = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastSavedURL: URL?
    @Published private(set) var downloadedMedia: [DownloadedMedia] = []
    @Published private(set) var videoInfo: YouTubeVideoInfo?
    @Published private(set) var availableFormats: [YouTubeMediaFormat] = []
    @Published var selectedFormatID: String?

    private var player = AVPlayer()
    var playbackPlayer: AVPlayer { player }

    var selectedFormat: YouTubeMediaFormat? {
        availableFormats.first { $0.id == selectedFormatID }
    }

    private let mediaExtensions: Set<String> = [
        "mp4", "m4v", "mov", "webm", "mkv", "mp3", "m4a",
        "aac", "wav", "flac", "ogg", "opus"
    ]

    func refreshDownloads() {
        let directory = downloadsDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let urls = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )
            downloadedMedia = urls.compactMap { url in
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                      (values.fileSize ?? 0) > 0 else { return nil }
                return DownloadedMedia(
                    url: url,
                    fileSize: Int64(values.fileSize ?? 0),
                    modifiedAt: values.contentModificationDate ?? .distantPast
                )
            }.sorted { $0.modifiedAt > $1.modifiedAt }
        } catch {
            statusMessage = "Could not load the in-app library: \(error.localizedDescription)"
        }
    }

    func play(_ media: DownloadedMedia) {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            statusMessage = "Audio session setup failed: \(error.localizedDescription)"
        }
        player.pause()
        player = AVPlayer(url: media.url)
        player.play()
    }

    func pausePlayback() {
        player.pause()
    }

    func delete(_ media: DownloadedMedia) {
        do {
            if let currentAsset = player.currentItem?.asset as? AVURLAsset,
               currentAsset.url == media.url {
                player.pause()
                player.replaceCurrentItem(with: nil)
            }
            try FileManager.default.removeItem(at: media.url)
            refreshDownloads()
            if lastSavedURL == media.url { lastSavedURL = nil }
        } catch {
            statusMessage = "Could not delete file: \(error.localizedDescription)"
        }
    }

    private var downloadsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
    }

    func inspect(_ rawValue: String) async {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else {
            statusMessage = "Enter a valid http or https URL."
            inspection = nil
            return
        }

        isInspecting = true
        statusMessage = nil
        inspection = nil
        videoInfo = nil
        availableFormats = []
        selectedFormatID = nil
        lastSavedURL = nil
        defer { isInspecting = false }

        if YouTubeExtractor.supports(url) {
            do {
                let (info, formats) = try await YouTubeExtractor.extract(from: url)
                videoInfo = info
                availableFormats = formats
                selectedFormatID = formats.first?.id
                inspection = MediaInspection(
                    url: url,
                    kind: .webpage,
                    contentType: "YouTube video",
                    suggestedFilename: info.title,
                    detail: "Found \(formats.count) format(s). Video-only files have no sound."
                )
            } catch {
                inspection = MediaInspection(
                    url: url,
                    kind: .webpage,
                    contentType: "YouTube",
                    suggestedFilename: url.lastPathComponent.isEmpty ? "YouTube video" : url.lastPathComponent,
                    detail: error.localizedDescription
                )
                statusMessage = "YouTube inspection was unsuccessful."
            }
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 20

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...399).contains(http.statusCode) else {
                throw InspectionError.invalidResponse
            }

            let mime = http.value(forHTTPHeaderField: "Content-Type")?
                .components(separatedBy: ";").first?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let filename = http.suggestedFilename ?? url.lastPathComponent
            let ext = url.pathExtension.lowercased()
            let isMediaType = mime?.lowercased().hasPrefix("audio/") == true ||
                mime?.lowercased().hasPrefix("video/") == true ||
                mime?.lowercased() == "application/ogg"
            let isDirectMedia = isMediaType || mediaExtensions.contains(ext)

            inspection = MediaInspection(
                url: url,
                kind: isDirectMedia ? .directMedia : .webpage,
                contentType: mime,
                suggestedFilename: filename.isEmpty ? "download" : filename,
                detail: isDirectMedia
                    ? "A direct media resource was detected. You can save this file to the app's Downloads folder."
                    : "This is a webpage, not a direct media file. A site-specific extractor is needed before its available formats can be listed."
            )
        } catch {
            inspection = MediaInspection(
                url: url,
                kind: mediaExtensions.contains(url.pathExtension.lowercased()) ? .directMedia : .webpage,
                contentType: nil,
                suggestedFilename: url.lastPathComponent.isEmpty ? "download" : url.lastPathComponent,
                detail: "The server did not provide enough information to verify this link. Some sites block HEAD requests; support for their extractors will be added separately."
            )
            statusMessage = "Could not verify the server response."
        }
    }


    func downloadSpotifyTrack(_ track: SpotifyTrack, runtime: EmbeddedPythonRuntime) async {
        guard !isDownloading else { return }
        guard runtime.isReady else {
            statusMessage = "The embedded yt-dlp engine is still starting. Try again in a moment."
            return
        }

        isDownloading = true
        lastSavedURL = nil
        statusMessage = "Preparing Spotify track for audio-source matching…"
        defer { isDownloading = false }

        do {
            let savedURL = try await runtime.downloadSpotifyTrack(
                track,
                outputDirectory: downloadsDirectory
            ) { [weak self] message in
                self?.statusMessage = message
            }
            lastSavedURL = savedURL
            refreshDownloads()
            let size = (try? savedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            statusMessage = "Saved to Library (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))."
        } catch {
            statusMessage = "Spotify audio download failed: \(error.localizedDescription)"
        }
    }

    func downloadSelectedFormat() async {
        guard let format = selectedFormat else { return }
        let title = videoInfo?.title ?? "youtube-video"
        await download(from: format.url, filename: "\(Self.safeFilename(title)).\(format.fileExtension)")
    }

    func downloadInspectedMedia() async {
        guard let inspection, inspection.kind == .directMedia else { return }
        await download(from: inspection.url, filename: inspection.suggestedFilename)
    }

    private func download(from url: URL, filename: String) async {
        guard !isDownloading else { return }
        isDownloading = true
        statusMessage = "Connecting to media server…"
        lastSavedURL = nil
        defer { isDownloading = false }

        do {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 45
            // Match the Safari client identity used when requesting YouTube formats.
            // Mixing an iPhone UA with visionOS-client format URLs can trigger CDN 403s.
            request.setValue(
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                forHTTPHeaderField: "User-Agent"
            )
            request.setValue("*/*", forHTTPHeaderField: "Accept")
            request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
            request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
            request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

            // Use a bounded resource timeout so a stalled media response cannot
            // leave the UI in the downloading state indefinitely.
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 45
            configuration.timeoutIntervalForResource = 180
            configuration.waitsForConnectivity = false
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }

            statusMessage = "Downloading media…"
            let (temporaryURL, response) = try await session.download(for: request)

            guard let http = response as? HTTPURLResponse else {
                throw DownloadError.invalidResponse
            }
            guard (200...299).contains(http.statusCode) else {
                throw DownloadError.httpStatus(http.statusCode)
            }

            let mime = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            guard !mime.contains("text/html") else {
                throw DownloadError.unexpectedContentType(mime)
            }

            let attributes = try FileManager.default.attributesOfItem(atPath: temporaryURL.path)
            let byteCount = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard byteCount > 0 else { throw DownloadError.emptyFile }

            let downloadsDirectory = self.downloadsDirectory
            try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)

            let destination = Self.uniqueDestination(
                in: downloadsDirectory,
                filename: Self.safeFilename(filename)
            )
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
            lastSavedURL = destination
            refreshDownloads()
            let sizeDescription = ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
            statusMessage = "Saved to Downloads (\(sizeDescription))."
        } catch is CancellationError {
            statusMessage = "Download cancelled."
        } catch let error as URLError where error.code == .timedOut {
            statusMessage = "Download timed out while waiting for YouTube. Please try again."
        } catch {
            statusMessage = "Download failed: \(error.localizedDescription)"
        }
    }

    private enum DownloadError: LocalizedError {
        case invalidResponse
        case httpStatus(Int)
        case unexpectedContentType(String)
        case emptyFile

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                return "The server returned an invalid response."
            case .httpStatus(let code):
                if code == 403 {
                    return "YouTube refused this media request (HTTP 403). Re-inspect the video to refresh its format URLs, then try again."
                }
                return "The media server returned HTTP \(code)."
            case .unexpectedContentType(let type):
                return "The server returned a webpage instead of media (\(type))."
            case .emptyFile:
                return "The server returned an empty media file."
            }
        }
    }

    private static func safeFilename(_ filename: String) -> String {
        let cleaned = filename
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
        return cleaned.isEmpty ? "download" : cleaned
    }

    private static func uniqueDestination(in directory: URL, filename: String) -> URL {
        let original = URL(fileURLWithPath: filename)
        let base = original.deletingPathExtension().lastPathComponent
        let ext = original.pathExtension
        var candidate = directory.appendingPathComponent(filename)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(nextName)
            index += 1
        }
        return candidate
    }

    private enum InspectionError: Error {
        case invalidResponse
    }
}
