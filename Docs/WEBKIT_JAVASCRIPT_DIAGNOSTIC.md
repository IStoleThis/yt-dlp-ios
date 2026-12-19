# WebKit JavaScript diagnostic

The in-app **Run WebKit test** action is a basic runtime diagnostic for the
Apple WebKit JavaScript engine.

It executes a deterministic JavaScript expression and verifies that the app
receives a JSON result with the expected values (five inputs and a sum of
squares of 55).

A passing result proves that the app can execute JavaScript through its
WKWebView-based runtime. It does **not** prove that the yt-dlp Apple WebKit
EJS provider can solve a YouTube challenge. That requires a separate
end-to-end extraction test using yt-dlp and the provider.

## Device test

1. Install the unsigned IPA built from the WebKit diagnostic PR.
2. Open the app and wait for the embedded Python runtime to become ready.
3. Tap **Run WebKit test**.
4. Confirm the result begins with **PASS** and reports a sum of squares of 55.
5. If it fails, share the complete on-screen diagnostic message.
