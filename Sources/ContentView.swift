import SwiftUI
import UIKit
import AVKit

struct ContentView: View {
    @State private var urlText = ""
    @StateObject private var mediaManager = NativeMediaManager()
    @StateObject private var pythonRuntime = EmbeddedPythonRuntime()
    @State private var showingMediaPlayer = false
    @State private var isRunningWebKitTest = false
    @State private var webKitTestStatus: String?

    private var isValidURL: Bool {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else { return false }
        return true
    }

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    header
                    intro
                    urlCard
                    inspectionCard
                    downloadsLibrary
                    formatCard
                    engineNotice
                    pythonRuntimeCard
                    webKitTestCard
                    footer
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }
        }
        .onAppear {
            mediaManager.refreshDownloads()
            pythonRuntime.startIfNeeded()
        }
        .sheet(isPresented: $showingMediaPlayer, onDismiss: { mediaManager.pausePlayback() }) {
            NavigationStack {
                VideoPlayer(player: mediaManager.playbackPlayer)
                    .background(.black)
                    .navigationTitle("Now Playing")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showingMediaPlayer = false }
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.cyan.opacity(0.16))
                Image(systemName: "arrow.down.to.line.compact")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.cyan)
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text("yt-dlp").font(.system(size: 21, weight: .bold, design: .rounded))
                Text("NATIVE MEDIA DOWNLOADER").font(.system(size: 9, weight: .bold, design: .rounded)).tracking(2).foregroundStyle(.secondary)
            }
            Spacer()
            Text("iOS")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.white.opacity(0.08), in: Capsule())
                .foregroundStyle(.secondary)
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Save media.\nYour way.")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .tracking(-1.2)
                .foregroundStyle(.white)
            Text("A native iOS downloader, built in Swift.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.58))
        }
        .padding(.top, 12)
    }

    private var urlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("MEDIA URL", systemImage: "link")
                .font(.caption.weight(.bold)).tracking(1.2)
                .foregroundStyle(.cyan)
            TextField("Paste a direct media link or webpage", text: $urlText, axis: .vertical)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .font(.system(size: 15))
                .padding(14)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Text(isValidURL ? "URL format looks valid" : "Enter a link beginning with https://")
                    .font(.caption)
                    .foregroundStyle(isValidURL ? Color.green : Color.secondary)
                Spacer()
                Button {
                    if let clip = UIPasteboard.general.string { urlText = clip }
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.cyan)
            }
            Button {
                Task { await mediaManager.inspect(urlText) }
            } label: {
                HStack {
                    if mediaManager.isInspecting {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "magnifyingglass")
                    }
                    Text(mediaManager.isInspecting ? "Checking link…" : "Inspect URL")
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.black)
                .padding(15)
                .background(Color.cyan, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(!isValidURL || mediaManager.isInspecting || mediaManager.isDownloading)
        }
        .padding(18)
        .background(Color(red: 0.075, green: 0.09, blue: 0.135), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    @ViewBuilder
    private var inspectionCard: some View {
        if let inspection = mediaManager.inspection {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: inspection.kind == .directMedia ? "checkmark.circle.fill" : "globe")
                        .foregroundStyle(inspection.kind == .directMedia ? .green : .orange)
                    Text(inspection.kind == .directMedia ? "Direct media detected" : "Webpage detected")
                        .font(.headline)
                    Spacer()
                }
                Text(inspection.suggestedFilename)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                if let contentType = inspection.contentType {
                    Text(contentType)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Text(inspection.detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)

                if let info = mediaManager.videoInfo {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.title).font(.subheadline.weight(.semibold))
                        Text("\(info.author) • \(info.duration)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }

                if !mediaManager.availableFormats.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AVAILABLE FORMATS")
                            .font(.caption.weight(.bold))
                            .tracking(1)
                            .foregroundStyle(.cyan)
                        ForEach(mediaManager.availableFormats) { format in
                            Button {
                                mediaManager.selectedFormatID = format.id
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: format.hasVideo ? "play.rectangle" : "waveform")
                                        .foregroundStyle(.cyan)
                                    Text(format.displayName)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.white)
                                    Spacer()
                                    if mediaManager.selectedFormatID == format.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    }
                                }
                                .padding(11)
                                .background(
                                    mediaManager.selectedFormatID == format.id
                                        ? Color.cyan.opacity(0.13)
                                        : Color.white.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 6)

                    Button {
                        Task { await mediaManager.downloadSelectedFormat() }
                    } label: {
                        HStack {
                            if mediaManager.isDownloading {
                                ProgressView().tint(.black)
                            } else {
                                Image(systemName: "arrow.down.circle.fill")
                            }
                            Text(mediaManager.isDownloading ? "Downloading…" : "Download selected format")
                            Spacer()
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(14)
                        .background(Color.green, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(mediaManager.isDownloading || mediaManager.selectedFormat == nil)
                }

                if inspection.kind == .directMedia {
                    Button {
                        Task { await mediaManager.downloadInspectedMedia() }
                    } label: {
                        HStack {
                            if mediaManager.isDownloading {
                                ProgressView().tint(.black)
                            } else {
                                Image(systemName: "arrow.down.circle.fill")
                            }
                            Text(mediaManager.isDownloading ? "Downloading…" : "Download file")
                            Spacer()
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(14)
                        .background(Color.green, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(mediaManager.isDownloading)
                }
                if let savedURL = mediaManager.lastSavedURL {
                    Label("Saved: \(savedURL.lastPathComponent)", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .textSelection(.enabled)
                }
            }
            .padding(18)
            .background(Color(red: 0.075, green: 0.09, blue: 0.135), in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
        }
    }

    private var downloadsLibrary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("MY LIBRARY", systemImage: "play.rectangle.on.rectangle")
                    .font(.caption.weight(.bold)).tracking(1.1)
                    .foregroundStyle(.cyan)
                Spacer()
                Button {
                    mediaManager.refreshDownloads()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.cyan)
            }

            if mediaManager.downloadedMedia.isEmpty {
                Text("Your downloaded audio and video will appear here.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.vertical, 8)
            } else {
                ForEach(mediaManager.downloadedMedia) { media in
                    HStack(spacing: 10) {
                        Button {
                            mediaManager.play(media)
                            showingMediaPlayer = true
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 27))
                                .foregroundStyle(.cyan)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(media.filename)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            Text(ByteCountFormatter.string(fromByteCount: media.fileSize, countStyle: .file))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        ShareLink(item: media.url) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(.cyan)
                        }
                        Button(role: .destructive) {
                            mediaManager.delete(media)
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(.red.opacity(0.85))
                        }
                    }
                    .padding(11)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
                }
            }
        }
        .padding(18)
        .background(Color(red: 0.075, green: 0.09, blue: 0.135), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private var formatCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FORMAT SELECTION")
                .font(.caption.weight(.bold)).tracking(1.2)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                formatOption(title: "Audio", symbol: "waveform", detail: "YouTube formats")
                formatOption(title: "Video", symbol: "play.rectangle", detail: "YouTube formats")
            }
            Text("YouTube inspection now lists directly accessible audio and video formats. Direct media links continue to save in their original format.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.48))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func formatOption(title: String, symbol: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
            Text(title).font(.caption.weight(.semibold))
            Text(detail).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 15)
        .foregroundStyle(.white.opacity(0.72))
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    private var engineNotice: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "swift").foregroundStyle(.orange)
                Text("Native Swift engine").font(.headline)
                Spacer()
                Text("FOUNDATION")
                    .font(.system(size: 9, weight: .bold)).tracking(1)
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.green.opacity(0.12), in: Capsule())
            }
            Text("Direct media downloads and the first YouTube format extractor use native Swift and URLSession. Additional site extractors, broader format coverage, download progress, and media conversion are planned.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)
            if let message = mediaManager.statusMessage {
                Text(message)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(message.hasPrefix("Saved") ? .green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .background(Color(red: 0.075, green: 0.09, blue: 0.135), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
    }


    private var pythonRuntimeCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: pythonRuntime.isReady ? "checkmark.circle.fill" : "shippingbox")
                    .foregroundStyle(pythonRuntime.isReady ? .green : .cyan)
                Text("Embedded Python runtime")
                    .font(.headline)
                Spacer()
                Text(pythonRuntime.isReady ? "READY" : "SMOKE TEST")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(pythonRuntime.isReady ? .green : .orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background((pythonRuntime.isReady ? Color.green : Color.orange).opacity(0.12), in: Capsule())
            }
            Text(pythonRuntime.statusMessage)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(Color(red: 0.075, green: 0.09, blue: 0.135), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private var webKitTestCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: webKitTestStatus?.hasPrefix("PASS") == true ? "checkmark.circle.fill" : "curlybraces")
                    .foregroundStyle(webKitTestStatus?.hasPrefix("PASS") == true ? .green : .cyan)
                Text("WebKit runtime diagnostic")
                    .font(.headline)
                Spacer()
                Text(webKitTestStatus?.hasPrefix("PASS") == true ? "PASSED" : "TEST")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(webKitTestStatus?.hasPrefix("PASS") == true ? .green : .cyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background((webKitTestStatus?.hasPrefix("PASS") == true ? Color.green : Color.cyan).opacity(0.12), in: Capsule())
            }
            Text("Checks that the iOS WebKit engine can execute JavaScript and return a result. This is a prerequisite diagnostic, not yet proof that yt-dlp's YouTube EJS challenge is solved.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { await runWebKitDiagnostic() }
            } label: {
                HStack {
                    if isRunningWebKitTest {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "play.fill")
                    }
                    Text(isRunningWebKitTest ? "Testing WebKit…" : "Run WebKit test")
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.black)
                .padding(13)
                .background(Color.cyan, in: RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            .disabled(isRunningWebKitTest || !pythonRuntime.isReady)

            if let webKitTestStatus {
                Text(webKitTestStatus)
                    .font(.caption)
                    .foregroundStyle(webKitTestStatus.hasPrefix("PASS") ? .green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(18)
        .background(Color(red: 0.075, green: 0.09, blue: 0.135), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    @MainActor
    private func runWebKitDiagnostic() async {
        guard !isRunningWebKitTest else { return }
        isRunningWebKitTest = true
        webKitTestStatus = nil
        defer { isRunningWebKitTest = false }

        do {
            let runtime = YouTubeJavaScriptRuntime()
            let result = try await runtime.execute("""
            (() => {
              const values = [1, 2, 3, 4, 5];
              const squares = values.map(value => value * value);
              return JSON.stringify({
                engine: 'Apple WebKit',
                count: values.length,
                sumOfSquares: squares.reduce((sum, value) => sum + value, 0)
              });
            })();
            """)
            guard let json = result.value as? String,
                  let data = json.data(using: .utf8),
                  let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  payload["engine"] as? String == "Apple WebKit",
                  payload["count"] as? Int == 5,
                  payload["sumOfSquares"] as? Int == 55 else {
                throw WebKitDiagnosticError.unexpectedResult
            }
            webKitTestStatus = "PASS — WebKit executed JavaScript and returned the expected result (sum of squares: 55). This does not yet verify the yt-dlp EJS provider."
        } catch {
            webKitTestStatus = "FAIL — WebKit diagnostic: \(error.localizedDescription)"
        }
    }

    private enum WebKitDiagnosticError: LocalizedError {
        case unexpectedResult

        var errorDescription: String? {
            "The JavaScript engine returned an unexpected result."
        }
    }

    private var footer: some View {
        HStack {
            Image(systemName: "lock.shield").foregroundStyle(.green)
            Text("Files stay on your device")
            Spacer()
            Text("v0.2 • Preview")
        }
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.38))
        .padding(.top, 2)
    }
}
