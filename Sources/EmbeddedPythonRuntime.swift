import Foundation
import Combine
import Darwin
import Python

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
        let ytDlpModules = appModules.appendingPathComponent("site-packages/yt_dlp", isDirectory: true)
        // Py_Initialize() has no error return: if it cannot import `encodings`
        // it prints a fatal error and exits the process, closing the app at
        // launch. Check for it first so a broken build reports here instead.
        let encodingsPackage = pythonLibrary.appendingPathComponent("encodings/__init__.py")

        guard FileManager.default.fileExists(atPath: pythonLibrary.path),
              FileManager.default.fileExists(atPath: encodingsPackage.path),
              FileManager.default.fileExists(atPath: dynamicLibrary.path),
              FileManager.default.fileExists(atPath: appModules.path),
              FileManager.default.fileExists(atPath: ytDlpModules.appendingPathComponent("__init__.py").path) else {
            statusMessage = "The embedded Python standard library or app module folder is missing from this build."
            return
        }

        let pythonPath = [pythonLibrary.path, dynamicLibrary.path, appModules.path, appModules.appendingPathComponent("site-packages").path]
            .joined(separator: ":")

        setenv("PYTHONHOME", pythonHome.path, 1)
        setenv("PYTHONPATH", pythonPath, 1)
        // The signed app bundle is read-only; don't try to write .pyc files into it.
        setenv("PYTHONDONTWRITEBYTECODE", "1", 1)

        Py_Initialize()

        guard Py_IsInitialized() != 0 else {
            statusMessage = "CPython did not initialize."
            return
        }

        let smokeTest = """
        import sys
        assert sys.version_info[:2] == (3, 13), sys.version
        assert sys.platform == "ios", sys.platform
        import yt_dlp
        import yt_dlp.extractor
        from yt_dlp.version import __version__
        assert __version__ == "2026.12.12", __version__
        extractors = list(yt_dlp.extractor.gen_extractors())
        assert any(extractor.ie_key() == "Youtube" for extractor in extractors), "YouTube extractor is missing"
        """

        let result = smokeTest.withCString { PyRun_SimpleString($0) }
        guard result == 0 else {
            PyErr_Print()
            statusMessage = "CPython started, but the yt-dlp package or extractor smoke test failed. Check the device console."
            return
        }

        let version = String(cString: Py_GetVersion())
        isReady = true
        statusMessage = "Python ready: \(version). yt-dlp 2026.12.12 imported; \(extractors.count) extractors registered, including YouTube."
    }
}
