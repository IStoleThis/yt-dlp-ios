import SwiftUI
import UIKit

struct ContentView: View {
    @State private var urlText = ""
    @State private var selectedFormat = DownloadFormat.audio
    @State private var showingInfo = false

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
                    formatCard
                    engineNotice
                    footer
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 36)
            }
        }
        .alert("Engine integration in progress", isPresented: $showingInfo) {
            Button("Got it", role: .cancel) { }
        } message: {
            Text("The native interface is in place. The next milestone embeds yt-dlp and its iOS-compatible Python runtime; downloading will be enabled after that integration is built and tested.")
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
                Text("MEDIA DOWNLOADER").font(.system(size: 9, weight: .bold, design: .rounded)).tracking(2).foregroundStyle(.secondary)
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
            Text("A clean, native interface powered by the yt-dlp project.")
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
            TextField("Paste a video or audio link", text: $urlText, axis: .vertical)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .font(.system(size: 15))
                .padding(14)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Text(isValidURL ? "URL format looks valid" : "Supports links beginning with https://")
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
        }
        .padding(18)
        .background(Color(red: 0.075, green: 0.09, blue: 0.135), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private var formatCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("DOWNLOAD FORMAT")
                .font(.caption.weight(.bold)).tracking(1.2)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(DownloadFormat.allCases) { format in
                    Button {
                        selectedFormat = format
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: format.symbol).font(.system(size: 20, weight: .semibold))
                            Text(format.title).font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 15)
                        .foregroundStyle(selectedFormat == format ? .cyan : .white.opacity(0.68))
                        .background(selectedFormat == format ? Color.cyan.opacity(0.13) : Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(selectedFormat == format ? Color.cyan.opacity(0.55) : .white.opacity(0.06), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var engineNotice: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver.fill").foregroundStyle(.orange)
                Text("Engine setup").font(.headline)
                Spacer()
                Text("IN PROGRESS")
                    .font(.system(size: 9, weight: .bold)).tracking(1)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.orange.opacity(0.12), in: Capsule())
            }
            Text("The app shell is ready. We're now integrating yt-dlp with an embedded iOS Python runtime, then adding format discovery, downloads, and FFmpeg processing.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)
            Button { showingInfo = true } label: {
                HStack {
                    Text("Download engine not connected yet")
                    Spacer()
                    Image(systemName: "info.circle")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.5))
                .padding(15)
                .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(!isValidURL)
        }
        .padding(18)
        .background(Color(red: 0.075, green: 0.09, blue: 0.135), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private var footer: some View {
        HStack {
            Image(systemName: "lock.shield").foregroundStyle(.green)
            Text("Files stay on your device")
            Spacer()
            Text("v0.1 • Preview")
        }
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.38))
        .padding(.top, 2)
    }
}

private enum DownloadFormat: String, CaseIterable, Identifiable {
    case audio, video
    var id: String { rawValue }
    var title: String { self == .audio ? "Audio" : "Video" }
    var symbol: String { self == .audio ? "waveform" : "play.rectangle" }
}
