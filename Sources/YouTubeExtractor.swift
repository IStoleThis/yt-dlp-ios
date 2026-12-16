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
        case "mp4": return hasVideo ? "mp4" : "m4a"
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
            return "YouTube did not return a download link for any format of this video. Live streams are not supported yet."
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

        try checkPlayable(root)

        let details = root["videoDetails"] as? [String: Any] ?? [:]
        let title = details["title"] as? String ?? "YouTube video"
        let author = details["author"] as? String ?? "Unknown creator"
        let seconds = Int(details["lengthSeconds"] as? String ?? "") ?? 0
        let info = YouTubeVideoInfo(title: title, author: author, duration: formatDuration(seconds))

        // The watch page alone is not enough: its formats either come without a link or
        // need a proof-of-origin token to download, except the 360p file that has both
        // video and audio. The other qualities come from YouTube's visionOS client.
        // Either source is useful on its own, so fail only if both do.
        var formats: [YouTubeMediaFormat] = []
        var failure: Error?
        do {
            if let combined = try await combinedFormat(from: root, html: html) {
                formats.append(combined)
            }
        } catch {
            failure = error
        }
        do {
            formats += try await separateFormats(
                videoID: details["videoId"] as? String ?? "",
                visitorData: firstJSONString(matching: #""(?:VISITOR_DATA|visitorData)"\s*:\s*"([^"]+)""#, in: html)
            )
        } catch {
            failure = error
        }

        guard !formats.isEmpty else { throw failure ?? YouTubeExtractionError.noDirectFormats }
        formats.sort {
            if $0.hasVideo != $1.hasVideo { return $0.hasVideo }
            if $0.hasAudio != $1.hasAudio { return $0.hasAudio }
            return ($0.bitrate ?? 0) > ($1.bitrate ?? 0)
        }
        return (info, formats)
    }

    private static func checkPlayable(_ playerResponse: [String: Any]) throws {
        let playability = playerResponse["playabilityStatus"] as? [String: Any]
        if let status = playability?["status"] as? String, status != "OK" {
            let reason = playability?["reason"] as? String
            throw YouTubeExtractionError.unavailable(reason ?? "This video is not currently available to the extractor.")
        }
    }

    /// The 360p file with both video and audio (itag 18) from the watch page.
    private static func combinedFormat(
        from playerResponse: [String: Any],
        html: String
    ) async throws -> YouTubeMediaFormat? {
        let streaming = playerResponse["streamingData"] as? [String: Any]
        let candidates = streaming?["formats"] as? [[String: Any]] ?? []
        guard let item = candidates.first(where: { $0["itag"] as? Int == 18 }) else { return nil }

        // The link is either ready to use or sits beside a scrambled signature.
        let cipher = (item["signatureCipher"] as? String).flatMap {
            URLComponents(string: "https://placeholder.invalid/?\($0)")
        }
        guard let link = item["url"] as? String ?? queryValue("url", in: cipher),
              var mediaURL = URL(string: link) else { return nil }

        let signatureChallenge = queryValue("s", in: cipher)
        let nChallenge = queryValue("n", in: URLComponents(string: link))
        if signatureChallenge != nil || nChallenge != nil {
            guard let playerURL = extractPlayerURL(from: html) else {
                throw YouTubeExtractionError.unavailable("YouTube supplied encrypted streaming formats, but its player JavaScript URL could not be found.")
            }
            let solved = try await YouTubeEJSChallengeSolver().solve(
                playerURL: playerURL,
                nChallenges: [nChallenge].compactMap { $0 },
                signatureChallenges: [signatureChallenge].compactMap { $0 }
            )
            if let signatureChallenge {
                guard let signature = solved.signatures[signatureChallenge],
                      let signedURL = applyingSignature(
                        signature,
                        parameter: queryValue("sp", in: cipher) ?? "signature",
                        to: mediaURL
                      ) else { return nil }
                mediaURL = signedURL
            }
            mediaURL = applyingNChallenge(to: mediaURL, solved: solved.n) ?? mediaURL
        }
        return makeFormat(from: item, url: mediaURL)
    }

    /// Every separate video and audio quality, from YouTube's visionOS client. It gets
    /// plain links that need neither the solver nor a token, so yt-dlp uses it by default.
    /// These values are yt-dlp's `visionos` client (yt_dlp/extractor/youtube/_base.py).
    /// If YouTube stops accepting them, look there for the current ones.
    private static func separateFormats(
        videoID: String,
        visitorData: String?
    ) async throws -> [YouTubeMediaFormat] {
        let clientVersion = "1.02"
        let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        let client: [String: Any] = [
            "clientName": "VISIONOS",
            "clientVersion": clientVersion,
            "deviceMake": "Apple",
            "deviceModel": "RealityDevice17,1",
            "osName": "visionOS",
            "osVersion": "26.5.23O471",
            "userAgent": userAgent,
            "hl": "en",
            "timeZone": "UTC",
            "utcOffsetMinutes": 0
        ]
        let body: [String: Any] = [
            "context": ["client": client],
            "videoId": videoID,
            "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
            "contentCheckOk": true,
            "racyCheckOk": true
        ]

        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("101", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        request.timeoutInterval = 25

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YouTubeExtractionError.unavailable("YouTube did not return a usable format list. Try again in a moment.")
        }
        try checkPlayable(root)
        // YouTube can answer with a different video when it does not trust the connection.
        guard (root["videoDetails"] as? [String: Any])?["videoId"] as? String == videoID else {
            throw YouTubeExtractionError.unavailable("YouTube returned formats for a different video. It may be limiting this connection; try again later.")
        }

        let streaming = root["streamingData"] as? [String: Any]
        let items = streaming?["adaptiveFormats"] as? [[String: Any]] ?? []

        // Dubbed videos repeat each audio itag once per language, with the original last.
        let tracks = items.compactMap { $0["audioTrack"] as? [String: Any] }
        let track = tracks.first { ($0["displayName"] as? String)?.contains("original") == true } ??
            tracks.first { $0["audioIsDefault"] as? Bool == true } ?? tracks.first
        let trackID = track?["id"] as? String

        var seen = Set<String>()
        return items.compactMap { item in
            let itemTrackID = (item["audioTrack"] as? [String: Any])?["id"] as? String
            // Live and OTF links lead to numbered pieces rather than a whole file.
            guard itemTrackID == nil || itemTrackID == trackID,
                  item["targetDurationSec"] == nil,
                  item["type"] as? String != "FORMAT_STREAM_TYPE_OTF",
                  let link = item["url"] as? String, let url = URL(string: link),
                  let format = makeFormat(from: item, url: url),
                  seen.insert(format.id).inserted else { return nil }
            return format
        }
    }

    private static func makeFormat(from item: [String: Any], url: URL) -> YouTubeMediaFormat? {
        guard let itag = item["itag"] as? Int, let mime = item["mimeType"] as? String else { return nil }
        let hasVideo = mime.lowercased().hasPrefix("video/")
        let hasAudio = mime.lowercased().hasPrefix("audio/") ||
            ((item["audioQuality"] as? String) != nil)
        let quality = (item["qualityLabel"] as? String) ??
            (item["audioQuality"] as? String)?.replacingOccurrences(of: "AUDIO_QUALITY_", with: "").capitalized ??
            (item["quality"] as? String)?.replacingOccurrences(of: "_", with: " ").capitalized ??
            "Standard"
        return YouTubeMediaFormat(
            id: String(itag), url: url, mimeType: mime, quality: quality,
            hasVideo: hasVideo, hasAudio: hasAudio, bitrate: item["bitrate"] as? Int
        )
    }

    private static func queryValue(_ name: String, in components: URLComponents?) -> String? {
        components?.queryItems?.first { $0.name == name }?.value
    }

    private static func firstJSONString(matching pattern: String, in html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else { return nil }

        // Decode JSON escapes such as \/ and \u0026 rather than
        // trying to normalize individual escape sequences by hand.
        let encoded = "\"\(html[range])\""
        guard let data = encoded.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) as? String
    }

    private static func extractPlayerURL(from html: String) -> URL? {
        let patterns = [
            #""jsUrl"\s*:\s*"([^"]+)""#,
            #""PLAYER_JS_URL"\s*:\s*"([^"]+)""#
        ]
        for pattern in patterns {
            guard let raw = firstJSONString(matching: pattern, in: html) else { continue }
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
