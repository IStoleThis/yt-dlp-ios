import Foundation

/// Requests the maintained yt-dlp EJS solver to transform YouTube signature
/// and throttling challenges. The solver scripts are version-pinned so the
/// app never silently executes an arbitrary "latest" script.
@MainActor
final class YouTubeEJSChallengeSolver {
    static let ejsVersion = "0.9.0"

    struct Request: Encodable {
        let type: String
        let challenges: [String]
    }

    struct Output: Decodable {
        struct Response: Decodable {
            let type: String
            let data: [String: String]?
            let error: String?
        }
        let type: String
        let responses: [Response]?
        let error: String?
    }

    private let runtime: YouTubeJavaScriptRuntime

    init(runtime: YouTubeJavaScriptRuntime = YouTubeJavaScriptRuntime()) {
        self.runtime = runtime
    }

    /// Solves both challenge families in one EJS invocation, grouped against
    /// the exact YouTube player script that produced the challenges.
    func solve(
        playerURL: URL,
        nChallenges: [String],
        signatureChallenges: [String]
    ) async throws -> Output {
        guard !nChallenges.isEmpty || !signatureChallenges.isEmpty else {
            return Output(type: "result", responses: [], error: nil)
        }

        async let playerTask = fetchText(playerURL)
        async let libraryTask = fetchText(scriptURL("yt.solver.lib.min.js"))
        async let coreTask = fetchText(scriptURL("yt.solver.core.min.js"))

        let (player, library, core) = try await (playerTask, libraryTask, coreTask)
        let requests = [
            Request(type: "n", challenges: nChallenges),
            Request(type: "sig", challenges: signatureChallenges)
        ].filter { !$0.challenges.isEmpty }

        let input: [String: Any] = [
            "type": "player",
            "player": player,
            "requests": try requests.map {
                try JSONSerialization.jsonObject(with: JSONEncoder().encode($0))
            },
            "output_preprocessed": false
        ]
        let inputData = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
        guard let inputJSON = String(data: inputData, encoding: .utf8) else {
            throw SolverError.invalidResponse
        }

        let program = """
        (() => {
          const require = (name) => {
            const value = (window.lib?.lib ?? window.lib)?.[name];
            if (!value) throw new Error("Missing EJS library: " + name);
            return value;
          };
          if (typeof structuredClone !== "function") {
            window.structuredClone = value => JSON.parse(JSON.stringify(value));
          }
          \(library)
          \(core)
          return JSON.stringify(window.jsc.default(\(inputJSON)));
        })();
        """

        let result = try await runtime.execute(program)
        guard let json = result.value as? String,
              let data = json.data(using: .utf8) else {
            throw SolverError.invalidResponse
        }
        let output = try JSONDecoder().decode(Output.self, from: data)
        guard output.type == "result" else {
            throw SolverError.challengeFailed(output.error ?? "EJS returned an unknown error.")
        }
        if let failed = output.responses?.first(where: { $0.type == "error" }) {
            throw SolverError.challengeFailed(failed.error ?? "The EJS challenge could not be solved.")
        }
        return output
    }

    private func scriptURL(_ filename: String) -> URL {
        URL(string: "https://github.com/yt-dlp/ejs/releases/download/\(Self.ejsVersion)/\(filename)")!
    }

    private func fetchText(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue("yt-dlp-iOS/0.2.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let text = String(data: data, encoding: .utf8) else {
            throw SolverError.resourceUnavailable(url.lastPathComponent)
        }
        return text
    }

    enum SolverError: LocalizedError {
        case resourceUnavailable(String)
        case invalidResponse
        case challengeFailed(String)

        var errorDescription: String? {
            switch self {
            case .resourceUnavailable(let name):
                return "Could not load the maintained YouTube challenge component: \(name). Check your internet connection and try again."
            case .invalidResponse:
                return "The YouTube challenge solver returned an invalid response."
            case .challengeFailed(let reason):
                return "YouTube challenge solving failed: \(reason)"
            }
        }
    }
}
