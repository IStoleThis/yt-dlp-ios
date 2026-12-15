# yt-dlp iOS

A native SwiftUI iOS front end for [yt-dlp](https://github.com/yt-dlp/yt-dlp), designed for sideloading.

> **Status:** Early development. This first milestone establishes the native app shell and reproducible unsigned IPA build. The embedded yt-dlp runtime and media-processing pipeline are the next implementation milestone; downloads are not enabled in this initial build.

## Planned capabilities
- Paste a supported media URL and inspect available formats.
- Download audio-only or video with quality/format selection.
- Track progress, cancel jobs, and manage downloaded files.
- Build an unsigned IPA with GitHub Actions for sideloading.

## iOS implementation notes
yt-dlp is Python software (Python 3.11+) and cannot simply be launched as a normal iOS command-line executable. The app will embed an iOS-compatible CPython runtime and call yt-dlp in-process. Full YouTube support also depends on a compatible JavaScript challenge runtime, while merging separate audio/video streams and post-processing require an iOS-compatible FFmpeg build. These pieces will be integrated and tested independently rather than pretending a basic URLSession download is equivalent to yt-dlp.

## Build
The GitHub Actions workflow builds the Xcode project on a macOS runner and packages an unsigned IPA artifact. Unsigned builds require a sideloading workflow and do not run directly on a stock iPhone.

## Project
- Engine: [yt-dlp](https://github.com/yt-dlp/yt-dlp)
- UI: SwiftUI
- Project generation: XcodeGen

## Legal
Use this app only for media you are authorized to download. Respect the source site's terms, copyright, and applicable laws.