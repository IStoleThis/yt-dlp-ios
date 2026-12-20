import Foundation
import Combine
import Darwin
import Python

private enum EmbeddedPythonDownloadError: LocalizedError, Sendable {
    case runtimeNotReady
    case pythonExecutionFailed
    case downloadFailed(String)
    case missingOutput

    var errorDescription: String? {
        switch self {
        case .runtimeNotReady:
            return "The embedded yt-dlp runtime is not ready yet."
        case .pythonExecutionFailed:
            return "The embedded audio downloader could not start."
        case .downloadFailed(let message):
            return message
        case .missingOutput:
            return "The audio download did not produce a file."
        }
    }
}


@MainActor
final class EmbeddedPythonRuntime: ObservableObject {
    @Published private(set) var isReady = false
    @Published private(set) var statusMessage = "Python runtime smoke test has not run yet."

    private var didAttemptInitialization = false

    func startIfNeeded() {
        guard !didAttemptInitialization else { return }
        didAttemptInitialization = true

        guard let resources = Bundle.main.resourceURL else {
            statusMessage = "Unable to locate the app's resource bundle."
            return
        }

        let pythonHome = resources.appendingPathComponent("python", isDirectory: true)
        let pythonLibrary = pythonHome.appendingPathComponent("lib/python3.13", isDirectory: true)
        let dynamicLibrary = pythonLibrary.appendingPathComponent("lib-dynload", isDirectory: true)
        let appModules = resources.appendingPathComponent("app", isDirectory: true)
        let sitePackages = appModules.appendingPathComponent("site-packages", isDirectory: true)
        let ytDlpModules = sitePackages.appendingPathComponent("yt_dlp", isDirectory: true)
        let webkitPluginModules = sitePackages.appendingPathComponent("yt_dlp_plugins/extractor/ytjsc.py")
        let ejsModules = sitePackages.appendingPathComponent("yt_dlp_ejs/yt/solver/__init__.py")
        let encodingsPackage = pythonLibrary.appendingPathComponent("encodings/__init__.py")

        guard FileManager.default.fileExists(atPath: pythonLibrary.path),
              FileManager.default.fileExists(atPath: encodingsPackage.path),
              FileManager.default.fileExists(atPath: dynamicLibrary.path),
              FileManager.default.fileExists(atPath: appModules.path),
              FileManager.default.fileExists(atPath: ytDlpModules.appendingPathComponent("__init__.py").path),
              FileManager.default.fileExists(atPath: webkitPluginModules.path),
              FileManager.default.fileExists(atPath: ejsModules.path) else {
            statusMessage = "The embedded Python standard library or yt-dlp package modules are missing from this build."
            return
        }

        let pythonPath = [pythonLibrary.path, dynamicLibrary.path, appModules.path, sitePackages.path]
            .joined(separator: ":")

        setenv("PYTHONHOME", pythonHome.path, 1)
        setenv("PYTHONPATH", pythonPath, 1)
        setenv("PYTHONDONTWRITEBYTECODE", "1", 1)

        Py_Initialize()

        guard Py_IsInitialized() != 0 else {
            statusMessage = "CPython did not initialize."
            return
        }

        let smokeTest = """
        import sys
        import ctypes
        import os
        import certifi
        import ssl
        assert sys.version_info[:2] == (3, 13), sys.version
        assert sys.platform == "ios", sys.platform

        # Point OpenSSL/urllib at the CA bundle shipped in this app. iOS does
        # not expose the same filesystem trust-store layout as desktop Python.
        ca_bundle = certifi.where()
        assert os.path.isfile(ca_bundle), ca_bundle
        os.environ["SSL_CERT_FILE"] = ca_bundle
        os.environ["SSL_CERT_DIR"] = os.path.dirname(ca_bundle)
        os.environ["REQUESTS_CA_BUNDLE"] = ca_bundle
        os.environ["CURL_CA_BUNDLE"] = ca_bundle
        ssl.create_default_context()

        import yt_dlp
        import yt_dlp.extractor
        from yt_dlp.version import __version__
        assert __version__ == "2026.12.12", __version__
        extractors = list(yt_dlp.extractor.gen_extractors())
        assert any(extractor.ie_key() == "Youtube" for extractor in extractors), "YouTube extractor is missing"

        import yt_dlp_ejs
        assert yt_dlp_ejs.version == "0.9.0", yt_dlp_ejs.version

        from yt_dlp_plugins.extractor.webkit_jsi import __version__ as webkit_plugin_version
        from yt_dlp_plugins.extractor.ytjsc import AppleWebKitJCP
        from yt_dlp.extractor.youtube.jsc._registry import _jsc_providers
        assert webkit_plugin_version == "0.1.1", webkit_plugin_version
        assert AppleWebKitJCP in _jsc_providers.value.values(), "Apple WebKit JS challenge provider did not register"
        """
        
        let result = smokeTest.withCString { PyRun_SimpleString($0) }
        guard result == 0 else {
            PyErr_Print()
            statusMessage = "CPython started, but the yt-dlp or Apple WebKit provider smoke test failed. Check the device console."
            return
        }

        let version = String(cString: Py_GetVersion())
        isReady = true
        statusMessage = "Python ready: \(version). yt-dlp 2026.12.12, EJS 0.9.0, and Apple WebKit provider 0.1.1 imported."
        // Release the initialization thread's GIL so download work can run off the UI thread.
        _ = PyEval_SaveThread()
    }

    func downloadSpotifyTrack(
        _ track: SpotifyTrack,
        outputDirectory: URL,
        progress: @escaping @MainActor (String) -> Void
    ) async throws -> URL {
        guard isReady else { throw EmbeddedPythonDownloadError.runtimeNotReady }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let operationID = UUID().uuidString
        let resultURL = fileManager.temporaryDirectory.appendingPathComponent("spotify-\(operationID)-result.json")
        let statusURL = fileManager.temporaryDirectory.appendingPathComponent("spotify-\(operationID)-status.json")

        let payload: [String: Any] = [
            "title": track.name,
            "artists": track.artists.map(\.name),
            "duration_seconds": track.duration_ms / 1000
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let payloadBase64 = payloadData.base64EncodedString()
        let outputPath = outputDirectory.path
        let resultPath = resultURL.path
        let statusPath = statusURL.path

        let worker = Task.detached(priority: .userInitiated) {
            let script = """
            import base64, json, pathlib, traceback
            from spotify_audio_pipeline import download_spotify_track
            payload = json.loads(base64.b64decode("\(payloadBase64)").decode("utf-8"))
            status_path = "\(statusPath)"
            try:
                result = download_spotify_track(payload, "\(outputPath)", "\(statusPath)")
                pathlib.Path("\(resultPath)").write_text(json.dumps(result), encoding="utf-8")
            except Exception as exc:
                pathlib.Path("\(resultPath)").write_text(
                    json.dumps({"error": str(exc), "traceback": traceback.format_exc()}),
                    encoding="utf-8"
                )
                pathlib.Path(status_path).write_text(
                    json.dumps({"status": "Failed: " + str(exc)}), encoding="utf-8"
                )
            """

            let gil = PyGILState_Ensure()
            defer { PyGILState_Release(gil) }
            let code = script.withCString { PyRun_SimpleString($0) }
            guard code == 0 else {
                PyErr_Print()
                try? Data("{\"status\":\"Failed: embedded Python execution error\"}".utf8)
                    .write(to: statusURL, options: .atomic)
                throw EmbeddedPythonDownloadError.pythonExecutionFailed
            }

            let data = try Data(contentsOf: resultURL)
            guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw EmbeddedPythonDownloadError.missingOutput
            }
            if let error = result["error"] as? String {
                throw EmbeddedPythonDownloadError.downloadFailed(error)
            }
            guard let path = result["path"] as? String,
                  FileManager.default.fileExists(atPath: path) else {
                throw EmbeddedPythonDownloadError.missingOutput
            }
            return URL(fileURLWithPath: path)
        }

        defer {
            try? fileManager.removeItem(at: resultURL)
            try? fileManager.removeItem(at: statusURL)
        }

        while true {
            if let data = try? Data(contentsOf: statusURL),
               let status = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let message = status["status"] as? String {
                await progress(message)
                if message == "Download complete." || message.hasPrefix("Failed:") {
                    break
                }
            }
            try? await Task.sleep(for: .milliseconds(450))
        }

        return try await worker.value
    }

}
