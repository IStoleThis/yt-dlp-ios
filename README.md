# yt-dlp iOS

A native SwiftUI iOS media downloader inspired by the broad site support and format-selection workflow of [yt-dlp](https://github.com/yt-dlp/yt-dlp).

> **Status:** Early development. The app now has a native Swift URL-inspection flow and can download direct audio/video media URLs into its app-local Downloads folder. General webpage extraction, per-site extractors, format selection, progress reporting, and media conversion are not implemented yet.

## Planned capabilities
- Paste a supported media URL and inspect available formats.
- Download audio-only or video with quality/format selection.
- Track progress, cancel jobs, and manage downloaded files.
- Add modular native Swift extractors for supported sites.
- Use AVFoundation and other iOS-native frameworks where appropriate.
- Build an unsigned IPA with GitHub Actions for sideloading.

## Architecture
- UI: SwiftUI
- Networking and direct downloads: URLSession
- Site extraction: modular native Swift implementations, added incrementally
- Media inspection/playback: AVFoundation where suitable
- Project generation: XcodeGen

The goal is to keep the application primarily native to iOS. It will not depend on embedding a desktop Python runtime as its core architecture. Recreating yt-dlp's extensive extractor coverage in Swift is a substantial, incremental effort; a webpage URL is not treated as a direct media file unless an extractor identifies the actual media resource.

## Build
The GitHub Actions workflow builds the Xcode project on a macOS runner and packages an unsigned IPA artifact. Unsigned builds require a sideloading workflow and do not run directly on a stock iPhone.

## Project
- Reference project: [yt-dlp](https://github.com/yt-dlp/yt-dlp)
- UI: SwiftUI
- Language: Swift

## Legal
Use this app only for media you are authorized to download. Respect the source site's terms, copyright, and applicable laws.
