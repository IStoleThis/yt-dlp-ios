# yt-dlp iOS

A native SwiftUI iOS media downloader inspired by the broad site support and format-selection workflow of [yt-dlp](https://github.com/yt-dlp/yt-dlp).

[![Add to AltStore](https://img.shields.io/badge/Add%20to-AltStore-blue?logo=apple)](altstore://source?url=https%3A%2F%2Fraw.githubusercontent.com%2FIStoleThis%2Fyt-dlp-ios%2Fmain%2Faltstore%2Fsource.json)

**AltStore source:** [altstore/source.json](https://raw.githubusercontent.com/IStoleThis/yt-dlp-ios/main/altstore/source.json)

Add the source once in AltStore Classic. New published builds are added to this source automatically, so AltStore can offer updates without you having to add the source again. Releases are published from successful builds on `main` and version tags (`v*`); feature-branch builds remain test artifacts.

> **Status:** Early development. The app now has a native Swift URL-inspection flow and can download direct audio/video media URLs into its app-local Downloads folder. General webpage extraction, per-site extractors, format selection, progress reporting, and media conversion are not implemented yet.

## Planned capabilities
- Paste a supported media URL and inspect available formats.
- Download audio-only or video with quality/format selection.
- Track progress, cancel jobs, and manage downloaded files.
- Add modular native Swift extractors for supported sites.
- Use AVFoundation and other iOS-native frameworks where appropriate.
- Build an unsigned IPA with GitHub Actions for sideloading and AltStore distribution.

## AltStore updates
The source JSON is hosted at a stable raw GitHub URL. When a release build succeeds, GitHub Actions attaches the unsigned IPA to a GitHub Release and prepends its version, build number, download URL, and file size to `altstore/source.json`. Previous versions are retained in the source for compatibility and rollback.

To add the source manually, copy this URL into AltStore:

```
https://raw.githubusercontent.com/IStoleThis/yt-dlp-ios/main/altstore/source.json
```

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
