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
        assert sys.version_info[:2] == (3, 13), sys.version
        assert sys.platform == "ios", sys.platform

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
    }
}
