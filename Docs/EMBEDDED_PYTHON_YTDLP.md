# Embedded Python + upstream yt-dlp integration

## Decision

Keep the product UI, download library, file management, and playback in SwiftUI. Run upstream yt-dlp inside an embedded CPython interpreter packaged with the iOS app. Do not invoke a desktop-style Python executable or spawn a subprocess; iOS apps embed and initialize the interpreter through its C API.

## Runtime baseline

- CPython: BeeWare Python-Apple-support 3.13 line, pinned to release 3.13-b18.
- yt-dlp: upstream Python package, currently pinned to 2026.12.12 and upgraded deliberately.
- EJS: matching yt-dlp-ejs package version required by the selected yt-dlp release.
- JavaScript: must be an in-process iOS-compatible engine or a native adapter. Upstream's normal Deno/Node/QuickJS executable discovery assumes executable runtimes and subprocess behavior; simply bundling a qjs command-line binary is not a valid iOS solution.
- Swift/Python boundary: a narrow wrapper that accepts URL/options and returns structured JSON events (metadata, formats, progress, completion, errors). Keep UI and persistence in Swift.

## iOS packaging requirements

Python on iOS is embedded, not installed as a system interpreter. The app bundle must contain the interpreter, standard library, Python application modules, and third-party dependencies. The Python XCFramework must include an arm64 iOS device slice and a compatible simulator slice for CI. Python's iOS packaging rules also require binary extension modules to be converted into individual frameworks with .fwork/.origin metadata; they cannot simply be copied as arbitrary .so files into a resources folder.

BeeWare's Python-Apple-support package provides a prebuilt XCFramework and helper scripts (install_python and install_site_packages) for this packaging flow. Its usage guide recommends a Briefcase-generated test project as the reference when manually integrating an existing Xcode app.

## Implementation sequence

1. **Runtime proof of concept (complete on the user's physical iPhone):** download the pinned BeeWare 3.13-b18 iOS XCFramework during CI, link/embed it through XcodeGen, package the matching iOS standard library and extension frameworks into the app, initialize CPython once from Swift, and verify `sys.platform == 'ios'` plus the expected Python 3.13 version. CI archive validation comes first; physical-device confirmation is still required.
2. **Package proof of concept (this change):** package the pure-Python upstream yt-dlp 2026.12.12 source into the app's Python path. On-device startup verifies the exact package version, imports yt_dlp, enumerates the extractor registry, and confirms the YouTube extractor is present. No extraction or download is routed through it yet.
3. **JavaScript challenge runtime:** evaluate an in-process QuickJS/QuickJS-NG integration that can satisfy yt-dlp's EJS runtime interface without spawning a process. This is a separate gate; do not claim full YouTube support until EJS challenge tests pass.
4. **Swift adapter:** route YouTube inspection and downloads through upstream yt-dlp, stream progress/errors to Swift, and keep downloaded files in the existing in-app Downloads library.
5. **Remove the duplicate extractor:** only after parity tests pass, remove the hand-written Swift YouTube extraction and challenge-solver path.

## Constraints and non-goals

- Do not bypass DRM, account restrictions, or access controls. Respect site restrictions and only download media the user is authorized to save.
- Do not remove the existing SwiftUI library/player or direct-media URL downloader.
- The embedded CPython runtime has been confirmed ready on the user's physical iPhone. The yt-dlp package/import smoke test in this change still requires a successful build and on-device confirmation before the next integration stage.
- Do not claim that adding CPython alone fixes YouTube bot checks. The EJS runtime and any required authentication/session flow must be verified separately.
- Expect a larger IPA because the embedded interpreter, standard library, and packages ship inside the app.

## References

- Python on iOS: https://docs.python.org/3/using/ios.html
- BeeWare Python-Apple-support: https://github.com/beeware/Python-Apple-support
- BeeWare integration guide: https://github.com/beeware/Python-Apple-support/blob/main/USAGE.md
- yt-dlp: https://github.com/yt-dlp/yt-dlp
- yt-dlp EJS setup: https://github.com/yt-dlp/yt-dlp/wiki/EJS
- yt-dlp-ejs: https://github.com/yt-dlp/ejs