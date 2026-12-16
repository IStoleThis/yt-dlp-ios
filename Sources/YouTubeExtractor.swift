import Foundation

struct YouTubeMediaFormat: Identifiable, Equatable {
    let id: String
    let url: URL
    let mimeType: String
    let quality: String
    let hasVideo: Bool
    let hasAudio: Bool
    let bitrate: Int?

    var fileExtension: String {
        let subtype = mimeType.components(separatedBy: "/").last?
            .components(separatedBy: ";").first ?? "mp4"
        switch subtype {
        case "x-m4a": return "m4a"
        case "webm": return "webm"
        case "mp4": return "mp4"
        default: return subtype
        }
    }

    var displayName: String {
        let kind: String
        switch (hasVideo, hasAudio) {
        case (true, true): kind = "Video + audio"
        case (true, false): kind = "Video only"
        case (false, true): kind = "Audio only"
        default: kind = "Media"
        }
        return "\(quality) • \(kind) • \(fileExtension.uppercased())"
    }
}

struct YouTubeVideoInfo {
    let title: String
    let author: String
    let duration: String
}

enum YouTubeExtractionError: LocalizedError {
    case unavailable(String)
    case noDirectFormats

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): return reason
        case .noDirectFormats:
            return "YouTube returned no formats with direct media URLs. Some formats require additional signature handling and are not supported in this first version."
        }
    }
}

@MainActor
enum YouTubeExtractor {
    static func supports(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        return host == "youtube.com" || host.hasSuffix(".youtube.com") ||
            host == "youtu.be" || host == "m.youtube.com"
    }

    static func extract(from url: URL) async throws -> (YouTubeVideoInfo, [YouTubeMediaFormat]) {
        var request = URLRequest(url: normalizedWatchURL(url))
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.timeoutInterval = 25

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw YouTubeExtractionError.unavailable("YouTube did not return a usable watch page. Check the link and try again.")
        }
        guard let html = String(data: data, encoding: .utf8) else {
            throw YouTubeExtractionError.unavailable("YouTube returned a page that could not be decoded as UTF-8.")
        }

        let candidates = extractPlayerResponseCandidates(from: html)
        var parsedRoot: [String: Any]?
        var lastJSONError: Error?
        for candidate in candidates {
            do {
                if let object = try JSONSerialization.jsonObject(with: candidate) as? [String: Any] {
                    parsedRoot = object
                    break
                }
            } catch {
                lastJSONError = error
            }
        }
        guard let root = parsedRoot else {
            if candidates.isEmpty {
                throw YouTubeExtractionError.unavailable("YouTube's watch page did not contain an embedded player response. The page may be a consent, bot-check, or sign-in page.")
            }
            let reason = lastJSONError?.localizedDescription ?? "The embedded response was not a JSON object."
            throw YouTubeExtractionError.unavailable("YouTube's player response could not be parsed: \(reason)")
        }

        if let status = (root["playabilityStatus"] as? [String: Any])?["status"] as? String,
           status != "OK" {
            let reason = (root["playabilityStatus"] as? [String: Any])?["reason"] as? String
            throw YouTubeExtractionError.unavailable(reason ?? "This video is not currently available to the extractor.")
        }

        let details = root["videoDetails"] as? [String: Any] ?? [:]
        let title = details["title"] as? String ?? "YouTube video"
        let author = details["author"] as? String ?? "Unknown creator"
        let seconds = Int(details["lengthSeconds"] as? String ?? "") ?? 0
        let info = YouTubeVideoInfo(title: title, author: author, duration: formatDuration(seconds))

        let streaming = root["streamingData"] as? [String: Any] ?? [:]
        let rawFormats = (streaming["formats"] as? [[String: Any]] ?? []) +
            (streaming["adaptiveFormats"] as? [[String: Any]] ?? [])

        var solvedN: [String: String] = [:]
        var solvedSignatures: [String: String] = [:]
        let nChallenges = rawFormats.compactMap { item -> String? in
            guard let raw = item["url"] as? String,
                  let components = URLComponents(string: raw) else { return nil }
            return components.queryItems?.first(where: { $0.name == "n" })?.value
        }
        let signatureChallenges = rawFormats.compactMap { item -> String? in
            guard let cipher = item["signatureCipher"] as? String,
                  let components = URLComponents(string: "https://placeholder.invalid/?\(cipher)") else { return nil }
            return components.queryItems?.first(where: { $0.name == "s" })?.value
        }

        if !nChallenges.isEmpty || !signatureChallenges.isEmpty {
            guard let playerURL = extractPlayerURL(from: html) else {
                throw YouTubeExtractionError.unavailable("YouTube supplied encrypted streaming formats, but its player JavaScript URL could not be found.")
            }
            let result = try await YouTubeEJSChallengeSolver().solve(
                playerURL: playerURL,
                nChallenges: Array(Set(nChallenges)),
                signatureChallenges: Array(Set(signatureChallenges))
            )
            for response in result.responses ?? [] {
                guard let data = response.data else { continue }
                if response.type == "n" { solvedN.merge(data) { _, new in new } }
                if response.type == "sig" { solvedSignatures.merge(data) { _, new in new } }
            }
        }

        var formats: [YouTubeMediaFormat] = []
        var seen = Set<String>()
        for item in rawFormats {
            guard let mime = item["mimeType"] as? String else { continue }
            let itag = String(describing: item["itag"] ?? formats.count)
            let mediaURL: URL
            if let rawURL = item["url"] as? String, let directURL = URL(string: rawURL) {
                mediaURL = applyingNChallenge(to: directURL, solved: solvedN) ?? directURL
            } else if let cipher = item["signatureCipher"] as? String,
                      let cipherComponents = URLComponents(string: "https://placeholder.invalid/?\(cipher)"),
                      let rawBaseURL = cipherComponents.queryItems?.first(where: { $0.name == "url" })?.value,
                      let baseURL = URL(string: rawBaseURL),
                      let challenge = cipherComponents.queryItems?.first(where: { $0.name == "s" })?.value,
                      let signature = solvedSignatures[challenge] {
                let parameter = cipherComponents.queryItems?.first(where: { $0.name == "sp" })?.value ?? "signature"
                guard let signedURL = applyingSignature(signature, parameter: parameter, to: baseURL) else { continue }
                mediaURL = applyingNChallenge(to: signedURL, solved: solvedN) ?? signedURL
            } else {
                continue
            }
            guard seen.insert(itag).inserted else { continue }
            let hasVideo = mime.lowercased().hasPrefix("video/")
            let hasAudio = mime.lowercased().hasPrefix("audio/") ||
                ((item["audioQuality"] as? String) != nil)
            let quality = (item["qualityLabel"] as? String) ??
                (item["audioQuality"] as? String)?.replacingOccurrences(of: "AUDIO_QUALITY_", with: "").capitalized ??
                (item["quality"] as? String)?.replacingOccurrences(of: "_", with: " ").capitalized ??
                "Standard"
            let bitrate = item["bitrate"] as? Int
            formats.append(YouTubeMediaFormat(
                id: itag, url: mediaURL, mimeType: mime, quality: quality,
                hasVideo: hasVideo, hasAudio: hasAudio, bitrate: bitrate
            ))
        }

        guard !formats.isEmpty else { throw YouTubeExtractionError.noDirectFormats }
        formats.sort {
            if $0.hasVideo != $1.hasVideo { return $0.hasVideo }
            if $0.hasAudio != $1.hasAudio { return $0.hasAudio }
            return ($0.bitrate ?? 0) > ($1.bitrate ?? 0)
        }
        return (info, formats)
    }

    private static func extractPlayerURL(from html: String) -> URL? {
        let patterns = [
            #""jsUrl"\s*:\s*"([^"]+)""#,
            #""PLAYER_JS_URL"\s*:\s*"([^"]+)""#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let range = Range(match.range(at: 1), in: html) else { continue }

            // Decode JSON escapes such as \/ and \u0026 rather than
            // trying to normalize individual escape sequences by hand.
            let encoded = "\"\(html[range])\""
            guard let data = encoded.data(using: .utf8),
                  let raw = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? String else {
                continue
            }

            let absolute = raw.hasPrefix("//") ? "https:\(raw)" :
                (raw.hasPrefix("/") ? "https://www.youtube.com\(raw)" : raw)
            if let url = URL(string: absolute),
               url.scheme == "https",
               let host = url.host?.lowercased(),
               host == "youtube.com" || host.hasSuffix(".youtube.com") {
                return url
            }
        }
        return nil
    }

    private static func applyingNChallenge(to url: URL, solved: [String: String]) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else { return nil }
        components.queryItems = items.map { item in
            guard item.name == "n", let value = item.value, let replacement = solved[value] else { return item }
            return URLQueryItem(name: item.name, value: replacement)
        }
        return components.url
    }

    private static func applyingSignature(_ signature: String, parameter: String, to url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == parameter }
        items.append(URLQueryItem(name: parameter, value: signature))
        components.queryItems = items
        return components.url
    }

    private static func normalizedWatchURL(_ url: URL) -> URL {
        if (url.host ?? "").lowercased() == "youtu.be" {
            let id = url.pathComponents.dropFirst().first ?? ""
            if var components = URLComponents(string: "https://www.youtube.com/watch") {
                components.queryItems = [URLQueryItem(name: "v", value: id)]
                return components.url ?? url
            }
        }
        return url
    }

    private static func extractPlayerResponseCandidates(from html: String) -> [Data] {
        let markers = [
            "ytInitialPlayerResponse =",
            "ytInitialPlayerResponse:",
            "\"ytInitialPlayerResponse\":"
        ]
        var candidates: [Data] = []
        var searchStart = html.startIndex

        while searchStart < html.endIndex {
            var nextRange: Range<String.Index>?
            for marker in markers {
                if let range = html.range(of: marker, range: searchStart..<html.endIndex),
                   nextRange == nil || range.lowerBound < nextRange!.lowerBound {
                    nextRange = range
                }
            }
            guard let markerRange = nextRange else { break }
            searchStart = markerRange.upperBound
            guard let start = html[markerRange.upperBound...].firstIndex(of: "{") else { continue }

            var depth = 0
            var inString = false
            var escaped = false
            var index = start
            while index < html.endIndex {
                let character = html[index]
                if inString {
                    if escaped { escaped = false }
                    else if character == "\\" { escaped = true }
                    else if character == "\"" { inString = false }
                } else {
                    if character == "\"" { inString = true }
                    else if character == "{" { depth += 1 }
                    else if character == "}" {
                        depth -= 1
                        if depth == 0 {
                            if let data = String(html[start...index]).data(using: .utf8) {
                                candidates.append(data)
                            }
                            break
                        }
                    }
                }
                html.formIndex(after: &index)
            }
        }
        return candidates
    }

    private static func formatDuration(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let remainder = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%d:%02d", minutes, remainder)
    }
}
