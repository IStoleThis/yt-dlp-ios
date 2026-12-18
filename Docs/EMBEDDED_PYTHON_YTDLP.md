# Embedded Python + upstream yt-dlp integration

## Decision

Keep the product UI, download library, file management, and playback in SwiftUI. Run upstream yt-dlp inside an embedded CPython interpreter packaged with the iOS app. Do not invoke a desktop-style Python executable or spawn a subprocess; iOS apps embed and initialize the interpreter through its C API.

## Runtime baseline

- CPython: BeeWare Python-Apple-support 3.13, pinned to 3.13-b18.
- yt-dlp: upstream source pinned to 2026.12.12.
- EJS scripts: yt-dlp-ejs 0.9.0, the exact version required by yt-dlp 2026.12.12.
- iOS JavaScript challenge provider: yt-dlp-apple-webkit-jsi 0.1.1, pinned to its immutable upstream release.
- The Apple provider uses Apple's WebKit framework through a pure-Python Objective-C/ctypes bridge. It does not require a separate Node, Deno, or QuickJS executable.
- Swift/Python boundary: a narrow wrapper that accepts URL/options and returns structured JSON events (metadata, formats, progress, completion, errors). Keep UI and persistence in Swift.

## iOS packaging requirements

Python on iOS is embedded, not installed as a system interpreter. The app bundle must contain the interpreter, standard library, Python application modules, and third-party dependencies. The Python XCFramework must include an arm64 iOS device slice and a compatible simulator slice for CI. Python's iOS packaging rules also require binary extension modules to be converted into individual frameworks with .fwork/.origin metadata; they cannot simply be copied as arbitrary .so files into a resources folder.

BeeWare's Python-Apple-support package provides a prebuilt XCFramework and helper scripts for this packaging flow.

## Implementation sequence

1. **Embedded CPython runtime (verified on physical iPhone):** initialize CPython 3.13.18 and confirm `sys.platform == 'ios'`.
2. **Upstream yt-dlp package (verified on physical iPhone):** import yt-dlp 2026.12.12 and confirm its YouTube extractor is registered.
3. **EJS/WebKit package proof of concept (this change):** package yt-dlp-ejs 0.9.0 and yt-dlp-apple-webkit-jsi 0.1.1. The startup smoke test checks that the EJS scripts import and the Apple WebKit challenge provider registers with yt-dlp. This import test does not yet prove that WebKit can execute a real YouTube challenge.
4. **Runtime challenge test:** on the physical iPhone, run an authorized test URL through the Apple provider and verify that WebKit can construct, execute the EJS challenge, and return results. The provider uses an internal yt-dlp EJS base class; that API is private and may change upstream, so keep the provider pinned and test it against the exact yt-dlp version.
5. **Swift/Python adapter:** route YouTube inspection through upstream yt-dlp, return structured metadata and formats to Swift, and preserve the existing direct-media path, in-app Downloads Library, and player.
6. **Download integration:** route selected formats through yt-dlp's download hooks, translate progress/errors into Swift UI updates, and save completed files into the existing app-private Downloads folder.
7. **Remove duplicate extraction code:** only after parity tests pass, remove the hand-written Swift YouTube extraction and challenge-solver path.

## Constraints and non-goals

- Do not bypass DRM, account restrictions, or access controls. Respect site restrictions and only download media the user is authorized to save.
- Do not remove the existing SwiftUI library/player or direct-media URL downloader.
- Adding Python, EJS scripts, or the WebKit provider does not by itself prove that YouTube extraction or downloads work. Those need real on-device tests.
- The Apple WebKit provider is experimental and uses a private yt-dlp EJS base class. A passing import smoke test is only a packaging milestone, not proof of challenge-solving compatibility.
- Expect a larger IPA because the embedded interpreter, standard library, and packages ship inside the app.

## References

- Python on iOS: https://docs.python.org/3/using/ios.html
- BeeWare Python-Apple-support: https://github.com/beeware/Python-Apple-support
- yt-dlp: https://github.com/yt-dlp/yt-dlp
- yt-dlp EJS setup: https://github.com/yt-dlp/yt-dlp/wiki/EJS
- yt-dlp-ejs: https://github.com/yt-dlp/ejs
- Apple WebKit provider: https://github.com/grqz/yt-dlp-apple-webkit-jsi
