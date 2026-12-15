import Foundation
import Combine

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
    @Published private(set) var videoInfo: YouTubeVideoInfo?
    @Published private(set) var availableFormats: [YouTubeMediaFormat] = []
    @Published var selectedFormatID: String?

    var selectedFormat: YouTubeMediaFormat? {
        availableFormats.first { $0.id == selectedFormatID }
    }

    private let mediaExtensions: Set<String> = [
        "mp4", "m4v", "mov", "webm", "mkv", "mp3", "m4a",
        "aac", "wav", "flac", "ogg", "opus"
    ]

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
                    detail: "Found \(formats.count) directly accessible format(s). Encrypted or signature-cipher formats are not included in this initial version."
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
        isDownloading = true
        statusMessage = "Downloading…"
        lastSavedURL = nil
        defer { isDownloading = false }

        do {
            let (temporaryURL, response) = try await URLSession.shared.download(from: url)
            if let http = response as? HTTPURLResponse,
               !(200...299).contains(http.statusCode) {
                throw InspectionError.invalidResponse
            }

            let downloadsDirectory = FileManager.default.urls(
                for: .documentDirectory,
                in: .userDomainMask
            )[0].appendingPathComponent("Downloads", isDirectory: true)
            try FileManager.default.createDirectory(
                at: downloadsDirectory,
                withIntermediateDirectories: true
            )

            let destination = Self.uniqueDestination(
                in: downloadsDirectory,
                filename: Self.safeFilename(filename)
            )
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
            lastSavedURL = destination
            statusMessage = "Saved to Downloads."
        } catch {
            statusMessage = "Download failed: \(error.localizedDescription)"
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
