<p align="center">
  <a href="https://intradeus.github.io/http-protocol-redirector?r=altstore://source?url=https://raw.githubusercontent.com/IStoleThis/yt-dlp-ios/main/altstore/source.json"><img alt="Add to AltStore" src="https://img.shields.io/badge/Add%20to-AltStore-2678D8?style=for-the-badge&logo=apple&logoColor=white"></a>
  &nbsp;
  <a href="https://github.com/IStoleThis/yt-dlp-ios/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/IStoleThis/yt-dlp-ios?style=for-the-badge&label=Latest&color=FF7845"></a>
</p>

# yt-dlp iOS

A native SwiftUI iOS media downloader inspired by the broad site support and format-selection workflow of [yt-dlp](https://github.com/yt-dlp/yt-dlp).

## Install

1. On your iPhone, open this page in **Safari** and tap **Add to AltStore** above. The redirect link opens AltStore and adds the yt-dlp iOS source.
2. In AltStore, open **Browse → yt-dlp** and tap **Free** to install the app.

The source is stable. New published builds are added automatically, so AltStore can offer updates from the same listing.

> [!IMPORTANT]
> For update notifications, install the app from **Browse → yt-dlp** in AltStore. Installing an IPA directly may not associate the app with the source listing.

<details>
<summary>The button didn't open AltStore?</summary>

- Make sure you opened this page in Safari. Some in-app browsers, including the GitHub app's, block links that open other apps.
- Or add the source manually: in AltStore go to **Sources → +** and paste:
  `https://raw.githubusercontent.com/IStoleThis/yt-dlp-ios/main/altstore/source.json`
- You can also download the latest unsigned IPA from the [latest release](https://github.com/IStoleThis/yt-dlp-ios/releases/latest). Open it in your supported sideloading workflow.

</details>

> **Status:** Early development. The app currently has a native Swift URL-inspection flow and can download direct audio/video media URLs into its app-local Downloads folder. General webpage extraction, per-site extractors, format selection, progress reporting, and media conversion are not implemented yet.

## Planned capabilities
- Paste a supported media URL and inspect available formats.
- Download audio-only or video with quality/format selection.
- Track progress, cancel jobs, and manage downloaded files.
- Add modular native Swift extractors for supported sites.
- Use AVFoundation and other iOS-native frameworks where appropriate.
- Build an unsigned IPA with GitHub Actions for sideloading and AltStore distribution.

## AltStore updates
The source JSON is hosted at a stable raw GitHub URL:

`https://raw.githubusercontent.com/IStoleThis/yt-dlp-ios/main/altstore/source.json`

When a release build succeeds, GitHub Actions attaches the unsigned IPA to a GitHub Release and prepends its version, build number, download URL, and file size to `altstore/source.json`. Previous versions are retained in the source for compatibility and rollback.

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
